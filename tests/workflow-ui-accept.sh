#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — resume --accept-ui(#926), feature: user_decision(ui_unverified) 멈춤의 설명·사람 수용·publish 이후 진행,
# 대상 아닌 실행·UI blocking finding 거부, 수용 근거 규칙(터미널·멈춘 뒤 대화 "승인", approval auto는 대신하지 않음)
# 실행: bash tests/run.sh workflow-ui-accept
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 병합 조건은 호스트 보호 규칙이다(승인 1·체크 1의 classic 보호, 가짜 gh는 처음부터 승인). 외부 호출은 없다.
export FAKE_PROTECTION=classic FAKE_PR_URL=https://github.com/acme/app/pull/7 HM_SMOKE_RETRY_SECONDS=0 HM_MERGE_POLL_SECONDS=0 HM_MERGE_PENDING_POLL_SECONDS=0
UI_WHY="approval auto는 Brief 승인만 대신한다. 이 멈춤은 UI 미검증 수용이라 사람이 정한다"
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
state_sum() { cksum <"$(run_dir)/state.json"; }
# scenario approval(human|auto) [level] [graph-filter] → pr-only 저장소(github 호스트, 기준 main)에서 화면 시나리오가 있는 기능을 시작한다.
# human이면 Brief를 터미널 approve로 승인한다(대화 기록을 남기지 않는다 — 멈춘 뒤 대화 "승인" 판정이 섞이지 않게).
uia_run() {
  local scenario="$1" approval="$2" level="${3:-}" graph="${4:-}"
  new_driver_repo "$scenario"
  if [[ -n "$graph" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$graph" "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
  fi
  with_policy pr-only "$([[ "$approval" == auto ]] && printf auto)"
  as_host_repo github.com/acme/app
  jq '.merge_policy = {base: "main", verify: ["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "repository facts"
  [[ -z "$level" ]] || printf 'HM_DELIVERY_LEVEL=%s\n' "$level" >>"$DRIVER_TMP/data/config"
  driver start --runtime codex --request "add feature"
  [[ "$approval" != human || "$DRIVER_RC" != 10 ]] || driver_tty_approve
}

# A1: ui_unverified로 멈추면 메시지와 status가 approval auto가 대신하지 않는 이유와 resume --accept-ui를 보인다.
uia_run ui_unverified_go human merge
UIA_ID="$(run_state .run_id)"
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "the run stops at user_decision with an unverified UI ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "$UI_WHY" "the stop message says approval auto does not stand in for this stop"
assert_contains "$DRIVER_OUT" "resume --run $UIA_ID --accept-ui" "the stop message names the command that continues the run"
assert_contains "$(run_state .message)" "resume --run $UIA_ID --accept-ui [--reason" "the recorded message keeps the command"
driver status
assert_contains "$DRIVER_OUT" "$UI_WHY" "status explains the stop"
assert_contains "$DRIVER_OUT" "next: resume --run $UIA_ID --accept-ui" "status names the command"
pass "A1: a ui_unverified stop explains why a person decides and how to continue"

# A8: --reason은 resume --accept-ui와만, --accept-ui는 --accept-changes·--decide와 따로 받는다. 상태는 그대로다.
UIA_SUM="$(state_sum)"
driver resume --reason "x"
assert_eq "2" "$DRIVER_RC" "resume --reason without --accept-ui is a usage error"
assert_contains "$DRIVER_OUT" "--reason is an option of stop, abandon, decline, skip-qa and resume --accept-ui" "the error names where --reason goes"
driver resume --accept-ui --accept-changes
assert_eq "2" "$DRIVER_RC" "--accept-ui with --accept-changes is refused"
driver resume --accept-ui --decide D1=A
assert_eq "2" "$DRIVER_RC" "--accept-ui with --decide is refused"
driver approve --accept-ui
assert_eq "2" "$DRIVER_RC" "--accept-ui is an option of resume only"
assert_eq "$UIA_SUM" "$(state_sum)" "usage errors leave state.json as it was"
pass "A8: --accept-ui and --reason are refused outside resume --accept-ui"

# A7: 터미널이 없고 멈춘 시각 이전의 대화 "승인"만 있으면 수용하지 않는다(상태 그대로, 20).
mkdir -p "$DRIVER_TMP/claude/projects/p"
jq -nc --arg c "$DRIVER_REPO" '{type:"user", cwd:$c, timestamp:"2000-01-01T00:00:00.000Z", message:{role:"user", content:"승인"}}' \
  >>"$DRIVER_TMP/claude/projects/p/$FAKE_SCENARIO.jsonl"
driver resume --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "an approval typed before the stop does not accept the UI"
assert_contains "$DRIVER_OUT" "needs a terminal answer" "the refusal says how to accept"
assert_contains "$DRIVER_OUT" "$UI_WHY" "the refusal repeats why a person decides"
assert_eq "$UIA_SUM" "$(state_sum)" "nothing was written to state.json"
# 터미널에서 n으로 답해도 그대로다.
DRIVER_TTY_ANSWER=n driver_tty_approve resume --run "$UIA_ID" --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "a terminal no keeps the run at user_decision"
assert_eq "$UIA_SUM" "$(state_sum)" "a terminal no writes nothing to state.json"
pass "A7: an approval from before the stop or a terminal no accepts nothing"

# A3: 터미널 y로 수용하면 기록을 남기고 ui_review 통과 엣지로 publish → remote_ci → merge까지 그래프대로 간다.
driver_tty_approve resume --run "$UIA_ID" --accept-ui --reason "storybook 대체 렌더 확인"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the accepted run is delivered ($DRIVER_OUT)"
assert_eq "terminal:storybook 대체 렌더 확인:unverified" \
  "$(run_state '"\(.ui_review.accepted_by_user.source):\(.ui_review.accepted_by_user.reason):\(.ui_review.status)"')" "state records who accepted, why, and keeps the original verdict"
assert_eq '["모든 시나리오: 로그인 계정이 문서에 없다"]' "$(run_state '.ui_review.accepted_by_user.items | tojson')" "the accepted items are the unverified ones without evidence and basis lines"
assert_eq "user_decision>ui_review:ui_accepted_by_user ui_review>publish:ui_verified publish>remote_ci remote_ci>merge merge>post_merge_verify" \
  "$(run_state '[.history[] | select(.at) ] | .[(map(.outcome) | index("ui_accepted_by_user")):] | .[:5] | map("\(.from)>\(.to)" + (if .from == "user_decision" or .from == "ui_review" then ":" + .outcome else "" end)) | join(" ")')" \
  "the run goes through publish, remote CI, and merge after the acceptance"
assert_contains "$(grep 'accepted unverified UI' "$(run_dir)/progress.log")" "accepted unverified UI by terminal (resume --accept-ui): 모든 시나리오: 로그인 계정이 문서에 없다; reason: storybook 대체 렌더 확인" "progress.log records the acceptance"
assert_contains "$(<"$FAKE_LOG.pr-body")" "UI 미검증 항목을 사람이 수용함: 모든 시나리오: 로그인 계정이 문서에 없다·storybook 대체 렌더 확인" "the PR body names the accepted items and the reason"
assert_contains "$DRIVER_OUT" "UI: unverified, accepted by a person" "the final report does not call the UI verified"
assert_eq "1" "$(grep -c '^gh merge ' "$FAKE_LOG")" "the runner merged once"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "nothing is left to commit by hand"
pass "A3: resume --accept-ui accepts the unverified UI and the runner publishes, waits for remote CI, and merges"

# A5: 대상이 아닌 실행(끝난 실행·승인 대기·baseline_changed)은 상태를 바꾸지 않고 2.
UIA_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a done run is not a target"
assert_contains "$DRIVER_OUT" "continues only a run stopped at user_decision because ui_review could not verify the UI" "the refusal says which runs it takes"
assert_eq "$UIA_SUM" "$(state_sum)" "the done run is unchanged"
new_driver_repo ui_unverified_wait
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval"
UIA_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a run waiting for approval is not a target"
assert_eq "$UIA_SUM" "$(state_sum)" "the waiting run is unchanged"
echo drift >"$DRIVER_REPO/drift.txt"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "a changed tree stops the run"
UIA_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a baseline_changed run is not a target"
assert_eq "$UIA_SUM" "$(state_sum)" "the baseline_changed run is unchanged"
pass "A5: --accept-ui refuses runs that did not stop at ui_unverified"

# A6: UI blocking finding으로 멈춘 실행(수리 한도 0, ui_review.status issues)은 거부한다.
uia_run ui_issues_once_limit human "" '.limits.max_repair_attempts = 0'
assert_eq "20:user_decision:issues" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status)" "blocking UI findings at the repair limit stop at user_decision ($DRIVER_OUT)"
case "$DRIVER_OUT" in *"--accept-ui"*) fail "a blocking UI stop does not offer --accept-ui" ;; esac
UIA_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a run stopped by blocking UI findings is refused"
assert_contains "$DRIVER_OUT" "blocking UI findings" "the refusal names the blocking findings"
assert_eq "$UIA_SUM" "$(state_sum)" "the blocked run is unchanged"
pass "A6: --accept-ui refuses a run stopped by blocking UI findings"

# A6: ui_review가 blocking finding을 내면서 status를 unverified·verified로 보고해도 blocking finding으로 다룬다.
# 수리 한도 0이면 user_decision(issues)에 멈추고 --accept-ui를 안내하지도 받지도 않는다.
for UIA_SC in ui_blkunv_limit ui_blkver_limit; do
  uia_run "$UIA_SC" human "" '.limits.max_repair_attempts = 0'
  assert_eq "20:user_decision:issues" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status)" "$UIA_SC: blocking findings reported with another status stop as issues ($DRIVER_OUT)"
  assert_contains "$(run_state '.findings | join("\n")')" "반려 버튼이 클릭되지 않는다" "$UIA_SC: the blocking finding is kept"
  case "$DRIVER_OUT" in *"--accept-ui"*) fail "$UIA_SC: a blocking UI stop does not offer --accept-ui" ;; esac
  UIA_SUM="$(state_sum)"
  driver_tty_approve resume --run "$(run_state .run_id)" --accept-ui --reason r
  assert_eq "2" "$DRIVER_RC" "$UIA_SC: --accept-ui refuses blocking findings reported with another status"
  assert_eq "$UIA_SUM" "$(state_sum)" "$UIA_SC: the blocked run is unchanged"
  assert_eq "0" "$(grep -c '^gh merge ' "$FAKE_LOG" || true)" "$UIA_SC: nothing was merged"
done
pass "A6: blocking UI findings reported as unverified or verified are refused like issues"

# A7: approval auto 실행도 ui_unverified에서 멈추고, auto만으로는 수용하지 않는다. 멈춘 뒤 대화에 친 "승인"은 받는다.
uia_run ui_unverified_auto auto
assert_eq "20:user_decision:auto" "$DRIVER_RC:$(run_state .node):$(run_state .policy.approval)" "an auto run stops at ui_unverified too"
UIA_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "approval auto does not accept the unverified UI"
assert_eq "$UIA_SUM" "$(state_sum)" "the auto run is unchanged without a person's answer"
say_in_claude "승인"
driver resume --accept-ui
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an approval typed after the stop accepts the UI ($DRIVER_OUT)"
assert_eq "claude-transcript:accepted with resume --accept-ui" "$(run_state '"\(.ui_review.accepted_by_user.source):\(.ui_review.accepted_by_user.reason)"')" "the acceptance names the conversation and the default reason"
pass "A7: approval auto never accepts an unverified UI; a conversation approval after the stop does"

finish_tests
