#!/usr/bin/env bash
# 이슈 감시 큐의 GitHub 쓰기 재시도(scripts/issue-auto.sh, #1221): 병합 검증 뒤 done 처리의 라벨·이슈 닫기·결과 코멘트 쓰기가 일시 오류로
# 실패해도 기록의 pending_writes에 남겨 다음 tick이 다시 쓴다(성공하면 지움, 실패하면 attempts 증가, HM_ISSUE_AUTO_WRITE_RETRY_MAX 도달 시 포기·
# pending_write_gave_up 이벤트). 재시도 라벨은 그 시점 기록 status를 따른다. 가짜 gh의 쓰기 실패 장치(gh-write-fail-edit·close·comment)를 쓴다.
# 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_PR="https://github.com/acme/svc/pull/7"
IA_MC="abcdef1234567890abcdef1234567890abcdef12"
# 가짜 auto-merge: enqueue는 auto_merge_queued, sweep은 아무것도 하지 않는다(병합 기록은 테스트가 직접 남긴다).
cat >"$IA_STUB/auto-merge" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/am.log"
[[ "$1" != sweep ]] || exit 0
echo auto_merge_queued
STUB
chmod +x "$IA_STUB/auto-merge"
ia_gate_conf() { ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1' "$@"; }
ia_merged() { # $1=번호 [추가 설정...] — 관문 통과(merge-queued) 뒤 auto_merged 기록 + CI success(다음 tick이 done으로 보낸다)
  ia_reset; ia_gate_conf "${@:2}"
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  [[ "$(ia_rec "$1" .status)" == merge-queued ]] || fail "issue $1 should be merge-queued (got $(ia_rec "$1" .status))"
  mkdir -p "$IA_DATA/harvest-auto"
  jq -cn --arg mc "$IA_MC" --arg pr "$IA_PR" \
    '{at:"2026-12-01T00:00:00Z", event:"auto_merged", project:"acme", scope:"issue", artifact:$pr, merge_commit:$mc}' >>"$IA_DATA/harvest-auto/runs.jsonl"
  echo '[{"status":"completed","conclusion":"success"}]' >"$IA_STUB/ci-runs.json"
}
ia_writes() { grep -cE '^issue (edit|close|comment) ' "$IA_STUB/gh.log" || true; } # 쓰기 호출 수(실패한 호출도 gh.log에는 남는다)
ia_state() { jq -r --argjson n "$1" '.[] | select(.number == $n) | .state' "$IA_STUB/issues.json"; }
ia_comment_count() { awk -F'\t' -v n="$1" '$1 == n' "$IA_STUB/comments.log" | wc -l | tr -d ' '; }
ia_pending() { ia_rec "$1" '| (.pending_writes // []) | length'; }

# W1. done으로 가는 tick에서 라벨·닫기·코멘트 쓰기가 한 번씩 실패해도 기록은 done이고, 다음 tick이 이슈를 닫고 done 라벨을 붙인다.
ia_merged 801
echo 1 >"$IA_STUB/gh-write-fail-edit"; echo 1 >"$IA_STUB/gh-write-fail-close"; echo 1 >"$IA_STUB/gh-write-fail-comment"
ia run >/dev/null 2>&1
assert_eq "done" "$(ia_rec 801 .status)" "W1 record is done even when the writes failed"
assert_eq OPEN "$(ia_state 801)" "W1 issue is still OPEN after the failed close"
ia run >/dev/null 2>&1
assert_eq CLOSED "$(ia_state 801)" "W1 the next tick retries the close"
assert_eq '["harness:done"]' "$(ia_labels 801)" "W1 the next tick retries the done label"
pass "issue-auto retries failed done writes on the next tick"

# W2. 성공한 쓰기는 pending_writes에서 지워지고, 그다음 tick은 쓰기 호출을 더 하지 않는다.
assert_eq 0 "$(ia_pending 801)" "W2 pending_writes is empty after the retry succeeded"
before="$(ia_writes)"
ia run >/dev/null 2>&1
assert_eq "$before" "$(ia_writes)" "W2 no more issue edit/close/comment calls on the following tick"
pass "issue-auto clears succeeded pending writes and stops writing"

# W3. 실패한 결과 코멘트는 재시도로 정확히 한 번만 남는다(실패한 시도는 코멘트로 남지 않는다).
assert_eq 1 "$(ia_comment_count 801)" "W3 exactly one result comment after the retry"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "target_ci: 통과" "W3 the retried comment is the result comment"
pass "issue-auto posts the retried result comment exactly once"

# W4. 쓰기가 계속 실패하면 HM_ISSUE_AUTO_WRITE_RETRY_MAX(2)번째 실패에서 항목을 지우고 op마다 pending_write_gave_up 이벤트를 남긴 뒤 더 쓰지 않는다.
ia_merged 802 'HM_ISSUE_AUTO_WRITE_RETRY_MAX=2'
echo 99 >"$IA_STUB/gh-write-fail-edit"; echo 99 >"$IA_STUB/gh-write-fail-close"; echo 99 >"$IA_STUB/gh-write-fail-comment"
for _ in 1 2 3; do ia run >/dev/null 2>&1; done
assert_eq "done" "$(ia_rec 802 .status)" "W4 record stays done"
assert_eq 3 "$(jq -Rn --arg k acme#802 '[inputs | fromjson? | objects | select(.event == "pending_write_gave_up" and .issue == $k)] | length' "$IA_DATA/issue-auto/runs.jsonl")" "W4 one pending_write_gave_up event per op (label, close, comment)"
assert_eq 0 "$(ia_pending 802)" "W4 pending_writes is empty after giving up"
before="$(ia_writes)"
ia run >/dev/null 2>&1; ia run >/dev/null 2>&1
assert_eq "$before" "$(ia_writes)" "W4 no more write calls after giving up"
assert_eq OPEN "$(ia_state 802)" "W4 the issue stays OPEN (the give-up is logged, not retried)"
pass "issue-auto gives up pending writes after HM_ISSUE_AUTO_WRITE_RETRY_MAX"

# W5. 재시도 라벨은 항목에 저장된 state가 아니라 그 시점 기록 status를 따른다(done 기록이면 pr-open 항목도 done 라벨).
ia_merged 803
ia run >/dev/null 2>&1
assert_eq "done" "$(ia_rec 803 .status)" "W5 record is done"
ia_edit_issue 803 '.labels = [{name:"harness:pr-open"}]'
jq --arg k acme#803 '.issues[$k].pending_writes = [{op:"label", state:"pr-open", at:"2026-12-01T00:00:00Z", attempts:1, error:"x"}]' \
  "$IA_DATA/issue-auto/state.json" >"$IA_DATA/issue-auto/state.tmp" && mv "$IA_DATA/issue-auto/state.tmp" "$IA_DATA/issue-auto/state.json"
assert_eq '["harness:pr-open"]' "$(ia_labels 803)" "W5 setup: the issue carries the stale pr-open label"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]' "$(ia_labels 803)" "W5 the retried label follows the record status, not the stored state"
assert_eq 0 "$(ia_pending 803)" "W5 the label entry is cleared"
pass "issue-auto retries the label by the current record status"

finish_tests
