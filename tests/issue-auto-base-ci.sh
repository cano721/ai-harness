#!/usr/bin/env bash
# 이슈 감시 큐의 기준 브랜치 CI 게이트(#1149, HM_ISSUE_AUTO_BASE_CI_GATE 기본 1): 기준 브랜치(develop)의 최신 headSha 실행이 failed면
# 새 런을 띄우지 않고(기록은 queued 유지) tick당 project별 skipped base_ci_failed 1건(base·head_sha)만 남긴다. 회복·게이트 끄기·
# 오래된 head의 실패·조회 실패는 통과. 가짜 gh는 --branch 조회에 base-ci-runs.json(없으면 [], base-ci-error가 있으면 exit 1)을 답한다.
# 공용 준비는 tests/lib-issue-auto.sh.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

base_ci() { # $1=JSON 배열(최신 실행이 앞) — 기준 브랜치 CI 실행 목록을 가짜 gh에 건넨다
  printf '%s\n' "$1" >"$IA_STUB/base-ci-runs.json"
}
BASE_FAIL='[{"headSha":"bbb222","status":"completed","conclusion":"failure"}]'
BASE_OK='[{"headSha":"bbb222","status":"completed","conclusion":"success"}]'

# 기준 브랜치 CI가 깨진 채로 새 런을 띄우면 깨진 기준 위에 PR이 쌓인다 — 최신 head가 failure면 시작하지 않고 queued로 둔다.
# 같은 project 큐 이슈 2개·동시 실행 슬롯 2개여도 skipped base_ci_failed는 tick당 1건이다. 호출은 기준 브랜치를 --branch로 조회한다.
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2'
base_ci "$BASE_FAIL"
ia_issue 61 alice "" "$ACC" "2026-11-02T00:00:00Z"
ia_issue 62 alice "" "$ACC" "2026-11-02T00:00:05Z"
rc=0; ia run >/dev/null 2>&1 || rc=$?
assert_eq 0 "$rc" "a tick that skips on a failed base CI exits 0"
assert_eq 0 "$(ia_starts)" "no worker runs while the base branch CI is failed"
assert_eq 'queued|queued' "$(ia_rec 61 .status)|$(ia_rec 62 .status)" "the issues stay queued"
assert_eq 1 "$(ia_ev_count skipped base_ci_failed)" "one skipped base_ci_failed for the tick (two queued issues, two slots)"
assert_eq 0 "$(ia_ev_count started)" "no started event while the base branch CI is failed"
assert_eq 'develop|bbb222' "$(jq -Rr '[inputs | fromjson? | objects | select(.event == "skipped" and .reason == "base_ci_failed")][0] | "\(.base)|\(.head_sha)"' "$IA_DATA/issue-auto/runs.jsonl")" "the event carries base and head_sha"
assert_contains "$(grep '^run list' "$IA_STUB/gh.log" || true)" "--branch develop" "the base branch is queried with gh run list --branch"
ia run >/dev/null 2>&1
assert_eq 2 "$(ia_ev_count skipped base_ci_failed)" "the next tick records exactly one more skipped event"
assert_eq 0 "$(ia_starts)" "still no worker on the next tick"
pass "issue-auto holds the queue while the base branch CI is failed"

# 기준 브랜치가 고쳐져(success) 다음 tick이 오면 큐는 막힘 없이 시작된다 — 게이트는 상태를 남기지 않는다.
base_ci "$BASE_OK"
ia run >/dev/null 2>&1
assert_eq 2 "$(ia_starts)" "both queued issues start (two slots) once the base branch CI recovers"
assert_eq 2 "$(ia_ev_count skipped base_ci_failed)" "recovery adds no skipped base_ci_failed"
pass "issue-auto starts the queue again after the base branch CI recovers"

# 게이트를 끄면(HM_ISSUE_AUTO_BASE_CI_GATE=0) 기준 CI가 깨져도 예전처럼 시작한다.
ia_reset
ia_conf 'HM_ISSUE_AUTO_BASE_CI_GATE=0'
base_ci "$BASE_FAIL"
ia_issue 63 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "a run starts with the gate off despite a failed base CI"
assert_eq 0 "$(ia_ev_count skipped base_ci_failed)" "the gate off records no skipped base_ci_failed"
pass "issue-auto ignores the base branch CI when the gate is off"

# 오래된 head의 실패는 보지 않는다: 최신 headSha(bbb222)의 실행만 모으므로 옛 head(aaa111)의 failure + 최신 success면 통과.
ia_reset
base_ci '[{"headSha":"bbb222","status":"completed","conclusion":"success"},{"headSha":"aaa111","status":"completed","conclusion":"failure"}]'
ia_issue 64 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "a failure on an older head does not block the latest green head"
assert_eq 0 "$(ia_ev_count skipped base_ci_failed)" "no skipped base_ci_failed for an older head's failure"
pass "issue-auto looks only at the latest base head"

# 조회 실패(gh run list exit 1)는 게이트가 아니다 — 확인하지 못한 채 큐를 멈추지 않는다.
ia_reset
base_ci "$BASE_FAIL"
: >"$IA_STUB/base-ci-error"
ia_issue 65 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "a failed gh run list lets the run start"
assert_eq 0 "$(ia_ev_count skipped base_ci_failed)" "a failed lookup records no skipped base_ci_failed"
pass "issue-auto passes the gate when the base CI lookup fails"

finish_tests
