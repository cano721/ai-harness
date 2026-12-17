"""기획 저장소의 문서 색인을 만들고 끊긴 링크·빠진 문서를 검사한다(catalog 스킬 번들 스크립트, #1225).

    python3 -I build_index.py --root <product> [--ref <branch>] [--index <path>] [--exclude GLOB]...
        [--policy-glob GLOB]... [--format md|json]

- `.md` 문서마다 제목(첫 heading)·종류·상태·소유자·경로·마지막 커밋일 한 행을 경로순으로 낸다. 마지막 커밋일은 git 저장소에서
  --ref를 줬을 때만 `git log -1 --format=%cs`로 채운다. 그래서 같은 작업 트리나 같은 커밋이면 바이트가 같은 색인이 나온다.
- 문서 안 상대 링크가 없는 파일을 가리키면 `broken-link`, 기존 색인(--index, 기본 `INDEX.md`가 있을 때)에 있으나 없는 문서는
  `missing`, 있으나 색인에 없는 문서는 `unindexed`로 보고한다.
- 종류의 policy 판정은 --policy-glob > `harness-manifest.sh product`의 policy_glob > 폴더 이름 순서다. 규칙 문서는 읽지 않는다.
- 색인 파일을 쓰지 않고 stdout에만 낸다. 기획 저장소는 읽기만 한다.
"""
import argparse
import json
import os
import posixpath
import re
import subprocess
import sys

sys.dont_write_bytecode = True

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DEFAULT_INDEX = "INDEX.md"
FOLDER_KINDS = [
    (re.compile(r"polic(y|ies)|정책"), "policy"),
    (re.compile(r"prds?$|요구"), "PRD"),
    (re.compile(r"meeting|minutes|회의"), "meeting"),
    (re.compile(r"decision|결정"), "decision"),
    (re.compile(r"test-?cases?|tc$|테스트"), "testcase"),
    (re.compile(r"prototype|프로토"), "prototype"),
    (re.compile(r"screens?|design|화면"), "screen"),
]
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$")
FIELD = re.compile(r"^\s*(?:[-*]\s*)?(?:\*\*)?([A-Za-z가-힣 ]+?)(?:\*\*)?\s*[:：]\s*(?:\*\*)?\s*(.+?)\s*$")
STATUS_KEYS = {"status", "상태"}
OWNER_KEYS = {"owner", "소유자", "담당", "담당자", "작성자"}
LINK = re.compile(r"!?\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)")
INDEX_CODE = re.compile(r"`([^`\s]+\.[A-Za-z0-9]+)`")


def fail(msg, code=2):
    sys.stderr.write(msg + "\n")
    sys.exit(code)


def run(cmd, timeout=60):
    try:
        return subprocess.run(cmd, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail("%s failed: %s" % (cmd[0], e))


def git(root, *args):
    r = run(["git", "-C", root, *args])
    if r.returncode != 0:
        fail("git %s failed: %s" % (" ".join(args), r.stderr.decode("utf-8", "replace").strip()))
    return r.stdout


def manifest(cmd, root):
    """harness-manifest.sh 출력 줄. manifest가 없거나 잘못됐으면 빈 목록(기본값으로 진행)."""
    script = os.environ.get("HM_PLANNING_MANIFEST") or os.path.join(ROOT, "scripts", "harness-manifest.sh")
    if not os.path.isfile(script):
        return []
    r = run(["bash", script, cmd, "--root", root], timeout=30)
    if r.returncode != 0:
        return []
    return [ln for ln in r.stdout.decode("utf-8", "replace").splitlines() if ln]


def glob_re(pattern):
    p = pattern[2:] if pattern.startswith("./") else pattern
    out, i = "", 0
    while i < len(p):
        if p.startswith("**/", i):
            out, i = out + "(?:.*/)?", i + 3
        elif p.startswith("**", i):
            out, i = out + ".*", i + 2
        elif p[i] == "*":
            out, i = out + "[^/]*", i + 1
        elif p[i] == "?":
            out, i = out + "[^/]", i + 1
        else:
            out, i = out + re.escape(p[i]), i + 1
    return re.compile(out + r"\Z")


def list_files(root, ref):
    if ref:
        names = git(root, "ls-tree", "-r", "-z", "--name-only", ref).decode("utf-8", "replace").split("\0")
    else:
        names = []
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if not x.startswith(".")]
            rel = os.path.relpath(d, root)
            for f in files:
                names.append(f if rel == "." else os.path.join(rel, f).replace(os.sep, "/"))
    return sorted(n for n in names if n and not any(p.startswith(".") for p in n.split("/")))


def read_text(root, ref, path):
    if ref:
        data = git(root, "show", "%s:./%s" % (ref, path))
    else:
        with open(os.path.join(root, path), "rb") as fh:
            data = fh.read()
    text = data.decode("utf-8", "replace")
    return text[1:] if text.startswith("\ufeff") else text


def kind_of(path, policy_res):
    if any(r.match(path) for r in policy_res):
        return "policy"
    for folder in path.split("/")[:-1]:
        for rx, kind in FOLDER_KINDS:
            if rx.search(folder.lower()):
                return kind
    return ""


def describe(text):
    """제목·상태·소유자와 본문 줄(코드 펜스·front matter 표시 포함)을 낸다."""
    title = status = owner = ""
    lines = text.splitlines()
    fence = False
    front = bool(lines) and lines[0].strip() == "---"
    body = []
    for n, line in enumerate(lines, 1):
        s = line.strip()
        if front:
            if n > 1 and s == "---":
                front = False
                continue
        elif s.startswith("```") or s.startswith("~~~"):
            fence = not fence
            continue
        if fence:
            continue
        if not front:
            body.append((n, line))
            m = HEADING.match(line)
            if m and not title:
                title = m.group(2)
                continue
        f = FIELD.match(line)
        if f and (front or not title or n <= 40):
            key = f.group(1).strip().lower()
            if key in STATUS_KEYS and not status:
                status = f.group(2)
            elif key in OWNER_KEYS and not owner:
                owner = f.group(2)
    return title, status, owner, body


def link_target(path, target):
    """문서 기준 상대 링크를 --root 기준 경로로 바꾼다. 외부·앵커·절대 링크는 None."""
    if re.match(r"^[A-Za-z][A-Za-z0-9+.-]*:", target) or target.startswith(("#", "/")):
        return None
    t = target.split("#", 1)[0].split("?", 1)[0]
    if not t:
        return None
    return posixpath.normpath(posixpath.join(posixpath.dirname(path), t))


def index_entries(path, text):
    found = set()
    for m in INDEX_CODE.finditer(text):
        v = m.group(1)
        if "://" not in v:
            found.add(posixpath.normpath(v[2:] if v.startswith("./") else v))
    for _, line in enumerate(text.splitlines()):
        for m in LINK.finditer(line):
            t = link_target(path, m.group(1))
            if t:
                found.add(t)
    return found


def last_commit(root, ref, path):
    r = run(["git", "-C", root, "log", "-1", "--format=%cs", ref, "--", path])
    return r.stdout.decode("utf-8", "replace").strip() if r.returncode == 0 else ""


def md_cell(v):
    return (v or "").replace("|", "\\|")


def main():
    ap = argparse.ArgumentParser(description="Build a deterministic document index of a planning repository (read-only).")
    ap.add_argument("--root", required=True)
    ap.add_argument("--ref", help="read this branch instead of the working tree; fills the Updated column")
    ap.add_argument("--index", help="existing index to compare, relative to --root (default: INDEX.md when present)")
    ap.add_argument("--exclude", action="append", default=[], help="glob of paths to leave out (repeatable)")
    ap.add_argument("--policy-glob", action="append", default=[], help="policy path pattern (repeatable)")
    ap.add_argument("--format", choices=["md", "json"], default="md")
    a = ap.parse_args()
    if not os.path.isdir(a.root):
        fail("root not found: %s" % a.root)

    policy_source = "--policy-glob"
    globs = a.policy_glob
    if not globs:
        globs = [ln.split("\t", 1)[1] for ln in manifest("product", a.root) if ln.startswith("policy_glob\t")]
        policy_source = "manifest product.policy_glob" if globs else "folder names"
    policy_res = [glob_re(g) for g in globs]
    exclude_res = [glob_re(g) for g in a.exclude]

    files = list_files(a.root, a.ref)
    existing = set(files)
    dirs = {posixpath.dirname(f) for f in files}
    while True:
        more = {posixpath.dirname(d) for d in dirs if d} - dirs
        if not more:
            break
        dirs |= more

    index = posixpath.normpath(a.index) if a.index else (DEFAULT_INDEX if DEFAULT_INDEX in existing else "")
    if index and index not in existing:
        fail("index not found: %s" % index)

    docs, findings = [], []
    for path in files:
        if not path.endswith(".md") or path == index or any(r.match(path) for r in exclude_res):
            continue
        title, status, owner, body = describe(read_text(a.root, a.ref, path))
        docs.append({
            "title": title, "kind": kind_of(path, policy_res), "status": status, "owner": owner, "path": path,
            "updated": last_commit(a.root, a.ref, path) if a.ref else "",
        })
        for n, line in body:
            for m in LINK.finditer(line):
                t = link_target(path, m.group(1))
                if t is not None and (t.startswith("../") or t == ".." or (t not in existing and t not in dirs)):
                    findings.append({"type": "broken-link", "source": "%s:%d" % (path, n), "target": m.group(1)})

    if index:
        listed = index_entries(index, read_text(a.root, a.ref, index))
        doc_paths = {d["path"] for d in docs}
        for p in sorted(listed):
            if p not in existing and p not in dirs:
                findings.append({"type": "missing", "source": index, "target": p})
        for p in sorted(doc_paths - listed):
            findings.append({"type": "unindexed", "source": index, "target": p})

    order = {"broken-link": 0, "missing": 1, "unindexed": 2}
    findings.sort(key=lambda f: (order[f["type"]], f["target"], f["source"]))
    result = {"ref": a.ref or "", "index": index, "policy_glob": globs, "policy_glob_source": policy_source,
              "documents": docs, "findings": findings}
    if a.format == "json":
        sys.stdout.write(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2) + "\n")
        return
    w = sys.stdout.write
    w("# Document index\n\n")
    w("Read from: %s\n" % ("branch `%s`" % a.ref if a.ref else "working tree"))
    w("Policy pattern: %s (source: %s)\n" % (", ".join("`%s`" % g for g in globs) or "-", policy_source))
    w("Compared index: %s\n\n" % ("`%s`" % index if index else "none"))
    w("| Title | Kind | Status | Owner | Location | Updated |\n|---|---|---|---|---|---|\n")
    for d in docs:
        w("| %s | %s | %s | %s | `%s` | %s |\n" % (md_cell(d["title"]), d["kind"], md_cell(d["status"]),
                                               md_cell(d["owner"]), d["path"], d["updated"]))
    w("\n## Checks\n\n")
    if not findings:
        w("No broken links or index differences.\n")
    for f in findings:
        if f["type"] == "broken-link":
            w("- broken-link `%s` -> `%s`\n" % (f["source"], f["target"]))
        elif f["type"] == "missing":
            w("- missing `%s` (listed in `%s`, not found)\n" % (f["target"], f["source"]))
        else:
            w("- unindexed `%s` (not listed in `%s`)\n" % (f["target"], f["source"]))


if __name__ == "__main__":
    main()
