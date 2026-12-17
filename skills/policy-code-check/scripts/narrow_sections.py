"""정책 절마다 마지막 대조 커밋 이후 코드 변경을 보고 다시 볼 절을 좁힌다(policy-code-check 스킬 번들 스크립트, #1225).

    python3 -I narrow_sections.py --policy <file> --code-repo <repo> [--marker-regex R] [--head REF] [--format md|json]

- 정책을 heading으로 나누고 절마다 마지막 대조 커밋 표식(기본 `<!-- code-checked: <commit> -->`, 절 안 아무 줄)을 찾는다. 절에 없으면
  문서 머리(첫 heading 앞, 첫 heading이 H1이면 그 절까지)의 표식을 쓴다. --marker-regex는 첫 캡처 그룹이 커밋인 정규식이다.
- `git -C <code-repo> diff --name-only <commit>..<head>`로 바뀐 파일을 구하고, 절에 백틱 경로가 있으면 그 경로로 좁힌다.
- 절마다 `recheck`(표식 없음·커밋 없음·관련 변경 있음) 또는 `skip`(변경 없음)을 근거와 함께 낸다. 판정 네 값은 사람이 대조한 뒤
  스킬 본문이 정한다 — 이 스크립트는 대조할 절만 고른다.
- 정책 파일과 코드 저장소는 읽기만 한다. 출력 경로는 인자로 받은 값 그대로다.
"""
import argparse
import json
import re
import subprocess
import sys

sys.dont_write_bytecode = True

DEFAULT_MARKER = r"<!--\s*code-checked:\s*([^\s>]+)\s*-->"
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$")
CODE_PATH = re.compile(r"`([^`\s]+)`")
SAFE_REV = re.compile(r"[0-9A-Za-z][0-9A-Za-z._/~^-]*\Z")


def fail(msg, code=2):
    sys.stderr.write(msg + "\n")
    sys.exit(code)


def git(repo, *args):
    try:
        r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail("git failed: %s" % e)
    return r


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


def split_sections(lines):
    """(heading, level, start, end) 목록과 문서 머리 줄 범위. 코드 펜스 안의 #은 heading이 아니다."""
    heads = []
    fence = False
    for n, line in enumerate(lines, 1):
        s = line.strip()
        if s.startswith("```") or s.startswith("~~~"):
            fence = not fence
            continue
        if not fence:
            m = HEADING.match(line)
            if m:
                heads.append((m.group(2), len(m.group(1)), n))
    sections = []
    for i, (title, level, start) in enumerate(heads):
        end = heads[i + 1][2] - 1 if i + 1 < len(heads) else len(lines)
        sections.append({"heading": title, "level": level, "start": start, "end": end})
    if not heads:
        head_end = len(lines)
    elif heads[0][1] == 1:
        head_end = sections[0]["end"]
    else:
        head_end = heads[0][2] - 1
    return sections, head_end


def looks_like_path(v):
    return "://" not in v and not v.startswith("<") and ("/" in v or re.search(r"\.[A-Za-z0-9]+$", v) is not None)


def matches(changed, path):
    p = path[2:] if path.startswith("./") else path
    if any(c in p for c in "*?"):
        return glob_re(p).match(changed) is not None
    base = p.rstrip("/")
    return changed == base or changed.startswith(base + "/")


def main():
    ap = argparse.ArgumentParser(description="Narrow the policy sections to re-check since the last checked commit (read-only).")
    ap.add_argument("--policy", required=True)
    ap.add_argument("--code-repo", required=True)
    ap.add_argument("--marker-regex", default=DEFAULT_MARKER, help="regex whose first group is the commit")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--format", choices=["md", "json"], default="md")
    a = ap.parse_args()
    try:
        marker = re.compile(a.marker_regex)
    except re.error as e:
        fail("invalid --marker-regex: %s" % e)
    if marker.groups < 1:
        fail("--marker-regex needs a capture group for the commit")
    try:
        with open(a.policy, "rb") as fh:
            text = fh.read().decode("utf-8", "replace")
    except OSError as e:
        fail("cannot read policy %s: %s" % (a.policy, e.strerror))
    if text.startswith("\ufeff"):
        text = text[1:]
    if git(a.code_repo, "rev-parse", "--git-dir").returncode != 0:
        fail("not a git repository: %s" % a.code_repo)
    head = git(a.code_repo, "rev-parse", "--verify", "--quiet", a.head + "^{commit}")
    if head.returncode != 0:
        fail("head not found in the code repository: %s" % a.head)

    lines = text.splitlines()
    sections, head_end = split_sections(lines)

    def last_marker(start, end):
        found = ""
        for line in lines[start - 1:end]:
            for m in marker.finditer(line):
                found = m.group(1)
        return found

    head_marker = last_marker(1, head_end) if head_end else ""
    diff_cache = {}
    out = []
    for sec in sections:
        own = last_marker(sec["start"], sec["end"])
        commit = own or head_marker
        body = lines[sec["start"]:sec["end"]]
        paths = sorted({m.group(1) for line in body for m in CODE_PATH.finditer(line) if looks_like_path(m.group(1))})
        row = {"heading": sec["heading"], "lines": "L%d-L%d" % (sec["start"], sec["end"]), "marker": commit,
               "marker_source": "section" if own else ("document head" if commit else ""), "paths": paths, "changed": []}
        if not commit:
            row.update(verdict="recheck", reason="no marker")
        else:
            if commit not in diff_cache:
                # 표식 값은 정책 문서(untrusted)에서 왔으므로 git 옵션으로 읽힐 수 있는 값은 커밋으로 보지 않는다.
                ok = SAFE_REV.match(commit) is not None and git(a.code_repo, "rev-parse", "--verify", "--quiet", commit + "^{commit}").returncode == 0
                diff = git(a.code_repo, "diff", "--name-only", "%s..%s" % (commit, a.head)) if ok else None
                diff_cache[commit] = sorted(x for x in diff.stdout.splitlines() if x) if diff and diff.returncode == 0 else None
            changed = diff_cache[commit]
            if changed is None:
                row.update(verdict="recheck", reason="commit not found: %s" % commit)
            else:
                related = [c for c in changed if any(matches(c, p) for p in paths)] if paths else changed
                row["changed"] = related
                if related:
                    row.update(verdict="recheck", reason="changed since %s" % commit)
                elif paths:
                    row.update(verdict="skip", reason="no change in the section's paths since %s" % commit)
                else:
                    row.update(verdict="skip", reason="no change since %s" % commit)
        out.append(row)

    result = {"policy": a.policy, "head": a.head, "marker_regex": a.marker_regex, "sections": out}
    if a.format == "json":
        sys.stdout.write(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2) + "\n")
        return
    w = sys.stdout.write
    w("# Policy sections to re-check\n\n")
    w("Policy: `%s`\nCode head: `%s`\nMarker: `%s`\n\n" % (a.policy, a.head, a.marker_regex))
    w("| Section | Lines | Verdict | Reason | Changed files |\n|---|---|---|---|---|\n")
    for r in out:
        w("| %s | %s | %s | %s | %s |\n" % (r["heading"].replace("|", "\\|"), r["lines"], r["verdict"], r["reason"],
                                          ", ".join("`%s`" % c for c in r["changed"])))


if __name__ == "__main__":
    main()
