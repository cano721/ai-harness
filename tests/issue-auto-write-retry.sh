#!/usr/bin/env bash
# 이슈 감시 큐의 GitHub 쓰기 재시도(scripts/issue-auto.sh, #1221): 병합 검증 뒤 done 처리의 라벨·이슈 닫기·결과 코멘트 쓰기가 일시 오류로
# 실패해도 기록의 pending_writes에 남겨 다음 tick이 다시 쓴다(성공하면 지움, 실패하면 attempts 증가, HM_ISSUE_AUTO_WRITE_RETRY_MAX 도달 시 포기·
# pending_write_gave_up 이벤트). 재시도 라벨은 그 시점 기록 status를 따른다. 가짜 gh의 쓰기 실패 장치(gh-write-fail-edit·close·comment)를 쓴다.
# 남은 쓰기 기록까지 잃어 working 라벨만 남은 이슈의 sync 대조와 그 유실 알림(#1336)도 다룬다.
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

# 기록을 직접 심는다(worker를 거치지 않는 기록 ↔ 라벨 불일치 재현).
ia_plant() { # $1=번호 $2=status [$3=더할 jq 객체]
  jq --arg k "acme#$1" --arg id "$1" --arg s "$2" --argjson x "${3:-null}" '.issues[$k] = ({project:"acme", id:$id, status:$s} + ($x // {}))' \
    "$IA_DATA/issue-auto/state.json" >"$IA_DATA/issue-auto/state.plant" && mv "$IA_DATA/issue-auto/state.plant" "$IA_DATA/issue-auto/state.json"
}
ia_all_labels() { jq -c --argjson n "$1" '[.[] | select(.number == $n) | .labels[].name]' "$IA_STUB/issues.json"; }

# W6. 쓰기 기록 없이 working 라벨만 남은 끝난·대기 기록은 sync가 기록 status 라벨로 맞춘다(state_labels로 바꾼 working 이름과 기본 이름 모두).
ia_reset; ia_source '{"state_labels":{"working":"in-progress"}}'
n=811
for s in failed needs-info needs-decision needs-review; do
  ia_issue "$n" alice harness:working "$ACC"; ia_plant "$n" "$s"; n=$((n + 1))
done
ia_issue 815 alice in-progress "$ACC"; ia_plant 815 failed
ia sync >/dev/null 2>&1
assert_eq '["harness:failed"]' "$(ia_labels 811)" "W6 a failed record replaces the leftover working label"
assert_eq '["harness:needs-info"]' "$(ia_labels 812)" "W6 a needs-info record replaces the leftover working label"
assert_eq '["harness:needs-decision"]' "$(ia_labels 813)" "W6 a needs-decision record replaces the leftover working label"
assert_eq '["harness:needs-review"]' "$(ia_labels 814)" "W6 a needs-review record replaces the leftover working label"
assert_eq '["harness:failed"]' "$(ia_all_labels 815)" "W6 the configured working label name is reconciled too"
assert_eq 5 "$(ia_ev_count label_reconciled)" "W6 one label_reconciled event per reconciled issue"
pass "issue-auto sync reconciles a leftover working label with the record status"

# W7. 라벨 쓰기와 pending_add의 state 쓰기가 함께 실패하면 남은 쓰기가 없다 — 그래도 다음 sync가 라벨을 고친다.
ia_reset; ia_mode '{"exit":1,"status":"failed"}'
ia_issue 816 alice "" "$ACC"
# worker의 실패 라벨 쓰기 시점에만 가짜 gh를 실패시키고 state.json.tmp를 디렉터리로 만든다(state_write 실패). 뒤따르는 코멘트에서 풀어 기록은 failed로 남는다.
cat >"$IA_STUB/gh-hook" <<HOOK
case "\$1 \$2 \$*" in
  "issue edit "*"--add-label harness:failed"*) echo 1 >"$IA_STUB/gh-write-fail-edit"; mkdir "$IA_DATA/issue-auto/state.json.tmp" ;;
  "issue comment "*) rmdir "$IA_DATA/issue-auto/state.json.tmp" 2>/dev/null || true ;;
esac
HOOK
ia run >/dev/null 2>"$TEST_TMP/w7.err"
rm -f "$IA_STUB/gh-hook" "$IA_STUB/gh-write-fail-edit"
assert_eq failed "$(ia_rec 816 .status)" "W7 setup: the record is failed"
assert_eq 0 "$(ia_pending 816)" "W7 setup: the pending label write was lost"
assert_eq '["harness:working"]' "$(ia_labels 816)" "W7 setup: the issue keeps the working label"
ia sync >/dev/null 2>&1
assert_eq '["harness:failed"]' "$(ia_labels 816)" "W7 the next sync repairs the label without a pending write"
pass "issue-auto sync repairs the label after both the write and its pending record failed"

# W9. 남은 쓰기를 기록하지 못하면 조용히 넘기지 않는다(W7 실행의 stderr와 runs.jsonl).
grep -F 'acme#816' "$TEST_TMP/w7.err" | grep -qw label || fail "W9 stderr names the issue key and op of the lost pending write (stderr: $(cat "$TEST_TMP/w7.err"))"
assert_eq 1 "$(jq -Rn '[inputs | fromjson? | objects | select(.event == "pending_write_lost" and .issue == "acme#816" and .op == "label")] | length' "$IA_DATA/issue-auto/runs.jsonl")" "W9 one pending_write_lost event for the issue and op"
pass "issue-auto reports a pending write it could not record"

# W8. 아직 누가 쓰는 중이거나 기록이 없는 working 라벨은 대조하지 않는다. 같은 sync의 대조군(죽은 worker·러너)만 바뀐다.
ia_reset
sleep 60 >/dev/null 2>&1 & live=$!
sleep 0 >/dev/null 2>&1 & gone=$!
wait "$gone" || true
for n in 821 822 823 824 825 826 827; do ia_issue "$n" alice harness:working "$ACC"; done
mkdir -p "$TEST_TMP/w8-live" "$TEST_TMP/w8-gone" "$IA_RUNS/acme/w8-manual"
jq -n --argjson p "$live" '{status:"running", process:{pid:$p}}' >"$TEST_TMP/w8-live/state.json"
jq -n --argjson p "$gone" '{status:"running", process:{pid:$p}}' >"$TEST_TMP/w8-gone/state.json"
jq -n --argjson p "$live" '{run_id:"w8-manual", status:"running", process:{pid:$p},
  issue:{source:"github", ref:"825", url:"https://github.com/acme/svc/issues/825"}}' >"$IA_RUNS/acme/w8-manual/state.json"
ia_plant 821 working "{\"worker_pid\":$live}"
ia_plant 822 failed "{\"worker_pid\":$live}"
ia_plant 824 needs-decision "{\"runner_dir\":\"$TEST_TMP/w8-live\"}"
ia_plant 825 failed
# 남은 label 쓰기는 retry_pending_writes 몫이다 — 이번 재시도는 실패시켜 항목이 대조 시점에도 남게 한다.
ia_plant 826 failed '{"pending_writes":[{"op":"label","state":"failed","at":"2026-12-01T00:00:00Z","attempts":1,"error":"x"}]}'
echo 1 >"$IA_STUB/gh-write-fail-edit"
ia_plant 827 failed "{\"worker_pid\":$gone,\"runner_dir\":\"$TEST_TMP/w8-gone\"}"
ia sync >/dev/null 2>&1
kill "$live" 2>/dev/null || true
wait "$live" 2>/dev/null || true
assert_eq '["harness:working"]' "$(ia_labels 821)" "W8 a working record with a live worker keeps the label"
assert_eq '["harness:working"]' "$(ia_labels 822)" "W8 a failed record whose worker is still alive keeps the label"
assert_eq '["harness:working"]' "$(ia_labels 823)" "W8 an issue without a record keeps the label"
assert_eq '["harness:working"]' "$(ia_labels 824)" "W8 a record whose runner is still busy keeps the label"
assert_eq '["harness:working"]' "$(ia_labels 825)" "W8 a live manual run of the same issue keeps the label"
assert_eq '["harness:working"]' "$(ia_labels 826)" "W8 a record with a pending label write is left to the retry"
assert_eq '["harness:failed"]' "$(ia_labels 827)" "W8 control: the same sync reconciles a record with a dead worker and runner"
pass "issue-auto sync leaves live, unrecorded and pending working labels alone"

finish_tests
