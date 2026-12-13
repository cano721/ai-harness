#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — resume --accept-ui(#926), bug-fix: ui_unverified 수용 뒤 publish → remote_ci → merge 진행,
# 대상 아닌 실행·UI blocking finding 거부, 승인 전 Bash 노드(reproduce)가 돈 실행은 대화 "승인"을 받지 않고 터미널만 받는다
# 실행: bash tests/run.sh workflow-ui-accept-bug-fix
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

export FAKE_PROTECTION=classic FAKE_PR_URL=https://github.com/acme/app/pull/7 HM_SMOKE_RETRY_SECONDS=0 HM_MERGE_POLL_SECONDS=0 HM_MERGE_PENDING_POLL_SECONDS=0
BUG_GRAPH="$ROOT/templates/fix-bug/references/bug-fix-graph.json"
UI_WHY="approval auto는 Brief 승인만 대신한다. 이 멈춤은 UI 미검증 수용이라 사람이 정한다"
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
state_sum() { cksum <"$(run_dir)/state.json"; }
# scenario [level] [graph-filter] → pr-only 저장소(github 호스트, 기준 main)에서 화면 시나리오가 있는 버그 수정을 시작하고 Brief를 터미널로 승인한다.
uib_run() {
  local scenario="$1" level="${2:-}" graph="${3:-}"
  new_driver_repo "$scenario"
  if [[ -n "$graph" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$graph" "$BUG_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/bug-fix-graph.json"
  fi
  with_policy pr-only ""
  as_host_repo github.com/acme/app
  jq '.merge_policy = {base: "main", verify: ["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "repository facts"
  [[ -z "$level" ]] || printf 'HM_DELIVERY_LEVEL=%s\n' "$level" >>"$DRIVER_TMP/data/config"
  driver start --workflow bug-fix --runtime codex --request "total ignores tax"
  [[ "$DRIVER_RC" != 10 ]] || driver_tty_approve
}

# B1: bug-fix가 ui_unverified로 멈추면 이유와 명령을 보이고, reproduce가 돈 실행이라 대화 "승인"은 받지 않는다.
uib_run ui_unverified_bug merge
UIB_ID="$(run_state .run_id)"
assert_eq "20:user_decision:unverified:reproduce" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status):$(run_state '.pre_approval_bash.node // ""')" "the bug-fix run stops at ui_unverified ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "$UI_WHY" "the stop message explains the stop"
assert_contains "$DRIVER_OUT" "resume --run $UIB_ID --accept-ui" "the stop message names the command"
UIB_SUM="$(state_sum)"
say_in_claude "승인"
driver resume --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "a conversation approval does not accept the UI after a pre-approval Bash node"
assert_contains "$DRIVER_OUT" "resume --accept-ui needs a terminal: a node that runs Bash before approval (reproduce)" "the refusal says only a terminal accepts"
assert_eq "$UIB_SUM" "$(state_sum)" "state.json is unchanged"
pass "B1: a bug-fix ui_unverified stop takes only a terminal answer"

# B2: 터미널 y로 수용하면 publish → remote_ci → merge로 간다.
driver_tty_approve resume --run "$UIB_ID" --accept-ui --reason "storybook 대체 렌더 확인"
assert_eq "0:done:terminal" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.accepted_by_user.source)" "the accepted bug fix is delivered ($DRIVER_OUT)"
assert_eq "ui_accepted_by_user:ui_verified:publish" \
  "$(run_state '[.history[] | select(.from == "user_decision" or .from == "ui_review")] | .[-2:] | "\(.[0].outcome):\(.[1].outcome):\(.[1].to)"')" "the acceptance takes the ui_review pass edge"
assert_contains "$(run_state '[.history[] | "\(.from)>\(.to)"] | join(" ")')" "user_decision>ui_review ui_review>publish publish>remote_ci remote_ci>merge merge>post_merge_verify" "remote CI then merge follow"
assert_contains "$(<"$FAKE_LOG.pr-body")" "UI 미검증 항목을 사람이 수용함: 모든 시나리오: 로그인 계정이 문서에 없다·storybook 대체 렌더 확인" "the PR body names the accepted items and the reason"
assert_contains "$(grep 'accepted unverified UI' "$(run_dir)/progress.log")" "reason: storybook 대체 렌더 확인" "progress.log records the acceptance"
pass "B2: resume --accept-ui moves a bug fix through publish, remote CI, and merge"

# B3: 끝난 실행은 대상이 아니다.
UIB_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a done bug-fix run is refused"
assert_eq "$UIB_SUM" "$(state_sum)" "the done run is unchanged"
pass "B3: --accept-ui refuses a finished bug-fix run"

# B4: UI blocking finding으로 멈춘 실행(수리 한도 0)은 거부한다.
uib_run ui_issues_once_bug "" '.limits.max_repair_attempts = 0'
assert_eq "20:user_decision:issues" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status)" "blocking UI findings at the repair limit stop at user_decision ($DRIVER_OUT)"
UIB_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a bug-fix run stopped by blocking UI findings is refused"
assert_eq "$UIB_SUM" "$(state_sum)" "the blocked run is unchanged"
pass "B4: --accept-ui refuses a bug-fix run stopped by blocking UI findings"

finish_tests
