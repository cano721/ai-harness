"""기획 저장소 문서에서 아직 정하지 않은 항목을 모은다(decision-needed 스킬 번들 스크립트, #1225).

    python3 -I collect_decisions.py --root <product> [--marker M]... [--today YYYY-MM-DD]
        [--decision-log <path>] [--ref <branch>] [--format md|json]

- 열린 질문 표(머리에 질문/Question 열이 있는 표)의 행과 미정 표식 줄(기본 `미정`·`TBD`·`TODO`·`확인 필요`·`결정 필요`,
  요구 문장 끝의 `?`)을 모아 출처(`path:line`)·정할 사람·기한과 `overdue`·`no-owner` 판정을 낸다.
- 기준일은 --today > HM_TODAY > 오늘 순서로 정하고 출력 머리에 적는다. 같은 입력·같은 기준일이면 같은 출력이다.
- 저장소 규칙 문서는 읽지 않는다. 표식·기록 위치는 모델이 규칙에서 정해 인자로 넘긴다. 기획 저장소는 읽기만 한다.
"""
import argparse
import datetime
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True

DEFAULT_MARKERS = ["미정", "TBD", "TODO", "확인 필요", "결정 필요"]
QUESTION_HEADER = re.compile(r"질문|question", re.I)
OWNER_HEADER = re.compile(r"정할 ?사람|결정자|담당|소유자|owner", re.I)
DUE_HEADER = re.compile(r"기한|마감|due|deadline", re.I)
STATUS_HEADER = re.compile(r"상태|status", re.I)
CLOSED_STATUS = {"결정", "결정됨", "완료", "해결", "decided", "done", "closed", "resolved"}
EMPTY_OWNER = {"", "-", "—", "미지정", "tbd", "n/a", "없음"}
DATE = re.compile(r"(\d{4})[-./](\d{1,2})[-./](\d{1,2})")
LINE_OWNER = re.compile(r"(?:정할 ?사람|결정자|담당|owner)\s*[:：]\s*([^,;)|]+)", re.I)
LINE_MENTION = re.compile(r"(?<![\w.])@([\w.-]+)")
LINE_DUE = re.compile(r"(?:기한|마감|due)\s*[:：]?\s*(\d{4}[-./]\d{1,2}[-./]\d{1,2})", re.I)


def fail(msg, code=2):
    sys.stderr.write(msg + "\n")
    sys.exit(code)


def git(root, *args):
    try:
        r = subprocess.run(["git", "-C", root, *args], capture_output=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail("git failed: %s" % e)
    if r.returncode != 0:
        fail("git %s failed: %s" % (" ".join(args), r.stderr.decode("utf-8", "replace").strip()))
    return r.stdout


def list_files(root, ref):
    """--root 기준 상대 경로(사전순). 점으로 시작하는 폴더·파일은 건너뛴다."""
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


def parse_date(text):
    m = DATE.search(text or "")
    if not m:
        return None
    try:
        return datetime.date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    except ValueError:
        return None


def cells(line):
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    return [c.strip() for c in s.split("|")]


def is_separator(line):
    return bool(re.fullmatch(r"\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*", line))


def find_col(header, pattern):
    for i, h in enumerate(header):
        if pattern.search(h):
            return i
    return None


def item(path, line, kind, text, owner, due):
    return {"path": path, "line": line, "kind": kind, "text": text, "owner": owner, "due": due}


def scan(path, text, markers):
    """열린 질문 표의 행과 표식 줄을 낸다. 코드 펜스 안은 보지 않는다."""
    lines = text.splitlines()
    out = []
    in_fence = False
    in_frontmatter = bool(lines) and lines[0].strip() == "---"
    table_rows = set()
    i = 0
    while i < len(lines):
        raw = lines[i]
        s = raw.strip()
        if in_frontmatter:
            if i > 0 and s == "---":
                in_frontmatter = False
            i += 1
            continue
        if s.startswith("```") or s.startswith("~~~"):
            in_fence = not in_fence
            i += 1
            continue
        if in_fence:
            i += 1
            continue
        if s.startswith("|") and i + 1 < len(lines) and is_separator(lines[i + 1]):
            header = cells(raw)
            q = find_col(header, QUESTION_HEADER)
            j = i + 2
            while j < len(lines) and lines[j].strip().startswith("|"):
                if q is not None:
                    row = cells(lines[j])
                    get = lambda col: row[col] if col is not None and col < len(row) else ""  # noqa: E731
                    status = get(find_col(header, STATUS_HEADER)).lower()
                    question = get(q)
                    if question and status not in CLOSED_STATUS:
                        owner = get(find_col(header, OWNER_HEADER))
                        due = get(find_col(header, DUE_HEADER))
                        out.append(item(path, j + 1, "open-question", question, owner, due))
                        table_rows.add(j)
                j += 1
            i += 1
            continue
        if i not in table_rows and not s.startswith("#") and not s.startswith("<!--"):
            found = [m for m in markers if m in raw]
            if not found and (s.endswith("?") or s.endswith("？")) and not s.startswith("|"):
                found = ["?"]
            if found:
                mo = LINE_OWNER.search(raw)
                owner = mo.group(1).strip() if mo else ""
                if not owner:
                    mm = LINE_MENTION.search(raw)
                    owner = mm.group(1) if mm else ""
                md = LINE_DUE.search(raw)
                text_ = re.sub(r"^([-*+]|\d+[.)])\s+", "", s)
                out.append(item(path, i + 1, "marker:" + found[0], text_, owner, md.group(1) if md else ""))
        i += 1
    return out


def resolve_today(arg):
    if arg:
        value, source = arg, "--today"
    elif os.environ.get("HM_TODAY"):
        value, source = os.environ["HM_TODAY"], "HM_TODAY"
    else:
        return datetime.date.today(), "today"
    try:
        return datetime.date.fromisoformat(value), source
    except ValueError:
        fail("invalid date for %s: %s (YYYY-MM-DD)" % (source, value))


def md_cell(v):
    return (v or "").replace("|", "\\|")


def main():
    ap = argparse.ArgumentParser(description="Collect undecided items from a planning repository (read-only).")
    ap.add_argument("--root", required=True)
    ap.add_argument("--marker", action="append", default=[], help="extra undecided marker (repeatable)")
    ap.add_argument("--today", help="reference date YYYY-MM-DD (default: HM_TODAY, then today)")
    ap.add_argument("--decision-log", help="where decisions are recorded, relative to --root")
    ap.add_argument("--ref", help="read this branch instead of the working tree")
    ap.add_argument("--format", choices=["md", "json"], default="md")
    a = ap.parse_args()
    if not os.path.isdir(a.root):
        fail("root not found: %s" % a.root)
    today, today_source = resolve_today(a.today)
    markers = DEFAULT_MARKERS + [m for m in a.marker if m and m not in DEFAULT_MARKERS]
    log = os.path.normpath(a.decision_log).replace(os.sep, "/") if a.decision_log else ""

    items = []
    for path in list_files(a.root, a.ref):
        if not path.endswith(".md") or path == log:
            continue
        items.extend(scan(path, read_text(a.root, a.ref, path), markers))
    items.sort(key=lambda x: (x["path"], x["line"]))
    for n, it in enumerate(items, 1):
        it["id"] = "D%d" % n
        it["source"] = "%s:%d" % (it["path"], it["line"])
        flags = []
        due = parse_date(it["due"])
        if due and due < today:
            flags.append("overdue")
        if it["owner"].strip().lower() in EMPTY_OWNER:
            flags.append("no-owner")
        it["flags"] = flags
        it["record_in"] = log or it["path"]

    record = {}
    for it in items:
        record.setdefault(it["record_in"], []).append(it["id"])
    result = {
        "reference_date": today.isoformat(),
        "reference_date_source": today_source,
        "ref": a.ref or "",
        "markers": markers,
        "items": [{k: it[k] for k in ("id", "source", "kind", "text", "owner", "due", "flags", "record_in")} for it in items],
        "record_in": [{"path": p, "items": record[p]} for p in sorted(record)],
    }
    if a.format == "json":
        sys.stdout.write(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2) + "\n")
        return
    w = sys.stdout.write
    w("# Undecided items\n\n")
    w("Reference date: %s (source: %s)\n" % (result["reference_date"], today_source))
    w("Read from: %s\n" % ("branch `%s`" % a.ref if a.ref else "working tree"))
    w("Markers: %s\n\n" % ", ".join("`%s`" % m for m in markers + ["?"]))
    if items:
        w("| # | Item | Kind | Owner | Due | Flags | Source |\n|---|---|---|---|---|---|---|\n")
        for it in items:
            w("| %s | %s | %s | %s | %s | %s | `%s` |\n" % (
                it["id"], md_cell(it["text"]), it["kind"], md_cell(it["owner"]) or "미지정",
                md_cell(it["due"]) or "미지정", ", ".join(it["flags"]), it["source"]))
    else:
        w("No undecided items found.\n")
    w("\n## Where to record decisions\n\n")
    if log:
        w("Record each decision in `%s` (--decision-log).\n" % log)
    elif items:
        w("No decision log given: record each decision in the document it came from.\n")
        for p in sorted(record):
            w("- `%s` — %s\n" % (p, ", ".join(record[p])))
    else:
        w("Nothing to record.\n")


if __name__ == "__main__":
    main()
