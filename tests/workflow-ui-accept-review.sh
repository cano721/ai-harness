#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — resume --accept-ui(#926), review 전달(개인 단계 merge): ui_unverified 수용 뒤 전달 엣지로 publish → remote_ci → merge,
# 대상 아닌 실행·MAX_REPAIR 뒤 UI blocking finding 거부, approval auto·대화 "승인"(inspect가 돈 실행)은 수용하지 않음
# 실행: bash tests/run.sh workflow-ui-accept-review
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

export FAKE_PROTECTION=classic HM_SMOKE_RETRY_SECONDS=0 HM_MERGE_POLL_SECONDS=0 HM_MERGE_PENDING_POLL_SECONDS=0
REVIEW_GRAPH_TEMPLATE="$ROOT/templates/review/references/review-graph.json"
UI_WHY="approval auto는 Brief 승인만 대신한다. 이 멈춤은 UI 미검증 수용이라 사람이 정한다"
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
state_sum() { cksum <"$(run_dir)/state.json"; }
# workflow-review-delivery.sh의 rvd_run과 같은 준비: main을 origin에 올리고 작업 브랜치에 변경을 커밋한 뒤 approval auto·단계 merge로 review를 시작한다.
uir_run() { # scenario [graph-filter]
  local scenario="$1" graph="${2:-}"
  new_driver_repo "$scenario"
  commit_review_doc
  with_policy pr-only auto
  as_host_repo github.com/acme/app
  jq '.merge_policy = {base: "main", verify: ["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  if [[ -n "$graph" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$graph" "$REVIEW_GRAPH_TEMPLATE" >"$DRIVER_REPO/.ai-harness/workflows/review-graph.json"
  fi
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" branch -M main
  git -C "$DRIVER_REPO" push -q origin main 2>/dev/null
  git -C "$DRIVER_REPO" fetch -q origin
  git -C "$DRIVER_REPO" checkout -q -b feat/add-feature
  echo change >"$DRIVER_REPO/feature.txt"
  git -C "$DRIVER_REPO" add feature.txt && git -C "$DRIVER_REPO" commit -qm "feat: change"
  printf 'HM_DELIVERY_LEVEL=merge\n' >>"$DRIVER_TMP/data/config"
  driver start --workflow review --runtime codex --request "review my work branch"
}

# R1: 전달 대상 review가 ui_unverified로 멈추면 이유와 명령을 보인다. approval auto도, inspect가 돈 실행의 대화 "승인"도 수용하지 않는다.
uir_run rvd_ui_unverified
UIR_ID="$(run_state .run_id)"
assert_eq "20:user_decision:unverified:true" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status):$(run_state .review_delivery.eligible)" "the delivered review stops at ui_unverified ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "$UI_WHY" "the stop message explains the stop"
assert_contains "$DRIVER_OUT" "resume --run $UIR_ID --accept-ui" "the stop message names the command"
driver status
assert_contains "$DRIVER_OUT" "next: resume --run $UIR_ID --accept-ui" "status names the command"
UIR_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "approval auto does not accept the UI"
say_in_claude "승인"
driver resume --accept-ui
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "a conversation approval does not accept the UI after inspect ran"
assert_contains "$DRIVER_OUT" "a node that runs Bash before approval (inspect)" "the refusal says only a terminal accepts"
assert_eq "$UIR_SUM" "$(state_sum)" "state.json is unchanged"
pass "R1: a delivered review stopped at ui_unverified takes only a terminal answer"

# R2: 터미널 y로 수용하면 전달 엣지(ui_verified_and_delivery)로 publish → remote_ci → merge까지 간다.
driver_tty_approve resume --run "$UIR_ID" --accept-ui --reason "storybook 대체 렌더 확인"
assert_eq "0:done:terminal" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.accepted_by_user.source)" "the accepted review is delivered ($DRIVER_OUT)"
assert_eq "ui_verified_and_delivery:publish" "$(run_state '[.history[] | select(.from == "ui_review")] | last | "\(.outcome):\(.to)"')" "the acceptance takes the delivery edge"
assert_contains "$(run_state '[.history[] | "\(.from)>\(.to)"] | join(" ")')" "user_decision>ui_review ui_review>publish publish>remote_ci remote_ci>merge merge>post_merge_verify" "publish, remote CI, and merge follow"
assert_contains "$(<"$FAKE_LOG.pr-body")" "UI 미검증 항목을 사람이 수용함: 모든 시나리오: 로그인 계정이 문서에 없다·storybook 대체 렌더 확인" "the PR body names the accepted items and the reason"
assert_eq "delivery-level" "$(run_state .approval.source)" "the delivery level still approves the delivery"
pass "R2: resume --accept-ui delivers a review through publish, remote CI, and merge"

# R3: 끝난 실행은 대상이 아니다.
UIR_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a done review run is refused"
assert_eq "$UIR_SUM" "$(state_sum)" "the done run is unchanged"
pass "R3: --accept-ui refuses a finished review run"

# R4: MAX_REPAIR 뒤 UI blocking finding으로 ui_issues_need_user_decision_or_ui_unverified에 간 실행은 거부한다.
uir_run rvd_ui_issues '.limits.max_repair_attempts = 0'
assert_eq "20:user_decision:issues:ui_issues_need_user_decision_or_ui_unverified" \
  "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status):$(run_state '.history[-1].outcome')" "blocking UI findings at the repair limit stop at user_decision ($DRIVER_OUT)"
UIR_SUM="$(state_sum)"
driver resume --accept-ui
assert_eq "2" "$DRIVER_RC" "a review stopped by blocking UI findings is refused"
assert_contains "$DRIVER_OUT" "blocking UI findings" "the refusal names the blocking findings"
assert_eq "$UIR_SUM" "$(state_sum)" "the blocked run is unchanged"
pass "R4: --accept-ui refuses a review stopped by blocking UI findings"

finish_tests
