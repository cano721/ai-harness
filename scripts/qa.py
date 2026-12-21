#!/usr/bin/env python3
"""/qa 증거 계층: 요청·응답을 curl 문자열과 가린 응답으로 바꿔 기록하고, 이슈 초안 보드를 만든다.

브라우저와 무관하다(#726). 입력은 요청(메서드·URL·헤더·본문) JSON, 상태, 응답 본문, 캡처 파일 경로뿐이라
어떤 브라우저 스킬·CDP 어댑터·curl 직접 호출로 모은 증거든 같은 규칙으로 가리고 기록한다. 가림 규칙은
이 파일 한 곳에만 둔다(scripts/qa-web-cdp.js도 record로 넘긴다). 대상(web·mobile-native·api·desktop)과
무관하게 같은 증거·보드를 쓴다(#744): 글자를 바꿀 수 없는 앱 캡처는 mask-image로 좌표를 가리고,
api 대상의 구조 익히기는 api-map으로 로컬 스펙에서 엔드포인트 표를 낸다.

  curl         --request REQ [--token-var NAME] [--config CFG]       요청 → curl 문자열
  redact       [--input FILE] [--config CFG]                         응답 본문 가림(없으면 stdin)
  record       --dir DIR --name NAME --request REQ --status N --response FILE [--title T] [--note T] [--media PATH]...
  rv           --dir DIR --id ID --status 재현|수정됨|변경|"확인 불가" --note T [--basis code] [--date YYYY-MM-DD]
               [--media PATH]... [--request REQ --http-status N --response FILE]
  board        --dir DIR --issues FILE [--out DIR] [--media-dir DIR] [--template FILE] [--config CFG]
               [--issue-key KEY]... [--run RUN_ID]   키·런을 주면 ${HARNESS_METRICS_DIR:-~/.ai-harness}/qa/index.json에
                                                     {key, run, dir, board, issues, at}를 남긴다(러너 qa 단계·qa-close-guard.sh가 찾는다)
  next-bundles ORIGIN BUILD_ID OUTDIR                                Next.js 경로 목록·JS 청크 내려받기
  mask-image   --input PNG --output PNG --box x,y,w,h [--box ...] [--color RRGGBB]   PNG 캡처의 상자 칠하기(기본 검정)
  api-map      --spec FILE                                           OpenAPI 3·Swagger 2 JSON → 엔드포인트 표

가림: 휴대폰 번호, 이메일, 설정 redact.names의 실명, 민감 키(authorization·token·password·secret·api key·cookie
계열과 설정 redact.keys)의 값, Bearer 값. 설정은 --config, 없으면 <dir>/qa.config.json.
next-bundles만 사용자가 준 주소를 읽는다(원본 next-bundles.js와 같은 동작). 나머지는 외부 프로세스·네트워크를 쓰지 않는다.
mask-image는 8비트 RGB·RGBA, 인터레이스 없는 PNG만 다룬다(zlib·struct만 쓴다). 이미지 밖으로 나가는 상자는 덜 가린 채
넘어가지 않게 잘라 주지 않고 거부한다.
종료 코드: 0 정상, 2 잘못된 인자·입력.
"""
import argparse
import datetime
import json
import os
import re
import shutil
import struct
import sys
import urllib.request
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_TEMPLATE = os.path.join(HERE, "..", "skills", "qa", "references", "issue-board.html")
MASK = "(가림)"
RV_STATUSES = ("재현", "수정됨", "변경", "확인 불가")
RESP_MAX = 2500
SENSITIVE_KEYS = ("authorization", "token", "password", "passwd", "secret", "apikey", "cookie")
PHONE = re.compile(r"(?<!\d)01[016789]-?\d{3,4}-?(\d{4})(?!\d)")
EMAIL = re.compile(r"([A-Za-z0-9._%+-]{0,2})[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+\.[A-Za-z]{2,})")
BEARER = re.compile(r"(?i)\b(Bearer\s+)(?!\$)[A-Za-z0-9\-._~+/]+=*")


class UsageError(Exception):
    pass


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise UsageError(message)


def load_json(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        raise UsageError(f"{what}를 읽지 못했습니다: {path} ({e})")


def load_config(path, work_dir=None):
    if path:
        return load_json(path, "설정")
    if work_dir:
        default = os.path.join(work_dir, "qa.config.json")
        if os.path.isfile(default):
            return load_json(default, "설정")
    return {}


class Redactor:
    def __init__(self, cfg):
        red = cfg.get("redact") or {}
        self.names = [n for n in (red.get("names") or []) if n]
        self.extra_keys = [norm_key(k) for k in (red.get("keys") or []) if k]

    def key_is_sensitive(self, key):
        k = norm_key(key)
        return any(s in k for s in SENSITIVE_KEYS) or any(e and e in k for e in self.extra_keys)

    def text(self, s):
        s = PHONE.sub(lambda m: "010-****-" + m.group(1), str(s))
        s = EMAIL.sub(lambda m: m.group(1) + "***@" + m.group(2), s)
        s = BEARER.sub(lambda m: m.group(1) + MASK, s)
        for name in self.names:
            s = s.replace(name, name[0] + "*" * (len(name) - 1))
        return s

    def value(self, v):
        if isinstance(v, dict):
            return {k: (MASK if self.key_is_sensitive(k) else self.value(x)) for k, x in v.items()}
        if isinstance(v, list):
            return [self.value(x) for x in v]
        if isinstance(v, str):
            return self.text(v)
        return v

    def key_pairs(self, s):
        # JSON이 아닌 글(쿼리 문자열·로그)에서 key=value, "key": "value" 꼴의 민감 키 값을 가린다.
        def sub(m):
            return m.group(1) + MASK if self.key_is_sensitive(m.group(2)) else m.group(0)
        return re.sub(r"""(["']?([A-Za-z_][\w-]*)["']?\s*[:=]\s*["']?)(?!\(가림\))[^"'\s,&}]+""", sub, s)

    def body(self, raw):
        """응답 본문 문자열 → 가린 문자열(JSON이면 들여쓴 JSON)."""
        try:
            return json.dumps(self.value(json.loads(raw)), ensure_ascii=False, indent=1)
        except ValueError:
            return self.text(self.key_pairs(raw))


def norm_key(k):
    return re.sub(r"[-_\s]", "", str(k)).lower()


def shell_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def env_var_name(header):
    return re.sub(r"[^A-Za-z0-9]", "_", header).upper()


def curl_of(req, redactor, token_var="TOKEN"):
    method = str(req.get("method") or "GET").upper()
    url = req.get("url")
    if not url:
        raise UsageError("요청에 url이 없습니다")
    lines = [f"curl -s -X {method} {shell_quote(redactor.text(url))}"]
    has_ct = False
    for name, val in (req.get("headers") or {}).items():
        low = name.lower()
        if low == "authorization":
            lines.append(f'-H "{name}: Bearer ${token_var}"')
        elif redactor.key_is_sensitive(name) or "key" in norm_key(name):
            lines.append(f'-H "{name}: ${env_var_name(name)}"')
        else:
            has_ct = has_ct or low == "content-type"
            lines.append("-H " + shell_quote(f"{name}: {redactor.text(val)}"))
    body = req.get("body")
    if body is not None and body != "":
        if isinstance(body, (dict, list)):
            data = json.dumps(redactor.value(body), ensure_ascii=False, separators=(",", ":"))
        else:
            data = redactor.body(str(body))
        if not has_ct:
            lines.append("-H 'Content-Type: application/json'")
        lines.append("--data " + shell_quote(data))
    return " \\\n  ".join(lines)


def read_response(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError as e:
        raise UsageError(f"응답을 읽지 못했습니다: {path} ({e})")


def shown_response(status, raw, redactor):
    text = redactor.body(raw)
    if len(text) > RESP_MAX:
        text = text[:RESP_MAX] + "\n… (생략)"
    return f"HTTP {status}\n{text}"


def append_json(path, entry):
    items = []
    if os.path.isfile(path):
        items = load_json(path, "기록")
        if not isinstance(items, list):
            raise UsageError(f"기록 파일이 배열이 아닙니다: {path}")
    items.append(entry)
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False, indent=1)
        f.write("\n")
    os.replace(tmp, path)
    return len(items)


def evidence(args, redactor, status):
    req = load_json(args.request, "요청")
    return {
        "cmd": curl_of(req, redactor, args.token_var),
        "resp": shown_response(status, read_response(args.response), redactor),
    }


def cmd_curl(args):
    redactor = Redactor(load_config(args.config))
    print(curl_of(load_json(args.request, "요청"), redactor, args.token_var))


def cmd_redact(args):
    redactor = Redactor(load_config(args.config))
    raw = read_response(args.input) if args.input else sys.stdin.read()
    print(redactor.body(raw))


def cmd_record(args):
    redactor = Redactor(load_config(args.config, args.dir))
    entry = {"name": args.name, "title": args.title or args.name, "status": args.status}
    entry.update(evidence(args, redactor, args.status))
    entry.update({"note": redactor.text(args.note or ""), "media": args.media or []})
    n = append_json(os.path.join(args.dir, "curls.json"), entry)
    print(f"recorded {args.name} -> {os.path.join(args.dir, 'curls.json')} ({n} entries)")


def cmd_rv(args):
    if args.status not in RV_STATUSES:
        raise UsageError("status는 " + " | ".join(RV_STATUSES) + " 중 하나입니다")
    if args.request and (args.http_status is None or not args.response):
        raise UsageError("--request에는 --http-status와 --response가 함께 필요합니다")
    redactor = Redactor(load_config(args.config, args.dir))
    at = args.date or os.environ.get("RV_DATE") or datetime.date.today().isoformat()
    entry = {"id": args.id, "status": args.status, "note": redactor.text(args.note), "at": at,
             "basis": args.basis or "", "media": args.media or []}
    if args.request:
        entry.update({"http_status": args.http_status, "title": args.title or "RV_" + args.id})
        entry.update(evidence(args, redactor, args.http_status))
    n = append_json(os.path.join(args.dir, "rv.json"), entry)
    print(f"RV {args.id} {args.status} | {entry['note']} ({n} entries)")


def read_list(path):
    if not os.path.isfile(path):
        return []
    data = load_json(path, "기록")
    if not isinstance(data, list):
        raise UsageError(f"기록 파일이 배열이 아닙니다: {path}")
    return data


def curl_view(x):
    return {"title": x.get("title") or x.get("name") or "", "cmd": x.get("cmd", ""), "resp": x.get("resp", ""),
            "note": x.get("note", "")}


def cmd_board(args):
    for k in args.issue_key or []:
        normalize_issue_key(k)
    cfg = load_config(args.config, args.dir)
    redactor = Redactor(cfg)
    src = load_json(args.issues, "이슈 초안")
    if not isinstance(src, dict) or not isinstance(src.get("issues"), list):
        raise UsageError("이슈 초안에 issues 배열이 없습니다")
    by_name = {}
    for x in read_list(os.path.join(args.dir, "curls.json")):
        by_name.setdefault(x.get("name", ""), []).append(curl_view(x))
    rv_last, rv_curls = {}, {}
    for r in read_list(os.path.join(args.dir, "rv.json")):
        rv_last[r.get("id")] = r
        if r.get("cmd"):
            rv_curls.setdefault(r.get("id"), []).append(curl_view(r))

    curls, empty_refs = {}, []

    def ref(spec):
        key, _, ix = str(spec).partition(":")
        items = by_name.get(key, [])
        if ix:
            picked = []
            for i in ix.split(","):
                if i.strip().isdigit() and int(i) < len(items):
                    picked.append(items[int(i)])
            items = picked
        if not items:
            empty_refs.append(spec)
        name = "c%d" % len(curls)
        curls[name] = items
        return name

    meta = src.get("meta") or {}
    prefix = meta.get("idPrefix") or "QA"
    tabs = meta.get("tabs") or []
    first_tab = tabs[0]["key"] if tabs and tabs[0].get("key") else "main"
    issues = []
    for n, o in enumerate(src["issues"]):
        x = {"type": "bug", "proto": False, "media": [], "curl": [], "steps": [], "tab": first_tab}
        x.update(o)
        x["id"] = "%s%02d" % (prefix, n + 1)
        x["media"] = list(x.get("media") or [])
        x["curl"] = [ref(s) for s in (o.get("curl") or [])]
        r = rv_last.get(x["id"])
        if r:
            x["rv"] = {"status": r.get("status"), "note": r.get("note", ""), "at": r.get("at", ""),
                       "media": list(r.get("media") or []), "code": r.get("basis") == "code"}
            pat = re.compile("^RV_" + re.escape(x["id"]) + "[a-z]?$")
            arr = rv_curls.get(x["id"], []) + [c for k, v in by_name.items() if pat.match(k) for c in v]
            if arr:
                curls["rv_" + x["id"]] = arr
                x["rv"]["curl"] = ["rv_" + x["id"]]
        issues.append(x)

    out = args.out or os.path.join(args.dir, "out")
    media_out = os.path.join(out, "media")
    os.makedirs(media_out, exist_ok=True)
    search = [args.dir, os.path.join(args.dir, "media"), os.path.join(args.dir, "vid")] + (args.media_dir or [])
    files, missing = {}, []
    for x in issues:
        for key, holder in (("media", x), ("media", x.get("rv") or {})):
            names = []
            for m in holder.get(key) or []:
                cands = [m] if os.path.isabs(m) else [os.path.join(d, m) for d in search]
                found = next((c for c in cands if os.path.isfile(c)), None)
                base = os.path.basename(m)
                if found:
                    shutil.copyfile(found, os.path.join(media_out, base))
                    files["media/" + base] = os.path.abspath(os.path.join(media_out, base))
                elif m not in missing:
                    missing.append(m)
                names.append(base)
            if holder:
                holder[key] = names

    rv_dates = sorted(r.get("at") for r in rv_last.values() if r.get("at"))
    data = {
        "title": meta.get("title", ""), "eyebrow": meta.get("eyebrow", ""), "footer": meta.get("footer") or meta.get("title", ""),
        "specLabel": meta.get("specLabel"), "tabs": tabs, "ledes": meta.get("ledes") or {},
        "accountDefault": meta.get("accountDefault", ""), "defaultLabels": meta.get("defaultLabels", ""),
        "fieldHints": meta.get("fieldHints") or {}, "tokenLegend": meta.get("tokenLegend") or [],
        "passedTitle": meta.get("passedTitle"), "rvDate": meta.get("rvDate") or (rv_dates[-1] if rv_dates else ""),
        "issues": issues, "curls": curls,
        "passed": [{"ref": p[0], "text": p[1], "tab": p[2] if len(p) > 2 else None} if isinstance(p, list) else p
                   for p in (src.get("passed") or [])],
        "untested": [{"text": u} if isinstance(u, str) else u for u in (src.get("untested") or [])],
    }
    # 이슈 문장에 직접 쓴 실명·번호도 게시 전에 한 번 더 가린다.
    payload = redactor.text(json.dumps(data, ensure_ascii=False, separators=(",", ":"))).replace("<", "\\u003c")
    title = redactor.text(meta.get("title", "")).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    tpl_path = args.template or DEFAULT_TEMPLATE
    try:
        with open(tpl_path, encoding="utf-8") as f:
            tpl = f.read()
    except OSError as e:
        raise UsageError(f"보드 템플릿을 읽지 못했습니다: {tpl_path} ({e})")
    html = tpl.replace("__TITLE__", title, 1).replace("__DATA__", payload, 1)
    index = os.path.join(out, "index.html")
    with open(index, "w", encoding="utf-8") as f:
        f.write(html)
    with open(os.path.join(out, "files.json"), "w", encoding="utf-8") as f:
        json.dump(files, f, ensure_ascii=False, indent=1)

    def count(pred):
        return sum(1 for x in issues if pred(x))
    print("issues %d · bug %d · imp %d · P1 %d · P2 %d · P3 %d" % (
        len(issues), count(lambda x: x.get("type") == "bug"), count(lambda x: x.get("type") == "imp"),
        count(lambda x: x.get("sev") == "P1"), count(lambda x: x.get("sev") == "P2"), count(lambda x: x.get("sev") == "P3")))
    if rv_last:
        print("rv " + " · ".join("%s %d" % (s, count(lambda x, s=s: (x.get("rv") or {}).get("status") == s)) for s in RV_STATUSES))
    print("missing media: " + (", ".join(missing) if missing else "none"))
    print("empty curl refs: " + (", ".join(map(str, empty_refs)) if empty_refs else "none"))
    print("→ " + index + " | files map: " + os.path.join(out, "files.json"))
    if args.issue_key or args.run:
        n = record_index(args, index)
        print("qa index: " + qa_index_path() + " (%d entries)" % n)


GH_URL_RE = re.compile(r"^https?://[^/\s]+/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/(?:issues|pull)/([0-9]+)/?$")
GH_KEY_RE = re.compile(r"^([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)#([0-9]+)$")
JIRA_KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*-[0-9]+$")
JIRA_URL_RE = re.compile(r"^https?://[^/\s]+/browse/([A-Za-z][A-Za-z0-9_]*-[0-9]+)/?$")


def normalize_issue_key(raw):
    """이슈 키를 hook·러너가 찾는 형태로 맞춘다: Jira는 대문자 KEY-N, GitHub은 소문자 owner/repo#N."""
    k = str(raw).strip()
    m = GH_URL_RE.match(k) or GH_KEY_RE.match(k)
    if m:
        return m.group(1).lower() + "#" + m.group(2)
    m = JIRA_URL_RE.match(k)
    if m:
        return m.group(1).upper()
    if JIRA_KEY_RE.match(k):
        return k.upper()
    raise UsageError(f"--issue-key는 Jira 키(ACME-12), owner/repo#N, 이슈 URL 중 하나입니다: {raw}")


def qa_index_path():
    data = os.environ.get("HARNESS_METRICS_DIR") or os.path.join(os.path.expanduser("~"), ".ai-harness")
    return os.path.join(data, "qa", "index.json")


def record_index(args, board):
    """보드를 만든 작업 폴더를 이슈 키·런과 잇는다(#1317). 같은 (key, run, dir)는 새 값으로 갈아끼운다."""
    keys = [normalize_issue_key(k) for k in (args.issue_key or [])] or [""]
    path = qa_index_path()
    entries = []
    if os.path.isfile(path):
        data = load_json(path, "qa 인덱스")
        if not isinstance(data, dict) or not isinstance(data.get("entries"), list):
            raise UsageError(f"qa 인덱스에 entries 배열이 없습니다: {path}")
        entries = data["entries"]
    work = os.path.abspath(args.dir)
    at = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    run = args.run or ""
    for key in keys:
        entries = [e for e in entries if not (isinstance(e, dict) and e.get("key", "") == key
                                              and e.get("run", "") == run and e.get("dir") == work)]
        entries.append({"key": key, "run": run, "dir": work, "board": os.path.abspath(board),
                        "issues": os.path.abspath(args.issues), "at": at})
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"entries": entries}, f, ensure_ascii=False, indent=1)
        f.write("\n")
    os.replace(tmp, path)
    return len(entries)


def fetch_text(url):
    with urllib.request.urlopen(url, timeout=30) as r:  # noqa: S310 - 사용자가 준 주소만 읽는다
        return r.read().decode("utf-8", errors="replace")


def cmd_next_bundles(args):
    origin = args.origin.rstrip("/")
    os.makedirs(args.outdir, exist_ok=True)
    manifest = fetch_text(f"{origin}/_next/static/{args.build_id}/_buildManifest.js")
    # 매니페스트는 JS라 실행하지 않고 문자열만 뽑는다: "/경로": [...] 키가 경로, "static/....js"가 청크.
    pages = list(dict.fromkeys(re.findall(r'"(/[^"]*)"\s*:', manifest)))
    chunks = list(dict.fromkeys(re.findall(r'"(static/[^"]+\.js)"', manifest)))
    with open(os.path.join(args.outdir, "routes.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(pages))
    for c in chunks:
        with open(os.path.join(args.outdir, c.replace("/", "_")), "w", encoding="utf-8") as f:
            f.write(fetch_text(f"{origin}/_next/{c}"))
    print(f"routes {len(pages)} files {len(chunks)} → {args.outdir}")


PNG_SIG = b"\x89PNG\r\n\x1a\n"
PNG_BPP = {2: 3, 6: 4}
HTTP_METHODS = ("get", "post", "put", "patch", "delete", "head", "options", "trace")


def png_chunks(data):
    pos = len(PNG_SIG)
    while pos + 8 <= len(data):
        n, = struct.unpack(">I", data[pos:pos + 4])
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + n]
        if len(body) != n:
            break
        yield kind, body
        pos += 12 + n
        if kind == b"IEND":
            return
    raise UsageError("PNG가 중간에 끊겼습니다")


def png_chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xffffffff)


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def png_unfilter(raw, width, height, bpp):
    stride = width * bpp
    if len(raw) < height * (stride + 1):
        raise UsageError("PNG 픽셀 데이터가 모자랍니다")
    rows, prev = [], bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        ftype, row = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            if ftype == 0:
                continue
            if ftype == 1:
                pred = a
            elif ftype == 2:
                pred = b
            elif ftype == 3:
                pred = (a + b) // 2
            elif ftype == 4:
                pred = paeth(a, b, prev[i - bpp] if i >= bpp else 0)
            else:
                raise UsageError(f"알 수 없는 PNG 필터입니다: {ftype}")
            row[i] = (row[i] + pred) & 0xff
        rows.append(row)
        prev = row
    return rows


def parse_box(spec):
    parts = spec.split(",")
    if len(parts) != 4 or not all(re.fullmatch(r"\d+", p.strip()) for p in parts):
        raise UsageError(f"--box는 x,y,w,h 정수입니다: {spec}")
    x, y, w, h = (int(p) for p in parts)
    if w <= 0 or h <= 0:
        raise UsageError(f"--box의 너비·높이는 1 이상입니다: {spec}")
    return x, y, w, h


def cmd_mask_image(args):
    if not args.box:
        raise UsageError("--box가 하나 이상 필요합니다")
    boxes = [parse_box(b) for b in args.box]
    if not re.fullmatch(r"[0-9A-Fa-f]{6}", args.color):
        raise UsageError(f"--color는 RRGGBB 16진수입니다: {args.color}")
    color = bytes.fromhex(args.color)
    try:
        with open(args.input, "rb") as f:
            data = f.read()
    except OSError as e:
        raise UsageError(f"이미지를 읽지 못했습니다: {args.input} ({e})")
    if not data.startswith(PNG_SIG):
        raise UsageError(f"PNG가 아닙니다: {args.input} (다른 형식은 PNG로 변환한 뒤 가린다)")
    ihdr, idat, keep = None, b"", []
    for kind, body in png_chunks(data):
        if kind == b"IHDR":
            ihdr = body
        elif kind == b"IDAT":
            idat += body
        elif kind[0] & 0x20:  # 보조 청크(소문자로 시작)만 그대로 옮긴다
            keep.append((kind, body))
    if not ihdr or len(ihdr) != 13:
        raise UsageError("PNG에 IHDR가 없습니다")
    width, height, depth, ctype, _comp, _filt, interlace = struct.unpack(">IIBBBBB", ihdr)
    if depth != 8 or ctype not in PNG_BPP or interlace != 0:
        raise UsageError(f"지원하지 않는 PNG입니다(비트 {depth}, 색 유형 {ctype}, 인터레이스 {interlace}): 8비트 RGB·RGBA, 인터레이스 없음만")
    for x, y, w, h in boxes:
        if x + w > width or y + h > height:
            raise UsageError(f"상자가 이미지({width}x{height}) 밖으로 나갑니다: {x},{y},{w},{h}")
    try:
        raw = zlib.decompress(idat)
    except zlib.error as e:
        raise UsageError(f"PNG 픽셀 데이터를 풀지 못했습니다 ({e})")
    bpp = PNG_BPP[ctype]
    rows = png_unfilter(raw, width, height, bpp)
    fill = color + (b"\xff" if ctype == 6 else b"")
    for x, y, w, h in boxes:
        for yy in range(y, y + h):
            rows[yy][x * bpp:(x + w) * bpp] = fill * w
    out = b"".join(b"\x00" + bytes(r) for r in rows)
    png = PNG_SIG + png_chunk(b"IHDR", ihdr) + b"".join(png_chunk(k, b) for k, b in keep)
    png += png_chunk(b"IDAT", zlib.compress(out, 9)) + png_chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    with open(args.output, "wb") as f:
        f.write(png)
    print(f"masked {len(boxes)} box(es): {args.output}")


def md_cell(s):
    return " ".join(str(s or "").split()).replace("|", "\\|")


def cmd_api_map(args):
    spec = load_json(args.spec, "API 스펙")
    paths = spec.get("paths") if isinstance(spec, dict) else None
    if not isinstance(paths, dict) or not paths:
        raise UsageError(f"API 스펙에 paths가 없습니다: {args.spec}")
    lines = ["| METHOD | path | summary | 응답 코드 |", "|---|---|---|---|"]
    for path, ops in paths.items():
        if not isinstance(ops, dict):
            continue
        for method in HTTP_METHODS:
            op = ops.get(method)
            if not isinstance(op, dict):
                continue
            codes = ", ".join(str(c) for c in (op.get("responses") or {}))
            lines.append("| %s | %s | %s | %s |" % (method.upper(), md_cell(path), md_cell(op.get("summary") or op.get("operationId")), codes))
    print("\n".join(lines))


def build_parser():
    p = Parser(prog="qa.py", description="qa 증거 계층")
    sub = p.add_subparsers(dest="cmd", parser_class=Parser)

    s = sub.add_parser("curl")
    s.add_argument("--request", required=True)
    s.add_argument("--token-var", default="TOKEN")
    s.add_argument("--config")
    s.set_defaults(fn=cmd_curl)

    s = sub.add_parser("redact")
    s.add_argument("--input")
    s.add_argument("--config")
    s.set_defaults(fn=cmd_redact)

    s = sub.add_parser("record")
    s.add_argument("--dir", required=True)
    s.add_argument("--name", required=True)
    s.add_argument("--request", required=True)
    s.add_argument("--status", required=True, type=int)
    s.add_argument("--response", required=True)
    s.add_argument("--title")
    s.add_argument("--note")
    s.add_argument("--media", action="append")
    s.add_argument("--token-var", default="TOKEN")
    s.add_argument("--config")
    s.set_defaults(fn=cmd_record)

    s = sub.add_parser("rv")
    s.add_argument("--dir", required=True)
    s.add_argument("--id", required=True)
    s.add_argument("--status", required=True)
    s.add_argument("--note", required=True)
    s.add_argument("--basis", choices=("code", "screen"))
    s.add_argument("--date")
    s.add_argument("--media", action="append")
    s.add_argument("--request")
    s.add_argument("--http-status", type=int)
    s.add_argument("--response")
    s.add_argument("--title")
    s.add_argument("--token-var", default="TOKEN")
    s.add_argument("--config")
    s.set_defaults(fn=cmd_rv)

    s = sub.add_parser("board")
    s.add_argument("--dir", required=True)
    s.add_argument("--issues", required=True)
    s.add_argument("--out")
    s.add_argument("--media-dir", action="append")
    s.add_argument("--template")
    s.add_argument("--config")
    s.add_argument("--issue-key", action="append")
    s.add_argument("--run")
    s.set_defaults(fn=cmd_board)

    s = sub.add_parser("next-bundles")
    s.add_argument("origin")
    s.add_argument("build_id")
    s.add_argument("outdir")
    s.set_defaults(fn=cmd_next_bundles)

    s = sub.add_parser("mask-image")
    s.add_argument("--input", required=True)
    s.add_argument("--output", required=True)
    s.add_argument("--box", action="append")
    s.add_argument("--color", default="000000")
    s.set_defaults(fn=cmd_mask_image)

    s = sub.add_parser("api-map")
    s.add_argument("--spec", required=True)
    s.set_defaults(fn=cmd_api_map)
    return p


def main(argv):
    try:
        args = build_parser().parse_args(argv)
        if not getattr(args, "fn", None):
            raise UsageError("하위 명령이 필요합니다: curl | redact | record | rv | board | next-bundles | mask-image | api-map")
        args.fn(args)
    except UsageError as e:
        sys.stderr.write(f"qa.py: {e}\n{__doc__.split(chr(10) + chr(10))[2]}\n")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
