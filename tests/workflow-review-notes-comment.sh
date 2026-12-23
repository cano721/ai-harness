#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 리뷰에서 남은 항목(#1326): 이미 열린 PR에 남기는 코멘트
# 실행: bash tests/run.sh workflow-review-notes-comment
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-review-notes.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-review-notes.sh"

# C5: 원격 CI 수리 뒤 이미 열린 PR로 다시 publish한다. 절이 달라졌을 때만 코멘트를 한 번 남기고, 실패해도 런은 이어진다.
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB]}"
rn_repo ci_fail_once pr-only
rn_start
assert_eq "0:0" "$DRIVER_RC:$(count_log '^gh pr comment')" "an unchanged section is not posted again"
FAKE_REVIEW_EXTRA_2="{\"non_blocking_findings\":[$NB_NONE]}"
rn_repo ci_plain_fail_once pr-only
rn_start
assert_eq "0:1" "$DRIVER_RC:$(count_log '^gh pr comment')" "a changed section is posted once as a comment"
assert_contains "$(<"$FAKE_LOG.pr-comment")" "- rename the helper" "the comment carries the last review's section"
FAKE_REVIEW_EXTRA='{"non_blocking_findings":[]}'
rn_repo rn_open pr-only
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/57 rn_start
assert_eq "0:0" "$DRIVER_RC:$(count_log '^gh pr comment')" "an empty section is never posted"
FAKE_REVIEW_EXTRA="{\"non_blocking_findings\":[$NB]}" FAKE_REVIEW_EXTRA_2=""
rn_repo rn_open_fail pr-only
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/57 FAKE_GH_COMMENT_FAIL=1 rn_start
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(count_log '^gh pr comment')" "a failed comment does not stop the run"
assert_contains "$DRIVER_OUT" "review notes" "the failed comment is reported"
rn_repo bb_notes pr-only
as_host_repo bitbucket.org/acme/app
printf 'https://bitbucket.org/acme/app/pull-requests/7\n' >"$FAKE_LOG.pr-created"
ATLASSIAN_USER=u BITBUCKET_API_TOKEN=t rn_start
assert_eq "0:1" "$DRIVER_RC:$(count_log '^curl POST acme/app/pullrequests/7/comments')" "Bitbucket gets the comment through REST"
assert_contains "$(<"$FAKE_LOG.pr-comment")" "$SECTION" "the Bitbucket comment is the section"
pass "C5: an already open pull request gets the section as one comment"

finish_tests
