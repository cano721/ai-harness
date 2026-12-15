#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — bug-fix 러너(승인 전 단계·재현 실패)
# 실행: bash tests/run.sh workflow-runs
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 버그 수정·변경 검토도 같은 러너가 실행한다. (#154)
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
bug_run() { # scenario [start args...] → 터미널 approve(승인 전 reproduce가 Bash를 써서 대화 승인은 받지 않는다, #894)까지
  new_driver_repo "$1"
  shift
  driver start --workflow bug-fix --runtime codex --request "total ignores tax" "$@"
  [[ "$DRIVER_RC" == 10 ]] || return 0
  driver_tty_approve
}
new_driver_repo bug_ok
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10:approval:bug-fix" "$DRIVER_RC:$(run_state .node):$(run_state .workflow)" "a bug fix stops at approval after triage, reproduce, and brief"
assert_eq "triage read-only schema=;reproduce workspace-write schema=yes add-dir=yes;brief read-only schema=yes;" "$(tr '\n' ';' <"$FAKE_LOG")" "nothing writes before approval; reproduce may run commands and keeps its notes in the run directory"
assert_contains "$DRIVER_OUT" "Bug Fix Brief" "the person sees a Bug Fix Brief"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "expected 110, got 100" "the brief carries the reproduction evidence"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" ".ai-harness/workflows/fix-bug.md" "bug-fix nodes read the project bug-fix workflow"
assert_contains "$(run_state .graph)" "bug-fix-graph.json" "the run follows the bug-fix graph"
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an approved bug fix reaches done"
assert_contains "$(run_state '[.history[].to] | join(",")')" "regression,fix,verify,review,publish,remote_ci,done" "the runner follows the bug-fix graph"
assert_eq "regression workspace-write;fix workspace-write;review workspace-write" "$(tail -n 3 "$FAKE_LOG" | cut -d' ' -f1,2 | paste -sd ';' -)" "regression and fix write after approval; review runs commands but the fingerprint keeps it from writing"
bug_run repro_blocked
assert_eq "20:user_decision:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a bug that can be neither reproduced nor observed goes to a person before approval"
assert_contains "$(<"$(run_dir)/unresolved.json")" "a sample order export" "the person sees what is needed to reproduce"
[[ "$(<"$FAKE_LOG")" != *regression* ]] || fail "nothing writes when the bug cannot be reproduced"
bug_run repro_hollow
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "reproduced without evidence is not a reproduction"
bug_run repro_writes
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "reproduce that writes into the repository stops the run"
pass "resume compares the saved baseline before any agent runs (bug-fix approval and reproduction)"

# state_set 쓰기 안전(#1178): jq 필터가 empty를 내거나 입력이 빈 파일이어도 jq는 0으로 끝나므로, 예전 구현은 0바이트를 mv로 state.json에 덮었다.
# 정확히 JSON 객체 하나를 낼 때만 옮기고, 아니면 임시 파일을 지우고 non-zero로 끝내며 원본 바이트를 그대로 둔다. 시작도 원본에 직접 리다이렉트하지 않는다.
SS_DIR="$TEST_TMP/state-set"
mkdir -p "$SS_DIR"
sed -n '/^state_set() {/,/^}/p' "$DRIVER" >"$SS_DIR/state_set.sh"
[[ -s "$SS_DIR/state_set.sh" ]] || fail "state_set is found in the driver"
ss_try() { # state-content filter → SS_RC (하위 셸에서 state_set만 돌린다)
  printf '%s' "$1" >"$SS_DIR/state.json"
  SS_RC=0
  (
    # shellcheck disable=SC2034  # 잘라 온 state_set이 이 세 변수를 읽는다
    STATE="$SS_DIR/state.json" STATE_PENDING="" STATE_PENDING_ARGS=()
    # shellcheck source=/dev/null
    source "$SS_DIR/state_set.sh"
    state_set "$2"
  ) >/dev/null 2>&1 || SS_RC=$?
}
ss_tmp_left() { find "$SS_DIR" -name 'state.json.tmp*' | wc -l | tr -d ' '; }
for ss_filter in '.x = empty' '.a, .b'; do
  ss_try '{"a":1,"b":2}' "$ss_filter"
  [[ "$SS_RC" != 0 ]] || fail "state_set '$ss_filter' fails when the output is not exactly one object (rc=$SS_RC)"
  assert_eq '{"a":1,"b":2}' "$(<"$SS_DIR/state.json")" "state_set '$ss_filter' leaves state.json unchanged"
  assert_eq "0" "$(ss_tmp_left)" "state_set '$ss_filter' leaves no temp file"
done
ss_try '' '.a = 1'
[[ "$SS_RC" != 0 ]] || fail "state_set on an empty state.json fails (rc=$SS_RC)"
assert_eq "0" "$(wc -c <"$SS_DIR/state.json" | tr -d ' ')" "state_set leaves an empty state.json empty"
assert_eq "0" "$(ss_tmp_left)" "state_set on an empty file leaves no temp file"
ss_try '{"a":1}' '.a = 2'
assert_eq '0:{"a":2}' "$SS_RC:$(jq -c . "$SS_DIR/state.json")" "state_set still writes a normal object"
# shellcheck disable=SC2016  # 정규식에 든 $STATE를 문자 그대로 찾는다
if grep -n '>"\$STATE"' "$DRIVER" >"$SS_DIR/direct.txt"; then
  fail "the driver never redirects straight into state.json ($(head -n 1 "$SS_DIR/direct.txt"))"
fi
pass "state_set refuses non-object output and the driver never writes state.json in place"

finish_tests
