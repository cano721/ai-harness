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
  for f in "$DRIVER_TMP"/*.log.leftover.pid "$DRIVER_TMP"/*.log.escaped.pid "$DRIVER_TMP"/*.log.escaped-term.pid "$DRIVER_TMP"/*.log.outside.pid "$DRIVER_TMP"/*.log.pre.pid; do
    [[ -f "$f" ]] || continue
    while read -r pid; do [[ -z "$pid" ]] || kill -9 "$pid" 2>/dev/null || true; done <"$f"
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

# (c) 노드가 perl setpgrp로 프로세스 그룹을 벗어난 프로세스(cwd=저장소)를 남기고 끝나면(#1302) 그룹 정리만으로는 못 잡는다.
# 러너가 노드 뒤 같은 사용자·노드 시작 뒤 생성·cwd가 저장소 아래인 살아 있는 프로세스를 TERM→(5초 뒤)KILL로 정리하고 기록한다.
# 한 번의 런으로 네 동작을 본다: 일반 탈출 프로세스, TERM 무시 탈출 프로세스, 노드 전부터 있던 프로세스·저장소 밖 cwd 프로세스(둘 다 살아남아야 한다), 로그·상태 기록.
new_driver_repo escaped
NL_OUTSIDE="$TEST_TMP/escaped-outside-cwd"
mkdir -p "$NL_OUTSIDE"
FAKE_ESCAPED_NODE=deliver FAKE_ESCAPED_IGNORE_TERM=1 FAKE_ESCAPED_OUTSIDE_DIR="$NL_OUTSIDE" driver start --runtime codex --request "add feature"
say_in_claude "승인"
# 노드가 시작되기 전부터 있던 프로세스: cwd는 저장소, 인자에 $TEST_TMP. 러너가 끄면 안 된다.
(cd "$DRIVER_REPO" && exec perl -e 'for (1 .. 120) { sleep 1 }' "$TEST_TMP/escaped-pre" >/dev/null 2>&1 </dev/null) &
printf '%s\n' "$!" >"$FAKE_LOG.pre.pid"
FAKE_ESCAPED_NODE=deliver FAKE_ESCAPED_IGNORE_TERM=1 FAKE_ESCAPED_OUTSIDE_DIR="$NL_OUTSIDE" driver resume
NL_RUN="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run whose deliver leaves an escaped process still finishes"
[[ -s "$FAKE_LOG.escaped.pid" && -s "$FAKE_LOG.escaped-term.pid" && -s "$FAKE_LOG.outside.pid" ]] || fail "the fake deliver left escaped processes"
NL_ESC="$(head -n 1 "$FAKE_LOG.escaped.pid")"
NL_ESC_TERM="$(head -n 1 "$FAKE_LOG.escaped-term.pid")"
NL_PRE="$(head -n 1 "$FAKE_LOG.pre.pid")"
NL_OUT="$(head -n 1 "$FAKE_LOG.outside.pid")"
# 단언이 중간에 실패해도 영역 정리가 KILL까지 보내게 등록한다(TERM 무시 프로세스는 pkill -f의 TERM으로 끝나지 않는다).
for _pid in "$NL_ESC" "$NL_ESC_TERM" "$NL_PRE" "$NL_OUT"; do track_test_process "$_pid"; done

# (c1) 그룹을 벗어난 프로세스도 노드가 끝난 뒤 죽어 있다.
for _ in $(seq 1 50); do kill -0 "$NL_ESC" 2>/dev/null || break; sleep 0.1; done
kill -0 "$NL_ESC" 2>/dev/null && fail "the process that escaped the node's group is stopped after the node ends (pid $NL_ESC)"
pass "#1302: a process that escaped the node's process group (cwd in the repository) is stopped"

# (c2) TERM을 무시해도 TERM 대기(5초) 뒤 KILL로 죽는다.
for _ in $(seq 1 100); do kill -0 "$NL_ESC_TERM" 2>/dev/null || break; sleep 0.1; done
kill -0 "$NL_ESC_TERM" 2>/dev/null && fail "the escaped process that ignores TERM is killed after the grace (pid $NL_ESC_TERM)"
pass "#1302: an escaped process that ignores TERM is killed after the grace period"

# (c3) 노드 전부터 있던 프로세스와 cwd가 저장소 밖인 프로세스는 건드리지 않는다.
kill -0 "$NL_PRE" 2>/dev/null || fail "a process that existed before the node survives (pid $NL_PRE)"
kill -0 "$NL_OUT" 2>/dev/null || fail "a node-started process whose cwd is outside the repository survives (pid $NL_OUT)"
kill "$NL_PRE" "$NL_OUT" 2>/dev/null || true
pass "#1302: processes that predate the node or run outside the repository are left alone"

# (c4) progress.log에 pid와 노드 라벨이 담긴 줄이, 상태 .leftover_processes에 pid·node·label·cleaned 항목이 남는다.
assert_contains "$(grep -wE "$NL_ESC|$NL_ESC_TERM" "$NL_RUN/progress.log" || true)" "deliver" "progress.log names the node label next to the escaped pid"
assert_eq "deliver:deliver:true" "$(run_state "[.leftover_processes[]? | select((.pid | tostring) == \"$NL_ESC\")][0] | \"\(.node):\(.label):\(.cleaned)\"")" "the state records the escaped pid with its node, label, and that it was cleaned"
pass "#1302: an escaped process is logged in progress.log and recorded in state.leftover_processes"

nl_cleanup_leftovers
finish_tests
