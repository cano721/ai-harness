#!/usr/bin/env bash
# 영역 테스트 파일(tests/<영역>.sh)이 source하는 공용 준비·단언 함수. 단독 실행하지 않는다.
# 영역 파일 하나가 독립 프로세스로 돌고, 파일마다 자기 $TEST_TMP를 만들고 지운다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다
set -euo pipefail

# 호스트 자동화·개인 설정 env를 비운다(#805). 무인 러너(issue-auto·harvest·sync·autofix·auto-merge·workflow-driver)는
# 재귀·무인 표시(HM_HARVEST_RUNNING·HM_INTERNAL_SESSION·AI_HARNESS_HEADLESS)와 ~/.ai-harness/config에서 읽은
# 개인 설정(HM_APPROVAL·HM_DELIVERY_LEVEL_REPOS·HM_AUTOFIX_REPOS·HM_*_AUTO_MERGE 등)을 export한 채 검사를 돌린다.
# 이름별 목록은 새 키가 생길 때마다 새므로 접두사 전체를 비워 결과를 사람 실행과 같게 한다.
# HM_TEST_*는 run.sh가 넘기는 실행 값이라 남긴다. 아래에서 export하는 테스트 기본값과 블록이 명령 앞에 넣는 값은
# 이 뒤라 그대로 쓰인다. 이 값이 필요한 블록은 직접 넣는다.
for _hm_var in $(compgen -e); do
  case "$_hm_var" in HM_TEST_*) ;; HM_*|AI_HARNESS_*) unset "$_hm_var" ;; esac
done
unset _hm_var

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ai-harness-tests.XXXXXX")"
TESTS=0
# bash 3.2 supports indexed arrays; keep process IDs registered by background tests.
TEST_TRACKED_PIDS=("")
TEST_TRACKED_PGIDS=("")
# Non-interactive Bash otherwise puts background jobs in this test shell's process group,
# where killing the group would also kill the test runner. Monitor mode isolates each job.
set -m
# bash 3.2 can leave $? at 0 inside the EXIT trap after a `set -u` abort, so the run
# only counts as passed when it reached the final line.
TESTS_FINISHED=0

# $TEST_TMP 아래 모든 보드 서버(*/board/server.json)와 상주 호스트(*/board/host/host.json)를 끈다(#1045).
# 호스트는 별도 세션(start_new_session)이고 명령줄에 $TEST_TMP가 없어 pkill -f로 잡히지 않는다.
# 영역 셸의 cleanup과 영역 셸 밖 감시자(start_test_guardian)가 함께 쓴다 — 감시자는 declare -f로 이 함수를 옮겨 간다.
reap_test_boards() {
  local conf pid hosts="" sessions="" alive
  [[ -d "$TEST_TMP" ]] || return 0
  while IFS= read -r conf; do
    pid="$(jq -r '.pid // empty' "$conf" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    if [[ "$conf" == */host/host.json ]]; then
      hosts="$hosts $pid"
      # 호스트가 쥔 세션(가짜 claude)도 각자 세션이라 호스트가 KILL되면 남는다 — 끄기 전에 기록을 읽어 둔다
      sessions="$sessions $(jq -r '.[]? | .pid? // empty' "${conf%/host/host.json}/residents.json" 2>/dev/null | tr '\n' ' ' || true)"
    fi
    kill "$pid" 2>/dev/null || true
  done < <(find "$TEST_TMP" \( -path '*/board/server.json' -o -path '*/board/host/host.json' \) -type f 2>/dev/null)
  [[ -n "$hosts" ]] || return 0
  # 상주 세션 호스트는 SIGTERM 뒤 세션을 닫으며 기록을 쓴다 — 끝난 뒤 지워야 폴더가 다시 생기지 않는다
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
    alive=0
    for pid in $hosts; do kill -0 "$pid" 2>/dev/null && alive=1; done
    [[ "$alive" == 1 ]] || break
    sleep 0.1
  done
  for pid in $hosts; do kill -KILL "$pid" 2>/dev/null || true; done
  for pid in $sessions; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    kill -0 "$pid" 2>/dev/null || continue
    kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  done
}

# 영역 셸이 KILL되면 EXIT trap이 돌지 않는다(watchdog의 그룹 TERM→KILL, timeout의 KILL). 영역 셸($$)이 사라지면
# reap_test_boards·pkill -f "$TEST_TMP"·$TEST_TMP 삭제를 대신하는 감시자를 띄운다(#1045).
# - set -m 뒤 이중 fork: 바깥 서브셸이 자기 프로세스 그룹을 가져 영역 셸 그룹 KILL에 같이 죽지 않고,
#   job 표에 남지 않아 인자 없는 wait를 쓰는 영역이 멈추지 않는다.
# - 명령줄에 $TEST_TMP가 있어 정상 종료 때 cleanup의 pkill -f "$TEST_TMP"로 같이 끝난다.
start_test_guardian() {
  case "$TEST_TMP" in */ai-harness-tests.*) ;; *) return 0 ;; esac
  # shellcheck disable=SC2016  # 본문은 감시자 bash가 펼친다
  local guardian_src='TEST_TMP="$2"
while kill -0 "$1" 2>/dev/null; do sleep 0.3; done
[ -d "$TEST_TMP" ] || exit 0
trap "" TERM
reap_test_boards
pkill -f "$TEST_TMP" 2>/dev/null
find "$TEST_TMP" -depth -delete 2>/dev/null
exit 0'
  ( bash -c "$(declare -f reap_test_boards)
$guardian_src" ai-harness-test-guardian "$$" "$TEST_TMP" </dev/null >/dev/null 2>&1 & )
}

cleanup() {
  # 보드 테스트가 중간에 실패해도 띄운 서버를 남기지 않는다.
  reap_test_boards
  # 등록 프로세스와 영역 셸의 백그라운드 job을 직접 종료한다. Monitor mode가 job별
  # process group을 만들기 때문에 jobs에서 얻은 PID로 손자까지 포함해 끌 수 있다.
  # 일부 서버 테스트는 track_test_process를 호출하지 않으므로 jobs도 수집한다.
  local tracked_pid tracked_pgid job_pid
  for job_pid in $(jobs -pr); do
    if [[ "$job_pid" =~ ^[0-9]+$ ]]; then
      TEST_TRACKED_PIDS+=("$job_pid")
      TEST_TRACKED_PGIDS+=("$job_pid")
    fi
  done
  for tracked_pgid in "${TEST_TRACKED_PGIDS[@]}"; do
    [[ "$tracked_pgid" =~ ^[0-9]+$ ]] && kill -TERM -- "-$tracked_pgid" 2>/dev/null || true
  done
  for tracked_pid in "${TEST_TRACKED_PIDS[@]}"; do
    [[ "$tracked_pid" =~ ^[0-9]+$ ]] && kill -TERM "$tracked_pid" 2>/dev/null || true
  done
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    local tracked_alive=0
    for tracked_pid in "${TEST_TRACKED_PIDS[@]}"; do
      if [[ "$tracked_pid" =~ ^[0-9]+$ ]] && kill -0 "$tracked_pid" 2>/dev/null; then tracked_alive=1; fi
    done
    [[ "$tracked_alive" == 1 ]] || break
    sleep 0.1
  done
  for tracked_pid in "${TEST_TRACKED_PIDS[@]}"; do
    [[ "$tracked_pid" =~ ^[0-9]+$ ]] && kill -KILL "$tracked_pid" 2>/dev/null || true
  done
  for tracked_pgid in "${TEST_TRACKED_PGIDS[@]}"; do
    [[ "$tracked_pgid" =~ ^[0-9]+$ ]] && kill -KILL -- "-$tracked_pgid" 2>/dev/null || true
  done
  # 테스트가 띄우고 놓친 서버(landing-board-server 등)는 인자에 $TEST_TMP가 들어 있다 — 폴더를 지우기 전에 모두 끈다.
  case "$TEST_TMP" in */ai-harness-tests.*) pkill -f "$TEST_TMP" 2>/dev/null || true ;; esac
  case "$TEST_TMP" in
    */ai-harness-tests.*) find "$TEST_TMP" -depth -delete 2>/dev/null || true ;;
    *) printf 'unexpected test temp path, preserving: %s\n' "$TEST_TMP" >&2 ;;
  esac
  if [ "$TESTS_FINISHED" != 1 ]; then
    printf 'tests aborted before the end (after %d passing groups)\n' "$TESTS" >&2
    exit 1
  fi
}
trap cleanup EXIT
start_test_guardian

track_test_process() { # pid [pgid] — cleanup에서 직접 종료한다.
  local pid="$1" pgid="${2:-}"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 2
  TEST_TRACKED_PIDS+=("$pid")
  if [[ -n "$pgid" ]]; then
    [[ "$pgid" =~ ^[0-9]+$ ]] || return 2
    TEST_TRACKED_PGIDS+=("$pgid")
  fi
}

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

finish_tests() {
  printf '1..%d\n' "$TESTS"
  TESTS_FINISHED=1
}

pass() {
  TESTS=$((TESTS + 1))
  printf 'ok %d - %s\n' "$TESTS" "$1"
}

# 교정은 LLM 정리(digest)의 correction finding으로만 센다. 이벤트 파일 옆 digests/에 n건을 둔다.
seed_correction_digest() { # data_dir event_file n
  mkdir -p "$1/digests"
  local base="${2##*/}"
  jq -cn --argjson n "$3" '{v:2, findings:[range($n) | {category:"correction", summary:"교정", evidence:"아니 그거 말고", harness_fix:"규칙", confidence:"high"}]}' \
    >"$1/digests/${base%.jsonl}.json"
}

assert_eq() {
  local expected="$1" actual="$2" message="$3"
  [[ "$actual" == "$expected" ]] || fail "$message (expected=$expected actual=$actual)"
}

assert_contains() {
  local haystack="$1" needle="$2" message="$3"
  [[ "$haystack" == *"$needle"* ]] || fail "$message (missing: $needle)"
}

assert_file() {
  [[ -f "$1" ]] || fail "missing file: $1"
}

assert_not_file() {
  [[ ! -f "$1" ]] || fail "unexpected file: $1"
}

# macOS 기본 /usr/bin/git·/usr/bin/python3은 xcrun으로 실제 도구를 띄우는 껍데기라 호출마다 프로세스가 하나 더 들고
# 느리다(#569·#614). 영역 프로세스와 그 아래 러너·보드·가짜 CLI가 모두 실제 도구를 부르게 PATH 앞에 링크를 둔다.
# 링크로 부른 git은 내장 exec-path를 링크 위치로 잡으므로 GIT_EXEC_PATH로 실제 git-core를 알려 준다.
if [[ "${OSTYPE:-}" == darwin* && "$(command -v git)" == /usr/bin/git ]]; then
  TEST_REAL_GIT="$(xcrun -f git 2>/dev/null || true)"
  if [[ -n "$TEST_REAL_GIT" && "$TEST_REAL_GIT" != /usr/bin/git && -x "$TEST_REAL_GIT" && -d "${TEST_REAL_GIT%/bin/git}/libexec/git-core" ]]; then
    mkdir -p "$TEST_TMP/real-bin"
    ln -s "$TEST_REAL_GIT" "$TEST_TMP/real-bin/git"
    export GIT_EXEC_PATH="${TEST_REAL_GIT%/bin/git}/libexec/git-core"
    if [[ "$(command -v python3)" == /usr/bin/python3 && -x "${TEST_REAL_GIT%/git}/python3" ]]; then
      ln -s "${TEST_REAL_GIT%/git}/python3" "$TEST_TMP/real-bin/python3"
    fi
    export PATH="$TEST_TMP/real-bin:$PATH"
  fi
fi

# exec 수 계측(#1063, tests/exec-count.py): HM_TEST_EXEC_LOG가 있으면 자주 쓰는 외부 명령을 기록용 shim으로 감싸 실행마다 이름을 남긴다.
if [[ -n "${HM_TEST_EXEC_LOG:-}" ]]; then
  mkdir -p "$TEST_TMP/exec-shim"
  for _ec in jq git sed awk grep date cat mktemp python3 sort tr wc head tail cut find rm mv cp mkdir ls basename dirname env \
    bash sh sleep uname tee xargs stat touch chmod ln readlink shasum perl curl ps kill pgrep gh nohup getconf sysctl od paste comm diff; do
    _er="$(command -v "$_ec" 2>/dev/null || true)"
    [[ "$_er" == /* ]] || continue
    if [[ -n "${HM_TEST_EXEC_CALLER:-}" ]]; then # 진단: 부모 명령(앞 두 낱말)까지 남긴다 — ps가 한 번 더 떠 느리다
      # shellcheck disable=SC2016  # shim 본문의 $(...)·$PPID는 shim이 실행될 때 펼친다
      printf '#!/bin/bash\nread -r _a _b _ <<<"$(/bin/ps -o args= -p $PPID)"\nprintf "%%s\\t%%s %%s\\n" %q "${_a##*/}" "${_b##*/}" >>%q\nexec %q "$@"\n' \
        "$_ec" "$HM_TEST_EXEC_LOG" "$_er" >"$TEST_TMP/exec-shim/$_ec"
    else
      printf '#!/bin/bash\nprintf "%%s\\n" %q >>%q\nexec %q "$@"\n' "$_ec" "$HM_TEST_EXEC_LOG" "$_er" >"$TEST_TMP/exec-shim/$_ec"
    fi
    chmod +x "$TEST_TMP/exec-shim/$_ec"
  done
  unset _ec _er
  export PATH="$TEST_TMP/exec-shim:$PATH"
fi

CLAUDE_FIXTURE="$ROOT/tests/fixtures/claude/aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl"
CODEX_FIXTURE="$ROOT/tests/fixtures/codex/rollout-2026-07-29T12-00-00-bbbbbbbb-1111-2222-3333-cccccccccccc.jsonl"
CODEX_FILE_SID="2026-07-29T12-00-00-bbbbbbbb-1111-2222-3333-cccccccccccc"
CODEX_SESSION_ID="bbbbbbbb-1111-2222-3333-cccccccccccc"

# stable project ID: origin과 삭제된 worktree 경로 fallback. 저장소는 쓰는 영역만 make_project_repo로 만든다(#614).
PROJECT_REPO="$TEST_TMP/repos/service"
PROJECT_WORKTREE="$TEST_TMP/worktrees/service-NMRS-999"
HARNESS_METRICS_DIR="$TEST_TMP/lib-data"
export HARNESS_METRICS_DIR
# SessionStart가 실제 ~/.claude 전체를 백그라운드 backfill하지 않게 기본 비활성화. 전용 테스트만 켠다.
export HM_BACKFILL_INTERVAL_HOURS=0
export HM_AUTO_WORKTREE_DIR="$TEST_TMP/auto-worktrees"
# 셋업 안내는 전용 테스트만 켠다. 전역 스킬 폴더는 실제 홈을 건드리지 않게 격리한다.
export HM_SETUP_HINT=0
# 도입 효과 안내도 전용 테스트만 켠다.
export HM_IMPACT_HINT=0
export HM_CLAUDE_SKILLS_DIR="$TEST_TMP/global-skills/claude" HM_CODEX_SKILLS_DIR="$TEST_TMP/global-skills/codex"
export HARNESS_CLAUDE_JSON="$TEST_TMP/claude.json"  # 보드 새 세션 저장소 후보가 실제 ~/.claude.json을 읽지 않게
# 창 앱(Harness Board.app)을 실제 ~/Applications에 만들거나 다시 만들지 않게(#686). run.sh는 실행별 값을 준다.
export BOARD_LAUNCHER_DIR="${BOARD_LAUNCHER_DIR:-$TEST_TMP/launcher-apps}"
# shellcheck source=scripts/lib.sh
source "$ROOT/scripts/lib.sh"

make_repo() { # dir [origin] — 빈 커밋 하나와 user 설정(test@example.com)을 가진 저장소
  local dir="$1" origin="${2:-}"
  git init -q "$dir"
  # git config user.*·remote add와 같은 내용을 프로세스 없이 쓴다. 설정 파일에서 따옴표가 필요한 주소만 git에 맡긴다.
  printf '[user]\n\temail = test@example.com\n\tname = test\n' >>"$dir/.git/config"
  case "$origin" in
    "") ;;
    *[\"\\\;\#]*) git -C "$dir" remote add origin "$origin" ;;
    *) printf '[remote "origin"]\n\turl = %s\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n' "$origin" >>"$dir/.git/config" ;;
  esac
  git -C "$dir" commit -q --allow-empty -m init
}

# shellcheck source=tests/lib-repo-template.sh
source "$ROOT/tests/lib-repo-template.sh"
# 기준 저장소 템플릿(빈 커밋 init·user t@t)을 dst로 복사한다 — git init·commit 두 번 대신 복사 한 번(#614).
# run.sh가 만든 실행 캐시 HM_TEST_REPO_TEMPLATE를 먼저 쓰고, 없거나 무효하면 처음 쓸 때 $TEST_TMP/repo-template에 한 번 만든다.
# dst가 이미 있는 디렉토리(미리 넣어 둔 미추적 파일)면 그 안에 템플릿 내용을 넣는다 — cp -R이 하위 디렉토리로 복사하지 않게.
TEST_REPO_TEMPLATE=""
copy_repo_template() { # dst
  if [[ -z "$TEST_REPO_TEMPLATE" ]]; then
    if [[ -n "${HM_TEST_REPO_TEMPLATE:-}" && -d "$HM_TEST_REPO_TEMPLATE/.git" ]]; then
      TEST_REPO_TEMPLATE="$HM_TEST_REPO_TEMPLATE"
    else
      ensure_repo_template "$TEST_TMP/repo-template"
      TEST_REPO_TEMPLATE="$TEST_TMP/repo-template"
    fi
  fi
  if [[ -d "$1" ]]; then
    cp -R "$TEST_REPO_TEMPLATE/." "$1"
  else
    cp -R "$TEST_REPO_TEMPLATE" "$1"
  fi
}

make_project_repo() { # PROJECT_REPO(origin acme/service)와 그 링크된 worktree PROJECT_WORKTREE를 만든다
  make_repo "$PROJECT_REPO" git@github.com:acme/service.git
  git -C "$PROJECT_REPO" worktree add -q -b test-worktree "$PROJECT_WORKTREE"
}

# 테스트 서버 포트는 커널이 bind 0으로 고른 빈 포트를 쓴다 (병렬·동시 세션 충돌 방지)
free_port() { python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }

# 여러 영역이 같이 읽는 고정 값
HARNESS_INIT_CONTENT="$(<"$ROOT/skills/harness-init/SKILL.md")"
# shellcheck disable=SC2016  # hook JSON의 literal 변수 참조를 검사
LITERAL_PLUGIN_ROOT='"${CLAUDE_PLUGIN_ROOT}'
DS_FONT_URL='https://cdn.jsdelivr.net/gh/orioncactus/pretendard@v1.3.9/packages/pretendard/dist/web/variable/woff2/PretendardVariable.woff2'
