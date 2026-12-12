#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 화면 검증 대체 증거 opt-in(#1010): manifest ui_review.accept_substitute 켬/끔 × 대체 렌더 차이 0/있음
# 실행: bash tests/run.sh workflow-publish-ui-substitute
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }

# pr-only 저장소(기준 develop)에서 화면 시나리오가 있는 기능을 승인해 ui_review까지 돌린다.
ui_sub_run() { # scenario accept_substitute-json(빈 값이면 키 없음)
  new_driver_repo "$1"
  with_policy pr-only ""
  jq --arg s "$2" '.merge_policy = {"base":"develop"} | if $s == "" then . else .ui_review = {accept_substitute: ($s | fromjson)} end' \
    "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
  driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  driver resume
}

# U1 켬 × 차이 0: storybook 대체 렌더가 차이 0이면 ui_unverified 대신 publish로 가고, PR 본문에 실제 앱 미검증 범위를 적는다.
ui_sub_run ui_sub_ok_on '"storybook"'
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a zero-difference substitute render of an accepted kind publishes ($DRIVER_OUT)"
assert_contains "$(<"$FAKE_LOG.ui_review.prompt")" "storybook" "ui_review is told which substitute render the repository accepts"
assert_contains "$(<"$(run_dir)/pr-body.md")" "실제 앱 미검증 범위: 심사자: 반려 (storybook, 차이 0)" "the PR body names the scenario not verified in the real app"
assert_eq "1" "$(grep -c '^gh pr create ' "$FAKE_LOG")" "the runner opens the PR"
assert_eq '[{"scenario":"심사자: 반려","kind":"storybook"}]' "$(run_state '.ui_review.substitute_accepted | tojson')" "state keeps the accepted substitute scenarios"
assert_eq "[]" "$(run_state '.ui_review.engines | tojson')" "the substitute render is not listed as a rendered engine"
assert_eq "ui_review.accept_substitute" "$(run_state '.auto_accepted[0].rule')" "state records the rule"
assert_contains "$(grep auto-accepted "$(run_dir)/progress.log")" "ui_review.accept_substitute" "progress.log records the rule"
assert_contains "$(run_state .message)" "auto-accepted: ui_review.accept_substitute" "the final report names the rule"
pass "U1: an accepted substitute render with zero difference publishes and lists the scenario as not verified in the real app"

# U2 켬 × 차이 있음: 차이가 있으면 지금처럼 user_decision(ui_unverified)에서 멈추고 publish하지 않는다.
ui_sub_run ui_sub_diff_on '["storybook"]'
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status)" "a substitute render with a difference is unverified"
assert_contains "$(run_state '.findings | join(";")')" "diff 3" "the reason names the difference"
assert_not_file "$(run_dir)/pr-body.md"
assert_eq "null" "$(run_state '.auto_accepted // null')" "nothing is auto-accepted"
pass "U2: a substitute render with a difference stops at user_decision"

# U3·U4 끔: 키가 없으면 대체 렌더는 차이와 관계없이 미검증이다.
for US_CASE in ui_sub_ok_off ui_sub_diff_off; do
  ui_sub_run "$US_CASE" ""
  assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .node):$(run_state .ui_review.status)" "$US_CASE: without the opt-in a substitute render is unverified"
  assert_contains "$(run_state '.findings | join(";")')" "ui_review.accept_substitute" "$US_CASE: the reason names the missing opt-in"
  assert_not_file "$(run_dir)/pr-body.md"
  assert_eq "null" "$(run_state '.auto_accepted // null')" "$US_CASE: nothing is auto-accepted"
  case "$(<"$FAKE_LOG.ui_review.prompt")" in *"do not put it in unverified"*) fail "$US_CASE: the opt-in sentence is not in the prompt" ;; esac
done
pass "U3/U4: without the opt-in a substitute render never publishes"

finish_tests
