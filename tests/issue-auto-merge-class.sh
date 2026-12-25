#!/usr/bin/env bash
# 이슈 감시 큐의 자동 병합 관문이 PR을 needs-review로 넘길 때 남기는 원인 분류(scripts/issue-auto.sh, #1096).
# 코멘트의 "원인 분류: <분류> — 사람이 볼 것: <한 줄>"과 기록 merge_gate_class를 관문 직후(worker)와 sweep 결론(gate_poll) 양쪽에서 본다.
# 가짜 auto-merge(HM_AUTO_MERGE_CMD)는 am-reply 한 줄만 낸다. 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# 실행: bash tests/run.sh issue-auto-merge-class
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

cat >"$IA_STUB/auto-merge" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/am.log"
[[ "$1" != sweep ]] || exit 0
cat "$IA_STUB/am-reply" 2>/dev/null || echo auto_merge_queued
EOF
chmod +x "$IA_STUB/auto-merge"
IA_PR="https://github.com/acme/svc/pull/7"
ia_gate_conf() { ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1'; }
ia_am_skipped() { # $1=reason — auto-merge runs 기록(issue scope)의 sweep 결론
  mkdir -p "$IA_DATA/harvest-auto"
  jq -cn --arg r "$1" --arg pr "$IA_PR" '{at:"2026-12-01T00:00:00Z", event:"auto_merge_skipped", project:"acme", scope:"issue", artifact:$pr, reason:$r}' \
    >>"$IA_DATA/harvest-auto/runs.jsonl"
}

# IAC-1 관문 직후 탈락(worker의 needs-review 분기): 사유별 분류가 코멘트·상태 기록·finished 기록에 같게 남는다.
IA_N=180
for IA_CASE in 'independent_review_failed|review_findings' 'protected_path:.github/workflows/x.yml|protected_path' \
  'independent_review_failed:out_of_scope|out_of_scope' 'too_many_files:12|other'; do
  IFS='|' read -r IA_R IA_C <<<"$IA_CASE"
  IA_N=$((IA_N + 1))
  ia_reset; ia_gate_conf
  echo "auto_merge_skipped $IA_R" >"$IA_STUB/am-reply"
  ia_issue "$IA_N" alice "" "$ACC"
  ia run >/dev/null 2>&1
  full="$(cat "$IA_STUB/comments-full.log")"
  assert_contains "$full" "자동 병합 조건 미충족: $IA_R" "the gate comment keeps the reason for $IA_R"
  assert_contains "$full" "원인 분류: $IA_C — 사람이 볼 것: " "the gate comment classifies $IA_R as $IA_C"
  assert_eq "needs-review|$IA_C" "$(ia_rec "$IA_N" '| "\(.status)|\(.merge_gate_class)"')" "the record keeps merge_gate_class for $IA_R"
  fin="$(grep '"event":"finished"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)"
  assert_eq "$IA_C" "$(jq -r .merge_gate_class <<<"$fin")" "finished logs merge_gate_class for $IA_R"
  if [[ "$IA_C" == protected_path ]]; then
    assert_contains "$full" "사람이 볼 것: 보호 경로(.github/workflows/x.yml)" "the protected path hint names the path"
    [[ "$full" != *"재시도 상한 초과"* ]] || fail "a protected path is not a retry-limit hand-over"
  fi
done
pass "IAC-1 a gate skip right after the run comments the cause class"

# IAC-2 재시도 상한을 넘어 sweep이 넘긴 경우(gate_poll → gate_to_review)도 같은 분류를 쓰고, 재시도하는 원인은 안내에 상한 초과를 밝힌다.
# 기준 브랜치 충돌은 먼저 러너 sync_base로 풀어 본다(#1151) — 자동 해결 상한(0)에 닿아 conflict_unresolved로 넘길 때 분류가 base_conflict다.
for IA_CASE in 'independent_review_error:no_verdict|reviewer_error' 'ci_failed|ci_failed' 'ci_failed:flaky_limit|flaky_ci' \
  'head_not_on_base:conflict|base_conflict'; do
  IFS='|' read -r IA_R IA_C <<<"$IA_CASE"
  IA_N=$((IA_N + 1))
  ia_reset; ia_gate_conf
  [[ "$IA_C" != base_conflict ]] || printf '%s\n' 'HM_ISSUE_AUTO_CONFLICT_SYNC_MAX=0' >>"$IA_DATA/config"
  ia_issue "$IA_N" alice "" "$ACC"
  ia run >/dev/null 2>&1
  [[ "$(ia_rec "$IA_N" .status)" == merge-queued ]] || fail "issue $IA_N should be merge-queued (got $(ia_rec "$IA_N" .status))"
  assert_eq '["harness:pr-open"]' "$(ia_labels "$IA_N")" "a queued PR keeps pr-open while auto-merge retries"
  ia_am_skipped "$IA_R"
  ia run >/dev/null 2>&1
  full="$(cat "$IA_STUB/comments-full.log")"
  assert_eq "needs-review|$IA_C" "$(ia_rec "$IA_N" '| "\(.status)|\(.merge_gate_class)"')" "a sweep hand-over keeps merge_gate_class for $IA_R"
  assert_contains "$full" "원인 분류: $IA_C — 사람이 볼 것: " "the sweep hand-over comment classifies $IA_R"
  case "$IA_C" in reviewer_error|flaky_ci) assert_contains "$full" "재시도 상한 초과" "the $IA_C hint says the retry limit was exceeded" ;; esac
  [[ "$IA_C" != base_conflict ]] || assert_contains "$full" "자동 병합 조건 미충족: conflict_unresolved (limit_reached)" "an unresolved base conflict names conflict_unresolved"
  assert_contains "$(grep '"event":"merge_gate_skipped"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)" "\"merge_gate_class\":\"$IA_C\"" "merge_gate_skipped logs the class for $IA_R"
done
pass "IAC-2 a sweep hand-over after the retry limit comments the same cause class"

# IAC-3(#1183) 독립 리뷰가 사용량 한도로 멈춰 대기 상한을 넘긴 경우(independent_review_error:usage_limit)는 안내가 사용량 한도 대기 상한 초과라고 적는다.
# 분류는 그대로 reviewer_error이고, 다른 원인의 독립 리뷰 오류 안내는 기존 문구다.
for IA_CASE in 'independent_review_error:usage_limit|사용량 한도 대기 상한 초과' 'independent_review_error:timeout|판정을 내지 못했습니다(재시도 상한 초과)'; do
  IFS='|' read -r IA_R IA_HINT <<<"$IA_CASE"
  IA_N=$((IA_N + 1))
  ia_reset; ia_gate_conf
  ia_issue "$IA_N" alice "" "$ACC"
  ia run >/dev/null 2>&1
  [[ "$(ia_rec "$IA_N" .status)" == merge-queued ]] || fail "issue $IA_N should be merge-queued (got $(ia_rec "$IA_N" .status))"
  ia_am_skipped "$IA_R"
  ia run >/dev/null 2>&1
  full="$(cat "$IA_STUB/comments-full.log")"
  assert_eq "needs-review|reviewer_error" "$(ia_rec "$IA_N" '| "\(.status)|\(.merge_gate_class)"')" "a sweep hand-over for $IA_R keeps the reviewer_error class"
  assert_contains "$full" "원인 분류: reviewer_error — 사람이 볼 것: " "the hand-over comment classifies $IA_R as reviewer_error"
  assert_contains "$full" "$IA_HINT" "the hint for $IA_R says '$IA_HINT'"
  case "$IA_R" in
    *usage_limit) ;;
    *) [[ "$full" != *"사용량 한도"* ]] || fail "a non-limit review error does not mention the usage limit" ;;
  esac
done
pass "IAC-3 a usage-limit wait that ran out says so; other review errors keep their hint"

# IAC-4(#1291) CI가 없어 넘어온 PR(no_ci)은 분류 other를 유지하고, 안내에 수동 병합과 require_ci 설정 방법을 적는다.
IA_N=$((IA_N + 1))
ia_reset; ia_gate_conf
ia_issue "$IA_N" alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "merge-queued" "$(ia_rec "$IA_N" .status)" "the PR is queued before the sweep hands it over"
ia_am_skipped no_ci
ia run >/dev/null 2>&1
full="$(cat "$IA_STUB/comments-full.log")"
assert_eq "needs-review|other" "$(ia_rec "$IA_N" '| "\(.status)|\(.merge_gate_class)"')" "no_ci keeps the other class"
assert_contains "$full" "자동 병합 조건 미충족: no_ci" "the comment keeps the no_ci reason"
assert_contains "$full" "수동으로 병합" "the no_ci hint offers a manual merge"
assert_contains "$full" "HM_AUTO_MERGE_REQUIRE_CI=0" "the no_ci hint names the user setting"
assert_contains "$full" "auto_merge.require_ci: false" "the no_ci hint names the manifest setting"
assert_contains "$full" "한쪽이라도 true면" "the no_ci hint says either side can require CI"
pass "IAC-4 a PR without CI is handed over with the require_ci guidance"

# IAC-5(#1366) 실행기 미배정 재실행 상한을 써서 넘어온 PR은 코드 실패(ci_failed)가 아니라 runner_unassigned이고, 안내에 횟수와 상한 키를 적는다.
IA_N=$((IA_N + 1))
ia_reset; ia_gate_conf
ia_issue "$IA_N" alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "merge-queued" "$(ia_rec "$IA_N" .status)" "the PR is queued before the runner hand-over"
mkdir -p "$IA_DATA/harvest-auto"
jq -cn --arg pr "$IA_PR" '{at:"2026-12-01T00:00:00Z", event:"auto_merge_skipped", project:"acme", scope:"issue", artifact:$pr,
  reason:"ci_env_unassigned:rerun_limit", ci_env_reruns:2}' >>"$IA_DATA/harvest-auto/runs.jsonl"
ia run >/dev/null 2>&1
full="$(cat "$IA_STUB/comments-full.log")"
assert_eq "needs-review|runner_unassigned" "$(ia_rec "$IA_N" '| "\(.status)|\(.merge_gate_class)"')" "an unassigned runner hand-over is classed runner_unassigned"
assert_contains "$full" "자동 병합 조건 미충족: ci_env_unassigned:rerun_limit" "the comment keeps the rerun_limit reason"
assert_contains "$full" "원인 분류: runner_unassigned — 사람이 볼 것: " "the comment classifies the runner hand-over"
assert_contains "$full" "실행기 미배정" "the hint says no runner was assigned"
assert_contains "$full" "2회" "the hint says how many reruns ran"
assert_contains "$full" "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX" "the hint names the limit setting"
assert_contains "$(grep '"event":"merge_gate_skipped"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)" '"merge_gate_class":"runner_unassigned"' "merge_gate_skipped logs runner_unassigned"
pass "IAC-5 an unassigned runner past the rerun limit is handed over with its own class"

finish_tests
