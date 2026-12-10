#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — approval auto가 대신하지 않는 멈춤 설명과 resume --accept-ui(#926)
# UI 미검증(ui_unverified)으로 멈춘 실행을 사람이 터미널에서 수용하면 publish부터 그래프대로 잇는다. 대상이 아닌 실행·blocking finding은 거부한다.
# 실행: bash tests/run.sh workflow-accept-ui
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"

export FAKE_PROTECTION=classic HM_MERGE_POLL_SECONDS=0 HM_MERGE_PENDING_POLL_SECONDS=0
UI_GATE="approval auto는 Brief 승인만 대신한다. 이 멈춤은 UI 미검증 수용이라 사람이 정한다"
BASELINE_GATE="approval auto는 Brief 승인만 대신한다. 이 멈춤은 기준점 변경 수용이라 사람이 정한다"
ACC_REASON="스토리북 대체 렌더 차이 0"
REVIEW_GRAPH_TEMPLATE="$ROOT/templates/review/references/review-graph.json"
FEATURE_GRAPH_TEMPLATE="$ROOT/templates/implement-feature/references/feature-delivery-graph.json"
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "$3 (unexpected: $2)"; }
state_file() { find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1; }
run_dir() { dirname "$(state_file)"; }
run_path() { run_state '[.history[] | "\(.from)>\(.to)"] | join(" ")'; }
# scenario [workflow] → approval auto·pr-only로 시작한다(화면 시나리오가 있는 Brief는 *acc_* 시나리오가 낸다).
acc_start() {
  new_driver_repo "$1"
  with_policy pr-only auto
  driver start --workflow "${2:-feature}" --runtime codex --request "add feature"
}
# scenario level [graph-filter] → 작업 브랜치 feat/add-feature에 변경을 커밋하고 review를 시작한다(workflow-review-delivery의 rvd_run과 같은 준비).
acc_review() {
  new_driver_repo "$1"
  commit_review_doc
  with_policy pr-only auto
  as_host_repo github.com/acme/app
  jq '.merge_policy = {base: "main", verify: ["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  if [[ -n "${3:-}" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$3" "$REVIEW_GRAPH_TEMPLATE" >"$DRIVER_REPO/.ai-harness/workflows/review-graph.json"
  fi
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" branch -M main
  git -C "$DRIVER_REPO" push -q origin main 2>/dev/null
  git -C "$DRIVER_REPO" fetch -q origin
  git -C "$DRIVER_REPO" checkout -q -b feat/add-feature
  echo change >"$DRIVER_REPO/feature.txt"
  git -C "$DRIVER_REPO" add feature.txt && git -C "$DRIVER_REPO" commit -qm "feat: change"
  [[ -z "$2" ]] || printf 'HM_DELIVERY_LEVEL=%s\n' "$2" >>"$DRIVER_TMP/data/config"
  driver start --workflow review --runtime codex --request "review my work branch"
}
# 상태를 바꾸지 않고 거부하는지: 실행 전후 state.json 바이트가 같고 종료 코드가 기대값이다.
refuse_unchanged() { # expected-rc description args...
  local want="$1" what="$2" before
  shift 2
  before="$(<"$(state_file)")"
  driver_tty "$@"
  assert_eq "$want" "$DRIVER_RC" "$what: exit code"
  assert_eq "$before" "$(<"$(state_file)")" "$what: the state file is unchanged"
}
# 수용 뒤 publish가 돌았고 수용 기록이 state·progress.log·PR 본문에 남았는지.
assert_accepted() { # description
  assert_contains "$(run_path)" "user_decision>publish publish>remote_ci" "$1: the run continues from publish through remote CI"
  assert_eq "ui_unverified_accepted:$ACC_REASON" "$(run_state '.history[] | select(.from == "user_decision") | "\(.outcome):\(.reason)"')" "$1: history records the acceptance and the reason"
  assert_eq "terminal:$ACC_REASON" "$(run_state '"\(.ui_review.accepted.source):\(.ui_review.accepted.reason)"')" "$1: state records who accepted and why"
  assert_contains "$(<"$FAKE_LOG")" "gh pr create" "$1: publish opened a pull request"
  assert_contains "$(<"$FAKE_LOG.pr-body")" "UI 미검증 항목을 사람이 수용함: " "$1: the PR body says a person accepted the unverified UI"
  assert_contains "$(<"$FAKE_LOG.pr-body")" "${ACC_ITEM}·$ACC_REASON" "$1: the PR body names the unverified item and the reason"
  assert_contains "$(<"$(run_dir)/progress.log")" "UI 미검증 항목을 사람이 수용함: ${ACC_ITEM}·$ACC_REASON (resume --accept-ui)" "$1: progress.log records the acceptance"
  assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "$1: publish committed the reviewed tree; nothing is left for a person to commit"
}
ACC_ITEM="390px: 브라우저 에뮬레이션 실패"

# AC1·AC7·AC3: feature가 UI 미검증으로 멈추면 결과와 status가 사람이 정할 멈춤이라고 설명하고 resume --accept-ui를 안내한다.
# 터미널이 없으면(대화에 "승인"이 있어도) 상태를 바꾸지 않고 20, 터미널에서 수용하면 publish → remote_ci → done.
acc_start acc_unverified
assert_eq "20:user_decision:unverified:0" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status):$(run_state .ui_review.blocking)" "the run stops at user_decision with an unverified UI and no blocking finding"
assert_contains "$DRIVER_OUT" "$UI_GATE" "the stop says approval auto does not decide this"
assert_contains "$DRIVER_OUT" 'resume --accept-ui [--reason "<사유>"]' "the stop names the command that continues"
assert_not_contains "$DRIVER_OUT" "verify and publish by hand" "the stop no longer asks to publish by hand"
driver status
assert_contains "$DRIVER_OUT" "$UI_GATE" "status says approval auto does not decide this"
assert_contains "$DRIVER_OUT" "resume --accept-ui" "status names the command that continues"
before="$(<"$(state_file)")"
driver resume --accept-ui --reason "$ACC_REASON"
assert_eq "20" "$DRIVER_RC" "without a terminal --accept-ui stops at user_decision"
assert_contains "$DRIVER_OUT" '터미널에서 resume --accept-ui로 수용한다. 대화의 "승인"은 받지 않는다' "without a terminal it says to accept from a terminal"
assert_eq "$before" "$(<"$(state_file)")" "without a terminal the state is unchanged"
say_in_claude "승인"
driver resume --accept-ui --reason "$ACC_REASON"
assert_eq "20" "$DRIVER_RC" "an approval typed in the conversation does not accept the UI"
assert_eq "$before" "$(<"$(state_file)")" "an approval in the conversation leaves the state unchanged"
TTY_ANSWER=n refuse_unchanged 20 "a terminal answer other than y" resume --accept-ui --reason "$ACC_REASON"
driver_tty resume --accept-ui --reason "$ACC_REASON"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a person accepting from a terminal lets the run finish through publish and remote CI"
assert_contains "$DRIVER_OUT" "어긋난 항목: $ACC_ITEM" "the terminal shows the unverified items before asking"
assert_contains "$DRIVER_OUT" "UI: unverified items accepted by a person" "done does not call the accepted UI verified"
assert_accepted feature
assert_eq "$(run_state .reviewed_tree)" "$(git -C "$DRIVER_REPO" rev-parse "HEAD^{tree}")" "publish committed the tree the person accepted"
# AC5: 끝난 실행은 대상이 아니다.
refuse_unchanged 2 "feature done" resume --accept-ui
assert_contains "$DRIVER_OUT" "nothing to accept" "a finished run has nothing to accept"
pass "feature: a ui_unverified stop is explained, refused without a terminal, and accepted from a terminal through publish"

# AC3: bug-fix도 같은 수용 경로로 publish까지 간다. 사유가 없으면 PR 본문에 '사유 미기재'로 쓴다.
acc_start bugfix_acc_unverified bug-fix
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "the bug fix stops with an unverified UI"
assert_contains "$DRIVER_OUT" "$UI_GATE" "the bug-fix stop says approval auto does not decide this"
driver_tty resume --accept-ui --reason "$ACC_REASON"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an accepted bug fix finishes through publish and remote CI"
assert_accepted bug-fix
refuse_unchanged 2 "bug-fix done" resume --accept-ui
acc_start bugfix_acc_unverified_noreason bug-fix
driver_tty resume --accept-ui
assert_eq "0" "$DRIVER_RC" "acceptance without a reason continues"
assert_contains "$(<"$FAKE_LOG.pr-body")" "UI 미검증 항목을 사람이 수용함: ${ACC_ITEM}·사유 미기재" "a missing reason is written as 사유 미기재"
pass "bug-fix: an accepted ui_unverified stop goes through publish, and a missing reason is named"

# AC3: review 전달 대상(개인 단계 merge)도 수용하면 전달 Brief·승인을 남기고 publish → remote_ci → merge로 간다.
acc_review rvd_acc_unverified merge
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "the delivered review stops with an unverified UI"
assert_contains "$DRIVER_OUT" "$UI_GATE" "the review stop says approval auto does not decide this"
driver_tty resume --accept-ui --reason "$ACC_REASON"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an accepted review is delivered"
assert_accepted review
assert_eq "delivery-level:true" "$(run_state '"\(.approval.source):\(.approval.brief_hash == .brief_hash)"')" "the delivery level approves the rewritten run brief as on the ui_verified edge"
assert_contains "$(run_path)" "remote_ci>merge" "the accepted review goes on to merge"
# AC5: 전달 대상이 아닌 review는 이어 갈 publish가 없다.
acc_review rvd_acc_unverified_local ""
assert_eq "20:unverified" "$DRIVER_RC:$(run_state .ui_review.status)" "a review that does not deliver also stops with an unverified UI"
assert_not_contains "$DRIVER_OUT" "resume --accept-ui" "a review without publish is not offered --accept-ui"
refuse_unchanged 2 "review without delivery" resume --accept-ui
assert_contains "$DRIVER_OUT" "does not deliver" "the refusal says the review has no publish to continue to"
pass "review: a delivered review accepts a ui_unverified stop and one without delivery refuses it"

# AC4: feature에서 개인 단계가 merge면 수용 뒤 merge 노드까지 간다.
merge_run merge_acc_unverified "$MP_BASIC"
assert_eq "20:unverified" "$DRIVER_RC:$(run_state .ui_review.status)" "the merge-level run stops with an unverified UI"
DRIVER_DATA_OVERRIDE="$MR_DATA" driver_tty resume --accept-ui --reason "$ACC_REASON"
assert_contains "$(run_path)" "user_decision>publish publish>remote_ci remote_ci>merge" "the accepted run reaches the merge node"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the accepted run is merged and verified"
pass "feature with delivery level merge reaches merge after the acceptance"

# AC6: blocking finding으로 멈춘 실행은 수용하지 않는다(verified+blocking으로 unverified에 내려간 feature·bug-fix, issues로 멈춘 review).
acc_start acc_blocking
assert_eq "20:unverified:1" "$DRIVER_RC:$(run_state .ui_review.status):$(run_state .ui_review.blocking)" "verified with a blocking finding stops as unverified with the blocking count"
assert_not_contains "$DRIVER_OUT" "resume --accept-ui" "a blocking stop is not offered --accept-ui"
refuse_unchanged 2 "feature blocking" resume --accept-ui
assert_contains "$DRIVER_OUT" "1 blocking UI finding" "the refusal names the blocking finding"
acc_start bugfix_acc_blocking bug-fix
assert_eq "20:unverified:1" "$DRIVER_RC:$(run_state .ui_review.status):$(run_state .ui_review.blocking)" "the bug fix with a blocking finding stops as unverified"
refuse_unchanged 2 "bug-fix blocking" resume --accept-ui
acc_review rvd_acc_issues merge '.limits.max_repair_attempts = 0'
assert_eq "20:user_decision:issues" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "a review with UI issues past the repair limit stops for a person"
refuse_unchanged 2 "review issues" resume --accept-ui
assert_contains "$DRIVER_OUT" "status issues" "the refusal says the review found blocking UI issues"
pass "runs stopped by a blocking UI finding cannot be accepted"

# AC5: 대상이 아닌 멈춤 — 승인 대기, 수리 한도로 사람에게 간 실행.
new_driver_repo acc_waiting
with_policy pr-only ""
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "a human-approval run waits for approval"
refuse_unchanged 2 "waiting for approval" resume --accept-ui
new_driver_repo review_blocks
with_policy pr-only auto
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq '.limits.max_repair_attempts = 0' "$FEATURE_GRAPH_TEMPLATE" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm graph
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "the repair limit hands the run to a person"
refuse_unchanged 2 "repair limit" resume --accept-ui
assert_contains "$DRIVER_OUT" "did not stop at ui_review" "the refusal says the stop is not a ui_unverified stop"
pass "runs that are not stopped by ui_unverified refuse --accept-ui and keep their state"

# AC2: 기준점이 바뀌어 멈추면 결과와 status가 사람이 정할 멈춤이라고 설명하고 resume --accept-changes를 안내한다.
new_driver_repo acc_baseline
with_policy pr-only ""
driver start --runtime codex --request "add feature"
echo outside >"$DRIVER_REPO/outside.txt"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "a change while waiting stops the resume"
assert_contains "$DRIVER_OUT" "$BASELINE_GATE" "the baseline stop says approval auto does not decide this"
assert_contains "$DRIVER_OUT" "이어 가기: resume --accept-changes" "the baseline stop names the command that continues"
driver status
assert_contains "$DRIVER_OUT" "$BASELINE_GATE" "status explains the baseline stop"
assert_contains "$DRIVER_OUT" "resume --accept-changes" "status names the command that continues"
pass "a baseline_changed stop explains that a person accepts the change and how"

# AC8: --accept-ui는 resume만 받고, --reason은 resume에서 --accept-ui와 함께일 때만 받는다.
driver approve --accept-ui
assert_eq "2" "$DRIVER_RC" "approve does not take --accept-ui"
driver start --runtime codex --request "add feature" --accept-ui
assert_eq "2" "$DRIVER_RC" "start does not take --accept-ui"
driver resume --reason "x"
assert_eq "2" "$DRIVER_RC" "resume takes --reason only with --accept-ui"
driver resume --accept-ui --accept-changes
assert_eq "2" "$DRIVER_RC" "--accept-ui does not go with --accept-changes"
pass "--accept-ui and its --reason are options of resume only"

finish_tests
