#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 실패한 tests/run.sh 검사의 실패 영역 1회 재실행·repair에 넘기는 실패 줄 발췌(feature, #981)
# 실행: bash tests/run.sh workflow-feature-check-rerun
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

unset HM_TEST_JOBS
RUN_CHECK="bash tests/run.sh --changed"
# 가짜 tests/run.sh: 인자를 호출 기록에 덧붙이고, 앞의 N번 호출만 실패한다. 실패 출력은 실제 run.sh처럼 FAIL 줄 → 긴 출력 → 끝의 # FAILED: 줄이라
# FAIL 줄이 출력 꼬리 40줄 밖에 있다.
rerun_repo() { # scenario 실패-횟수
  new_driver_repo "$1"
  RERUN_CALLS="$DRIVER_TMP/$1.calls"
  : >"$RERUN_CALLS"
  mkdir -p "$DRIVER_REPO/tests"
  cat >"$DRIVER_REPO/tests/run.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>'$RERUN_CALLS'
n=\$(( \$(cat '$DRIVER_TMP/$1.count' 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "\$n" >'$DRIVER_TMP/$1.count'
if (( n <= $2 )); then
  echo "ok 1 - first block"
  echo "FAIL: x broke (expected=1 actual=2)"
  for i in \$(seq 1 60); do echo "filler line \$i"; done
  echo "# FAILED: area-x (3 passed)" >&2
  exit 1
fi
echo "# all passed"
EOF
}

# A. 흔들림: 첫 호출만 실패하면 실패 영역만 한 번 다시 돌리고, 통과하면 repair로 가지 않고 흔들림 의심으로 남긴다.
rerun_repo rerun_flaky 1
start_and_approve rerun_flaky --check "$RUN_CHECK"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a flaky run.sh check that passes on rerun lets the run finish ($DRIVER_OUT)"
assert_eq "--changed,area-x" "$(head -n 2 "$RERUN_CALLS" | paste -sd , -)" "the failing check is followed by a rerun of the failed area"
assert_eq "1" "$(grep -c '^area-x$' "$RERUN_CALLS")" "the failed area is rerun once"
assert_not_file "$FAKE_LOG.repair.prompt" "a rerun that passes does not go to repair"
assert_contains "$(<"$(run_dir)/progress.log")" "check rerun passed: bash tests/run.sh area-x" "progress.log records the passing rerun"
assert_contains "$(<"$(run_dir)/progress.log")" "flaky suspected: $RUN_CHECK (first run exit 1)" "progress.log names the flaky check"
assert_contains "$(run_state .message)" "flaky suspected: $RUN_CHECK (rerun bash tests/run.sh area-x passed)" "the result message keeps the flaky suspicion"
assert_eq "1" "$(run_state '.flaky_suspects | length')" "state records one flaky suspect"
assert_eq "true:1:0" "$(jq -s '[.[][] | select(.flaky_suspected == true)] | first | "\(.flaky_suspected):\(.first_exit):\(.rerun.exit)"' -r "$(run_dir)"/*.checks.json)" "checks.json marks the result as flaky with the first exit"
pass "a failed run.sh check reruns the failed area once and a passing rerun is recorded as flaky"

# B·C. 재실행도 실패하면 기존대로 repair로 간다(재실행은 한 번). repair는 실패 줄 주변 발췌와 전체 로그·재실행 로그 경로를 받는다.
rerun_repo rerun_broken 999
start_and_approve rerun_broken --check "$RUN_CHECK"
assert_eq "--changed,area-x,--changed" "$(head -n 3 "$RERUN_CALLS" | paste -sd , -)" "the first check round reruns the failed area only once"
assert_file "$FAKE_LOG.repair.prompt" "a rerun that fails still goes to repair"
assert_contains "$(<"$(run_dir)/progress.log")" "check rerun failed: bash tests/run.sh area-x" "progress.log records the failing rerun"
REPAIR_PROMPT="$(<"$FAKE_LOG.repair.prompt")"
assert_contains "$REPAIR_PROMPT" "FAIL: x broke" "the repair prompt carries the failure line outside the 40-line tail"
assert_contains "$REPAIR_PROMPT" "# FAILED: area-x" "the repair prompt carries the run.sh summary line"
assert_contains "$REPAIR_PROMPT" "full log: " "the repair prompt names the full log"
assert_contains "$REPAIR_PROMPT" ".check1.log" "the full log path is the check log"
assert_contains "$REPAIR_PROMPT" ".rerun.log" "the repair prompt names the rerun log"
assert_contains "$REPAIR_PROMPT" "rerun: bash tests/run.sh area-x also failed (exit 1" "the repair prompt says the rerun also failed"
pass "a rerun that also fails goes to repair with a failure excerpt and the log paths"

# D. tests/run.sh 밖 명령은 # FAILED: 줄을 내더라도 다시 돌리지 않고 기존대로 repair로 간다.
new_driver_repo rerun_other
OTHER_CALLS="$DRIVER_TMP/rerun_other.calls"
: >"$OTHER_CALLS"
cat >"$DRIVER_TMP/other-check.sh" <<EOF
#!/usr/bin/env bash
printf 'call\n' >>'$OTHER_CALLS'
[[ -f feature.txt && "\$(cat feature.txt)" == fixed ]] && exit 0
echo "# FAILED: area-x (1 passed)"
exit 1
EOF
start_and_approve rerun_other --check "bash '$DRIVER_TMP/other-check.sh'"
assert_file "$FAKE_LOG.repair.prompt" "a failing check outside run.sh goes to repair"
assert_eq "" "$(grep 'check rerun' "$(run_dir)/progress.log")" "a check outside run.sh is not rerun"
assert_eq "1" "$(grep -c "check failed: bash '$DRIVER_TMP/other-check.sh'" "$(run_dir)/progress.log")" "the check outside run.sh fails once before repair"
pass "a check outside tests/run.sh is not rerun"

finish_tests
