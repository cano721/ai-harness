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

finish_tests
