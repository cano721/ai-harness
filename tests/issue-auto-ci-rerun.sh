#!/usr/bin/env bash
# 이슈 감시 큐의 원격 CI 실패 job 재실행(scripts/issue-auto.sh, #1170): PR을 연 런이 러너 원격 CI 실패(exit 20, state .remote_ci.status
# == "failed")로 끝나면 관문(조치 단계 merge + HM_ISSUE_AUTO_MERGE=1)에 넘기기 전에 실패 job만 다시 실행(gh run rerun --failed)하고
# 결과를 기다린다. 통과하면 관문 enqueue(--result improved)로 이어 가고, 상한·재실행 실패·대기 초과·재실행 불가면 needs-review로 간다.
# 가짜 gh(run list·run rerun)와 가짜 auto-merge(HM_AUTO_MERGE_CMD)를 쓴다. 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_PR="https://github.com/acme/svc/pull/7"
# 가짜 auto-merge: 인자를 am.log에 남기고 enqueue는 am-reply(없으면 auto_merge_queued)를 답한다. sweep은 아무것도 하지 않는다(merge-queued에 머문다).
cat >"$IA_STUB/auto-merge" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/am.log"
[[ "$1" != sweep ]] || exit 0
cat "$IA_STUB/am-reply" 2>/dev/null || echo auto_merge_queued
EOF
chmod +x "$IA_STUB/auto-merge"
# 관문 켜짐 + 재실행 대기 간격은 0(조건 대기 없이 바로 다시 조회)
ia_ci_conf() { ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1' 'HM_ISSUE_AUTO_CI_RERUN_POLL_SEC=0' "$@"; }
IA_MAP='[{"criterion":"동작한다","covered_by":"AC1"}]'
# 러너: PR을 열고 원격 CI 실패로 exit 20(status는 러너가 멈춘 상태 그대로 user_decision)
IA_MODE_CI_FAILED="{\"exit\":20,\"status\":\"user_decision\",\"pr\":\"$IA_PR\",\"acceptance\":[\"동작한다\"],\"map\":$IA_MAP,\"state\":{\"remote_ci\":{\"status\":\"failed\"}}}"
IA_RUNS_FAILED='[{"databaseId":101,"status":"completed","conclusion":"failure"},{"databaseId":102,"status":"completed","conclusion":"success"},{"databaseId":103,"status":"completed","conclusion":"timed_out"}]'
IA_RUNS_PASSED='[{"databaseId":101,"status":"completed","conclusion":"success"},{"databaseId":102,"status":"completed","conclusion":"success"},{"databaseId":103,"status":"completed","conclusion":"success"}]'
ia_reruns() { grep -c '^run rerun' "$IA_STUB/gh.log" || true; }
ia_full_comment() { cat "$IA_STUB/comments-full.log" 2>/dev/null; }

# AC1. 원격 CI 실패 + PR → 실패 실행만 gh run rerun --failed, 재실행 뒤 통과면 관문 enqueue(--result improved, 수용 기준 done) → merge-queued·pr-open.
ia_reset
ia_ci_conf
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_RUNS_PASSED" >"$IA_STUB/ci-runs-after.json"
ia_issue 301 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_contains "$(cat "$IA_STUB/gh.log")" "run rerun 101 --failed" "AC1 failed run 101 is rerun with --failed"
assert_contains "$(cat "$IA_STUB/gh.log")" "run rerun 103 --failed" "AC1 timed_out run 103 is rerun with --failed"
assert_eq 2 "$(ia_reruns)" "AC1 the passed run is not rerun"
am="$(grep '^enqueue' "$IA_STUB/am.log")"
assert_contains "$am" "--result improved" "AC1 gate gets result improved after the rerun passed"
acc="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' <<<"$am")"
assert_eq 'done|true' "$(jq -r '"\(.status)|\([.criteria[].met] | map(tostring) | join(","))"' <<<"$acc")" "AC1 acceptance is judged as done after the rerun passed"
assert_eq "merge-queued|1|queued" "$(ia_rec 301 '| "\(.status)|\(.ci_reruns)|\(.merge_gate)"')" "AC1 record merge-queued with ci_reruns 1"
assert_eq '["harness:pr-open"]' "$(ia_labels 301)" "AC1 label stays pr-open"
assert_eq 1 "$(ia_ev_count ci_rerun_started)" "AC1 ci_rerun_started event"
assert_eq "$IA_PR|1" "$(jq -r 'select(.event == "ci_rerun_started") | "\(.pr)|\(.attempt)"' "$IA_DATA/issue-auto/runs.jsonl")" "AC1 event carries pr and attempt"
assert_eq 0 "$(grep -c . "$IA_STUB/comments.log" || true)" "AC1 no comment when queued"
pass "issue-auto reruns failed CI jobs and enqueues the PR when the rerun passes (#1170)"

# AC2. 재실행 뒤에도 실패 → needs-review, 사유 ci_failed:rerun_failed, 분류 ci_failed, 코멘트에 다시 실행 횟수.
ia_reset
ia_ci_conf
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
ia_issue 302 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 2 "$(ia_reruns)" "AC2 failed runs are rerun"
assert_eq "" "$(cat "$IA_STUB/am.log" 2>/dev/null)" "AC2 gate is not called when the rerun failed"
assert_eq "needs-review|ci_failed:rerun_failed|ci_failed|1|skipped" \
  "$(ia_rec 302 '| "\(.status)|\(.merge_gate_reason)|\(.merge_gate_class)|\(.ci_reruns)|\(.merge_gate)"')" "AC2 record needs-review with the rerun reason"
assert_eq '["harness:needs-review"]' "$(ia_labels 302)" "AC2 label needs-review"
assert_contains "$(ia_full_comment)" "ci_failed:rerun_failed" "AC2 comment names the reason"
assert_contains "$(ia_full_comment)" "다시 실행 1회" "AC2 comment counts the reruns"
pass "issue-auto sends the PR to needs-review when the CI rerun still fails (#1170)"

# AC5. 같은 이슈의 다음 런도 원격 CI 실패 → 이슈당 누적 상한(기본 1)이라 재실행 없이 needs-review(rerun_limit).
rm -f "$IA_STUB/comments-full.log"
: >"$IA_STUB/gh.log"
state_tmp="$(jq '.issues["acme#302"].status = "queued"' "$IA_DATA/issue-auto/state.json")"
printf '%s\n' "$state_tmp" >"$IA_DATA/issue-auto/state.json"
ia run >/dev/null 2>&1
assert_eq 2 "$(ia_starts)" "AC5 the second run starts"
assert_eq 0 "$(ia_reruns)" "AC5 no rerun past the per-issue limit"
assert_eq "needs-review|ci_failed:rerun_limit|1" "$(ia_rec 302 '| "\(.status)|\(.merge_gate_reason)|\(.ci_reruns)"')" "AC5 rerun_limit with the cumulative count"
assert_contains "$(ia_full_comment)" "다시 실행 1회" "AC5 comment counts the earlier rerun"
pass "issue-auto CI rerun limit is cumulative per issue (#1170)"

# AC3. 상한 0 → gh run rerun 없이 바로 needs-review(rerun_limit, 0회).
ia_reset
ia_ci_conf 'HM_ISSUE_AUTO_CI_RERUN_MAX=0'
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
ia_issue 303 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 0 "$(ia_reruns)" "AC3 no rerun with limit 0"
assert_eq "" "$(cat "$IA_STUB/am.log" 2>/dev/null)" "AC3 gate is not called"
assert_eq "needs-review|ci_failed:rerun_limit|ci_failed|0" "$(ia_rec 303 '| "\(.status)|\(.merge_gate_reason)|\(.merge_gate_class)|\(.ci_reruns)"')" "AC3 record rerun_limit"
assert_eq 0 "$(ia_ev_count ci_rerun_started)" "AC3 no ci_rerun_started event"
assert_contains "$(ia_full_comment)" "다시 실행 0회" "AC3 comment counts zero reruns"
pass "issue-auto CI rerun limit 0 goes straight to needs-review (#1170)"

# 재실행할 실패 실행이 없으면(재실행 불가) rerun_unavailable, 재실행이 끝나지 않으면 rerun_timeout.
ia_reset
ia_ci_conf
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUNS_PASSED" >"$IA_STUB/ci-runs.json"
ia_issue 304 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 0 "$(ia_reruns)" "unavailable: nothing to rerun"
assert_eq "needs-review|ci_failed:rerun_unavailable|1" "$(ia_rec 304 '| "\(.status)|\(.merge_gate_reason)|\(.ci_reruns)"')" "unavailable: needs-review"
ia_reset
ia_ci_conf 'HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES=0'
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' '[{"databaseId":101,"status":"in_progress","conclusion":""}]' >"$IA_STUB/ci-runs-after.json"
ia_issue 305 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "needs-review|ci_failed:rerun_timeout|1" "$(ia_rec 305 '| "\(.status)|\(.merge_gate_reason)|\(.ci_reruns)"')" "timeout: needs-review"
pass "issue-auto CI rerun reports unavailable and timeout (#1170)"

# AC4. exit 20 + PR이지만 remote_ci 실패가 아니면 지금처럼 재실행 없이 관문(--result runner_exit_20) → needs-review.
ia_reset
ia_ci_conf
echo 'auto_merge_skipped result_runner_exit_20' >"$IA_STUB/am-reply"
ia_mode "{\"exit\":20,\"status\":\"user_decision\",\"pr\":\"$IA_PR\"}"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
ia_issue 306 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 0 "$(ia_reruns)" "AC4 no rerun without remote_ci failed"
assert_contains "$(grep '^enqueue' "$IA_STUB/am.log")" "--result runner_exit_20" "AC4 gate gets runner_exit_20"
assert_eq "needs-review|result_runner_exit_20|null" "$(ia_rec 306 '| "\(.status)|\(.merge_gate_reason)|\(.ci_reruns)"')" "AC4 record unchanged"
pass "issue-auto exit 20 without a remote CI failure keeps the old gate path (#1170)"

# AC6. 문서: needs-review는 harness:retry 대상이 아니라는 문장과 #1170 절.
doc="$(cat "$ROOT/docs/automation.md")"
assert_contains "$doc" "원격 CI 실패 job 재실행(#1170)" "AC6 docs section"
assert_contains "$doc" "needs-review"'`'"는 "'`'"harness:retry"'`'" 대상이 아닙니다" "AC6 docs say needs-review ignores retry"
pass "docs describe the CI rerun and the needs-review retry rule (#1170)"

# PM-11(#1337). 재실행 통과로 status를 done으로 보는 경로도 병합 후 표시를 같은 규칙으로 읽는다.
ia_reset
ia_ci_conf
ia_mode "$(jq -c '.acceptance = ["동작한다", "(병합 후) 1주 뒤 확인한다"]' <<<"$IA_MODE_CI_FAILED")"
printf '%s\n' "$IA_RUNS_FAILED" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_RUNS_PASSED" >"$IA_STUB/ci-runs-after.json"
ia_issue 337 alice "" "$ACC"
ia run >/dev/null 2>&1
acc="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' "$IA_STUB/am.log")"
assert_eq 'done|true:false,false:true' "$(jq -r '"\(.status)|\([.criteria[] | "\(.met):\(.post_merge)"] | join(","))"' <<<"$acc")" "PM-11 the done override keeps the post-merge rule"
pass "the CI rerun path classifies post-merge criteria the same way (#1337)"

# ── 실행기 미배정(#1366): 실패가 환경 미배정뿐이면 코드 실패 상한(ci_reruns)을 쓰지 않고 merge-queued로 두고 tick마다 이어 간다. ──
# 미배정 job(runner 없는 cancelled) 둘 + 그 뒤에 시작한 집계 job 실패 하나
IA_JOBS_ENV='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"macos (2)","conclusion":"cancelled","runner_name":"","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"success","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"docs","conclusion":"skipped","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:00:01Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_JOBS_CODE='{"jobs":[{"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"}]}'
IA_RUN_FAILURE='[{"databaseId":11,"status":"completed","conclusion":"failure"}]'
IA_RUN_PASSED='[{"databaseId":11,"status":"completed","conclusion":"success"}]'
IA_RUN_PENDING='[{"databaseId":11,"status":"in_progress","conclusion":""}]'
ia_tick() { ia run >/dev/null 2>&1; }
ia_am() { { cat "$IA_STUB/am.log" 2>/dev/null || true; } | grep '^enqueue' || true; }
ia_enqueues() { ia_am | grep -c . || true; }
ia_env_rec() { ia_rec "$1" '| "\(.status)|\(.ci_reruns // 0)|\(.ci_env.pr)|\(.ci_env.reruns)"'; }
ia_gate_rec() { ia_rec "$1" '| "\(.status)|\(.merge_gate_reason)|\(.merge_gate_class)|\(.ci_reruns // 0)"'; }
# $1=이슈 $2=run 목록 $3=jobs, 나머지는 설정 줄. 첫 회차(러너가 원격 CI 실패로 끝남)까지 돌린다.
ia_env_start() {
  local n="$1" runs="$2" jobs="$3"; shift 3
  ia_reset
  ia_ci_conf "$@"
  ia_mode "$IA_MODE_CI_FAILED"
  printf '%s\n' "$runs" >"$IA_STUB/ci-runs.json"
  printf '%s\n' "$jobs" >"$IA_STUB/ci-api-jobs.json"
  ia_issue "$n" alice "" "$ACC"
  ia_tick
}

# R2. run 결론이 failure든 cancelled든 첫 재실행은 바로 걸고, 코드 실패 횟수는 늘리지 않은 채 merge-queued로 기다린다.
n=510
for c in failure cancelled; do
  n=$((n + 1))
  ia_env_start "$n" "[{\"databaseId\":11,\"status\":\"completed\",\"conclusion\":\"$c\"}]" "$IA_JOBS_ENV"
  assert_contains "$(cat "$IA_STUB/gh.log")" "run rerun 11 --failed" "R2 $c: the unassigned run is rerun at once"
  assert_eq 1 "$(ia_reruns)" "R2 $c: exactly one rerun"
  assert_eq "merge-queued|0|$IA_PR|1" "$(ia_env_rec "$n")" "R2 $c: merge-queued with ci_env and no code-failure rerun counted"
  clone="$(ia_rec "$n" '.clone // ""')"
  assert_eq yes "$([[ -n "$clone" && -d "$clone" ]] && echo yes || echo no)" "R2 $c: the clone is kept"
  assert_eq "$(git -C "${clone:-$IA_REPO}" rev-parse HEAD)" "$(ia_rec "$n" .ci_env.head)" "R2 $c: ci_env records the PR head"
  assert_eq yes "$(ia_rec "$n" '| if .ci_env.at != null then "yes" else "no" end')" "R2 $c: ci_env records the rerun time"
  assert_eq '["harness:pr-open"]' "$(ia_labels "$n")" "R2 $c: label stays pr-open"
  assert_eq 0 "$(ia_issue_comments "$n")" "R2 $c: no needs-review comment"
  assert_eq 0 "$(ia_enqueues)" "R2 $c: the gate is not called yet"
done
pass "issue-auto waits in merge-queued and reruns an unassigned-runner CI failure without counting a code rerun (#1366)"

# R2. 기본 간격(15분) 안의 다음 회차는 다시 돌리지 않고, 간격 0이면 다시 돌린다. 재실행이 도는 중이면 그대로 기다리고, 통과하면 새 런 없이 관문에 넣는다.
ia_env_start 513 "$IA_RUN_FAILURE" "$IA_JOBS_ENV"
ia_tick
assert_eq 1 "$(ia_reruns)" "R2 interval: no rerun within the default interval"
assert_eq "merge-queued|0|$IA_PR|1" "$(ia_env_rec 513)" "R2 interval: the record keeps waiting"
ia_ci_conf 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
ia_tick
assert_eq 2 "$(ia_reruns)" "R2 interval: rerun again once the interval has passed"
assert_eq "merge-queued|0|$IA_PR|2" "$(ia_env_rec 513)" "R2 interval: ci_env counts the second rerun"
printf '%s\n' "$IA_RUN_PENDING" >"$IA_STUB/ci-runs.json"
ia_tick
assert_eq 2 "$(ia_reruns)" "R2 pending: no rerun while the rerun is still running"
assert_eq "merge-queued|0|$IA_PR|2" "$(ia_env_rec 513)" "R2 pending: the record keeps waiting"
assert_eq 0 "$(ia_enqueues)" "R2 pending: the gate is not called"
printf '%s\n' "$IA_RUN_PASSED" >"$IA_STUB/ci-runs.json"
ia_tick
assert_eq 1 "$(ia_enqueues)" "R2 passed: the PR is enqueued"
am="$(ia_am)"
assert_contains "$am" "--result improved" "R2 passed: gate gets result improved"
acc="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' <<<"$am")"
assert_eq 'done|true' "$(jq -r '"\(.status)|\([.criteria[].met] | map(tostring) | join(","))"' <<<"$acc")" "R2 passed: acceptance is judged as done"
assert_eq "merge-queued|queued|0" "$(ia_rec 513 '| "\(.status)|\(.merge_gate)|\(.ci_reruns // 0)"')" "R2 passed: queued without a code rerun"
assert_eq 1 "$(ia_launches)" "R2 passed: no new runner run"
ia_tick
assert_eq 1 "$(ia_enqueues)" "R2 passed: the next tick does not enqueue again"
pass "issue-auto spaces unassigned-runner reruns and gates the PR once CI passes (#1366)"

# R2. 기다리던 CI가 코드 실패가 되면 기존 코드 실패 재실행(ci_reruns 1)을 탄다. 그 재실행이 통과하면 관문으로 간다.
ia_env_start 514 "$IA_RUN_FAILURE" "$IA_JOBS_ENV" 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
printf '%s\n' "$IA_JOBS_CODE" >"$IA_STUB/ci-api-jobs.json"
rm -f "$IA_STUB/ci-rerun-done"
printf '%s\n' "$IA_RUN_PASSED" >"$IA_STUB/ci-runs-after.json"
ia_tick
assert_eq 2 "$(ia_reruns)" "R2 code: the code failure is rerun once after the env rerun"
assert_eq "merge-queued|queued|1" "$(ia_rec 514 '| "\(.status)|\(.merge_gate)|\(.ci_reruns // 0)"')" "R2 code: the code-failure path counts ci_reruns 1"
assert_contains "$(ia_am)" "--result improved" "R2 code: gate gets result improved"
assert_eq 1 "$(ia_launches)" "R2 code: no new runner run"
pass "issue-auto moves an unassigned-runner wait to the code-failure rerun when CI turns into a code failure (#1366)"

# R2. 코드 실패 재실행의 결과가 환경 미배정뿐이면 needs-review가 아니라 같은 대기로 넘긴다.
ia_reset
ia_ci_conf 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUN_FAILURE" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_JOBS_CODE" >"$IA_STUB/ci-api-jobs.json"
printf '%s\n' "$IA_JOBS_ENV" >"$IA_STUB/jobs-after-rerun.json"
cat >"$IA_STUB/gh-hook" <<'EOF'
[[ "$1 $2" != "run rerun" ]] || cp "$IA_STUB/jobs-after-rerun.json" "$IA_STUB/ci-api-jobs.json"
EOF
ia_issue 515 alice "" "$ACC"
ia_tick
assert_eq "merge-queued|1|$IA_PR" "$(ia_rec 515 '| "\(.status)|\(.ci_reruns // 0)|\(.ci_env.pr)"')" "R2 after code rerun: env-only result waits in merge-queued"
assert_eq '["harness:pr-open"]' "$(ia_labels 515)" "R2 after code rerun: label stays pr-open"
assert_eq 0 "$(ia_issue_comments 515)" "R2 after code rerun: no needs-review comment"
ia_tick
assert_eq yes "$( (( $(ia_reruns) >= 2 )) && echo yes || echo no)" "R2 after code rerun: the unassigned run is rerun on the env budget"
assert_eq "merge-queued|1" "$(ia_rec 515 '| "\(.status)|\(.ci_reruns // 0)"')" "R2 after code rerun: ci_reruns stays 1"
pass "issue-auto keeps waiting when the code-failure rerun ends with only unassigned runners (#1366)"

# R2. 아직 끝나지 않은 run이 있으면(waiting) 재실행 없이 기다리고, 모두 끝난 뒤에 다시 돌린다.
ia_env_start 516 '[{"databaseId":11,"status":"completed","conclusion":"cancelled"},{"databaseId":12,"status":"in_progress","conclusion":""}]' "$IA_JOBS_ENV" 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
assert_eq 0 "$(ia_reruns)" "R2 waiting: no rerun while a run is unfinished"
assert_eq "merge-queued|0|$IA_PR|0" "$(ia_env_rec 516)" "R2 waiting: merge-queued with zero reruns"
ia_tick
assert_eq 0 "$(ia_reruns)" "R2 waiting: the next tick does not rerun either"
printf '%s\n' '[{"databaseId":11,"status":"completed","conclusion":"cancelled"},{"databaseId":12,"status":"completed","conclusion":"success"}]' >"$IA_STUB/ci-runs.json"
ia_tick
assert_eq 1 "$(ia_reruns)" "R2 waiting: rerun once every run finished"
assert_eq "merge-queued|0|$IA_PR|1" "$(ia_env_rec 516)" "R2 waiting: ci_env counts the rerun"
pass "issue-auto does not rerun while another CI run is still in progress (#1366)"

# R3. 별도 상한 초과 → needs-review(ci_env_unassigned:rerun_limit, runner_unassigned), 코멘트에 실행기 미배정·횟수·상한·키. 기본 상한 2와 설정값 1.
for max in default 1; do
  if [[ "$max" == default ]]; then
    want=2 n=520
    ia_env_start "$n" "$IA_RUN_FAILURE" "$IA_JOBS_ENV" 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0'
    ia_tick
  else
    want=1 n=521
    ia_env_start "$n" "$IA_RUN_FAILURE" "$IA_JOBS_ENV" 'HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0' "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX=$max"
  fi
  assert_eq "$want|merge-queued" "$(ia_reruns)|$(ia_rec "$n" .status)" "R3 limit $max: waits until the cap is used"
  ia_tick
  assert_eq "$want" "$(ia_reruns)" "R3 limit $max: no rerun past the cap"
  assert_eq "needs-review|ci_env_unassigned:rerun_limit|runner_unassigned|0" "$(ia_gate_rec "$n")" "R3 limit $max: needs-review with the runner reason"
  assert_eq '["harness:needs-review"]' "$(ia_labels "$n")" "R3 limit $max: label needs-review"
  assert_eq 0 "$(ia_enqueues)" "R3 limit $max: the gate is not called"
  body="$(ia_full_comment)"
  for word in "실행기 미배정" "${want}회" "상한 ${want}" "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX"; do
    assert_contains "$body" "$word" "R3 limit $max: comment says $word"
  done
done
pass "issue-auto hands an unassigned-runner failure past its own rerun cap to a human (#1366)"

# R3. 재실행 결과를 HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES보다 오래 기다리면 rerun_timeout.
ia_env_start 522 "$IA_RUN_FAILURE" "$IA_JOBS_ENV" 'HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES=0'
printf '%s\n' "$IA_RUN_PENDING" >"$IA_STUB/ci-runs.json"
ia_tick
assert_eq "needs-review|ci_env_unassigned:rerun_timeout|runner_unassigned|0" "$(ia_gate_rec 522)" "R3 timeout: needs-review with the runner reason"
assert_eq 1 "$(ia_reruns)" "R3 timeout: no further rerun"
body="$(ia_full_comment)"
for word in "실행기 미배정" "1회" "상한 2" "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX"; do
  assert_contains "$body" "$word" "R3 timeout: comment says $word"
done
pass "issue-auto times out a stuck unassigned-runner rerun with the runner reason (#1366)"

# R3. 재실행 명령이 실패하면 rerun_unavailable.
ia_reset
ia_ci_conf
ia_mode "$IA_MODE_CI_FAILED"
printf '%s\n' "$IA_RUN_FAILURE" >"$IA_STUB/ci-runs.json"
printf '%s\n' "$IA_JOBS_ENV" >"$IA_STUB/ci-api-jobs.json"
touch "$IA_STUB/ci-rerun-fail"
ia_issue 523 alice "" "$ACC"
ia_tick
assert_eq "needs-review|ci_env_unassigned:rerun_unavailable|runner_unassigned|0" "$(ia_gate_rec 523)" "R3 unavailable: needs-review with the runner reason"
assert_eq '["harness:needs-review"]' "$(ia_labels 523)" "R3 unavailable: label needs-review"
body="$(ia_full_comment)"
for word in "실행기 미배정" "0회" "상한 2" "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX"; do
  assert_contains "$body" "$word" "R3 unavailable: comment says $word"
done
pass "issue-auto reports an unavailable unassigned-runner rerun with the runner reason (#1366)"

# R7. 실제 실패가 섞이면 코드 실패 경로다 — 먼저 시작한 실패, 그리고 미배정 job이 끝난 뒤 시작한 실패 + 집계 job 실패.
IA_JOBS_MIXED_EARLY='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}'
IA_JOBS_MIXED_LATE='{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"failure","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:20:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:20:05Z","completed_at":"2026-12-01T00:20:20Z"}]}'
n=530
for mix in early late; do
  n=$((n + 1))
  jobs="$IA_JOBS_MIXED_EARLY"
  [[ "$mix" == early ]] || jobs="$IA_JOBS_MIXED_LATE"
  ia_env_start "$n" "$IA_RUN_FAILURE" "$jobs"
  assert_eq "needs-review|ci_failed:rerun_failed|ci_failed|1" "$(ia_gate_rec "$n")" "R7 $mix: mixed failure stays a code failure"
  assert_eq 1 "$(ia_reruns)" "R7 $mix: one code-failure rerun"
  assert_eq null "$(ia_rec "$n" .ci_env)" "R7 $mix: no unassigned-runner wait"
done
pass "issue-auto treats a real test failure mixed with unassigned runners as a code failure (#1366)"

# R8. 문서: 새 설정 키와 사유·분류.
doc="$(cat "$ROOT/docs/automation.md")"
for word in HM_ISSUE_AUTO_CI_ENV_RERUN_MAX HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN ci_env_unassigned runner_unassigned; do
  assert_contains "$doc" "$word" "R8 automation docs mention $word"
done
doc="$(cat "$ROOT/docs/configuration.md")"
for word in HM_ISSUE_AUTO_CI_ENV_RERUN_MAX HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN; do
  assert_contains "$doc" "$word" "R8 configuration docs mention $word"
done
pass "docs describe the unassigned-runner rerun settings and reason (#1366)"

finish_tests
