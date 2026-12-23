#!/usr/bin/env python3
"""git 워크트리를 지워도 되는지 판정하고 지운다 (macOS · Linux · Windows, 표준 라이브러리만).

보드(scripts/board/board-server.py)와 system-cleanup(scripts/system-cleanup/cleanup.py)이 같이 쓴다. 이유 문구는 여기서만
만들고, 호출자는 결과를 자기 화면·기록 형식으로 옮기기만 한다. system-cleanup 예약 실행은 이 파일의 사본을 cleanup.py 옆에
두고 부르므로 저장소의 다른 파일을 import 하지 않는다.

judge(path, ...) → {"deletable": bool, "reasons": [str], "checks": {이름: {"ok": True|False|None, "reasons": [str], ...}}}
  reasons 는 checks 순서(CHECKS)대로 막은 이유와 병합 판정 근거를 이은 것이다. ok 가 None 이면 보지 않은 조건이다.
  늘 보는 조건   linked(연결된 워크트리) · nested(중첩 clone) · clean(변경) · ignored(다시 만들 수 없는 무시 파일) · merge(병합)
  호출자 옵션    idle(손 뗀 시간) · in_use(쓰는 중 — 조회는 호출자가 하고 사유만 넘긴다)
조회가 실패하면 깨끗함으로 보지 않고 막는다.
"""
import base64
import http.client
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from urllib.parse import quote
from urllib.request import Request, urlopen

CHECKS = ("linked", "nested", "clean", "ignored", "merge", "idle", "in_use")
# 윈도우에서 창 없는 파이썬으로 돌 때 명령마다 콘솔 창이 번쩍이지 않게
NO_WINDOW = {"creationflags": 0x08000000} if platform.system() == "Windows" else {}
HOST_TIMEOUT = 15
# 중첩 clone을 찾으며 볼 폴더 수. 끝없이 도는 것만 막는 값이다 — 큰 프론트 저장소의 node_modules(폴더 수만 개)는 끝까지 봐야
# 병합된 워크트리를 지울 수 있다
NESTED_SCAN_LIMIT = 500000

DEFAULTS = {
    # 다시 만들 수 있는 무시 파일 패턴 추가(정규식, 경로 기준). 여기 맞는 파일은 "로컬 파일"로 치지 않는다
    "regen_extra": [],
    # 브랜치 커밋이 원격에 없어도 squash 머지로 내용이 이미 들어간 원격 브랜치를 찾을 때 볼 이름
    "landed_branch_patterns": [r"^(main|master|develop)$", r"^(release|hotfix)/"],
    "landed_branch_days": 90,
}

# 다시 만들 수 있는 무시 파일 — 이것만 남은 워크트리는 지워도 잃는 게 없다.
# tmp·bin·out·logs·obj 처럼 직접 만든 파일이 들어 있기도 한 흔한 이름은 넣지 않는다(필요하면 설정 regen_extra).
# 캐시는 도구가 만드는 점(.)으로 시작하는 이름만(.cache·.pytest_cache·.eslintcache 등).
# .yarn/cache 는 yarn install 로 다시 받는다(zero-install 저장소는 커밋하므로 무시 파일에 오지 않는다).
REGEN = re.compile(r"(^|/)(node_modules|build|dist|target|\.gradle|\.next|\.nuxt|\.turbo|coverage|"
                   r"\.yarn/(cache|install-state\.gz|unplugged|build-state\.yml)|\.pnp\.(c?js|loader\.mjs)|__pycache__|"
                   r"\.venv|venv|\.DS_Store|\.tsbuild|storybook-static|"
                   r"\.[^/]*cache[^/]*)(/|$)|\.(log|pyc|class|iml|tsbuildinfo)$|"
                   r"(^|/)(__ENV\.js|next-env\.d\.ts)$", re.I)  # react-env·next 가 실행 때 만드는 파일


# ---------- 설정·인증값 ----------

def warn_stderr(msg):
    if sys.stderr is not None:  # pythonw 에서는 None
        sys.stderr.write("경고: " + msg + "\n")


def pattern(patterns, warn=warn_stderr):
    """패턴 목록을 정규식 하나로. 비었거나 전부 잘못됐으면 None — 빈 정규식은 모든 것과 일치하므로 쓰지 않는다."""
    ok = []
    for p in patterns or []:
        if not p:
            continue
        try:
            re.compile(p)
            ok.append(p)
        except (re.error, TypeError) as e:
            warn("잘못된 패턴은 건너뜁니다: %r (%s)" % (p, e))
    return re.compile("|".join("(?:%s)" % p for p in ok)) if ok else None


def settings_from(cfg, warn=warn_stderr):
    """설정 사전에서 판정에 쓰는 값만 꺼내 정규식으로 만든다. 모양이 틀린 값은 기본값으로 본다."""
    days = cfg.get("landed_branch_days")
    lists = {k: cfg.get(k) if isinstance(cfg.get(k), list) else DEFAULTS[k] for k in ("regen_extra", "landed_branch_patterns")}
    return {"regen": pattern(lists["regen_extra"], warn), "landed": pattern(lists["landed_branch_patterns"], warn),
            "landed_days": days if isinstance(days, (int, float)) else DEFAULTS["landed_branch_days"]}


def config_path():
    """system-cleanup 설정 파일. 두 호출자가 같은 파일을 읽게 위치를 여기서만 정한다."""
    data = os.environ.get("HM_DATA_DIR") or os.path.join(os.path.expanduser("~"), ".ai-harness")
    return os.path.join(data, "system-cleanup", "config.json")


def load_settings(warn=warn_stderr):
    cfg = dict(DEFAULTS)
    path = config_path()
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as f:
                cfg.update(json.load(f))
        except (OSError, ValueError, TypeError) as e:
            warn("설정 파일을 읽지 못해 기본값을 씁니다 (%s): %s" % (path, e))
            cfg = dict(DEFAULTS)
    return settings_from(cfg, warn)


def claude_env(key):
    """프로세스 환경 → HARNESS_CLAUDE_SETTINGS(기본 ~/.claude/settings.json)의 env 순서로 값을 찾는다. 없으면 "".
    창 앱·예약 실행은 세션 환경을 물려받지 않는다(#756). 값은 출력하지 않는다."""
    if os.environ.get(key):
        return os.environ[key]
    path = os.environ.get("HARNESS_CLAUDE_SETTINGS") or os.path.expanduser("~/.claude/settings.json")
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return ""
    env = data.get("env") if isinstance(data, dict) else None
    value = env.get(key) if isinstance(env, dict) else None
    return value if isinstance(value, str) else ""


# ---------- git 조회 ----------

def run(args, cwd=None, timeout=120):
    """(종료 코드, 출력, 오류). 명령이 없거나 시간 초과면 종료 코드가 None 이다."""
    try:
        r = subprocess.run(args, cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout,
                           encoding="utf-8", errors="replace", **NO_WINDOW)
        return r.returncode, r.stdout, r.stderr
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        return None, "", str(e)


def git(path, *args):
    """(종료 코드, 출력). --no-optional-locks: status 가 index 를 다시 써 "마지막 사용 시각"을 바꾸지 않게."""
    code, out, _ = run(["git", "--no-optional-locks", "-c", "core.quotePath=false", "-C", path] + list(args))
    return code, out.strip("\n")


def common_root(path):
    """워크트리가 딸린 저장소 경로. 모르면 ""."""
    code, common = git(path, "rev-parse", "--git-common-dir")
    if code != 0 or not common:
        return ""
    common = os.path.normpath(os.path.join(os.path.abspath(path), common))  # 상대 경로로 답하기도 한다
    return os.path.dirname(common) if os.path.basename(common) == ".git" else common


def nested_clone(top):
    """워크트리 안 중첩 저장소를 찾는다 → 막을 이유, 없으면 "". 검사가 끝나지 않아도 막는다."""
    visited, errors = 0, []
    for base, dirs, files in os.walk(top, onerror=errors.append):
        visited += 1
        if visited > NESTED_SCAN_LIMIT:
            return "중첩 clone을 끝까지 확인하지 못해 보존함"
        if base == top:
            dirs[:] = [d for d in dirs if d != ".git"]
        elif ".git" in dirs or ".git" in files:
            return "중첩 clone이 있어 보존함: " + os.path.relpath(os.path.join(base, ".git"), top)
    return "중첩 clone을 확인하지 못해 보존함" if errors else ""


def status(path):
    """(커밋 안 한 변경 줄, 무시된 경로). 조회가 실패하면 (None, None)."""
    # 사용자 설정(status.showUntrackedFiles=no 등)이 새 파일을 숨기면 worktree remove 가 그대로 지운다 — 옵션을 직접 준다.
    # --ignored=matching: 무시 파일만 든 새 폴더를 .yarn/ 처럼 접지 않고 무시 패턴에 맞는 경로(.yarn/cache/)로 보여 준다
    code, out = git(path, "status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none", "--ignored=matching")
    if code != 0:
        return None, None
    lines = [l for l in out.splitlines() if l.strip()]
    return [l for l in lines if not l.startswith("!! ")], [l[3:].strip().strip('"') for l in lines if l.startswith("!! ")]


def precious(ignored, regen_extra=None):
    """무시된 경로 가운데 다시 만들 수 없는 것(.env.local, 로컬 설정, 메모 등). git worktree remove 는 이것도 지운다."""
    return [f for f in ignored if not REGEN.search(f) and not (regen_extra and regen_extra.search(f))]


def idle_seconds(gitdir):
    """마지막 git 작업 뒤 지난 초. 읽을 수 없으면 0(방금 썼음)으로 본다."""
    stamps = []
    for f in ("index", "HEAD", os.path.join("logs", "HEAD")):
        try:
            stamps.append(os.path.getmtime(os.path.join(gitdir, f)))
        except OSError:
            pass
    return max(0, time.time() - max(stamps)) if stamps else 0


# ---------- 병합 판정 ----------

_WRITE_TREE = None


def write_tree_supported(warn=warn_stderr):
    """git merge-tree --write-tree 는 2.38 부터다. 그 전 git 이면 squash 판정을 건너뛰고 한 번만 알린다."""
    global _WRITE_TREE
    if _WRITE_TREE is None:
        m = re.search(r"(\d+)\.(\d+)", run(["git", "--version"])[1])
        _WRITE_TREE = bool(m) and (int(m.group(1)), int(m.group(2))) >= (2, 38)
        if not _WRITE_TREE:
            warn("git 2.38 미만이라 squash 머지 판정을 건너뜁니다 — PR 을 확인할 수 없고 원격에 없는 커밋이 있는 워크트리는 지울 수 없는 것으로 봅니다")
    return _WRITE_TREE


def landed_on(path, branch, settings, warn=warn_stderr):
    """원격에 없는 커밋이 있어도 그 내용이 이미 원격 브랜치에 들어갔는지(squash 머지).
    원격 브랜치에 이 HEAD 를 합쳐 봐서 결과가 원격 브랜치 그대로면 들어간 것이다. 들어간 원격 브랜치 이름, 없으면 ""."""
    if not write_tree_supported(warn):
        return ""
    since = time.time() - settings["landed_days"] * 86400
    refs = []
    for line in git(path, "for-each-ref", "--format=%(refname:short) %(committerdate:unix)", "refs/remotes")[1].splitlines():
        ref, _, t = line.rpartition(" ")
        name = ref.split("/", 1)[1] if "/" in ref else ref
        if not ref or name == "HEAD" or not t.isdigit():
            continue
        if name == branch or (settings["landed"] and settings["landed"].search(name) and int(t) >= since):
            refs.append((name != branch, -int(t), ref))  # 같은 이름 원격 브랜치 먼저, 그다음 최근 것
    for _, _, ref in sorted(refs)[:20]:
        code, tree = git(path, "merge-tree", "--write-tree", ref, "HEAD")
        if code == 0 and tree and tree.split("\n", 1)[0] == git(path, "rev-parse", ref + "^{tree}")[1]:
            return ref
    return ""


class _Unknown(Exception):
    """PR 호스트를 확인할 수 없음. 메시지는 이유 문구에 들어가므로 외부 응답·인증값을 담지 않는다."""


def _rows(value):
    if not isinstance(value, list):
        raise ValueError
    return value


def _github_heads(path, branch):
    gh = shutil.which("gh")
    if not gh:
        raise _Unknown("gh 없음")
    code, out, _ = run([gh, "pr", "list", "--state", "merged", "--head", branch, "--json", "state,headRefName,headRefOid",
                        "--limit", "100"], cwd=path, timeout=HOST_TIMEOUT)
    if code != 0:
        raise _Unknown("gh 조회 실패")
    return [pr["headRefOid"] for pr in _rows(json.loads(out)) if pr["state"] == "MERGED" and pr["headRefName"] == branch]


def _bitbucket_heads(remote, branch):
    user, token = claude_env("ATLASSIAN_USER"), claude_env("BITBUCKET_API_TOKEN")
    if not user or not token:
        raise _Unknown("Bitbucket 인증값 없음")
    match = re.search(r"bitbucket\.org[:/]([^/]+)/([^/?]+?)(?:\.git)?/?$", remote)
    if not match:
        raise _Unknown("원격 주소를 알 수 없음")
    query = quote('source.branch.name="%s"' % branch, safe="")
    url = "https://api.bitbucket.org/2.0/repositories/%s/%s/pullrequests?q=%s&state=MERGED&pagelen=50" % (
        quote(match.group(1), safe=""), quote(match.group(2), safe=""), query)
    auth = base64.b64encode((user + ":" + token).encode("utf-8")).decode("ascii")
    try:
        with urlopen(Request(url, headers={"Authorization": "Basic " + auth, "Accept": "application/json"}),
                     timeout=HOST_TIMEOUT) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except (OSError, http.client.HTTPException):
        raise _Unknown("Bitbucket 조회 실패")
    return [pr["source"]["commit"]["hash"] for pr in _rows(payload["values"])
            if pr["state"] == "MERGED" and pr["source"]["branch"]["name"] == branch]


def pr_state(path, branch, head):
    """PR 호스트에 병합 여부를 묻는다 → (상태, 설명).
    merged: 병합된 PR 이 HEAD 를 포함함 · ahead: 병합된 PR 은 있지만 HEAD 에 그 PR 에 없는 커밋이 있음 ·
    unmerged: 조회는 됐고 병합된 PR 이 없음 · unknown: 확인할 수 없음(설명이 까닭)"""
    if not branch:
        return "unknown", "브랜치 없음(detached)"
    code, remote = git(path, "config", "--get", "remote.origin.url")
    if code not in (0, 1):  # 1 은 origin 이 없음
        return "unknown", "원격 주소 조회 실패"
    try:
        heads = _bitbucket_heads(remote, branch) if "bitbucket.org" in remote else _github_heads(path, branch)
        if not all(re.match(r"^[0-9a-f]{7,64}$", h) for h in heads):
            raise ValueError
    except _Unknown as e:
        return "unknown", str(e)
    except (ValueError, KeyError, TypeError):
        return "unknown", "응답 형식을 알 수 없음"
    if not heads:
        return "unmerged", ""
    if any(head.startswith(h) for h in heads):  # Bitbucket 은 해시를 줄여 준다
        return "merged", ""
    missing = False
    for h in heads:
        # 0 포함 · 1 포함 안 함 · 그 밖은 PR head 커밋이 로컬에 없거나 조회 실패
        code = git(path, "merge-base", "--is-ancestor", head, h)[0]
        if code == 0:
            return "merged", ""
        missing = missing or code != 1
    return ("unknown", "PR 커밋이 로컬에 없음") if missing else ("ahead", "")


def _unpushed(path):
    code, out = git(path, "rev-list", "--count", "HEAD", "--not", "--remotes")
    return int(out) if code == 0 and out.isdigit() else None


def _git_estimate(path, branch, settings, warn, squash=True):
    """원격에 없는 커밋 수와 squash 판정."""
    n = _unpushed(path)
    if n is None:
        return {"ok": False, "reasons": ["원격 비교 실패"], "unpushed": None, "landed": ""}
    if n == 0:
        return {"ok": True, "reasons": ["커밋이 모두 원격에 있음"], "unpushed": 0, "landed": ""}
    landed = landed_on(path, branch, settings, warn) if squash else ""
    if landed:
        return {"ok": True, "reasons": ["커밋 %d개는 squash로 %s에 들어감" % (n, landed)], "unpushed": n, "landed": landed}
    return {"ok": False, "unpushed": n, "landed": "", "reasons": [
        "원격에 없는 커밋 %d개" % n + ("" if branch else " — 브랜치 없음(detached), 지우면 커밋이 사라짐")]}


def _merge_check(path, branch, head, settings, warn):
    state, why = pr_state(path, branch, head)
    base = {"pr": state, "by": "pr", "unpushed": None, "landed": "", "basis": []}
    if state == "merged":
        return dict(base, ok=True, reasons=["PR 병합 확인"], basis=["PR 병합 확인"])
    if state == "ahead":
        return dict(base, ok=False, reasons=["병합된 PR에 없는 커밋이 있음"])
    if state == "unmerged":
        n = _unpushed(path)
        return dict(base, ok=False, unpushed=n, reasons=["PR이 병합되지 않음"] + (["원격에 없는 커밋 %d개" % n] if n else []))
    guess = _git_estimate(path, branch, settings, warn)
    note = "PR을 확인할 수 없어 git으로 추정함(%s)" % why
    basis = [note] + (guess["reasons"] if guess["ok"] else [])
    return dict(base, **dict(guess, by="git", basis=basis, reasons=basis if guess["ok"] else guess["reasons"] + basis))


# ---------- 판정 ----------

def judge(path, idle_hours=0, in_use="", settings=None, warn=warn_stderr):
    """워크트리 하나를 판정한다. 모듈 설명의 결과 형식을 돌려준다.
    in_use: 쓰는 중이거나 확인하지 못한 사유 문자열. 조회가 비싸면 워크트리 경로를 받는 함수로 넘긴다 — 공통 로컬 조건을
    모두 넘었을 때만 부른다.
    checks["linked"] 에 path(워크트리 맨 위)·branch(detached 면 "")·head 가 있다."""
    checks = {name: {"ok": None, "reasons": []} for name in CHECKS}

    def put(name, reason, **extra):
        checks[name] = dict({"ok": not reason, "reasons": [reason] if reason else []}, **extra)

    def result():
        return {"deletable": all(c["ok"] for c in checks.values()),
                "reasons": [r for name in CHECKS for r in checks[name]["reasons"]], "checks": checks}

    where = {"path": path or "", "branch": "", "head": ""}
    if not path or not os.path.isdir(path):
        put("linked", "폴더가 이미 없음", **where)
        return result()
    code, out = git(path, "rev-parse", "--show-toplevel", "--absolute-git-dir", "--git-common-dir", "HEAD")
    found = out.split("\n")
    if code != 0 or len(found) != 4:
        put("linked", "git 저장소가 아니거나 git 정보를 확인하지 못함", **where)
        return result()
    top, gitdir, common, head = found
    main = os.path.realpath(gitdir) == os.path.realpath(os.path.join(path, common))  # common 은 path 기준 상대 경로일 수 있다
    path = top
    code, branch = git(path, "symbolic-ref", "--quiet", "--short", "HEAD")  # 1 은 detached
    where = {"path": path, "branch": branch if code == 0 else "", "head": head}
    if code not in (0, 1):
        put("linked", "브랜치 조회 실패", **where)
        return result()
    if main:
        put("linked", "worktree가 아니라 원본 저장소라 지우지 않음", **where)
        return result()
    put("linked", "", **where)

    settings = settings or load_settings(warn)
    put("nested", nested_clone(path))
    lines, ignored = status(path)
    put("clean", "git 상태 조회 실패" if lines is None else "커밋 안 한 변경 %d개" % len(lines) if lines else "", lines=lines or [])
    if ignored is not None:
        files = precious(ignored, settings["regen"])
        more = " 외 %d개" % (len(files) - 3) if len(files) > 3 else ""
        put("ignored", "무시된 로컬 파일 " + ", ".join(files[:3]) + more if files else "", files=files)
    if all(checks[name]["ok"] for name in ("nested", "clean", "ignored")):
        checks["merge"] = _merge_check(path, where["branch"], head, settings, warn)
        put("in_use", in_use(path) if callable(in_use) else in_use)
    else:
        # 이미 막혔으니 PR 은 묻지 않는다. 그래도 지우면 사라질 커밋은 알린다
        guess = _git_estimate(path, where["branch"], settings, warn, squash=not lines)
        checks["merge"] = dict(guess, ok=False if not guess["ok"] else None, reasons=[] if guess["ok"] else guess["reasons"],
                               pr="", by="", basis=[])
        if not callable(in_use):
            put("in_use", in_use)
    idle = idle_seconds(gitdir)
    put("idle", "손댄 지 %.0f시간(%g시간 필요)" % (idle / 3600, idle_hours) if idle < idle_hours * 3600 else "", seconds=idle)
    return result()


def blockers(result):
    """막은 이유만 순서대로. 병합 판정 근거는 basis 로 따로 본다."""
    out = []
    for name in CHECKS:
        check = result["checks"][name]
        if check["ok"] is False:
            out += [r for r in check["reasons"] if r not in check.get("basis", [])]
    return out


def basis(result):
    """무엇으로 병합을 판정했는지. 판정하지 않았으면 빈 목록."""
    return list(result["checks"]["merge"].get("basis", []))


# ---------- 삭제 ----------

def orca_executable():
    """Orca CLI. 리눅스의 orca 는 화면 읽기 프로그램이라 쓰지 않는다(scripts/board/session_state.py 와 같은 규칙)."""
    if os.environ.get("ORCA_CLI_COMMAND"):
        return os.environ["ORCA_CLI_COMMAND"]
    if os.environ.get("ORCA_DEV_REPO_ROOT") and shutil.which("orca-dev"):
        return shutil.which("orca-dev")
    return shutil.which("orca-ide" if sys.platform.startswith("linux") else "orca")


def remove(path, branch="", delete_branch=False, orca=None):
    """판정을 마친 워크트리를 지운다 → {"ok", "by": "orca"|"git", "error", "branch_kept"}. 강제 옵션은 쓰지 않는다.
    Orca CLI 가 있으면 먼저 부르고, Orca 가 모르거나 실패하면 git worktree remove 로 넘어간다.
    branch_kept: delete_branch 인데 git 이 삭제를 거부해 남긴 로컬 브랜치 이름."""
    done = {"ok": True, "by": "git", "error": "", "branch_kept": ""}
    repo = common_root(path) if os.path.isdir(path) else ""
    if not repo:
        return dict(done, ok=False, error="저장소 경로를 확인할 수 없음")
    if orca:
        args = [orca, "worktree", "rm"] + (["--delete-branch"] if delete_branch else [])
        code, out, _ = run(args + ["--worktree", "path:" + path, "--json"], timeout=60)
        try:
            answer = json.loads(out or "{}")
        except ValueError:
            answer = None
        if code == 0 and isinstance(answer, dict) and answer.get("ok"):
            return dict(done, by="orca")
    if os.path.isdir(path):  # Orca 가 실패라고 답했어도 폴더는 지웠을 수 있다
        # node_modules 가 크면 오래 걸린다. 도중에 끊으면 반쯤 지운 폴더가 남는다
        code, out, err = run(["git", "-C", repo, "worktree", "remove", path], timeout=600)
        if code != 0:
            return dict(done, ok=False, error=(err or out).strip()[-240:] or "git worktree remove 실패")
    if delete_branch and branch and run(["git", "-C", repo, "branch", "-d", branch], timeout=30)[0] != 0:
        return dict(done, branch_kept=branch)
    return done
