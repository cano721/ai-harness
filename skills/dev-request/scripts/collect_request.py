"""이슈 키로 개발 요청 재료(정책 절·화면·미정 표식·테스트케이스)를 모은다(dev-request 스킬 번들 스크립트, #1225).

    python3 -I collect_request.py --issue <KEY> (--product <path> | --code-repo <repo>) [--policy-glob G]...
        [--policy-mode location|full] [--testcase-glob G]... [--ref <branch>] [--format md|json]

- 이슈 키는 형식을 검증하지 않고 문자열 그대로 찾는다(앞뒤가 영문자·숫자로 이어지는 경우만 뺀다).
- 정책 glob은 --policy-glob > manifest(--code-repo면 `product-repo`의 policy_glob, 아니면 `product`의 policy_glob) >
  `harness-manifest.sh classify`가 policy로 판정한 `*.md`(manifest가 없으면 모든 `*.md`) 순서로 정한다. 테스트케이스 파일은 정책에서 뺀다.
- --code-repo면 `harness-manifest.sh product-repo --root <repo>`의 path·policy_glob·branch로 기획 저장소를 정한다. 링크된 worktree도
  메인 worktree 기준으로 찾으므로 cwd에 기대지 않는다. branch가 same-as-code면 코드 저장소의 현재 브랜치가 기획 저장소에 있을 때만
  그 브랜치를 읽고, 없으면 작업 트리를 읽는다.
- --policy-mode location(기본)은 경로 § heading과 줄 범위만, full은 절 원문까지 낸다. 기획·코드 저장소는 읽기만 한다.
"""
import argparse
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DEFAULT_TESTCASE_GLOBS = ["**/testcase*/**", "**/test-case*/**", "**/*testcase*", "**/*.feature"]
MARKERS = ["미정", "TBD", "TODO", "확인 필요", "결정 필요"]
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$")
FIGMA = re.compile(r"https?://(?:[\w-]+\.)?figma\.com/[^\s)\]>\"']+")
IMAGE = re.compile(r"!\[[^\]]*\]\(\s*<?([^)\s>]+)>?[^)]*\)|<img\s[^>]*src=[\"']([^\"']+)[\"']", re.I)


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


def manifest(cmd, root, *extra):
    """(exit code, 출력 줄, stderr). 스크립트가 없으면 (127, [], '')."""
    script = os.environ.get("HM_PLANNING_MANIFEST") or os.path.join(ROOT, "scripts", "harness-manifest.sh")
    if not os.path.isfile(script):
        return 127, [], ""
    r = run(["bash", script, cmd, "--root", root, *extra], timeout=30)
    return (r.returncode, [ln for ln in r.stdout.decode("utf-8", "replace").splitlines() if ln],
            r.stderr.decode("utf-8", "replace").strip())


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


def sections(lines):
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
                heads.append((m.group(2), n))
    out = []
    if heads and heads[0][1] > 1:
        out.append(("", 1, heads[0][1] - 1))
    elif not heads and lines:
        out.append(("", 1, len(lines)))
    for i, (title, start) in enumerate(heads):
        out.append((title, start, heads[i + 1][1] - 1 if i + 1 < len(heads) else len(lines)))
    return out


def resolve_product(a):
    """(기획 저장소 경로, 표시 이름, 출처, manifest policy_glob, ref)."""
    if a.product:
        if not os.path.isdir(a.product):
            fail("planning repository not found: %s" % a.product)
        globs = []
        rc, lines, _ = manifest("product", a.product)
        if rc == 0:
            globs = [ln.split("\t", 1)[1] for ln in lines if ln.startswith("policy_glob\t")]
        return a.product, a.product, "--product", globs, a.ref or ""
    if not os.path.isdir(a.code_repo):
        fail("code repository not found: %s" % a.code_repo)
    rc, lines, err = manifest("product-repo", a.code_repo)
    if rc != 0:
        fail("harness-manifest.sh product-repo failed: %s" % (err or rc), 1)
    if len(lines) < 2:
        fail("no product_repo link in the code repository's manifest; pass --product instead", 1)
    path, glob_ = lines[0], lines[1]
    branch = lines[2] if len(lines) > 2 else "same-as-code"
    product = path if os.path.isabs(path) else os.path.join(a.code_repo, path)
    if err or not os.path.isdir(product):
        fail("planning repository is not on this machine: %s%s" % (path, (" (%s)" % err) if err else ""), 1)
    ref = a.ref or ""
    if not ref:
        if branch != "same-as-code":
            ref = branch
        else:
            cur = run(["git", "-C", a.code_repo, "rev-parse", "--abbrev-ref", "HEAD"]).stdout.decode().strip()
            if cur and cur != "HEAD" and run(["git", "-C", product, "rev-parse", "--verify", "--quiet",
                                              "refs/heads/%s" % cur]).returncode == 0:
                ref = cur
    return product, path, "product-repo", [glob_], ref


def main():
    ap = argparse.ArgumentParser(description="Collect dev-request material for an issue key (read-only).")
    ap.add_argument("--issue", required=True)
    g = ap.add_mutually_exclusive_group(required=True)
    g.add_argument("--product", help="planning repository root")
    g.add_argument("--code-repo", help="code repository whose manifest links the planning repository")
    ap.add_argument("--policy-glob", action="append", default=[])
    ap.add_argument("--policy-mode", choices=["location", "full"], default="location")
    ap.add_argument("--testcase-glob", action="append", default=[])
    ap.add_argument("--ref", help="read this branch of the planning repository instead of the working tree")
    ap.add_argument("--format", choices=["md", "json"], default="md")
    a = ap.parse_args()
    if not a.issue.strip():
        fail("--issue must not be empty")

    product, label, source, manifest_globs, ref = resolve_product(a)
    files = list_files(product, ref)
    tc_globs = a.testcase_glob or DEFAULT_TESTCASE_GLOBS
    tc_res = [glob_re(x) for x in tc_globs]
    testcase_files = [f for f in files if any(r.match(f) for r in tc_res)]
    tc_set = set(testcase_files)
    if a.policy_glob:
        globs, glob_source = a.policy_glob, "--policy-glob"
    elif manifest_globs:
        globs, glob_source = manifest_globs, "manifest %s policy_glob" % ("product_repo" if a.code_repo else "product")
    else:
        globs, glob_source = [], "classify"
    md_files = [f for f in files if f.endswith(".md") and f not in tc_set]
    if globs:
        res = [glob_re(x) for x in globs]
        policies = [f for f in md_files if any(r.match(f) for r in res)]
    else:
        rc, _, _ = manifest("kind", product)
        if rc != 0:
            policies, glob_source = md_files, "classify (no manifest: every *.md)"
        else:
            policies = [f for f in md_files if manifest("classify", product, "--path", f)[1] == ["policy"]]

    key = re.compile(r"(?<![A-Za-z0-9])%s(?![A-Za-z0-9])" % re.escape(a.issue))
    found_sections, screens, undecided, cases = [], [], [], []
    for path in policies:
        lines = read_text(product, ref, path).splitlines()
        for title, start, end in sections(lines):
            body = lines[start - 1:end]
            if not any(key.search(x) for x in body):
                continue
            sec = {"path": path, "heading": title, "lines": "L%d-L%d" % (start, end)}
            if a.policy_mode == "full":
                sec["text"] = "\n".join(body).rstrip("\n")
            found_sections.append(sec)
            for n, line in enumerate(body, start):
                src = "%s:%d" % (path, n)
                for m in FIGMA.finditer(line):
                    screens.append({"source": src, "kind": "figma", "ref": m.group(0)})
                for m in IMAGE.finditer(line):
                    screens.append({"source": src, "kind": "image", "ref": m.group(1) or m.group(2)})
                if any(mk in line for mk in MARKERS):
                    undecided.append({"source": src, "text": line.strip()})
    for path in testcase_files:
        for n, line in enumerate(read_text(product, ref, path).splitlines(), 1):
            if key.search(line):
                cases.append({"source": "%s:%d" % (path, n), "text": line.strip()})

    result = {"issue": a.issue, "product": label, "product_source": source, "ref": ref,
              "policy_glob": globs, "policy_glob_source": glob_source, "policy_mode": a.policy_mode,
              "testcase_glob": tc_globs, "policy_sections": found_sections, "screens": screens,
              "undecided": undecided, "testcases": cases}
    if a.format == "json":
        sys.stdout.write(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2) + "\n")
        return
    w = sys.stdout.write
    w("# Dev request material — %s\n\n" % a.issue)
    w("Planning repository: `%s` (source: %s), read from: %s\n" % (label, source, "branch `%s`" % ref if ref else "working tree"))
    w("Policy pattern: %s (source: %s)\nPolicy mode: %s\n" % (", ".join("`%s`" % x for x in globs) or "-", glob_source, a.policy_mode))
    w("\n## Policy sections\n\n")
    if not found_sections:
        w("- (none)\n")
    for s in found_sections:
        w("- `%s` § %s (%s)\n" % (s["path"], s["heading"] or "(document head)", s["lines"]))
        if "text" in s:
            fence = "`" * max(3, max((len(x) for x in re.findall(r"`+", s["text"])), default=0) + 1)
            w("\n%stext\n%s\n%s\n\n" % (fence, s["text"], fence))
    for title, rows, fmt in (("Screens", screens, lambda r: "%s %s" % (r["kind"], r["ref"])),
                             ("Undecided", undecided, lambda r: r["text"]),
                             ("Test cases", cases, lambda r: r["text"])):
        w("\n## %s\n\n" % title)
        if not rows:
            w("- (none)\n")
        for r in rows:
            w("- `%s` %s\n" % (r["source"], fmt(r)))


if __name__ == "__main__":
    main()
