"""스토리 카드와 이슈 본문을 맞춘다: 변경 지문, 이미지·첨부, 본문 검사, 카드에 키 적기(/issue story-sync 번들 스크립트, #1228).

    python3 -I story_sync.py check-body <파일> [--rules <규칙 문서>]...
    python3 -I story_sync.py bundle --dir <폴더> --out <zip>
    python3 -I story_sync.py plan  --spec <json> [--root <저장소>] [--rules ...] [--out-body <파일>] [--overwrite-tracker-edits]
    python3 -I story_sync.py apply --spec <json> --confirm <plan_id> [--root ...] [--rules ...] [--overwrite-tracker-edits]
    python3 -I story_sync.py card-ref --prd <파일> --card <제목> --ref <참조> [--protected <브랜치>]... [--confirm <id>]

- 바뀌었는지는 새로 쓴 본문이 아니라 원본(카드·이미지·첨부·정책)의 sha256과, 마지막으로 올린 이슈 본문의 sha256으로 정한다.
  본문은 에이전트가 카드에서 다시 쓰므로 실행마다 표현이 달라질 수 있다.
- 지문 기록에는 경로 대신 경로의 해시만 넣는다. GitHub는 본문의 숨은 줄, Jira는 이슈 속성에 둔다.
- 쓰기는 plan이 낸 plan_id를 받은 apply만 한다. apply는 이슈를 다시 읽어 값이 달라졌으면 쓰지 않는다.
- 트래커는 scripts/issue-source.sh(HM_STORY_SYNC_SOURCE로 바꿀 수 있다)로만 부른다. URL은 내려받지 않는다.
- 종료 코드: 0 정상, 1 금지 패턴·충돌·막힘·낡은 확인값, 2 인자·spec·규칙 오류, 3·4·5 issue-source.sh의 실패 그대로.
- 명령 인자의 경로는 현재 폴더 기준, spec 안의 경로는 --root 기준 상대 경로다.
"""
import argparse
import difflib
import fnmatch
import hashlib
import io
import ipaddress
import json
import os
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import unicodedata
import zipfile

sys.dont_write_bytecode = True

STORY_MARKER = re.compile(r"^<!-- ai-harness:story (?P<id>(?:(?!-->).)+) -->\s*$")
RECORD_LINE = re.compile(r"^<!-- ai-harness:story-sync \{.*\} -->\s*$")
RECORD_ANY = re.compile(r"<!--\s*ai-harness:story-sync\b")
ISSUE_LINE = re.compile(r"^\s*(?:[-*]\s+)?(?:\*\*)?이슈(?:\*\*)?\s*[:：](?:\*\*)?\s*(?P<ref>.*?)\s*$")
HEADING = re.compile(r"^ {0,3}(#{1,6})\s+(.*?)(?:\s+#+)?\s*$")
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})\s*([^`]*)$")
PLACEHOLDER = re.compile(r"\{\{image:([^{}\n]+)\}\}")
RULE_FENCE = "story-sync-forbid"

LOCAL_PATH = re.compile(r"(?<![A-Za-z0-9_.~/-])/(?:Users|home)/[^\s/]+|(?<![A-Za-z0-9])[A-Za-z]:[\\/]+[Uu]sers[\\/]+")
FILE_URL = re.compile(r"(?<![a-z0-9+.-])file://", re.I)
# 주소가 링크로 쓰인 자리: 스킴이 있는 URL, Markdown 링크 대상 ](…), wiki 링크 대상 [글|…]
LINK_HOST = re.compile(r"(?:(?:[a-z][a-z0-9+.-]*:)?//|\]\(\s*<?|\[[^\]|\n]*\|)(?:[^\s/?#@<>()|\]]*@)?(\[[0-9a-f:.]+\]|[^\s/?#:<>()\"'`|\[\]]+)", re.I)
INTERNAL_NETS = [ipaddress.ip_network(n) for n in (
    "0.0.0.0/8", "10.0.0.0/8", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16", "::/127", "fc00::/7", "fe80::/10")]


class Stop(Exception):
    def __init__(self, message, code=2):
        super().__init__(message)
        self.code = code


# ── 공용 ──────────────────────────────────────────────────────────────────────
def sha(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode("utf-8")).hexdigest()


def key_of(name):
    return sha(name)[:16]


def normalize(text):
    """줄바꿈과 끝 공백 차이는 같은 본문으로 본다."""
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    return "\n".join(x.rstrip() for x in lines).rstrip()


def read_bytes(path, label):
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as e:
        raise Stop("%s을(를) 읽을 수 없습니다: %s (%s)" % (label, path, e.strerror))


def read_text(path, label):
    try:
        return read_bytes(path, label).decode("utf-8-sig")
    except UnicodeDecodeError:
        raise Stop("%s이(가) UTF-8 텍스트가 아닙니다: %s" % (label, path))


def write_file(path, data):
    """링크는 따라가서, 반쯤 쓴 파일이 남지 않게 바꾼다."""
    path = os.path.realpath(path)
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".story-sync.")
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        if os.path.exists(path):
            mode = stat.S_IMODE(os.stat(path).st_mode)
        else:
            umask = os.umask(0)
            os.umask(umask)
            mode = 0o666 & ~umask
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except OSError as e:
        if tmp and os.path.exists(tmp):
            os.unlink(tmp)
        raise Stop("파일을 쓸 수 없습니다: %s (%s)" % (path, e.strerror))


def git(cwd, *args):
    try:
        r = subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.strip() if r.returncode == 0 else None


def unified(before, after, label):
    return "\n".join(difflib.unified_diff(before.splitlines(), after.splitlines(), label + " (지금)", label + " (새로)", lineterm=""))


def outside_fences(lines):
    """코드 울타리 밖 줄의 (번호, 글)만 낸다."""
    fence = None
    for i, line in enumerate(lines):
        m = FENCE.match(line)
        if fence:
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not m.group(2).strip():
                fence = None
            continue
        if m:
            fence = m.group(1)
            continue
        yield i, line


# ── 본문 검사 ─────────────────────────────────────────────────────────────────
def load_rules(paths):
    """규칙 문서의 story-sync-forbid 울타리 → [(이름, 정규식)]. 읽지 못하거나 틀리면 멈춘다 — 검사를 건너뛴 채 올리지 않게."""
    rules = []
    for path in paths:
        fence = None
        for n, line in enumerate(read_text(path, "규칙 문서").splitlines(), 1):
            where = "%s:%d" % (path, n)
            m = FENCE.match(line)
            if fence is None:
                if m:
                    fence = (m.group(1), m.group(2).strip() == RULE_FENCE)
                continue
            if m and m.group(1)[0] == fence[0][0] and len(m.group(1)) >= len(fence[0]) and not m.group(2).strip():
                fence = None
                continue
            text = line.strip()
            if not fence[1] or not text or text.startswith("#"):
                continue
            parts = text.split(None, 1)
            if len(parts) != 2:
                raise Stop("규칙은 한 줄에 `<이름> <정규식>`입니다: %s" % where)
            try:
                pattern = re.compile(parts[1])
            except re.error as e:
                raise Stop("규칙 정규식이 틀렸습니다: %s (%s: %s)" % (where, parts[0], e))
            if pattern.search(""):
                raise Stop("빈 글과 맞는 정규식은 모든 줄을 막습니다: %s (%s)" % (where, parts[0]))
            rules.append((parts[0], pattern))
        if fence and fence[1]:
            raise Stop("%s 울타리가 닫히지 않았습니다: %s" % (RULE_FENCE, path))
    return rules


def is_internal_host(host):
    host = host.strip("[]").rstrip(".").lower()
    if host == "localhost" or host.endswith(".localhost"):
        return True
    try:
        addr = ipaddress.ip_address(host)
    except ValueError:
        # 브라우저는 127.1·0x7f000001 같은 줄임·16진 표기도 주소로 읽는다.
        if not re.match(r"^(0x[0-9a-f]+|\d+)(\.(0x[0-9a-f]+|\d+)){0,3}$", host):
            return False
        try:
            addr = ipaddress.ip_address(socket.inet_aton(host))
        except (OSError, ValueError):
            return False
    addr = getattr(addr, "ipv4_mapped", None) or addr
    return any(addr.version == net.version and addr in net for net in INTERNAL_NETS)


def default_hits(line):
    hits = [("local-path", m.group(0)) for m in LOCAL_PATH.finditer(line)]
    hits += [("file-url", m.group(0)) for m in FILE_URL.finditer(line)]
    hits += [("internal-link", m.group(1)) for m in LINK_HOST.finditer(line) if is_internal_host(m.group(1))]
    return hits


def check_body(text, rules):
    """위반 [{line, rule, match}]. 첫 줄 카드 표식은 저장소 규칙에서만 뺀다 — 로컬 경로가 표식으로 새는 것은 막는다."""
    out = []
    for n, line in enumerate(text.replace("\r\n", "\n").replace("\r", "\n").split("\n"), 1):
        hits = default_hits(line)
        if RECORD_ANY.search(line):
            hits.append(("record-marker", "ai-harness:story-sync"))
        if not (n == 1 and STORY_MARKER.match(line)):
            hits += [(name, m.group(0)) for name, pattern in rules for m in [pattern.search(line)] if m]
        seen = set()
        for rule, match in hits:
            if rule not in seen:
                seen.add(rule)
                out.append({"line": n, "rule": rule, "match": match[:120]})
    return out


# ── 묶음 ──────────────────────────────────────────────────────────────────────
def collect_dir(path):
    """폴더 → ({상대 경로: 내용}, 뺀 목록). 내용을 한 번만 읽어 지문과 zip이 어긋나지 않게 한다."""
    files, excluded = {}, []
    if not os.path.isdir(path):
        raise Stop("폴더가 없습니다: %s" % path)

    def on_error(e):
        raise Stop("폴더를 읽을 수 없습니다: %s (%s)" % (e.filename, e.strerror))

    for d, dirs, names in os.walk(path, onerror=on_error):
        rel_dir = os.path.relpath(d, path)
        keep = []
        for name in sorted(dirs + names):
            full = os.path.join(d, name)
            rel = (name if rel_dir == "." else os.path.join(rel_dir, name)).replace(os.sep, "/")
            mode = os.lstat(full).st_mode
            if stat.S_ISLNK(mode):
                reason = "심볼릭 링크"
            elif name.startswith("."):
                reason = "점으로 시작"
            elif name == "node_modules":
                reason = "node_modules"
            elif stat.S_ISDIR(mode):
                keep.append(name)
                continue
            elif stat.S_ISREG(mode):
                files[rel] = read_bytes(full, "첨부 파일")
                continue
            else:
                reason = "일반 파일 아님"
            excluded.append({"path": rel, "reason": reason})
        dirs[:] = keep
    if not files:
        raise Stop("묶을 파일이 없습니다: %s" % path)
    return files, sorted(excluded, key=lambda x: x["path"])


def dir_fingerprint(files):
    h = hashlib.sha256()
    for rel in sorted(files):
        for part in (rel.encode("utf-8", "surrogateescape"), files[rel]):
            h.update(b"%d:" % len(part))
            h.update(part)
    return h.hexdigest()


def zip_bytes(files):
    """시각·순서·권한을 고정한 zip — 같은 내용이면 같은 바이트."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for rel in sorted(files):
            info = zipfile.ZipInfo(rel, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, files[rel])
    return buf.getvalue()


# ── spec ──────────────────────────────────────────────────────────────────────
def fields(obj, label, required, optional=()):
    if not isinstance(obj, dict):
        raise Stop("spec의 %s은(는) 객체여야 합니다" % label)
    unknown = sorted(set(obj) - set(required) - set(optional))
    if unknown:
        raise Stop("spec의 %s에 모르는 키가 있습니다: %s" % (label, ", ".join(unknown)))
    for k in list(required) + list(optional):
        v = obj.get(k)
        if v is None and k in optional:
            continue
        if not isinstance(v, str) or not v.strip():
            raise Stop("spec의 %s.%s은(는) 빈 값이 아닌 문자열이어야 합니다" % (label, k))
        if "\n" in v or "\r" in v:
            raise Stop("spec의 %s.%s에 줄바꿈을 넣을 수 없습니다" % (label, k))
    return obj


def check_url(url, label):
    if url is not None and not re.match(r"^https?://[^\s<>()\"'|!\[\]{}\\]+$", url):
        raise Stop("spec의 %s.url은 공백·괄호·느낌표가 없는 http(s) 주소여야 합니다: %s" % (label, url))
    return url


def safe_name(text):
    """첨부 이름과 wiki 표기에 그대로 쓸 수 있는 이름."""
    name = re.sub(r"[^\w.-]+", "_", unicodedata.normalize("NFC", text)).strip("._")
    return name[:80] or "file"


class Spec:
    def __init__(self, path, root):
        self.root = os.path.realpath(root)
        self.inputs = [os.path.realpath(path)]
        try:
            raw = json.loads(read_text(path, "spec"))
        except ValueError as e:
            raise Stop("spec이 JSON이 아닙니다: %s (%s)" % (path, e))
        if not isinstance(raw, dict):
            raise Stop("spec은 카드 하나를 담은 JSON 객체여야 합니다")
        unknown = sorted(set(raw) - {"ref", "card", "body_file", "images", "attachments", "policies"})
        if unknown:
            raise Stop("spec에 모르는 키가 있습니다: %s" % ", ".join(unknown))
        ref = raw.get("ref")
        if ref is not None and (not isinstance(ref, str) or not re.match(r"^[^\s-]\S*$", ref)):
            raise Stop("spec의 ref는 이슈 참조 문자열이어야 합니다(새 이슈면 키를 뺀다)")
        self.ref = ref
        card = fields(raw.get("card"), "card", ["id", "text_file"])
        self.card_id = card["id"].strip()
        self.marker = "<!-- ai-harness:story %s -->" % self.card_id
        if not STORY_MARKER.match(self.marker):
            raise Stop("card.id에 --> 를 넣을 수 없습니다: %s" % self.card_id)
        self.changes_src = {"card": {"k": key_of(self.card_id), "h": self.card_hash(self.text(card["text_file"], "card.text_file"))}}
        self.body = self.text(raw.get("body_file"), "body_file")
        self.names = {("card", key_of(self.card_id)): self.card_id}
        self.excluded = []
        self.images = [self.image(x) for x in self.items(raw, "images", "image", "name")]
        self.folders = [self.folder(x) for x in self.items(raw, "attachments", "attachment", "dir")]
        self.policies = {}
        for p in self.items(raw, "policies", "policy", "id"):
            fields(p, "policies", ["id", "text_file"])
            self.policies[key_of(p["id"])] = {"h": sha(normalize(self.text(p["text_file"], "policies.text_file")))}

    def items(self, raw, key, kind, id_key):
        got = raw.get(key) or []
        if not isinstance(got, list):
            raise Stop("spec의 %s은(는) 배열이어야 합니다" % key)
        for x in got:
            name = x.get(id_key) if isinstance(x, dict) else None
            if not isinstance(name, str) or not name.strip():
                raise Stop("spec의 %s 항목에는 %s이(가) 필요합니다" % (key, id_key))
            if (kind, key_of(name)) in self.names:
                raise Stop("spec의 %s에 같은 %s이(가) 둘 있습니다: %s" % (key, id_key, name))
            self.names[(kind, key_of(name))] = name
        return got

    def path(self, rel, label):
        if not isinstance(rel, str) or not rel.strip():
            raise Stop("spec의 %s이(가) 필요합니다" % label)
        if os.path.isabs(rel) or re.match(r"^[A-Za-z]:", rel) or ".." in re.split(r"[\\/]", rel):
            raise Stop("spec의 %s은(는) --root 기준 상대 경로여야 합니다(/로 시작하거나 ..가 든 경로 불가): %s" % (label, rel))
        full = os.path.realpath(os.path.join(self.root, rel))
        if full == self.root or os.path.commonpath([full, self.root]) != self.root:
            raise Stop("spec의 %s이(가) --root 밖을 가리킵니다: %s" % (label, rel))
        self.inputs.append(full)
        return full

    def text(self, rel, label):
        return read_text(self.path(rel, label), label)

    def card_hash(self, text):
        """키를 적은 것만으로 바뀐 카드가 되지 않게 `이슈:` 줄을 뺀다."""
        keep = []
        for line in normalize(text).split("\n"):
            m = ISSUE_LINE.match(line)
            if not m:
                keep.append(line)
            elif m.group("ref") and not self.ref:
                raise Stop("카드에 이미 이슈가 있습니다(%s). 새로 만들지 말고 spec의 ref에 넣으세요" % m.group("ref"))
        return sha("\n".join(keep).strip())

    def image(self, raw):
        fields(raw, "images", ["name", "alt"], ["file", "url"])
        url = check_url(raw.get("url"), "images")
        it = {"kind": "image", "id": raw["name"], "alt": raw["alt"], "url": url, "name": None, "data": None}
        if raw.get("file"):
            path = self.path(raw["file"], "images.file")
            it["data"] = read_bytes(path, "이미지")
            it["h"] = sha(it["data"])
            ext = re.sub(r"[^A-Za-z0-9.]", "", os.path.splitext(path)[1])
            it["name"] = "%s-%s%s" % (safe_name(raw["name"]), it["h"][:8], ext)
        elif url:
            it["h"] = sha(url)
        else:
            raise Stop("이미지에는 file이나 url이 필요합니다: %s" % raw["name"])
        return it

    def folder(self, raw):
        fields(raw, "attachments", ["dir"], ["url"])
        path = self.path(raw["dir"], "attachments.dir")
        files, excluded = collect_dir(path)
        base = raw["dir"].replace("\\", "/").rstrip("/")
        self.excluded += [{"path": base + "/" + x["path"], "reason": x["reason"]} for x in excluded]
        h = dir_fingerprint(files)
        label = safe_name(os.path.basename(path))
        return {"kind": "attachment", "id": raw["dir"], "url": check_url(raw.get("url"), "attachments"), "h": h,
                "name": "%s-%s.zip" % (label, h[:8]), "label": label + ".zip", "data": zip_bytes(files)}


# ── 트래커 ────────────────────────────────────────────────────────────────────
class Tracker:
    """issue-source.sh를 부른다. 실패하면 그 종료 코드(3·4·5)를 그대로 낸다."""

    def __init__(self, root):
        default = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "scripts", "issue-source.sh")
        self.command = os.path.abspath(os.environ.get("HM_STORY_SYNC_SOURCE") or default)
        self.root = root

    def call(self, action, *args):
        try:
            r = subprocess.run([self.command, action, *args], capture_output=True, timeout=300, cwd=self.root)
        except subprocess.TimeoutExpired:
            raise Stop("트래커 응답이 없습니다: %s" % action, 3)
        except OSError as e:
            raise Stop("트래커 어댑터를 실행할 수 없습니다: %s (%s)" % (self.command, e.strerror), 4)
        if r.returncode != 0:
            detail = r.stderr.decode("utf-8", "replace").strip()
            raise Stop("트래커 %s 실패: %s" % (action, detail or "exit %d" % r.returncode), r.returncode if r.returncode in (2, 3, 4, 5) else 3)
        return r.stdout

    def read(self, action, *args):
        try:
            got = json.loads(self.call(action, *args).decode("utf-8"))
        except ValueError:
            got = None
        if not isinstance(got, dict) or not isinstance(got.get("source"), str):
            raise Stop("트래커 %s 응답을 읽지 못했습니다" % action, 3)
        return got

    def issue(self, ref):
        got = self.read("body", ref)
        if not isinstance(got.get("body"), str) or not isinstance(got.get("attachments"), list):
            raise Stop("트래커 body 응답을 읽지 못했습니다", 3)
        return got


def without_record(body):
    return normalize("\n".join(x for x in normalize(body).split("\n") if not RECORD_LINE.match(x)))


def valid_record(record):
    """모르는 모양의 기록은 없는 것으로 본다 — 경고가 붙는 first_sync가 된다."""
    if not isinstance(record, dict) or record.get("v") != 1 or not isinstance(record.get("body"), str):
        return None
    card = record.get("card")
    if not isinstance(card, dict):
        return None
    for group in ("images", "attachments", "policies"):
        items = record.get(group)
        if not isinstance(items, dict) or not all(isinstance(x, dict) and all(isinstance(v, str) for v in x.values()) for x in items.values()):
            return None
    return record


# ── 계획 ──────────────────────────────────────────────────────────────────────
def render(spec, jira):
    """최종 본문(기록 줄 제외). Jira는 올린 파일을 이름으로, 그 밖은 URL로 가리킨다."""
    def image(it):
        if jira:
            alt = re.sub(r"[|!,\[\]{}]", " ", it["alt"]).strip()
            return "!%s%s!" % (it["name"] or it["url"], "|alt=" + alt if alt else "")
        alt = re.sub(r"([\\\[\]])", r"\\\1", it["alt"])
        return "![%s](%s)" % (alt, it["url"] or "올릴-이미지")

    by_name = {it["id"]: it for it in spec.images}
    used = set()

    def place(m):
        it = by_name.get(m.group(1).strip())
        if it is None:
            raise Stop("본문의 이미지 자리에 맞는 images 항목이 없습니다: %s" % m.group(1))
        used.add(it["id"])
        return image(it)

    lines = normalize(spec.body).split("\n")
    m = STORY_MARKER.match(lines[0])
    if m:
        if m.group("id").strip() != spec.card_id:
            raise Stop("body_file 첫 줄 표식이 card.id와 다릅니다: %s" % m.group("id"))
        lines = lines[1:]
    body = PLACEHOLDER.sub(place, "\n".join(lines))
    tail = [image(it) for it in spec.images if it["id"] not in used]
    if spec.folders:
        tail.append("\n".join(("* [^%s]" % it["name"]) if jira else "- 첨부: [%s](%s)" % (it["label"], it["url"] or "올릴-파일") for it in spec.folders))
    return normalize("\n\n".join([spec.marker + "\n" + body.strip("\n")] + tail))


def make_record(spec, jira, body):
    def item(it):
        got = {"h": it["h"]}
        if jira and it["name"]:
            got["f"] = key_of(it["name"])
        elif it["url"]:
            got["u"] = key_of(it["url"])
        return got

    return {"v": 1, "card": spec.changes_src["card"], "images": {key_of(it["id"]): item(it) for it in spec.images},
            "attachments": {key_of(it["id"]): item(it) for it in spec.folders}, "policies": spec.policies, "body": sha(normalize(body))}


def with_record(body, record):
    return "%s\n\n<!-- ai-harness:story-sync %s -->\n" % (body, json.dumps(record, sort_keys=True, separators=(",", ":")))


def compare(spec, old, new):
    """바뀐 항목만 낸다. 기록에는 해시만 있어 사라진 항목은 키로 부른다."""
    changes, warnings = [], []
    if old["card"].get("k") != new["card"]["k"] or old["card"].get("h") != new["card"]["h"]:
        changes.append({"kind": "card", "id": spec.card_id, "change": "changed"})
    for group, kind in (("images", "image"), ("attachments", "attachment"), ("policies", "policy")):
        for k in sorted(set(old[group]) | set(new[group]), key=lambda x: spec.names.get((kind, x), "~" + x)):
            a, b = old[group].get(k), new[group].get(k)
            name = spec.names.get((kind, k), "(기록에만 있음: %s)" % k)
            if a is None or b is None:
                changes.append({"kind": kind, "id": name, "change": "removed" if b is None else "added"})
            elif a.get("h") != b["h"] or a.get("u") != b.get("u"):
                changes.append({"kind": kind, "id": name, "change": "changed"})
                if a.get("h") != b["h"] and b.get("u") and a.get("u") == b["u"]:
                    warnings.append("내용이 바뀌었는데 URL이 그대로입니다: %s — 새로 올린 주소인지 확인하세요" % name)
    return changes, warnings


def make_plan(spec, tracker, rules, overwrite):
    issue = tracker.issue(spec.ref) if spec.ref else None
    source = issue["source"] if issue else tracker.read("config")["source"]
    jira = source == "jira"
    desired = render(spec, jira)
    record = make_record(spec, jira, desired)
    final = desired if jira else with_record(desired, record)
    plan = {"state": "", "plan_id": None, "ref": spec.ref, "source": source, "url": (issue or {}).get("url", ""), "changes": [], "warnings": [],
            "blocked": [], "excluded": spec.excluded, "violations": [], "writes": [], "diff": "", "body": final}
    # 입력 본문의 기록 표식은 check_body가 막고, 우리가 붙이는 기록 줄은 검사 뒤에 붙는다.
    plan["violations"] = check_body(desired, rules)
    if not jira:
        plan["blocked"] = [{"kind": it["kind"], "id": it["id"], "reason": "이 트래커는 파일 첨부를 받지 않습니다. 이슈 화면에 올린 뒤 url에 주소를 넣으세요"}
                           for it in spec.images + spec.folders if not it["url"]]
    current = without_record(issue["body"]) if issue else ""
    attached = [str(x) for x in issue["attachments"]] if issue else []
    uploads = [it for it in spec.images + spec.folders if jira and it["name"] and it["name"] not in attached]
    diff = unified(current, desired, "이슈 본문")
    old = valid_record(issue.get("record")) if issue else None
    overwrote = False

    if plan["blocked"]:
        plan["state"] = "blocked"
    elif not issue:
        plan["state"] = "create"
    elif old is None:
        plan["state"] = "first_sync" if diff or uploads else "unchanged"
        if plan["state"] == "first_sync":
            plan["warnings"].append("이 이슈에는 지문 기록이 없어 사람이 고쳤는지 알 수 없습니다. 지워질 내용이 없는지 diff를 확인하세요")
    else:
        plan["changes"], plan["warnings"] = compare(spec, old, record)
        have = {key_of(x) for x in attached}
        lost = [x for g in ("images", "attachments") for x in old[g].values() if x.get("f") and x["f"] not in have]
        edited = sha(current) != old["body"]
        # 본문까지 쓰고 기록만 실패한 앞 실행이면 이슈 본문이 이미 쓰려는 본문이다 — 사람의 수정이 아니다.
        if edited and plan["changes"] and not diff:
            edited = False
        if edited:
            plan["warnings"].append("마지막 동기화 뒤 이슈 본문이 트래커에서 바뀌었습니다")
        if lost:
            plan["warnings"].append("올렸던 첨부 %d개가 이슈에 없습니다" % len(lost))
        overwrote = overwrite and bool(edited or lost)
        if (edited or lost) and not overwrite:
            plan["state"] = "conflict"
        else:
            plan["state"] = "changed" if plan["changes"] or overwrote else "unchanged"

    if issue and not plan["state"] == "unchanged":
        m = STORY_MARKER.match(current.split("\n")[0])
        if m and m.group("id").strip() != spec.card_id:
            plan["warnings"].append("이슈의 표식이 다른 카드를 가리킵니다: %s" % m.group("id").strip())
    if plan["state"] != "unchanged":
        plan["diff"] = diff
    if plan["state"] in ("first_sync", "changed"):
        plan["writes"] = [{"action": "attach", "target": it["name"]} for it in uploads]
        if diff or not jira:
            plan["writes"].append({"action": "set_body", "target": spec.ref if diff else "%s (기록 줄만)" % spec.ref})
        if jira:
            plan["writes"].append({"action": "set_record", "target": spec.ref})
    if plan["state"] not in ("conflict", "blocked") and not plan["violations"]:
        seed = [spec.ref, source, plan["state"], overwrote, (issue or {}).get("body"), sorted(attached), final, record, plan["writes"]]
        plan["plan_id"] = sha(json.dumps(seed, sort_keys=True, ensure_ascii=False))[:16]
    return plan, {"uploads": uploads, "record": record, "desired": desired, "write_body": bool(diff) or not jira}


def send(spec, tracker, plan, work, sent):
    """첨부 → 본문 → (Jira) 다시 읽기 → 기록. 보낸 쓰기는 sent에 쌓아 중간 실패 때도 보인다."""
    tmp = tempfile.mkdtemp(prefix="story-sync.")

    def put(action, name, data, target):
        path = os.path.join(tmp, name)
        with open(path, "wb") as fh:
            fh.write(data)
        tracker.call(action, spec.ref, path)
        sent.append({"action": action, "target": target})

    try:
        for it in work["uploads"]:
            put("attach", it["name"], it["data"], it["name"])
        if work["write_body"]:
            put("set_body", "body.txt", (plan["body"].rstrip("\n") + "\n").encode("utf-8"), spec.ref)
        if plan["source"] == "jira":
            # Jira가 저장하며 바꾼 본문을 다음 실행이 사람의 수정으로 보지 않게, 다시 읽은 본문으로 지문을 만든다.
            stored = tracker.issue(spec.ref)
            missing = [it["name"] for it in work["uploads"] if it["name"] not in stored["attachments"]]
            if missing:
                raise Stop("올린 첨부가 이슈에 보이지 않아 기록하지 않았습니다: %s" % ", ".join(missing), 3)
            record = dict(work["record"], body=sha(without_record(stored["body"])))
            put("set_record", "record.json", json.dumps(record, sort_keys=True).encode("utf-8"), spec.ref)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


# ── 카드에 키 적기 ────────────────────────────────────────────────────────────
def writable_branch(path, protected):
    """운영 브랜치·detached HEAD·저장소 밖이면 멈춘다."""
    folder = os.path.dirname(path)
    top = git(folder, "rev-parse", "--show-toplevel")
    if not top:
        raise Stop("git 저장소 안의 문서에만 씁니다: %s" % path, 1)
    branch = git(folder, "symbolic-ref", "--short", "-q", "HEAD")
    if not branch:
        raise Stop("detached HEAD에서는 쓰지 않습니다. 작업 브랜치를 만드세요", 1)
    default = git(folder, "symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD") or ""
    names = ["main", "master"] + list(protected) + ([default.split("/", 1)[1]] if "/" in default else [])
    if any(fnmatch.fnmatchcase(branch, n) for n in names):
        raise Stop("운영 브랜치에는 쓰지 않습니다: %s. 작업 브랜치를 만드세요" % branch, 1)
    return branch


def insert_ref(text, card, ref):
    """카드 제목 바로 아래에 `이슈: <참조>` 줄을 넣은 글. 이미 같은 키면 그대로 돌려준다."""
    lines = text.splitlines(keepends=True)
    heads = []
    for i, line in outside_fences([x.rstrip("\r\n") for x in lines]):
        m = HEADING.match(line)
        if m:
            heads.append((i, len(m.group(1)), m.group(2).strip()))
    found = [n for n, h in enumerate(heads) if h[2] == card.strip()]
    if len(found) != 1:
        raise Stop("카드 제목이 %s: %s" % ("문서에 없습니다" if not found else "%d개라 고를 수 없습니다" % len(found), card))
    start, level, _ = heads[found[0]]
    end = next((h[0] for h in heads[found[0] + 1:] if h[1] <= level), len(lines))
    empty = None
    for i, line in outside_fences([x.rstrip("\r\n") for x in lines[start + 1:end]]):
        m = ISSUE_LINE.match(line)
        if not m:
            continue
        if m.group("ref") == ref:
            return text
        if m.group("ref"):
            raise Stop("카드에 다른 이슈가 적혀 있습니다: %s" % m.group("ref"), 1)
        empty = start + 1 + i if empty is None else empty
    newline = "\r\n" if "\r\n" in text else "\n"
    new = "이슈: " + ref
    if empty is not None:
        stripped = lines[empty].rstrip("\r\n")
        lines[empty] = stripped.rstrip() + " " + ref + lines[empty][len(stripped):]
    elif lines[start].endswith(("\n", "\r")):
        lines.insert(start + 1, new + newline)
    else:
        lines.insert(start + 1, newline + new)
    return "".join(lines)


# ── 출력 ──────────────────────────────────────────────────────────────────────
KIND = {"card": "카드", "image": "이미지", "attachment": "첨부", "policy": "정책"}
CHANGE = {"changed": "바뀜", "added": "추가", "removed": "빠짐"}
STATE = {"unchanged": "바뀐 것이 없어 쓰지 않는다", "changed": "원본이 바뀌었다. 확인 뒤 쓴다", "first_sync": "지문 기록이 없는 첫 동기화. 확인 뒤 쓴다",
         "conflict": "트래커에서 바뀐 내용이 있어 쓰지 않는다. 덮기로 정했으면 --overwrite-tracker-edits로 plan부터 다시 한다",
         "blocked": "사람이 먼저 올릴 파일이 있어 쓰지 않는다", "create": "새 이슈. 이 명령은 만들지 않는다"}


def fenced(text, lang):
    ticks = max([2] + [len(x) for x in re.findall(r"`+", text)]) + 1
    return ["`" * ticks + lang, text, "`" * ticks]


def violation_lines(items):
    return ["- %d번째 줄 · %s: `%s`" % (v["line"], v["rule"], v["match"].replace("`", "'")) for v in items]


def plan_md(plan):
    out = ["상태: %s — %s" % (plan["state"], STATE[plan["state"]])]
    if plan["ref"]:
        out.append("이슈: %s (%s)" % (plan["ref"], plan["source"]))

    def section(title, lines):
        if lines:
            out.extend(["", "## " + title] + lines)

    section("금지 패턴 (최종 본문의 줄 번호)", violation_lines(plan["violations"]))
    section("경고", ["- " + w for w in plan["warnings"]])
    section("바뀐 항목", ["- %s: %s (%s)" % (KIND[c["kind"]], c["id"], CHANGE[c["change"]]) for c in plan["changes"]])
    section("사람이 올릴 항목", ["- %s: %s — %s" % (KIND[b["kind"]], b["id"], b["reason"]) for b in plan["blocked"]])
    section("묶음에서 뺀 파일", ["- %s (%s)" % (x["path"], x["reason"]) for x in plan["excluded"]])
    if plan["state"] == "create":
        section("올릴 본문", fenced(plan["body"].rstrip("\n"), ""))
    elif plan["diff"]:
        section("본문 diff", fenced(plan["diff"], "diff"))
    if "sent" in plan:
        section("보낸 쓰기", ["- %s %s" % (w["action"], w["target"]) for w in plan["sent"]] or ["- 없음"])
    else:
        section("보낼 쓰기", ["- %s %s" % (w["action"], w["target"]) for w in plan["writes"]] or ["- 없음"])
    if plan["plan_id"] and "sent" not in plan:
        out += ["", "plan_id: " + plan["plan_id"]]
    return "\n".join(out)


def emit(args, data, text):
    print(json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) if args.format == "json" else text)


# ── 명령 ──────────────────────────────────────────────────────────────────────
def cmd_check_body(args):
    rules = load_rules(args.rules)
    found = check_body(read_text(args.file, "본문"), rules)
    emit(args, {"file": args.file, "violations": found}, "\n".join(["금지 패턴 %d건: %s" % (len(found), args.file)] + violation_lines(found))
         if found else "금지 패턴 없음: %s" % args.file)
    return 1 if found else 0


def cmd_bundle(args):
    files, excluded = collect_dir(args.dir)
    out, folder = os.path.realpath(args.out), os.path.realpath(args.dir)
    if os.path.commonpath([out, folder]) == folder:
        raise Stop("묶을 폴더 안에는 zip을 만들지 않습니다: %s" % args.out)
    if os.path.exists(out) and not zipfile.is_zipfile(out):
        raise Stop("zip이 아닌 파일을 덮어쓰지 않습니다: %s" % args.out)
    write_file(out, zip_bytes(files))
    data = {"out": args.out, "fingerprint": dir_fingerprint(files), "files": sorted(files), "excluded": excluded}
    emit(args, data, "\n".join(["묶음: %s (파일 %d개, 지문 %s)" % (args.out, len(files), data["fingerprint"][:8]), "", "## 담은 파일"]
                               + ["- " + x for x in data["files"]] + ["", "## 뺀 파일"]
                               + (["- %s (%s)" % (x["path"], x["reason"]) for x in excluded] or ["- 없음"])))
    return 0


def prepare(args):
    rules = load_rules(args.rules)
    root = args.root or git(os.getcwd(), "rev-parse", "--show-toplevel") or os.getcwd()
    if not os.path.isdir(root):
        raise Stop("--root 폴더가 없습니다: %s" % root)
    spec = Spec(args.spec, root)
    tracker = Tracker(spec.root)
    return spec, tracker, rules


def cmd_plan(args):
    spec, tracker, rules = prepare(args)
    if args.out_body and os.path.realpath(args.out_body) in spec.inputs:
        raise Stop("--out-body가 spec의 입력 파일을 덮어씁니다: %s" % args.out_body)
    plan, _ = make_plan(spec, tracker, rules, args.overwrite_tracker_edits)
    stopped = bool(plan["violations"]) or plan["state"] in ("conflict", "blocked")
    if args.out_body and not stopped:
        write_file(args.out_body, plan["body"].encode("utf-8"))
    emit(args, plan, plan_md(plan))
    return 1 if stopped else 0


def cmd_apply(args):
    spec, tracker, rules = prepare(args)
    plan, work = make_plan(spec, tracker, rules, args.overwrite_tracker_edits)
    plan["sent"] = []
    code, message = 0, ""
    if plan["violations"]:
        code, message = 1, "금지 패턴이 있어 쓰지 않았습니다"
    elif plan["state"] in ("conflict", "blocked", "create"):
        code, message = 1, STATE[plan["state"]]
    elif plan["state"] != "unchanged":
        if args.confirm != plan["plan_id"]:
            code, message = 1, "확인값이 지금 계획과 다릅니다. 이슈나 원본이 바뀌었을 수 있으니 plan을 다시 보여 주고 확인받으세요"
        else:
            try:
                send(spec, tracker, plan, work, plan["sent"])
            except Stop as e:
                code, message = e.code, "%s (쓰기 %d건을 보낸 뒤 멈춤. plan부터 다시 하면 이어집니다)" % (e, len(plan["sent"]))
    emit(args, plan, plan_md(plan))
    if message:
        sys.stderr.write(message + "\n")
    return code


def cmd_card_ref(args):
    if not re.match(r"^\S+$", args.ref):
        raise Stop("--ref는 공백 없는 이슈 참조여야 합니다")
    path = os.path.realpath(args.prd)
    raw = read_bytes(path, "PRD")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Stop("PRD가 UTF-8 텍스트가 아닙니다: %s" % args.prd)
    after = insert_ref(text, args.card, args.ref)
    data = {"prd": args.prd, "branch": "", "diff": "", "confirm_id": None, "written": False}
    if after == text:
        emit(args, data, "카드에 이미 같은 이슈가 있습니다: %s" % args.ref)
        return 0
    data["branch"] = writable_branch(path, args.protected)
    data["diff"] = unified(text, after, args.prd)
    data["confirm_id"] = sha("\0".join([path, data["branch"], sha(raw), sha(after)]))[:16]
    if args.confirm is not None:
        if args.confirm != data["confirm_id"]:
            raise Stop("확인값이 지금 문서와 다릅니다. diff를 다시 보여 주고 확인받으세요", 1)
        write_file(path, after.encode("utf-8"))
        data["written"] = True
    emit(args, data, "\n".join(["브랜치: %s" % data["branch"], ""] + fenced(data["diff"], "diff")
                               + ["", "카드에 적었습니다(커밋하지 않음)" if data["written"] else "confirm_id: " + data["confirm_id"]]))
    return 0


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--format", choices=["md", "json"], default="md")
    rules = argparse.ArgumentParser(add_help=False)
    rules.add_argument("--rules", action="append", default=[], metavar="FILE", help="story-sync-forbid 울타리가 있는 규칙 문서(여러 번, 합집합)")
    sync = argparse.ArgumentParser(add_help=False)
    sync.add_argument("--spec", required=True)
    sync.add_argument("--root", help="spec 안 경로의 기준(기본 현재 저장소)")
    sync.add_argument("--overwrite-tracker-edits", action="store_true", help="트래커에서 바뀐 내용을 덮기로 사용자가 정했을 때만")
    parser = argparse.ArgumentParser(description="스토리 카드와 이슈 본문 맞추기")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("check-body", parents=[common, rules], help="본문의 금지 패턴 검사")
    p.add_argument("file")
    p.set_defaults(run=cmd_check_body)
    p = sub.add_parser("bundle", parents=[common], help="폴더를 zip으로 묶기")
    p.add_argument("--dir", required=True)
    p.add_argument("--out", required=True)
    p.set_defaults(run=cmd_bundle)
    p = sub.add_parser("plan", parents=[common, rules, sync], help="바뀐 항목과 보낼 쓰기 미리 보기")
    p.add_argument("--out-body", metavar="FILE")
    p.set_defaults(run=cmd_plan)
    p = sub.add_parser("apply", parents=[common, rules, sync], help="확인한 계획 쓰기")
    p.add_argument("--confirm", required=True, metavar="PLAN_ID")
    p.set_defaults(run=cmd_apply)
    p = sub.add_parser("card-ref", parents=[common], help="카드에 이슈 참조 적기")
    p.add_argument("--prd", required=True)
    p.add_argument("--card", required=True)
    p.add_argument("--ref", required=True)
    p.add_argument("--protected", action="append", default=[], metavar="BRANCH", help="더 막을 운영 브랜치(여러 번, * 가능)")
    p.add_argument("--confirm", metavar="ID")
    p.set_defaults(run=cmd_card_ref)
    args = parser.parse_args()
    try:
        return args.run(args)
    except Stop as e:
        sys.stderr.write("%s\n" % e)
        return e.code


if __name__ == "__main__":
    sys.exit(main())
