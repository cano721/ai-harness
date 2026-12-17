"""회의 원문을 바이트 그대로 보관·대조하고 회의록 양식을 낸다(meeting-notes 스킬 번들 스크립트, #1225).

    python3 -I raw_archive.py store --src <raw> --dest <dir> [--format md|json]
    python3 -I raw_archive.py verify --src <raw> --archived <file> [--format md|json]
    python3 -I raw_archive.py template [--no-action-items] [--format md|json]

- store: 원문을 <dest>/<이름>으로 바이트 그대로 복사하고 <이름>.sha256(shasum 형식)을 함께 쓴다. 대상이 이미 있고 내용이 다르면
  덮어쓰지 않고 exit 1. 같은 내용이면 아무것도 바꾸지 않고 exit 0. 이 스킬 스크립트가 파일을 쓰는 유일한 곳이고, 쓰는 곳은 사용자가
  지정한 --dest뿐이다(커밋·브랜치 생성은 하지 않는다).
- verify: 원문과 보관본을 바이트로 견줘 같으면 exit 0, 다르면 첫 차이의 바이트 위치·줄·열을 내고 exit 1. 보관본 옆 .sha256이 있으면
  그것도 대조한다.
- template: 회의록 양식. `Action items` 절은 기본으로 켜져 있고 --no-action-items로 끈다(저장소 규칙의 May set 값).
- 출력에는 경로 대신 파일 이름만 넣는다.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True

TEMPLATE_HEAD = """# <meeting title> — <date>
Attendees: <as the input and team rules allow>

## Decisions
- <decision> — memo:L<n>
"""
TEMPLATE_ACTIONS = """
## Action items
| Owner | Action | Due | Source |
|---|---|---|---|
"""
TEMPLATE_TAIL = """
## Policy sections to change
| Policy section | Change decided | Source |
|---|---|---|

## Open items
- <question> — memo:L<n>
"""


def fail(msg, code=2):
    sys.stderr.write(msg + "\n")
    sys.exit(code)


def read_bytes(path):
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError as e:
        fail("cannot read %s: %s" % (os.path.basename(path), e.strerror))


def emit(fmt, result, lines):
    if fmt == "json":
        sys.stdout.write(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2) + "\n")
    else:
        sys.stdout.write("".join(line + "\n" for line in lines))


def sha_line(digest, name):
    return ("%s  %s\n" % (digest, name)).encode("utf-8")


def write_new(path, data):
    """없는 파일만 만든다(open 'xb'). 이미 있으면 False."""
    try:
        with open(path, "xb") as fh:
            fh.write(data)
        return True
    except FileExistsError:
        return False


def store(a):
    data = read_bytes(a.src)
    name = os.path.basename(a.src)
    digest = hashlib.sha256(data).hexdigest()
    os.makedirs(a.dest, exist_ok=True)
    target = os.path.join(a.dest, name)
    sha_path = target + ".sha256"
    status = "stored"
    if not write_new(target, data):
        if read_bytes(target) != data:
            emit(a.format, {"action": "store", "status": "conflict", "name": name, "sha256": digest},
                 ["conflict: `%s` already exists in the destination with different content; nothing was written" % name])
            sys.exit(1)
        status = "unchanged"
    if not write_new(sha_path, sha_line(digest, name)) and read_bytes(sha_path) != sha_line(digest, name):
        emit(a.format, {"action": "store", "status": "conflict", "name": name + ".sha256", "sha256": digest},
             ["conflict: `%s.sha256` already exists with a different checksum; nothing was overwritten" % name])
        sys.exit(1)
    emit(a.format, {"action": "store", "status": status, "name": name, "bytes": len(data), "sha256": digest},
         ["%s: `%s` (%d bytes)" % (status, name, len(data)), "sha256: %s  %s" % (digest, name),
          "checksum file: `%s.sha256`" % name])


def first_difference(a, b):
    for i in range(min(len(a), len(b))):
        if a[i] != b[i]:
            return i
    return min(len(a), len(b))


def verify(a):
    src, arch = read_bytes(a.src), read_bytes(a.archived)
    name = os.path.basename(a.archived)
    result = {"action": "verify", "name": name, "source_bytes": len(src), "archived_bytes": len(arch),
              "sha256": hashlib.sha256(arch).hexdigest()}
    lines = []
    ok = src == arch
    if not ok:
        off = first_difference(src, arch)
        line = src.count(b"\n", 0, off) + 1
        col = off - (src.rfind(b"\n", 0, off) + 1) + 1
        result.update({"first_difference": {"byte": off, "line": line, "column": col}})
        lines.append("differs: `%s` first differs at byte %d (line %d, column %d of the source); source %d bytes, archived %d bytes"
                     % (name, off, line, col, len(src), len(arch)))
    sha_path = a.archived + ".sha256"
    if os.path.isfile(sha_path):
        recorded = read_bytes(sha_path).decode("utf-8", "replace").split()
        sha_ok = bool(recorded) and recorded[0] == result["sha256"]
        result["checksum_file"] = "match" if sha_ok else "mismatch"
        if not sha_ok:
            ok = False
            lines.append("checksum mismatch: `%s.sha256` does not match the archived bytes" % name)
    result["status"] = "match" if ok else "differs"
    if ok:
        lines.append("match: `%s` is byte-identical to the source (%d bytes, sha256 %s)" % (name, len(arch), result["sha256"]))
    emit(a.format, result, lines)
    sys.exit(0 if ok else 1)


def template(a):
    text = TEMPLATE_HEAD + (TEMPLATE_ACTIONS if a.action_items else "") + TEMPLATE_TAIL
    if a.format == "json":
        emit("json", {"action": "template", "action_items": a.action_items, "template": text}, [])
    else:
        sys.stdout.write(text)


def main():
    ap = argparse.ArgumentParser(description="Archive raw meeting input byte for byte, verify it, or print the notes template.")
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("store", help="copy the raw input into --dest with a .sha256 file")
    s.add_argument("--src", required=True)
    s.add_argument("--dest", required=True)
    v = sub.add_parser("verify", help="compare the raw input with an archived copy")
    v.add_argument("--src", required=True)
    v.add_argument("--archived", required=True)
    t = sub.add_parser("template", help="print the meeting notes template")
    t.add_argument("--no-action-items", dest="action_items", action="store_false")
    for p in (s, v, t):
        p.add_argument("--format", choices=["md", "json"], default="md")
    a = ap.parse_args()
    if a.cmd == "store":
        store(a)
    elif a.cmd == "verify":
        verify(a)
    elif a.cmd == "template":
        template(a)
    else:
        ap.print_usage(sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
