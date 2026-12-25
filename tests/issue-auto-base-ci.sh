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

# ── 기준 브랜치 CI 환경 미배정(#1366): runner를 배정받지 못한 cancelled job과 그 뒤의 집계 실패뿐이면 게이트는 막지 않고 다시 돌린다. ──
BC_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
BC_HEAD2=cccccccccccccccccccccccccccccccccccccccc
BC_JOBS_ENV='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"success","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
bc_ci() { # $1=head [$2=jobs JSON] — 실패 run 11·통과 run 12. 가짜 gh의 --branch·--commit 조회가 같은 답을 하게 둘 다 채운다.
  local runs=""
  runs="$(jq -cn --arg h "$1" '[{databaseId:11, headSha:$h, status:"completed", conclusion:"failure"}, {databaseId:12, headSha:$h, status:"completed", conclusion:"success"}]')"
  base_ci "$runs"
  printf '%s\n' "$runs" >"$IA_STUB/ci-runs.json"
  printf '%s\n' "${2:-$BC_JOBS_ENV}" >"$IA_STUB/ci-api-jobs.json"
}
# $1=10~59 — 새 후보를 넣어 게이트가 돌게 한다. 라벨을 고친 앞 이슈가 커서를 지금 시각까지 올리므로 갱신 시각은 그보다 뒤(2099년)로 둔다.
bc_tick() { ia_issue "$1" alice "" "$ACC" "2099-01-01T00:00:$1Z"; ia run >/dev/null 2>&1; }
bc_reruns() { grep -c '^run rerun' "$IA_STUB/gh.log" || true; }
bc_env() { jq -r '.base_ci_env.acme // {} | "\(.head)|\(.reruns)"' "$IA_DATA/issue-auto/state.json"; }

# 환경 미배정뿐이면 새 런을 시작하고 실패 run만 다시 돌리며, 최상위 상태에 head·횟수·시각을 남긴다.
ia_reset
bc_ci "$BC_HEAD"
bc_tick 10
assert_eq 1 "$(ia_starts)" "an unassigned-runner base CI failure does not block a new run"
assert_eq 0 "$(ia_ev_count skipped base_ci_failed)" "no skipped base_ci_failed for an unassigned-runner failure"
assert_eq "run rerun 11 --failed" "$(grep '^run rerun' "$IA_STUB/gh.log" || true)" "only the failed base run is rerun"
assert_eq "$BC_HEAD|1" "$(bc_env)" "state records base_ci_env head and reruns"
assert_eq true "$(jq '.base_ci_env.acme.at != null' "$IA_DATA/issue-auto/state.json")" "state records the base_ci_env rerun time"
pass "issue-auto reruns an unassigned-runner base CI failure without holding the queue (#1366)"

# 기본 간격(15분) 안의 다음 tick은 다시 돌리지 않고 새 런은 시작한다.
bc_tick 11
assert_eq "2|1|$BC_HEAD|1" "$(ia_starts)|$(bc_reruns)|$(bc_env)" "within the default interval the next tick starts a run without another rerun"
pass "issue-auto waits the interval between base CI env reruns (#1366)"

# 간격 0이면 다시 돌리고, 상한 뒤에는 재실행 없이도 새 런을 시작한다. head가 바뀌면 0부터 센다.
ia_reset; ia_conf 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0' 'HM_ISSUE_AUTO_CI_ENV_RERUN_MAX=2'
bc_ci "$BC_HEAD"
bc_tick 10; bc_tick 11
assert_eq "2|2|$BC_HEAD|2" "$(ia_starts)|$(bc_reruns)|$(bc_env)" "interval 0: the second tick reruns again"
bc_tick 12
assert_eq "3|2|0" "$(ia_starts)|$(bc_reruns)|$(ia_ev_count skipped base_ci_failed)" "past the rerun limit a run still starts without a rerun"
pass "issue-auto limits base CI env reruns and keeps the queue moving afterwards (#1366)"

bc_ci "$BC_HEAD2"
bc_tick 13
assert_eq "4|3|$BC_HEAD2|1" "$(ia_starts)|$(bc_reruns)|$(bc_env)" "a new base head restarts the rerun count"
pass "issue-auto counts base CI env reruns per head (#1366)"

# 재실행 호출이 실패해도 새 런을 막지 않고, 간격 안에서 반복해 부르지 않는다.
ia_reset
bc_ci "$BC_HEAD"
: >"$IA_STUB/ci-rerun-fail"
bc_tick 10
assert_eq "1|1|0" "$(ia_starts)|$(bc_reruns)|$(ia_ev_count skipped base_ci_failed)" "a failed rerun call does not block the run"
bc_tick 11
assert_eq "2|1" "$(ia_starts)|$(bc_reruns)" "a failed rerun call is not repeated within the interval"
pass "issue-auto does not block or retry at once when the base CI rerun call fails (#1366)"

# 그 head가 verifying 기록의 병합 커밋이면 병합 뒤 검증이 재실행을 맡는다 — 게이트는 다시 돌리지 않는다.
ia_reset
bc_ci "$BC_HEAD"
ia_issue 90 alice harness:pr-open "$ACC"
# 병합 뒤 검증 쪽은 방금 다시 돌린 것으로 둬(간격 15분) 이 tick에 스스로 재실행하지 않게 한다.
ia_conf 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=15' 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
jq --arg mc "$BC_HEAD" --argjson now "$(date +%s)" '.issues["acme#90"] = {project:"acme", id:"90", status:"verifying",
    pr:"https://github.com/acme/svc/pull/90", merge_commit:$mc, merged_epoch:$now,
    post_merge:{target_ci:{status:"env_rerunning", merge_commit:$mc, env_reruns:1, env_at:$now}}}' \
  "$IA_DATA/issue-auto/state.json" >"$IA_DATA/issue-auto/state.json.x" && mv "$IA_DATA/issue-auto/state.json.x" "$IA_DATA/issue-auto/state.json"
bc_tick 10
assert_eq "1|0|0|verifying" "$(ia_starts)|$(bc_reruns)|$(ia_ev_count skipped base_ci_failed)|$(ia_rec 90 .status)" "the gate leaves a head that a verifying record owns to the post-merge check"
pass "issue-auto does not rerun a base head twice when a verifying record owns it (#1366)"

# 실제 job 실패가 섞이면(미배정보다 먼저 시작, 또는 뒤에 시작해 집계 job까지 실패) 코드 실패로 막고 다시 돌리지 않는다.
BC_JOBS_MIX_EARLY='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
BC_JOBS_MIX_LATE='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"lint","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:25Z","completed_at":"2026-12-01T00:10:35Z"}]}'
for jobs in "$BC_JOBS_MIX_EARLY" "$BC_JOBS_MIX_LATE"; do
  ia_reset; ia_conf 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
  bc_ci "$BC_HEAD" "$jobs"
  bc_tick 10
  assert_eq "0|0|1" "$(ia_starts)|$(bc_reruns)|$(ia_ev_count skipped base_ci_failed)" "a real job failure mixed with unassigned jobs still blocks the queue"
done
pass "issue-auto blocks on real base CI failures mixed with unassigned jobs (#1366)"

finish_tests
