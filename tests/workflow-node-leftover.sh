#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 노드가 끝난 뒤 그 노드 프로세스 그룹에 남은 프로세스 감지·기록·정리(#963)
# 실행: bash tests/run.sh workflow-node-leftover
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 남은 sleep을 끝에서 방어적으로 끈다. 러너가 정리하지 못했어도 영역 출력 파이프·프로세스가 남지 않게 한다.
nl_cleanup_leftovers() {
  local f pid
  for f in "$DRIVER_TMP"/*.log.leftover.pid; do
    [[ -f "$f" ]] || continue
    while read -r pid; do [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true; done <"$f"
  done
}

# (a) 앱 서버처럼 노드가 띄운 프로세스가 노드 종료 뒤 그 노드 그룹에 남으면(#435) 러너가 progress.log에 노드 라벨과 pgid를 남기고,
# 상태 .leftover_processes에 기록한 뒤 기록된 그 그룹만 끈다(#495: 패턴 kill 금지).
new_driver_repo leftover
FAKE_LEFTOVER_NODE=deliver driver start --runtime codex --request "add feature"
say_in_claude "승인"
FAKE_LEFTOVER_NODE=deliver driver resume
NL_RUN="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run whose deliver leaves a process still finishes"
[[ -s "$FAKE_LOG.leftover.pid" ]] || fail "the fake deliver left a process"
NL_PGID="$(run_state '.leftover_processes[0].pgid // ""')"
[[ -n "$NL_PGID" ]] || fail "state records the leftover process group"
assert_eq "deliver:deliver:true" "$(run_state '.leftover_processes[0] | "\(.node):\(.label):\(.cleaned)"')" "the record names the node, label, and that it was cleaned"
assert_eq "1" "$(run_state '.leftover_processes | length')" "only the node that left a process is recorded"
[[ -n "$(run_state '.leftover_processes[0].at // ""')" ]] || fail "the record has a time"
NL_LINE="$(grep 'left processes' "$NL_RUN/progress.log" || true)"
assert_contains "$NL_LINE" "deliver" "progress.log names the node label"
assert_contains "$NL_LINE" "$NL_PGID" "progress.log names the process group"
for _ in $(seq 1 50); do kill -0 -- "-$NL_PGID" 2>/dev/null || break; sleep 0.1; done
kill -0 -- "-$NL_PGID" 2>/dev/null && fail "the leftover process group was stopped"
pass "AC-6(#963): a process left in a node's group is logged, recorded in state, and stopped"

# (b) 남은 프로세스가 없는 런에는 감지 줄도 기록도 없다.
start_and_approve leftover_none
NL_RUN="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
assert_eq "0:done:null" "$DRIVER_RC:$(run_state .status):$(run_state '.leftover_processes')" "a run without leftovers has no leftover record"
grep -q 'left processes' "$NL_RUN/progress.log" && fail "a run without leftovers logs no leftover line"
pass "AC-6(#963): a run without leftover processes logs and records nothing"

nl_cleanup_leftovers
finish_tests
