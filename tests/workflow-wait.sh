#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — wait 명령(분리해 띄운 러너의 끝을 기록된 프로세스로 기다림)·상태 → 종료 코드 표 단일화 (#704)
# 실행: bash tests/run.sh workflow-wait
# shellcheck disable=SC2016  # edit_state 필터의 $p는 셸이 아니라 jq 변수다
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

export HM_WAIT_POLL_SECONDS=0.2

state_file() { find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1; }
edit_state() { # jq-filter [jq args...] → 지금 저장소 실행의 상태 파일을 고친다
  local f filter="$1"
  shift
  f="$(state_file)"
  jq "$@" "$filter" "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}
dead_pid() { # → 이미 끝난 프로세스의 PID
  sleep 0 &
  local p=$!
  wait "$p" 2>/dev/null || true
  printf '%s' "$p"
}
start_hang() { # name → discover 노드에서 버티는 러너를 백그라운드로 띄우고(rc는 $DRIVER_TMP/<name>.rc), 노드 자식 그룹 기록까지 기다린다
  new_driver_repo "$1"
  FAKE_SCENARIO=hang
  touch "$FAKE_LOG.hold"
  local rc_file="$DRIVER_TMP/$1.rc" child=""
  # 러너 명령줄에 $TEST_TMP 경로(--repo)가 들어가 cleanup이 끈다. 출력을 닫아 영역 출력 파이프를 쥐지 않게 한다.
  ( driver start --runtime codex --request "add feature"; printf '%s' "$DRIVER_RC" >"$rc_file" ) >/dev/null 2>&1 &
  for _ in $(seq 1 50); do
    child="$(run_state '.process.child_pgid // ""' 2>/dev/null || true)"
    [[ -z "$child" ]] || return 0
    sleep 0.2
  done
  fail "the runner for $1 did not record its node process group within 10s"
}
wait_bg() { # name [wait args...] → wait을 백그라운드로 띄워 rc·출력을 $DRIVER_TMP/<name>.wait에 남긴다. WAIT_BG_PID
  local out="$DRIVER_TMP/$1.wait"
  shift
  ( driver wait "$@"; printf '%s\n%s\n' "$DRIVER_RC" "$DRIVER_OUT" >"$out.tmp" && mv "$out.tmp" "$out" ) >/dev/null 2>&1 &
  WAIT_BG_PID=$!
}

# W1. 실행 중인 러너가 끝날 때까지 기다리고 러너와 같은 코드로 끝난다.
start_hang w1
W1_PID="$(run_state .process.pid)"
wait_bg w1
# "기다리는 중"을 보려면 시간을 두고 끝나지 않았음을 확인해야 한다 — 폴링 간격(0.2초)의 몇 배인 1초를 둔다.
sleep 1
kill -0 "$WAIT_BG_PID" 2>/dev/null || fail "wait ended while the runner was still running ($(cat "$DRIVER_TMP/w1.wait" 2>/dev/null))"
assert_not_file "$DRIVER_TMP/w1.wait" "wait has no result while the runner runs"
rm -f "$FAKE_LOG.hold"
for _ in $(seq 1 150); do [[ -f "$DRIVER_TMP/w1.rc" && -f "$DRIVER_TMP/w1.wait" ]] && break; sleep 0.2; done
[[ -f "$DRIVER_TMP/w1.rc" && -f "$DRIVER_TMP/w1.wait" ]] || fail "the runner and wait did not both end within 30s"
! kill -0 "$W1_PID" 2>/dev/null || fail "the runner is gone when wait returns"
assert_eq "10" "$(<"$DRIVER_TMP/w1.rc")" "the runner stops at approval"
assert_eq "$(<"$DRIVER_TMP/w1.rc")" "$(head -n 1 "$DRIVER_TMP/w1.wait")" "wait exits with the runner's code"
W1_OUT="$(sed -n '2,$p' "$DRIVER_TMP/w1.wait")"
assert_eq "1" "$(grep -c . <<<"$W1_OUT")" "wait prints one line ($W1_OUT)"
assert_contains "$W1_OUT" "run $(run_state .run_id) · waiting_approval · " "the line names the run and its final status"
pass "wait blocks while the recorded runner lives and returns its exit code"

# W2. 이미 끝난 실행은 기다리지 않고 그 결과로 끝난다.
start_and_approve ok
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run is done"
s0="$SECONDS"
HM_WAIT_POLL_SECONDS=30 driver wait
assert_eq "0" "$DRIVER_RC" "wait on a done run exits 0 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · done · " "wait reports done"
((SECONDS - s0 < 10)) || fail "wait on a finished run returns at once, not after a poll interval"
edit_state '.status = "user_decision" | .message = "a person must decide" | .process.pid = $p' --argjson p "$(dead_pid)"
driver wait
assert_eq "20" "$DRIVER_RC" "wait on a run left for a person exits 20 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · user_decision · a person must decide" "wait reports user_decision with its message"
new_driver_repo w2approval
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "start waits for approval"
driver wait
assert_eq "10" "$DRIVER_RC" "wait on a run waiting for approval exits 10 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · waiting_approval · " "wait reports waiting_approval"
pass "wait on an ended run returns its code at once"

# W3. 실행이 없으면 2.
new_driver_repo w3none
driver wait
assert_eq "2" "$DRIVER_RC" "wait without a run exits 2 ($DRIVER_OUT)"
pass "wait without a run exits 2"

# W4. 러너 없이 running이면 stale로 보고 기다리지 않는다. stopped도 같은 30이다.
use_w2approval() { DRIVER_REPO="$(git -C "$DRIVER_TMP/repo-w2approval" rev-parse --show-toplevel)" FAKE_LOG="$DRIVER_TMP/w2approval.log" FAKE_SCENARIO=w2approval; }
use_w2approval
edit_state '.status = "running" | .process.pid = $p' --argjson p "$(dead_pid)"
s0="$SECONDS"
HM_WAIT_POLL_SECONDS=30 driver wait
assert_eq "30" "$DRIVER_RC" "wait on a cut-off run exits 30 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · stale · " "wait reports stale"
assert_contains "$DRIVER_OUT" "continue with resume" "the stale line says how to continue"
((SECONDS - s0 < 10)) || fail "wait on a stale run does not wait"
start_hang w4stop
driver stop
assert_eq "0" "$DRIVER_RC" "stop ends the run ($DRIVER_OUT)"
driver wait
assert_eq "30" "$DRIVER_RC" "wait on a stopped run exits 30 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · stopped · stopped at discover" "wait reports where the run stopped"
start_hang w4orphan
O_ID="$(run_state .run_id)" O_PID="$(run_state .process.pid)"
kill -KILL "$O_PID" 2>/dev/null || true
for _ in $(seq 1 25); do kill -0 "$O_PID" 2>/dev/null || break; sleep 0.2; done
driver wait
assert_eq "30" "$DRIVER_RC" "wait on a run whose runner alone was killed exits 30 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" " · stale · " "the run is stale"
assert_contains "$DRIVER_OUT" "stop it first: stop --run $O_ID" "the line points to stop while the node group runs"
driver stop --run "$O_ID"
pass "wait does not wait for a stale run and reports stopped and stale as 30"

# W5. --timeout이 지나도 러너가 살아 있으면 124로 끝나고 러너는 그대로 둔다.
start_hang w5
W5_PID="$(run_state .process.pid)"
driver wait --timeout 1
assert_eq "124" "$DRIVER_RC" "wait past its timeout exits 124 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "run $(run_state .run_id) · running · still running after 1s" "wait says the run is still running"
kill -0 "$W5_PID" 2>/dev/null || fail "a timed-out wait leaves the runner running"
driver stop
assert_eq "0" "$DRIVER_RC" "stop cleans up the hanging runner"
pass "wait --timeout gives up with 124 and leaves the runner alone"

# W6. --timeout은 wait 전용이고 0 이상의 정수다.
driver status --timeout 1
assert_eq "2" "$DRIVER_RC" "--timeout belongs to wait"
driver wait --timeout x
assert_eq "2" "$DRIVER_RC" "--timeout must be a whole number"
driver wait --timeout -1
assert_eq "2" "$DRIVER_RC" "--timeout must not be negative"
pass "wait rejects --timeout elsewhere and a bad value"

# W7. 소스 검사: wait은 패턴 매칭을 쓰지 않고, 상태 → 코드 표는 status_exit_code 하나다.
WAIT_BODY="$(sed -n '/^wait_run() {/,/^}/p' "$DRIVER")"
[[ -n "$WAIT_BODY" ]] || fail "the runner defines wait_run"
! grep -Eq 'pgrep|pkill' <<<"$WAIT_BODY" || fail "wait_run does not use pgrep or pkill"
grep -q '^status_exit_code() {' "$DRIVER" || fail "the runner defines status_exit_code"
FINISH_BODY="$(sed -n '/^finish() {/,/^}/p' "$DRIVER")"
assert_contains "$FINISH_BODY" "status_exit_code" "finish takes its exit code from status_exit_code"
grep -q 'status_exit_code' <<<"$WAIT_BODY" || fail "wait_run takes its exit code from status_exit_code"
LEFT="$(grep -nE 'finish [a-z_"$]+ [0-9]+ ' "$DRIVER" || true)"
assert_eq "" "$LEFT" "no finish call passes its own exit code"
LEFT="$(grep -nE '^[[:space:]]*exit (10|30)$|exit (10|30);' "$DRIVER" || true)"
assert_eq "" "$LEFT" "waiting_approval and the stop signal exit through status_exit_code"
pass "wait avoids pattern matching and every exit code comes from status_exit_code"

finish_tests
