#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — merge 노드: 병합 후 배포 확인·스모크
# 실행: bash tests/run.sh workflow-merge-deploy
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"

# 병합 노드: 병합 조건·방식은 저장소 호스트 규칙(브랜치 보호·허용 병합 방식), 기준 브랜치·검증 명령은 저장소 사실이고, 러너가 PR 호스트에서 직접 읽은 상태로 판정한다.
# 병합 조건은 호스트 보호 규칙이다. 여기서는 승인 1·체크 1의 classic 보호를 둔다.
export FAKE_PROTECTION=classic
# 병합 후 검증: 타깃 CI → 배포 확인 → 스모크. 실패는 되돌리지 않고 사람에게, 배포 미관측은 기한까지 resume.
MP_DEPLOY="$(jq -cn --arg d "test -f $DRIVER_TMP/deployed-\$FAKE_SCENARIO" '{base:"main", verify:["target_ci","deploy","smoke"], deploy_check_cmd:$d, deploy_timeout_minutes:30, smoke_cmd:"test \"$HM_MERGE_COMMIT\" = 1111111111111111111111111111111111111111"}')"
merge_run pm_deploy "$MP_DEPLOY"
assert_eq "30:incomplete:post_merge_verify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a deploy not observed yet leaves the run resumable"
assert_contains "$DRIVER_OUT" "not deployed yet" "the wait says the deploy is not observed"
touch "$DRIVER_TMP/deployed-pm_deploy"
driver resume
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(grep -c '^post_merge_verify ' "$FAKE_LOG")" "resume finishes deploy and smoke without rerunning the passed CI step"
assert_contains "$DRIVER_OUT" "target_ci passed, deploy passed, smoke passed" "every post-merge check is reported"
merge_run pm_deploy_late "$MP_DEPLOY"
jq '.merge.merged_epoch -= 3600' "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)" >"$DRIVER_TMP/s.json" \
  && mv "$DRIVER_TMP/s.json" "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"
driver resume
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a deploy not observed within the timeout goes to a person"
assert_contains "$DRIVER_OUT" "was not observed as deployed within 30 minutes" "the timeout is named"
merge_run pm_smoke_fail '{"verify":["smoke"],"smoke_cmd":"false","base":"main"}'
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a smoke check that fails twice goes to a person"
assert_contains "$DRIVER_OUT" "the smoke check failed twice" "the smoke failure is named"
unset FAKE_PROTECTION
pass "merge node: post-merge deploy check and smoke (deploy)"

# stop이 병합 뒤 deploy·smoke 명령과 smoke 재시도 대기까지 끈다(#507). 이 명령들은 노드 자식 그룹으로 돌아 러너가 멈춰도 고아로 남지 않는다.
mr_bg() { # scenario merge-settings-json → merge_run을 백그라운드로 띄우고 그 저장소로 driver·run_state를 맞춘다
  merge_run "$1" "$2" >/dev/null 2>&1 &
  for _ in $(seq 1 100); do [[ -d "$DRIVER_TMP/repo-$1/.git" ]] && break; sleep 0.1; done
  FAKE_SCENARIO="$1" FAKE_LOG="$DRIVER_TMP/$1.log"
  DRIVER_REPO="$(cd "$DRIVER_TMP/repo-$1" && pwd -P)"
}
mr_child() { # → 지금 기록된 노드 자식 그룹(없으면 빈 값)
  run_state '.process.child_pgid // ""' 2>/dev/null || true
}
unset GIT_TERMINAL_PROMPT
export FAKE_PROTECTION=classic
touch "$DRIVER_TMP/deploy-hold"
STOP_DEPLOY="$(jq -cn --arg d "echo \$\$ >'$DRIVER_TMP/deploy-pid'; echo \"\${GIT_TERMINAL_PROMPT-unset}\" >'$DRIVER_TMP/deploy-gtp'; while test -f '$DRIVER_TMP/deploy-hold'; do sleep 0.1; done" \
  '{base:"main", verify:["deploy"], deploy_check_cmd:$d, deploy_timeout_minutes:30}')"
mr_bg pm_stop_deploy "$STOP_DEPLOY"
for _ in $(seq 1 150); do [[ -s "$DRIVER_TMP/deploy-pid" && -s "$DRIVER_TMP/deploy-gtp" ]] && break; sleep 0.2; done
[[ -s "$DRIVER_TMP/deploy-pid" ]] || fail "the deploy check did not start within 30s"
D_CMD_PID="$(<"$DRIVER_TMP/deploy-pid")"
D_CHILD=""
for _ in $(seq 1 50); do D_CHILD="$(mr_child)"; [[ -z "$D_CHILD" ]] || break; sleep 0.1; done
D_PID="$(run_state '.process.pid // ""')"
DRIVER_DATA_OVERRIDE="$MR_DATA" driver stop
STOP_RC="$DRIVER_RC" STOP_OUT="$DRIVER_OUT" STOP_STATUS="$(run_state .status)"
D_CMD_ALIVE=no
kill -0 "$D_CMD_PID" 2>/dev/null && D_CMD_ALIVE=yes
rm -f "$DRIVER_TMP/deploy-hold"
assert_eq "0:stopped" "$STOP_RC:$STOP_STATUS" "stop during the deploy check exits 0 and records stopped ($STOP_OUT)"
assert_eq "no" "$D_CMD_ALIVE" "the deploy check command does not outlive stop"
[[ -n "$D_CHILD" ]] || fail "the deploy check runs as the node process group"
! kill -0 -- "-$D_CHILD" 2>/dev/null || fail "the deploy check process group is gone"
! kill -0 "$D_PID" 2>/dev/null || fail "the runner is gone"
assert_eq "0" "$(<"$DRIVER_TMP/deploy-gtp")" "the deploy check runs with GIT_TERMINAL_PROMPT=0"
kill -0 $$ 2>/dev/null || fail "the shell that called stop is alive"
pass "stop ends a post-merge deploy check that is still running"

SMOKE_MARK="$DRIVER_TMP/smoke-tried"
HM_SMOKE_RETRY_SECONDS=600 mr_bg pm_stop_smoke "$(jq -cn --arg s "touch '$SMOKE_MARK'; false" '{base:"main", verify:["smoke"], smoke_cmd:$s}')"
S_CHILD="" S_CMD=""
for _ in $(seq 1 150); do
  S_CHILD="$(mr_child)"
  if [[ -n "$S_CHILD" && -f "$SMOKE_MARK" ]]; then
    S_CMD="$(ps -o command= -p "$S_CHILD" 2>/dev/null || true)"
    [[ "$S_CMD" != sleep* ]] || break
  fi
  sleep 0.2
done
S_PID="$(run_state '.process.pid // ""')"
if [[ "$S_CMD" != sleep* ]]; then
  # 고친 뒤에는 오지 않는 길: 러너 그룹에서 돈 대기를 치워 영역 끝을 막지 않게 한다.
  pkill -P "$S_PID" sleep 2>/dev/null || true
  kill "$S_PID" 2>/dev/null || true
  fail "the smoke retry wait runs as the node process group (child=$S_CHILD command=$S_CMD)"
fi
DRIVER_DATA_OVERRIDE="$MR_DATA" driver stop
assert_eq "0:stopped" "$DRIVER_RC:$(run_state .status)" "stop during the smoke retry wait exits 0 and records stopped ($DRIVER_OUT)"
! kill -0 -- "-$S_CHILD" 2>/dev/null || fail "the smoke retry sleep group is gone"
! kill -0 "$S_PID" 2>/dev/null || fail "the runner is gone"
unset FAKE_PROTECTION
pass "stop ends the smoke retry wait"

finish_tests
