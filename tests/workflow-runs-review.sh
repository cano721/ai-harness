#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — review 러너(수리 승인·반복)
# 실행: bash tests/run.sh workflow-runs-review
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# review: 승인 노드가 없는 그래프다. 수리는 사람이 동의한 뒤에만 하고, 커밋하지 않는다.
review_run() { # scenario → 커밋 안 된 변경을 검토하기 시작한다
  new_driver_repo "$1"
  echo change >"$DRIVER_REPO/feature.txt"
  driver start --workflow review --runtime codex --request "review my uncommitted change"
}
review_run rv_clean
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a review without blocking findings is done"
assert_eq "scope read-only schema=yes;inspect workspace-write schema=yes add-dir=yes;" "$(tr '\n' ';' <"$FAKE_LOG")" "the initial review runs commands and keeps its evidence in the run directory"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(run_state .diff_base)" "the review measures the change from the base the scope node named"
new_driver_repo rv_empty
driver start --workflow review --runtime codex --request "review my uncommitted change"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a review with nothing to review stops instead of passing"
assert_contains "$DRIVER_OUT" "nothing to review" "the person is told the review target is empty"
review_run rv_blocks
assert_eq "10:waiting_approval:classify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "blocking findings wait for the person before any repair"
assert_contains "$DRIVER_OUT" "feature.txt: missing case" "the person sees the findings to repair"
assert_contains "$DRIVER_OUT" "수리하지 않으면 여기서 끝난다" "the person can keep the review without a repair"
driver resume
assert_eq "10:1" "$DRIVER_RC:$(grep -c '^inspect ' "$FAKE_LOG")" "resume without approval keeps waiting and does not review again"
driver_tty_approve
assert_eq "0:done:1:terminal" "$DRIVER_RC:$(run_state .status):$(run_state .attempts):$(run_state .approval.source)" "a terminal-approved repair goes through verify and re-review to done"
# 리뷰 노드는 데이터 조회가 있는 변경에서 대량 조회의 "건수 상한 × 행 크기"를 근거로 적는다. 조회가 없는 변경(프론트 등)에는 적용하지 않는다. (#499)
for node in inspect re_review; do
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "row-count bound × row size" "$node checks bulk reads by row-count bound × row size"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "skip it for changes without such data access" "$node skips the bulk read check without data access"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "neither is a caller/receiver count mismatch on a write path or when the receiving query reads only the small columns it needs" "$node does not flag the bound of a write path or a small projection"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "do not leave it out because its definition is outside the diff when its caller is inside it" "$node keeps an existing query whose caller changed"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "pulled in by fetch joins or association loading and those in other modules" "$node sizes rows from the entities a query pulls in"
  # 명령을 실행하는 리뷰(#834): 못 돌린 것 기록, git 상태·원격 쓰기 금지, 기준 비교는 저장소 밖에서
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "could not run" "$node records what it could not run"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "Do not change git state" "$node is told not to change git state"
  assert_contains "$(<"$FAKE_LOG.$node.prompt")" "git show" "$node compares with the base without touching the working tree"
done
assert_eq "repair;re_review" "$(tail -n 2 "$FAKE_LOG" | cut -d' ' -f1 | paste -sd ';' -)" "every repair is followed by checks and re-review"
assert_eq "fixed:1" "$(<"$DRIVER_REPO/feature.txt"):$(git -C "$DRIVER_REPO" rev-list --count HEAD)" "the repair stays uncommitted in the working tree"
assert_contains "$DRIVER_OUT" "left uncommitted" "the outcome says the repair is not committed"
review_run rv_decision
assert_eq "20:user_decision:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a finding that needs a product decision goes to a person"
review_run scope_bad_base
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a review base that is not a commit stops the run"
review_run scope_nocheck
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a repair needs a verification command"
new_driver_repo rv_auto
with_policy pr-only auto
echo change >"$DRIVER_REPO/feature.txt"
driver start --workflow review --runtime codex --request "review my uncommitted change"
assert_eq "0:done:auto-policy:0" "$DRIVER_RC:$(run_state .status):$(run_state .approval.source):$(run_state '.checkpoints | length')" "approval auto authorizes the repair, and review never commits"
pass "bug-fix and review graphs run through the same runner (review approval and repair)"

# decline(#896): 수리 동의를 기다리는 실행을 수리하지 않고 끝낸다. 그때까지의 finding과 사유를 남기고 user_decision으로 끝난다.
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
tree_print() { git -C "$DRIVER_REPO" status --porcelain; git -C "$DRIVER_REPO" diff HEAD; }
review_run rv_decline
assert_eq "10:waiting_approval:classify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a blocking finding waits for repair consent before decline"
assert_contains "$DRIVER_OUT" "decline --run" "the repair consent guidance shows how to decline"
tree_before="$(tree_print)"
rv_run_id="$(run_state .run_id)"
driver decline --run "$rv_run_id" --reason "keep it as a report"
assert_eq "20:user_decision:user_decision" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "decline ends the run for a person without repairing"
assert_contains "$DRIVER_OUT" "repair declined: keep it as a report" "the outcome names the decline and its reason"
assert_contains "$DRIVER_OUT" "- feature.txt: missing case" "the outcome lists the findings left unrepaired"
assert_contains "$(<"$(run_dir)/unresolved.json")" "feature.txt: missing case" "the findings at the time of decline are kept as the review result"
assert_not_file "$FAKE_LOG.repair.prompt"
assert_eq "$tree_before" "$(tree_print)" "decline does not touch the working tree"
assert_eq "null" "$(run_state .awaiting)" "decline clears the pending repair consent"
review_run rv_decline_default
driver decline
assert_eq "20" "$DRIVER_RC" "decline without --run declines the latest run"
assert_contains "$DRIVER_OUT" "repair declined: declined with the decline command" "decline without --reason gives the default reason"
pass "review: decline ends a run waiting for repair consent without repairing (#896)"

# decline은 수리 동의 대기가 아닌 실행을 바꾸지 않는다: 기능 Brief 승인 대기, 끝난 review.
state_sha() { shasum -a 256 "$(run_dir)/state.json" 2>/dev/null | cut -d' ' -f1 || sha256sum "$(run_dir)/state.json" | cut -d' ' -f1; }
new_driver_repo rv_decline_feature
driver start --runtime codex --request "add feature"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a feature brief waits for approval"
sha_before="$(state_sha)"
driver decline
assert_eq "2" "$DRIVER_RC" "decline refuses a feature brief approval wait"
assert_contains "$DRIVER_OUT" "nothing to decline" "the refusal says there is nothing to decline"
assert_eq "$sha_before" "$(state_sha)" "a refused decline leaves the feature run state as it was"
review_run rv_clean_decline
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a clean review is done"
sha_before="$(state_sha)"
driver decline
assert_eq "2" "$DRIVER_RC" "decline refuses a finished review"
assert_contains "$DRIVER_OUT" "nothing to decline" "the refusal on a finished review says there is nothing to decline"
assert_eq "$sha_before" "$(state_sha)" "a refused decline leaves the finished review state as it was"
pass "review: decline refuses runs that do not wait for repair consent (#896)"

# verify 실패로 다시 수리할 때(#896) repair 프롬프트는 동의한 finding을 싣고 그것과 그에 연결된 검사 실패만 고치게 한정한다.
FAKE_CHECK="test -f $DRIVER_TMP/rv_scope_fail.seen || { touch $DRIVER_TMP/rv_scope_fail.seen; false; }"
review_run rv_scope_fail
driver_tty_approve
unset FAKE_CHECK
assert_eq "0:done:2" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a failed check after repair goes back to repair"
repair_prompt="$(<"$FAKE_LOG.repair.prompt")"
assert_contains "$repair_prompt" "Fix only the agreed findings below and the check failures caused by fixing them" "the second repair is limited to the agreed findings"
assert_contains "$repair_prompt" "outside the agreed scope (unrelated to these findings) must not be fixed; report it in your output instead" "a failure outside the agreed scope is only reported"
assert_contains "$repair_prompt" "feature.txt: missing case" "the second repair carries the agreed finding"
FAKE_CHECK="test -f $DRIVER_TMP/rv_scope_feature.seen || { touch $DRIVER_TMP/rv_scope_feature.seen; false; }"
start_and_approve rv_scope_feature
unset FAKE_CHECK
[[ -f "$FAKE_LOG.repair.prompt" ]] || fail "the feature run repairs its failed check (rc=$DRIVER_RC log=$(tr '\n' ';' <"$FAKE_LOG"))"
case "$(<"$FAKE_LOG.repair.prompt")" in *"Fix only the agreed findings"*) fail "the feature repair prompt is not limited to agreed findings" ;; esac
pass "review: a repair after failed checks is limited to the agreed findings (#896)"

finish_tests
