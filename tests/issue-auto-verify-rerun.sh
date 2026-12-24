#!/usr/bin/env bash
# 이슈 감시 큐의 병합 뒤 target_ci 실패 job 재실행(scripts/issue-auto.sh, #1184): 자동 병합 뒤 병합 커밋 CI(target_ci)가 실패하면
# 그 tick에 실패 실행만 gh run rerun --failed로 다시 돌리고(병합 커밋당 HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX, 기본 1) 결과는 다음 tick이 본다.
# 통과하면 deploy·smoke로 이어 가고, 상한 0·재실행 뒤 실패·재실행 불가면 target_ci_failed(+다시 실행 횟수·실패 job 이름 코멘트)다.
# 가짜 gh(run list·run rerun·run view)와 가짜 auto-merge·smoke를 쓴다. 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_PR="https://github.com/acme/svc/pull/7"
# 가짜 auto-merge: enqueue는 auto_merge_queued, sweep은 아무것도 하지 않는다(병합 기록은 테스트가 직접 남긴다).
cat >"$IA_STUB/auto-merge" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/am.log"
[[ "$1" != sweep ]] || exit 0
echo auto_merge_queued
EOF
# 가짜 smoke: 실행 횟수만 센다.
cat >"$IA_STUB/smoke.sh" <<'EOF'
#!/usr/bin/env bash
n="$(cat "$IA_STUB/smoke-count" 2>/dev/null || echo 0)"; printf '%s\n' "$((n + 1))" >"$IA_STUB/smoke-count"
EOF
chmod +x "$IA_STUB/auto-merge" "$IA_STUB/smoke.sh"
ia_gate_conf() { ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1' "$@"; }
ia_merged() { # $1=번호 [추가 설정...] — 관문 통과(merge-queued) 뒤 auto_merged 기록(병합 커밋 IA_MC)
  ia_reset; ia_gate_conf "${@:2}"
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  [[ "$(ia_rec "$1" .status)" == merge-queued ]] || fail "issue $1 should be merge-queued (got $(ia_rec "$1" .status))"
  mkdir -p "$IA_DATA/harvest-auto"
  jq -cn --arg mc "$IA_MC" --arg pr "$IA_PR" \
    '{at:"2026-12-01T00:00:00Z", event:"auto_merged", project:"acme", scope:"issue", artifact:$pr, merge_commit:$mc}' >>"$IA_DATA/harvest-auto/runs.jsonl"
}
ia_reruns() { grep -c '^run rerun' "$IA_STUB/gh.log" || true; }
ia_full_comment() { cat "$IA_STUB/comments-full.log" 2>/dev/null; }
# 기록의 reason은 다음 회차의 이슈 판정(state:failed)이 덮을 수 있어 사유는 post_merge_failed 이벤트에서 읽는다.
ia_fail_reason() { jq -r --arg k "acme#$1" 'select(.event == "post_merge_failed" and .issue == $k) | .reason' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1; }

# 병합 커밋: 첫 부모 manifest에 smoke_cmd를 둔다(deploy 단계 검증용).
IA_VER="$TEST_TMP/ia-ver"
git clone -q "$IA_ORIGIN" "$IA_VER" 2>/dev/null
git -C "$IA_VER" checkout -q develop
git -C "$IA_VER" config user.email t@example.com; git -C "$IA_VER" config user.name t
# shellcheck disable=SC2016  # smoke_cmd는 저장소 manifest의 셸 문자열 그대로다
jq -n '{project_id:"acme", merge_policy:{base:"develop", smoke_cmd:"\"$IA_STUB/smoke.sh\""}}' >"$IA_VER/.ai-harness/harness.json"
git -C "$IA_VER" commit -qam "policy"
echo feature >"$IA_VER/feature.txt"; git -C "$IA_VER" add -A; git -C "$IA_VER" commit -qm "merge"
IA_MC="$(git -C "$IA_VER" rev-parse HEAD)"
git -C "$IA_VER" push -q origin HEAD:refs/heads/develop 2>/dev/null
git -C "$IA_REPO" fetch -q origin

IA_RUNS_FAILED='[{"databaseId":11,"status":"completed","conclusion":"failure"},{"databaseId":12,"status":"completed","conclusion":"success"}]'
IA_RUNS_PASSED='[{"databaseId":11,"status":"completed","conclusion":"success"},{"databaseId":12,"status":"completed","conclusion":"success"}]'
IA_RUNS_PENDING='[{"databaseId":11,"status":"in_progress","conclusion":""},{"databaseId":12,"status":"completed","conclusion":"success"}]'
IA_JOBS='{"jobs":[{"name":"test (1)","conclusion":"failure"},{"name":"lint","conclusion":"success"}]}'

# V1. 실패 → 재실행(그 tick은 rerunning) → 다음 tick 통과 → deploy 단계 smoke → done.
ia_merged 401 'HM_DELIVERY_LEVEL=deploy' 'HM_SMOKE_RETRY_SECONDS=0'
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_RUNS_PASSED" >"$IA_STUB/ci-runs-after.json"
ia run >/dev/null 2>&1
[[ -f "$IA_STUB/ci-rerun-done" ]] || fail "V1 gh run rerun is called"
assert_contains "$(cat "$IA_STUB/gh.log")" "run rerun 11 --failed" "V1 failed run 11 is rerun with --failed"
assert_eq 1 "$(ia_reruns)" "V1 only the failed run is rerun"
assert_eq "verifying|rerunning|1|$IA_MC" "$(ia_rec 401 '| "\(.status)|\(.post_merge.target_ci.status)|\(.post_merge.target_ci.reruns)|\(.post_merge.target_ci.merge_commit)"')" "V1 record is rerunning with reruns 1"
assert_eq 1 "$(ia_ev_count target_ci_rerun_started)" "V1 target_ci_rerun_started event"
assert_eq "$IA_PR|$IA_MC|1" "$(jq -r 'select(.event == "target_ci_rerun_started") | "\(.pr)|\(.merge_commit)|\(.attempt)"' "$IA_DATA/issue-auto/runs.jsonl")" "V1 event carries pr, merge commit and attempt"
assert_eq '["harness:pr-open"]' "$(ia_labels 401)" "V1 label is not failed while rerunning"
[[ ! -s "$IA_STUB/smoke-count" ]] || fail "V1 smoke waits for target_ci"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]|done|passed' "$(ia_labels 401)|$(ia_rec 401 .status)|$(ia_rec 401 .post_merge.target_ci.status)" "V1 rerun passed → done"
assert_eq 1 "$(cat "$IA_STUB/smoke-count" 2>/dev/null)" "V1 smoke runs once after the rerun passed"
assert_eq 1 "$(ia_ev_count post_merge_verified)" "V1 post_merge_verified"
assert_eq 1 "$(ia_reruns)" "V1 no more reruns after passing"
pass "issue-auto reruns failed merge-commit CI jobs and continues to deploy checks (#1184)"

# V2. 실패 → 재실행 → 다시 실패 → target_ci_failed(다시 실행 1회·실패 job 이름). 다음 tick에도 다시 하지 않는다.
ia_merged 402
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs-after.json"
printf '%s\n' "$IA_JOBS" >"$IA_STUB/ci-jobs.json"
ia run >/dev/null 2>&1
assert_eq "verifying|rerunning|[\"test (1)\"]" "$(ia_rec 402 '| "\(.status)|\(.post_merge.target_ci.status)|\(.post_merge.target_ci.failed_jobs | tojson)"')" "V2 first tick reruns and records failed jobs"
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]' "$(ia_labels 402)" "V2 rerun failed → failed"
assert_eq "failed|target_ci_failed|1|target_ci" "$(ia_rec 402 .status)|$(ia_fail_reason 402)|$(ia_rec 402 '| "\(.target_ci_reruns)|\(.verify_failed_step)"')" "V2 record target_ci_failed with target_ci_reruns 1"
full="$(ia_full_comment)"
for want in "실패 단계: target_ci" "target_ci_failed" "다시 실행 1회(상한 1, HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX)" "실패 job: test (1)"; do
  assert_contains "$full" "$want" "V2 comment has $want"
done
assert_eq 1 "$(ia_ev_count post_merge_failed)" "V2 post_merge_failed"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_reruns)" "V2 the third tick does not rerun again"
pass "issue-auto ends target_ci_failed when the merge-commit CI rerun fails again (#1184)"

# V3. 상한 0 → 다시 실행하지 않고 그 tick에 target_ci_failed(다시 실행 0회·실패 job 이름).
ia_merged 403 'HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=0'
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_JOBS" >"$IA_STUB/ci-jobs.json"
ia run >/dev/null 2>&1
[[ ! -f "$IA_STUB/ci-rerun-done" ]] || fail "V3 gh run rerun is not called with the limit 0"
assert_eq 0 "$(ia_reruns)" "V3 no rerun"
assert_eq '["harness:failed"]|target_ci_failed|0' "$(ia_labels 403)|$(ia_fail_reason 403)|$(ia_rec 403 .target_ci_reruns)" "V3 limit 0 → target_ci_failed"
full="$(ia_full_comment)"
for want in "다시 실행 0회(상한 0, HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX)" "실패 job: test (1)"; do assert_contains "$full" "$want" "V3 comment has $want"; done
assert_eq 0 "$(ia_ev_count target_ci_rerun_started)" "V3 no target_ci_rerun_started"
pass "issue-auto fails target_ci right away when HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX is 0 (#1184)"

# V4. 재실행 뒤 결과 대기는 HM_ISSUE_VERIFY_WAIT_MINUTES 안에서 — 넘기면 target_ci_timeout.
ia_merged 404
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_RUNS_PENDING" >"$IA_STUB/ci-runs-after.json"
ia run >/dev/null 2>&1
assert_eq "verifying|rerunning" "$(ia_rec 404 '| "\(.status)|\(.post_merge.target_ci.status)"')" "V4 first tick reruns"
ia run >/dev/null 2>&1
assert_eq "verifying|[\"harness:pr-open\"]" "$(ia_rec 404 .status)|$(ia_labels 404)" "V4 pending rerun keeps verifying within the wait"
ia_gate_conf 'HM_ISSUE_VERIFY_WAIT_MINUTES=0'
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]|target_ci_timeout' "$(ia_labels 404)|$(ia_fail_reason 404)" "V4 pending rerun past the wait is target_ci_timeout"
assert_eq 1 "$(ia_reruns)" "V4 one rerun only"
pass "issue-auto waits for the merge-commit CI rerun within HM_ISSUE_VERIFY_WAIT_MINUTES (#1184)"

# V5. 재실행 불가(gh run rerun 실패, 다시 돌릴 실패 실행 없음) → 그 tick에 target_ci_failed, 코멘트에 다시 실행 횟수.
ia_merged 405
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
touch "$IA_STUB/ci-rerun-fail"
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]|target_ci_failed|0' "$(ia_labels 405)|$(ia_fail_reason 405)|$(ia_rec 405 .target_ci_reruns)" "V5 rerun failure → target_ci_failed"
assert_contains "$(ia_full_comment)" "다시 실행 0회(상한 1, HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX)" "V5 comment has the rerun count"
ia_merged 406
echo '[{"databaseId":11,"status":"completed","conclusion":"cancelled"}]' >"$IA_STUB/ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]|target_ci_failed|0' "$(ia_labels 406)|$(ia_fail_reason 406)|$(ia_reruns)" "V5 no failed run to rerun → target_ci_failed"
pass "issue-auto fails target_ci when the merge-commit CI cannot be rerun (#1184)"

# V6. 문서
assert_contains "$(cat "$ROOT/docs/automation.md")" "HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX" "V6 automation.md documents the limit"
assert_contains "$(cat "$ROOT/docs/automation.md")" 'issue-auto-target-ci-rerun' "V6 automation.md has the rerun section anchor"
assert_contains "$(sed -n '/issue-auto-target-ci-rerun/,$p' "$ROOT/docs/automation.md")" 'gh run rerun --failed' "V6 rerun section mentions gh run rerun --failed"
assert_contains "$(cat "$ROOT/docs/configuration.md")" "HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX" "V6 configuration.md lists the key"
pass "docs describe the post-merge target_ci rerun (#1184)"

# ── 환경 미배정(runner 미할당 cancelled) 구분 재실행(#1218) ──
# 미배정 job(cancelled·runner_name 없음) + 그 뒤 시작한 집계 job(test) 실패는 코드 실패가 아니다 — 별도 상한·간격으로 다시 돌리고, 소진되면 기준 브랜치 CI로 대체한다.
IA_JOBS_ENV='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"macos (2)","conclusion":"cancelled","runner_name":"","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"success","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"docs","conclusion":"skipped","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:00:01Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_JOBS_ASSIGNED='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":"GitHub Actions 7","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"success","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_JOBS_NOUNASSIGNED='{"jobs":[
  {"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_RUNS_CANCELLED='[{"databaseId":11,"status":"completed","conclusion":"cancelled"},{"databaseId":12,"status":"completed","conclusion":"success"}]'
ia_env_ci() { # $1=run 목록 JSON(처음·재실행 뒤 모두 같다) $2=jobs JSON
  printf '%s\n' "$1" >"$IA_STUB/ci-runs.json"; printf '%s\n' "$1" >"$IA_STUB/ci-runs-after.json"
  printf '%s\n' "$2" >"$IA_STUB/ci-api-jobs.json"
}
ia_envrec() { ia_rec "$1" '| "\(.status)|\(.post_merge.target_ci.status)|\(.post_merge.target_ci.env_reruns // 0)|\(.post_merge.target_ci.reruns // 0)"'; }

# V7. 환경 미배정 실패(run 결론 failure·cancelled 모두)는 첫 tick에 env rerun — target_ci_failed 아님, env_rerunning 기록.
n=407
for concl in failure cancelled; do
  ia_merged "$n" 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=0'
  runs="$IA_RUNS_FAILED"; [[ "$concl" == failure ]] || runs="$IA_RUNS_CANCELLED"
  ia_env_ci "$runs" "$IA_JOBS_ENV"
  ia run >/dev/null 2>&1
  assert_contains "$(cat "$IA_STUB/gh.log")" "run rerun 11 --failed" "V7($concl) env rerun calls gh run rerun 11 --failed"
  assert_contains "$(cat "$IA_STUB/gh.log")" "actions/runs/11/jobs" "V7($concl) jobs of run 11 are looked up"
  assert_eq "verifying|env_rerunning|1|0" "$(ia_envrec "$n")" "V7($concl) record is env_rerunning with env_reruns 1 and reruns 0"
  assert_eq '["harness:pr-open"]' "$(ia_labels "$n")" "V7($concl) label is not failed"
  assert_eq 1 "$(ia_ev_count target_ci_env_rerun_started)" "V7($concl) target_ci_env_rerun_started event"
  assert_eq 0 "$(ia_ev_count post_merge_failed)" "V7($concl) no post_merge_failed"
  assert_eq 1 "$(ia_reruns)" "V7($concl) exactly one rerun"
  n=$((n + 1))
done
pass "issue-auto reruns unassigned-runner CI failures as env reruns instead of code failures (#1218)"

# V8. 코드 재실행 상한 0이어도 env rerun은 별도 상한(2)까지 돈다(reruns 미증가). 간격 안이면 다음 tick에 다시 하지 않는다.
ia_merged 409 'HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=0' 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX=2' 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=0'
ia_env_ci "$IA_RUNS_FAILED" "$IA_JOBS_ENV"
ia run >/dev/null 2>&1
ia run >/dev/null 2>&1
assert_eq "verifying|env_rerunning|2|0" "$(ia_envrec 409)" "V8 two env reruns, reruns stays 0"
assert_eq 2 "$(ia_reruns)" "V8 two reruns after two ticks"
ia run >/dev/null 2>&1
assert_eq "2|verifying" "$(ia_reruns)|$(ia_rec 409 .status)" "V8 no third env rerun, still verifying within the wait"
assert_eq 2 "$(ia_ev_count target_ci_env_rerun_started)" "V8 two target_ci_env_rerun_started events"
ia_merged 410 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=15'
ia_env_ci "$IA_RUNS_FAILED" "$IA_JOBS_ENV"
ia run >/dev/null 2>&1
ia run >/dev/null 2>&1
assert_eq "verifying|env_rerunning|1|0" "$(ia_envrec 410)" "V8 interval 15: still one env rerun on the next tick"
assert_eq "1|[\"harness:pr-open\"]" "$(ia_reruns)|$(ia_labels 410)" "V8 interval 15: no second rerun, not failed"
pass "issue-auto limits env reruns separately and waits the interval between them (#1218)"

# V9. env rerun 소진 뒤 여전히 미배정뿐: 병합 커밋을 포함한 기준 브랜치 CI 통과로 대체. 조상이 아닌 headSha 통과는 대체하지 않는다.
echo substitute >"$IA_VER/substitute.txt"; git -C "$IA_VER" add -A; git -C "$IA_VER" commit -qm "after merge"
IA_AFTER="$(git -C "$IA_VER" rev-parse HEAD)"
git -C "$IA_VER" push -q origin HEAD:refs/heads/develop 2>/dev/null
IA_BEFORE="$(git -C "$IA_VER" rev-parse "$IA_MC^")"
ia_merged 411 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX=0'
ia_env_ci "$IA_RUNS_FAILED" "$IA_JOBS_ENV"
jq -cn --arg h "$IA_AFTER" '[{databaseId:99, headSha:$h, status:"completed", conclusion:"success"}]' >"$IA_STUB/base-ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]|done|0' "$(ia_labels 411)|$(ia_rec 411 .status)|$(ia_reruns)" "V9 substitute passes → done without rerun"
assert_eq "passed|substitute|99|$IA_AFTER" "$(ia_rec 411 '.post_merge.target_ci | "\(.status)|\(.reported)|\(.substitute_run)|\(.substitute_sha)"')" "V9 record carries the substitute run"
full="$(ia_full_comment)"
assert_contains "$full" "환경 미배정" "V9 comment says env unassigned"
assert_contains "$full" "run 99" "V9 comment names run 99"
ia_merged 412 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX=0'
ia_env_ci "$IA_RUNS_FAILED" "$IA_JOBS_ENV"
jq -cn --arg h "$IA_BEFORE" '[{databaseId:98, headSha:$h, status:"completed", conclusion:"success"}]' >"$IA_STUB/base-ci-runs.json"
ia run >/dev/null 2>&1
assert_eq "verifying|[\"harness:pr-open\"]" "$(ia_rec 412 .status)|$(ia_labels 412)" "V9 non-ancestor headSha is not a substitute (waits)"
ia_gate_conf 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX=0' 'HM_ISSUE_VERIFY_WAIT_MINUTES=0'
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]|target_ci_failed' "$(ia_labels 412)|$(ia_fail_reason 412)" "V9 non-ancestor substitute after the wait → target_ci_failed"
assert_contains "$(ia_full_comment)" "HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX" "V9 failure comment names the env rerun limit key"
pass "issue-auto substitutes a base-branch CI run containing the merge commit for unassigned-runner failures (#1218)"

# V10. runner가 배정된 cancelled·미배정 job 없는 실패는 기존 코드 실패 경로(HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX)다.
n=413
for jobs in "$IA_JOBS_ASSIGNED" "$IA_JOBS_NOUNASSIGNED"; do
  ia_merged "$n" 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=0'
  ia_env_ci "$IA_RUNS_FAILED" "$jobs"
  ia run >/dev/null 2>&1
  assert_eq "verifying|rerunning|0|1" "$(ia_envrec "$n")" "V10($n) code failure uses the code rerun path"
  assert_eq 0 "$(ia_ev_count target_ci_env_rerun_started)" "V10($n) no env rerun event"
  ia run >/dev/null 2>&1
  assert_eq '["harness:failed"]|target_ci_failed' "$(ia_labels "$n")|$(ia_fail_reason "$n")" "V10($n) second failure → target_ci_failed"
  assert_contains "$(ia_full_comment)" "HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX" "V10($n) comment names the code rerun limit key"
  n=$((n + 1))
done
pass "issue-auto keeps assigned-runner failures on the code failure path (#1218)"

# V11. 문서
for f in automation configuration; do
  for k in HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN; do
    assert_contains "$(cat "$ROOT/docs/$f.md")" "$k" "V11 $f.md documents $k"
  done
done
pass "docs describe the env rerun keys (#1218)"

# ── 재실행 뒤 대기 초과의 대체 근거(#1366) ──
ia_later_ci() { # $1=headSha $2=conclusion — 기준 브랜치의 뒤이은 CI 실행 하나
  jq -cn --arg h "$1" --arg c "$2" '[{databaseId:99, headSha:$h, status:"completed", conclusion:$c}]' >"$IA_STUB/base-ci-runs.json"
}
ia_rerun_then_pending() { # $1=번호 $2=jobs JSON $3=기대 target_ci 상태 — 첫 tick에 재실행, 그 뒤 결과는 pending
  ia_merged "$1" 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=0'
  ia_env_ci "$IA_RUNS_FAILED" "$2"
  printf '%s\n' "$IA_RUNS_PENDING" >"$IA_STUB/ci-runs-after.json"
  ia run >/dev/null 2>&1
  assert_eq "verifying|$3" "$(ia_rec "$1" '| "\(.status)|\(.post_merge.target_ci.status)"')" "#1366($1) first tick reruns"
}
ia_past_wait() { ia_gate_conf 'HM_ISSUE_VERIFY_WAIT_MINUTES=0'; ia run >/dev/null 2>&1; }

# V12. 환경 미배정 재실행이 pending인 채 대기를 넘겨도 병합 커밋을 포함한 뒤이은 기준 브랜치 CI가 통과했으면 done이다.
ia_rerun_then_pending 415 "$IA_JOBS_ENV" env_rerunning
ia_later_ci "$IA_AFTER" success
ia_past_wait
assert_eq '["harness:done"]|done|passed' "$(ia_labels 415)|$(ia_rec 415 .status)|$(ia_rec 415 .post_merge.target_ci.status)" "V12 env rerun pending past the wait + later base CI passed → done"
assert_eq "99|$IA_AFTER" "$(ia_rec 415 '.post_merge.target_ci | "\(.substitute_run)|\(.substitute_sha)"')" "V12 record carries the substitute run"
full="$(ia_full_comment)"
assert_contains "$full" "재실행 대기 초과" "V12 pass comment says the rerun wait ran out"
[[ "$full" != *"환경 미배정"* ]] || fail "V12 the pass comment names the wait, not an unassigned runner"
pass "issue-auto substitutes a later base CI pass when an env rerun stays pending past the wait (#1366)"

# V13. 코드 실패 재실행(rerunning)도 같다. 통과 코멘트는 원인을 환경 미배정으로 적지 않는다.
ia_rerun_then_pending 416 "$IA_JOBS_NOUNASSIGNED" rerunning
ia_later_ci "$IA_AFTER" success
ia_past_wait
assert_eq '["harness:done"]|done|passed' "$(ia_labels 416)|$(ia_rec 416 .status)|$(ia_rec 416 .post_merge.target_ci.status)" "V13 code rerun pending past the wait + later base CI passed → done"
full="$(ia_full_comment)"
assert_contains "$full" "재실행 대기 초과" "V13 pass comment says the rerun wait ran out"
[[ "$full" != *"환경 미배정"* ]] || fail "V13 the pass comment of a code rerun does not blame an unassigned runner"
pass "issue-auto substitutes a later base CI pass when a code rerun stays pending past the wait (#1366)"

# V14. 뒤이은 실행이 통과가 아니거나, 통과한 커밋이 병합 커밋의 후손이 아니면 그대로 target_ci_timeout이다.
ia_rerun_then_pending 417 "$IA_JOBS_ENV" env_rerunning
ia_later_ci "$IA_BEFORE" success
ia_past_wait
assert_eq '["harness:failed"]|target_ci_timeout' "$(ia_labels 417)|$(ia_fail_reason 417)" "V14 a pass on a commit without the merge → target_ci_timeout"
ia_rerun_then_pending 418 "$IA_JOBS_NOUNASSIGNED" rerunning
ia_later_ci "$IA_AFTER" failure
ia_past_wait
assert_eq '["harness:failed"]|target_ci_timeout' "$(ia_labels 418)|$(ia_fail_reason 418)" "V14 a failed later run → target_ci_timeout"
pass "issue-auto keeps target_ci_timeout without a passing descendant run (#1366)"

# V15. 재실행 기록이 없는 대기 초과는 뒤이은 통과가 있어도 target_ci_timeout이다.
ia_merged 421
printf '%s\n' "$IA_RUNS_PENDING" >"$IA_STUB/ci-runs.json"
ia_later_ci "$IA_AFTER" success
ia_past_wait
assert_eq '["harness:failed"]|target_ci_timeout|0' "$(ia_labels 421)|$(ia_fail_reason 421)|$(ia_reruns)" "V15 pending without a rerun is target_ci_timeout despite a later pass"
pass "issue-auto does not substitute when no rerun happened (#1366)"

# V16. 환경 미배정에 실제 job 실패가 섞이면 코드 실패다 — 실제 실패가 미배정 job보다 먼저 시작했든, 끝난 뒤 시작해 집계 job까지 실패시켰든.
IA_JOBS_MIX_EARLY='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_JOBS_MIX_LATE='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"lint","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:25Z","completed_at":"2026-12-01T00:10:35Z"}]}'
n=422
for jobs in "$IA_JOBS_MIX_EARLY" "$IA_JOBS_MIX_LATE"; do
  ia_merged "$n" 'HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN=0'
  ia_env_ci "$IA_RUNS_FAILED" "$jobs"
  ia run >/dev/null 2>&1
  assert_eq "verifying|rerunning|0|1" "$(ia_envrec "$n")" "V16($n) a real failure mixed with unassigned jobs uses the code rerun path"
  ia run >/dev/null 2>&1
  assert_eq '["harness:failed"]|target_ci_failed' "$(ia_labels "$n")|$(ia_fail_reason "$n")" "V16($n) second failure → target_ci_failed"
  n=$((n + 1))
done
pass "issue-auto treats real failures mixed with unassigned jobs as code failures (#1366)"

finish_tests
