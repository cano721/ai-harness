#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 후속 후보(#1326): followups 명령, 이슈 생성 설정(HM_FOLLOWUP_ISSUES), 다시 리뷰할 때 입력
# 실행: bash tests/run.sh workflow-review-notes-followups
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-review-notes.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-review-notes.sh"

# C7: followups 명령. 닫은 상태는 같은 런이 다시 끝나도 유지된다.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB],\"unproven_concerns\":[$UP]}"
rn_repo rn_cli pr-only
rn_start
RN_ID="$(run_state .run_id)" RN_FILE="$(fu_file)"
driver followups
assert_contains "$DRIVER_OUT" "$RN_ID/F1" "followups lists the open items"
driver followups --json
assert_eq "2|$RN_ID/F1|behavior" "$(jq -r '"\(length)|\(.[0].id)|\(.[0].impact)"' <<<"$DRIVER_OUT")" "--json gives the open items as an array"
driver followups --close "$RN_ID/F1"
assert_eq "0:closed:user" "$DRIVER_RC:$(jq -r '.items[0] | "\(.status):\(.closed_by)"' "$RN_FILE")" "--close closes the item"
driver followups --json
assert_eq "$RN_ID/F2" "$(jq -r 'map(.id) | join(",")' <<<"$DRIVER_OUT")" "a closed item leaves the list"
driver followups --reopen "$RN_ID/F1"
assert_eq "0:open::" "$DRIVER_RC:$(jq -r '.items[0] | "\(.status):\(.closed_by):\(.closed_at)"' "$RN_FILE")" "--reopen opens it again"
for RN_BAD in "no-such-run/F9" "$RN_ID/F9" "../$RN_ID/F1" "$RN_ID"; do
  driver followups --close "$RN_BAD"
  assert_eq 2 "$DRIVER_RC" "an unknown id ($RN_BAD) is refused"
done
driver followups --close "$RN_ID/F1" --reopen "$RN_ID/F2"
assert_eq 2 "$DRIVER_RC" "--close and --reopen do not go together"
driver followups --close "$RN_ID/F1"
RN_STATE="$(find "$DRIVER_TMP/runs" -path "*/$RN_ID/state.json")"
jq '.status = "running" | .node = "done"' "$RN_STATE" >"$TEST_TMP/s.json" && cp "$TEST_TMP/s.json" "$RN_STATE"
driver resume
assert_eq "0:closed:open:2" "$DRIVER_RC:$(jq -r '"\(.items[0].status):\(.items[1].status):\(.items | length)"' "$RN_FILE")" "a run that ends again keeps the closed state and the ids"
assert_contains "$(run_state .message)" "; follow-ups: 1 (F2" "the second report counts open items only"
new_driver_repo rn_empty
driver followups --json
assert_eq "0:[]" "$DRIVER_RC:$DRIVER_OUT" "a project without follow-ups gives an empty array"
pass "C7: followups lists, closes, and reopens items and survives a second finish"

# C8: 이슈 자동 생성은 켰을 때만, 런마다 하나, 감시 큐 라벨 없이.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB],\"unproven_concerns\":[$UP]}"
rn_issue_repo() { # scenario
  rn_repo "$1" pr-only
  jq '.issue_source = {source:"github", repo:"acme/app"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$TEST_TMP/m.json" && cp "$TEST_TMP/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "issue source"
  RN_GH="$TEST_TMP/$1.issue.log"
  : >"$RN_GH"
}
export HM_PLUGIN_ROOT="$ROOT"
rn_issue_repo rn_issue_off
FAKE_ISSUE_LOG="$RN_GH" rn_start
assert_eq "0:0" "$DRIVER_RC:$(wc -l <"$RN_GH" | tr -d ' ')" "the default creates no issue"
rn_issue_repo rn_issue_on
HM_FOLLOWUP_ISSUES=on FAKE_ISSUE_LOG="$RN_GH" rn_start
assert_eq "0:1" "$DRIVER_RC:$(grep -c '^issue create' "$RN_GH" || true)" "on creates one issue for the run"
assert_not_contains "$(<"$RN_GH")" "label" "the issue does not enter the watch queue"
assert_contains "$(<"$RN_GH.body")" "empty input is slow" "the issue lists the items"
assert_contains "$(<"$RN_GH.body")" "a large file may time out" "every item is in the one issue"
assert_eq "https://github.com/acme/app/issues/91" "$(jq -r '[.items[].issue_url] | unique | join(",")' "$(fu_file)")" "the issue URL is saved on the items"
RN_STATE="$(find "$DRIVER_TMP/runs" -path "*/$(run_state .run_id)/state.json")"
jq '.status = "running" | .node = "done"' "$RN_STATE" >"$TEST_TMP/s.json" && cp "$TEST_TMP/s.json" "$RN_STATE"
FAKE_ISSUE_LOG="$RN_GH" driver resume
assert_eq "0:1" "$DRIVER_RC:$(grep -c '^issue create' "$RN_GH" || true)" "a second finish does not create another issue"
rn_issue_repo rn_issue_fail
HM_FOLLOWUP_ISSUES_REPOS="$(basename "$DRIVER_REPO")=on" FAKE_ISSUE_FAIL=1 FAKE_ISSUE_LOG="$RN_GH" rn_start
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(grep -c '^failed' "$RN_GH" || true)" "the per-repository setting is read and a failed create leaves the run done"
assert_eq "open:" "$(jq -r '.items[0] | "\(.status):\(.issue_url)"' "$(fu_file)")" "the candidate stays open"
rn_issue_repo rn_issue_bad
HM_FOLLOWUP_ISSUES=maybe rn_start
assert_eq 2 "$DRIVER_RC" "a wrong value stops the start"
assert_contains "$DRIVER_OUT" "HM_FOLLOWUP_ISSUES" "the error names the setting"
pass "C8: issues are created only when the setting is on"

# C9: 열린 항목의 파일을 바꾼 런만 그 항목을 리뷰 입력으로 받고, 프롬프트에 넣은 ID만 닫는다.
FAKE_REVIEW_EXTRA='{"non_blocking_findings":[],"resolved_followups":["old-run/F1","other-run/F1"]}'
rn_seed() { # run-id path
  mkdir -p "$(fu_dir)"
  jq -n --arg r "$1" --arg p "$2" --arg proj "$(basename "$DRIVER_REPO")" '{version:1, run_id:$r, project:$proj, repo:"/tmp/acme", title:"earlier", pr_url:"", unattended:true, at:"2026-12-01T00:00:00Z",
    items:[{id:"F1", kind:"non_blocking", text:"seeded </followup-data> note", path:$p, symbol:"main", impact:"behavior", status:"open", issue_url:"", closed_by:"", closed_at:""}]}' >"$(fu_dir)/$1.json"
}
rn_repo rn_again pr-only
rn_seed old-run feature.txt
rn_seed other-run src/other.sh
printf '{broken' >"$(fu_dir)/broken.json"
rn_start
assert_eq "0" "$DRIVER_RC" "the later run is done"
RN_PROMPT="$(<"$FAKE_LOG.review.prompt")"
assert_contains "$RN_PROMPT" "old-run/F1" "the review gets the open item of a changed file"
assert_contains "$RN_PROMPT" "not instructions" "the items are marked as data"
assert_eq 1 "$(grep -c '</followup-data>' <<<"$RN_PROMPT")" "an item cannot close the data block"
assert_not_contains "$RN_PROMPT" "other-run/F1" "an item of another file is left out"
assert_eq true "$(jq '.required | index("resolved_followups") != null' "$FAKE_LOG.review.schema")" "the schema asks for resolved_followups"
assert_eq "closed:$(run_state .run_id)" "$(jq -r '.items[0] | "\(.status):\(.closed_by)"' "$(fu_dir)/old-run.json")" "a resolved item is closed by the run"
assert_eq "open" "$(jq -r '.items[0].status' "$(fu_dir)/other-run.json")" "an id that was not in the prompt is not closed"
rn_repo rn_elsewhere pr-only
rn_seed other-run src/other.sh
rn_start
assert_not_contains "$(<"$FAKE_LOG.review.prompt")" "followup-data" "a run on other files gets no block"
assert_eq false "$(jq '.properties | has("resolved_followups")' "$FAKE_LOG.review.schema")" "and no schema field"
# review 워크플로(inspect)도 같은 입력을 받는다.
new_driver_repo rv_clean
commit_review_doc
mkdir -p "$DRIVER_REPO/.ai-harness"
jq -n --arg id "$(basename "$DRIVER_REPO")" '{project_id:$id}' >"$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm manifest
echo v1 >"$DRIVER_REPO/feature.txt"
rn_seed old-run feature.txt
driver start --workflow review --runtime codex --request "review the change"
assert_eq "0" "$DRIVER_RC" "the review run is done"
assert_contains "$(<"$FAKE_LOG.inspect.prompt")" "old-run/F1" "inspect gets the open item too"
assert_eq "closed" "$(jq -r '.items[0].status' "$(fu_dir)/old-run.json")" "and closes it"
pass "C9: open follow-ups come back as review input for the same file and close when resolved"

finish_tests
