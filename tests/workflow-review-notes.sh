#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 리뷰에서 남은 항목(#1326): PR 본문·커밋 메시지 절, 절 없음, 후속 후보 저장과 종료 보고
# 실행: bash tests/run.sh workflow-review-notes
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-review-notes.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-review-notes.sh"

# C1: 마지막 리뷰의 두 종류가 PR 본문의 한 절에 실린다. 줄바꿈은 접고 위치·영향을 함께 적는다.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB],\"unproven_concerns\":[$UP]}"
rn_repo rn_both pr-only
rn_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run with review notes is done"
RN_BODY="$(<"$FAKE_LOG.pr-body")"
assert_contains "$RN_BODY" "$SECTION" "the pull request body has the review notes section"
assert_contains "$RN_BODY" "### Non-blocking"$'\n\n'"- empty input is slow (\`feature.txt\` main · 영향: 동작)" "a non-blocking finding is one line with its place and impact"
assert_contains "$RN_BODY" "### 증명하지 못한 우려"$'\n\n'"- a large file may time out (\`src/b.sh\` · 영향: 데이터)" "an unproven concern has its own heading and a clean path"
assert_not_contains "$RN_BODY" "## 미증명 우려" "the section does not reuse the interrogate heading"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "리뷰에서 남은 항목" "publish is told that the driver appends the section"
assert_eq '["a large file may time out"]' "$(run_state '.unproven_concerns | tojson')" "unproven concerns stay an array of strings in the state"
for RN_T in "impact" "compatibility" "symbol"; do assert_contains "$(<"$FAKE_LOG.review.prompt")" "$RN_T" "the review prompt says how to fill the item fields"; done
assert_eq '["none","behavior","data","compatibility"]' "$(jq -c '.properties.non_blocking_findings.items.properties.impact.enum' "$FAKE_LOG.review.schema")" "the schema limits impact"
FAKE_REVIEW_EXTRA="{\"unproven_concerns\":[$UP]}"
rn_repo rn_one pr-only
rn_start
assert_contains "$(<"$FAKE_LOG.pr-body")" "### 증명하지 못한 우려" "a run with one kind has that heading"
assert_not_contains "$(<"$FAKE_LOG.pr-body")" "### Non-blocking" "and not the other one"
pass "C1: the pull request body lists what the review left, one heading per kind"

# C2: 남은 항목이 없으면 절·후보·보고 문구가 없다.
FAKE_REVIEW_EXTRA='{"non_blocking_findings":[],"unproven_concerns":[]}'
rn_repo rn_none pr-only
rn_start
assert_eq "0" "$DRIVER_RC" "a clean run is done"
for RN_T in "$(<"$FAKE_LOG.pr-body")" "$(<"$FAKE_LOG.publish.prompt")" "$(git -C "$DRIVER_REPO" log -1 --format=%B)"; do
  assert_not_contains "$RN_T" "리뷰에서 남은 항목" "a clean run has no section"
done
assert_not_contains "$DRIVER_OUT" "follow-ups" "a clean run reports no follow-ups"
[[ ! -e "$(fu_dir)" ]] || fail "a clean run saved a follow-up file"
pass "C2: a run without notes adds no section, file, or report line"

# C3: 옛 문자열 항목은 그대로 실리고 후보는 만들지 않는다.
FAKE_REVIEW_EXTRA='{"non_blocking_findings":["old style note"],"unproven_concerns":["old style worry"]}'
rn_repo rn_strings pr-only
rn_start
assert_contains "$(<"$FAKE_LOG.pr-body")" "- old style note" "a string finding is listed"
assert_contains "$(<"$FAKE_LOG.pr-body")" "- old style worry" "a string concern is listed"
assert_eq '["old style worry"]' "$(run_state '.unproven_concerns | tojson')" "the string concern is kept as is"
[[ ! -e "$(fu_dir)" ]] || fail "string items became follow-up candidates"
pass "C3: string items from an older review are listed but are not candidates"

# C4: PR이 없는 direct는 커밋 메시지에 남긴다.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB]}"
rn_repo rn_direct direct
rn_start
assert_eq "0" "$DRIVER_RC" "the direct run is done"
assert_contains "$(git -C "$DRIVER_REPO" log -1 --format=%B)" "$SECTION"$'\n\n'"### Non-blocking" "direct keeps the section in the commit message"
pass "C4: git_policy direct puts the section in the commit message"

# C6: 사람 실행의 보고. 영향이 있는 항목만 후보가 되고 종료 메시지에 보인다.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB,$NB_NONE]}"
rn_repo rn_report pr-only
rn_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "follow-ups do not change the result"
assert_contains "$(run_state .message)" "; follow-ups: 1 (F1 feature.txt main [behavior] empty input is slow)" "the final message counts and names the follow-up"
RN_FILE="$(fu_file)"
assert_file "$RN_FILE"
assert_eq '1|1|F1|behavior|open|feature.txt|main|false' \
  "$(jq -r '[.version, (.items | length), .items[0].id, .items[0].impact, .items[0].status, .items[0].path, .items[0].symbol, .unattended] | map(tostring) | join("|")' "$RN_FILE")" "only the item with an impact is saved"
assert_eq "$(run_state .run_id)|$(basename "$DRIVER_REPO")|$(run_state .publish.pr_url)|add feature" "$(jq -r '"\(.run_id)|\(.project)|\(.pr_url)|\(.title)"' "$RN_FILE")" "the file names the run, project, and pull request"
HM_INTERNAL_SESSION=1 rn_repo rn_unattended pr-only
HM_INTERNAL_SESSION=1 rn_start
assert_eq true "$(jq -r .unattended "$(fu_file)")" "an unattended run is marked for the board"
# 저장에 실패해도 결과는 그대로다.
rn_repo rn_unwritable pr-only
mkdir -p "$DRIVER_TMP/blocked"; : >"$DRIVER_TMP/blocked/followups"
printf 'HM_APPROVAL=auto\n' >"$DRIVER_TMP/blocked/config"
DRIVER_DATA_OVERRIDE="$DRIVER_TMP/blocked" rn_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a failed save leaves the run done"
assert_contains "$DRIVER_OUT" "cannot save the follow-ups" "the failed save is logged"
# project_id가 경로를 벗어나지 못한다.
rn_repo rn_traverse pr-only
jq '.project_id = "../../escape"' "$DRIVER_REPO/.ai-harness/harness.json" >"$TEST_TMP/m.json" && cp "$TEST_TMP/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "odd project id"
rn_start
assert_eq "0" "$DRIVER_RC" "an odd project id still finishes"
[[ ! -e "$DRIVER_TMP/escape" && ! -e "$DRIVER_TMP/data/escape" ]] || fail "the project id escaped the followups folder"
assert_eq 1 "$(find "$DRIVER_TMP/data/followups" -mindepth 2 -maxdepth 2 -path '*escape*' -name "$(run_state .run_id).json" | wc -l | tr -d ' ')" "the odd project id becomes one folder name"
pass "C6: a run reports its follow-ups and saves only the ones with an impact"

finish_tests
