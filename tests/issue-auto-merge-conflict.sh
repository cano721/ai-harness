#!/usr/bin/env bash
# 이슈 감시 큐의 자동 병합 관문 내용 충돌 자동 해결(scripts/issue-auto.sh, #1151): 관문이 head_not_on_base:conflict(enqueue)나
# conflict(sweep)로 탈락시키면 needs-review로 넘기기 전에 그 PR을 만든 러너 런을 sync-base로 다시 돌리고, 풀리면 다시 enqueue해 병합한다.
# 가짜 auto-merge(HM_AUTO_MERGE_CMD)는 am-replies·sweep-replies의 줄을 차례로 답하고, 가짜 러너의 sync-base는 sync-mode대로 끝난다.
# 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_PR="https://github.com/acme/svc/pull/7"
# 가짜 러너 앞단: sync-base는 인자·작업 폴더를 남기고 sync-mode(ok|fail)대로 끝난다. ok면 clone에 커밋 하나(merge 커밋 대역)를 더한다.
# --run-dir이면 실행 폴더를 runs-adopt/<id>로 받아(adopt) 그 경로를 진행 줄에 낸다. 그 밖의 명령은 공용 가짜 러너로 넘긴다.
cp "$IA_RUNNER" "$IA_REPO/.ai-harness/workflows/workflow-driver-base.sh"
cat >"$IA_REPO/.ai-harness/workflows/workflow-driver.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != sync-base ]]; then exec bash "$(dirname "$0")/workflow-driver-base.sh" "$@"; fi
printf '%s\n' "$*" >>"$IA_STUB/sync.log"
printf '%s\n' "$PWD" >>"$IA_STUB/sync-pwd.log"
git symbolic-ref --short -q HEAD >>"$IA_STUB/sync-branch.log" || echo detached >>"$IA_STUB/sync-branch.log"
rid="" rdir=""
while (( $# > 0 )); do
  case "$1" in
    --run) rid="$2"; shift 2 ;;
    --run-dir) rdir="$2"; shift 2 ;;
    *) shift ;;
  esac
done
run="$IA_STUB/runs/$rid"
if [[ -n "$rdir" ]]; then run="$IA_STUB/runs-adopt/$rid"; mkdir -p "$run"; cp "$rdir"/*.json "$run/"; fi
printf '[00:00:00] run %s · progress: %s/progress.log · follow with: bash x\n' "$rid" "$run"
if [[ "$(cat "$IA_STUB/sync-mode" 2>/dev/null || echo ok)" == ok ]]; then
  git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "merge origin/develop"
  jq '.status = "done"' "$run/state.json" >"$run/state.tmp" && mv "$run/state.tmp" "$run/state.json"
  exit 0
fi
jq '.status = "user_decision" | .base_sync_failed = "the conflicts with origin/develop were not resolved in a.txt (both sides rewrote the same line)"' \
  "$run/state.json" >"$run/state.tmp" && mv "$run/state.tmp" "$run/state.json"
exit 20
EOF
chmod +x "$IA_REPO/.ai-harness/workflows/workflow-driver.sh"
git -C "$IA_REPO" add -A && git -C "$IA_REPO" commit -q -m "sync-base runner"
git -C "$IA_REPO" push -q origin HEAD:develop 2>/dev/null
git -C "$IA_REPO" fetch -q origin

# 가짜 auto-merge: enqueue는 am-replies, sweep은 sweep-replies의 첫 줄을 쓰고 지운다(마지막 줄은 계속 쓴다).
# enqueue queued는 대기열 파일과 auto_merge_queued 기록을, sweep merged·conflict는 auto_merged·auto_merge_skipped 기록을 남기고 대기열 파일을 지운다.
cat >"$IA_STUB/am-conflict" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/am.log"
data="${HARNESS_METRICS_DIR:?}"; pr="" prev=""
for a in "$@"; do
  [[ "$prev" != --objects ]] || git -C "$a" rev-parse HEAD >>"$IA_STUB/am-head.log" 2>/dev/null
  [[ "$prev" != --pr ]] || pr="$a"
  prev="$a"
done
pend="$data/auto-merge/pending/$(printf '%s' "$pr" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16).json"
next() { # file → 첫 줄(남은 줄이 하나면 그대로 둔다)
  local first=""
  first="$(head -n 1 "$1" 2>/dev/null)"
  if [[ "$(grep -c . "$1" 2>/dev/null)" -gt 1 ]]; then tail -n +2 "$1" >"$1.tmp" && mv "$1.tmp" "$1"; fi
  printf '%s' "$first"
}
record() { mkdir -p "$data/harvest-auto"; jq -cn --arg pr "$pr" --arg e "$1" --arg r "${2:-}" --arg mc "${3:-}" \
  '{at:(now | todate), event:$e, project:"acme", scope:"issue", artifact:$pr} + (if $r == "" then {} else {reason:$r} end)
    + (if $mc == "" then {} else {merge_commit:$mc} end)' >>"$data/harvest-auto/runs.jsonl"; }
if [[ "$1" == sweep ]]; then
  case "$(next "$IA_STUB/sweep-replies")" in
    merged) record auto_merged "" abcdef1234567890abcdef1234567890abcdef12; rm -f "$pend" ;;
    conflict) record auto_merge_skipped conflict; rm -f "$pend" ;;
  esac
  exit 0
fi
reply="$(next "$IA_STUB/am-replies")"
case "$reply" in
  auto_merge_queued) mkdir -p "${pend%/*}"; echo '{}' >"$pend"; record auto_merge_queued ;;
  "auto_merge_skipped "*) record auto_merge_skipped "${reply#auto_merge_skipped }" ;;
esac
echo "$reply"
EOF
chmod +x "$IA_STUB/am-conflict"

IA_MAP_OK='[{"criterion":"동작한다","covered_by":"AM-I1"}]'
IA_MODE_OK="{\"exit\":0,\"status\":\"done\",\"pr\":\"$IA_PR\",\"acceptance\":[\"동작한다\"],\"map\":$IA_MAP_OK}"
ic_reset() { # $1=am-replies $2=sweep-replies [$3=sync-mode] [추가 설정...]
  ia_reset
  ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/am-conflict\"" 'HM_ISSUE_AUTO_MERGE=1' "${@:4}"
  ia_mode "$IA_MODE_OK"
  rm -rf "$IA_STUB/runs-adopt"
  rm -f "$IA_STUB"/{sync.log,sync-pwd.log,sync-branch.log,am-head.log}
  printf '%s\n' "$1" >"$IA_STUB/am-replies"
  printf '%s\n' "$2" >"$IA_STUB/sweep-replies"
  printf '%s\n' "${3:-ok}" >"$IA_STUB/sync-mode"
  echo '[{"status":"completed","conclusion":"success"}]' >"$IA_STUB/ci-runs.json"
}
ic_syncs() { if [[ -f "$IA_STUB/sync.log" ]]; then grep -c . "$IA_STUB/sync.log" || true; else echo 0; fi; }
ic_conflict_syncs() { ia_rec "$1" ".conflict_syncs[\"$IA_PR\"] // 0"; }

# B1 (enqueue 경로): 첫 enqueue가 head_not_on_base:conflict → 같은 worker가 남은 clone에서 sync-base → 두 번째 enqueue가 새 head로 queued → sweep 병합.
ic_reset $'auto_merge_skipped head_not_on_base:conflict\nauto_merge_queued' merged
ia_issue 201 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 1 "$(ic_syncs)" "the conflict runs sync-base once"
sync_args="$(cat "$IA_STUB/sync.log")"
assert_contains "$sync_args" "sync-base --run r" "sync-base gets the runner run id"
assert_contains "$sync_args" "--repo $HM_AUTO_WORKTREE_DIR/issue-" "sync-base runs in the run's clone"
case "$sync_args" in *--run-dir*) fail "the run's own clone needs no --run-dir: $sync_args" ;; esac
assert_eq 2 "$(grep -c '^enqueue ' "$IA_STUB/am.log")" "the PR is enqueued again after the sync"
heads="$(cat "$IA_STUB/am-head.log")"
[[ "$(sed -n 1p <<<"$heads")" != "$(sed -n 2p <<<"$heads")" ]] || fail "the second enqueue carries the new head: $heads"
assert_eq '["harness:done"]' "$(ia_labels 201)" "the synced PR merges and is verified"
assert_eq "done|1" "$(ia_rec 201 .status)|$(ic_conflict_syncs 201)" "record done, one conflict sync counted for the PR"
assert_eq "1|1" "$(ia_ev_count conflict_sync_started)|$(ia_ev_count auto_merged)" "conflict_sync_started and auto_merged are logged"
assert_eq null "$(ia_rec 201 .clone)" "the clone is removed once the PR leaves merge-queued"
pass "issue-auto resolves a gate conflict with sync-base and merges"

# B1 (sweep 경로): sweep이 conflict를 내면 다음 회차 gate_poll이 conflict_sync worker를 띄운다. merge-queued 동안 clone은 남아 있다.
ic_reset auto_merge_queued $'conflict\nmerged'
ia_issue 202 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "merge-queued|0" "$(ia_rec 202 .status)|$(ic_syncs)" "a sweep conflict waits for the next tick"
kept="$(ia_rec 202 .clone)"
assert_file "$kept/.ai-harness/workflows/workflow-driver.sh"
# LLM 없는 동기화(sync)는 충돌 해결 worker를 띄우지 않는다 — run 회차가 띄운다.
ia sync >/dev/null 2>&1
assert_eq "merge-queued|0" "$(ia_rec 202 .status)|$(ic_syncs)" "sync does not start a conflict sync"
ia run >/dev/null 2>&1
assert_eq 1 "$(ic_syncs)" "the next tick runs sync-base once"
assert_contains "$(cat "$IA_STUB/sync.log")" "--repo $kept" "sync-base runs in the clone kept while merge-queued"
assert_eq '["harness:done"]|done' "$(ia_labels 202)|$(ia_rec 202 .status)" "the synced PR merges"
assert_eq "1|1|null" "$(ia_ev_count conflict_sync_started)|$(ia_ev_count auto_merged)|$(ia_rec 202 .conflict_sync)" "the sweep path logs the same events"
[[ ! -d "$kept" ]] || fail "the kept clone is removed after the merge"
pass "issue-auto resolves a sweep conflict with a conflict_sync worker"

# B2: sync-base가 exit 20(풀지 못함)이면 needs-review + conflict_unresolved(sync_failed).
ic_reset 'auto_merge_skipped head_not_on_base:conflict' none fail
ia_issue 203 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq '["harness:needs-review"]' "$(ia_labels 203)" "an unresolved conflict goes to needs-review"
full="$(cat "$IA_STUB/comments-full.log")"
assert_contains "$full" "conflict_unresolved" "the comment names the classification"
assert_contains "$full" "sync_failed" "the comment names the detail"
assert_contains "$full" "were not resolved in a.txt" "the comment carries the runner's failure summary"
assert_eq "needs-review|conflict_unresolved" "$(ia_rec 203 .status)|$(ia_rec 203 .merge_gate_reason)" "record keeps the classification"
assert_eq 1 "$(ia_ev_count merge_gate_skipped conflict_unresolved)" "merge_gate_skipped conflict_unresolved is logged"
assert_eq null "$(ia_rec 203 .clone)" "the clone is removed with needs-review"
pass "issue-auto hands an unresolved conflict to review with conflict_unresolved"

# B3: clone이 정리된 기록은 새 clone에 PR head 브랜치를 받고 --run-dir로 sync-base를 부른다.
ic_reset auto_merge_queued $'conflict\nmerged'
ia_remote_branch feat/conflict "pr head"
ia_pr "$IA_PR" OPEN feat/conflict
ia_issue 204 alice "" "$ACC"
ia run >/dev/null 2>&1
old_dir="$(ia_rec 204 .runner_dir)"
rm -rf "$(ia_rec 204 .clone)"
ia run >/dev/null 2>&1
assert_eq 1 "$(ic_syncs)" "sync-base runs once in a fresh clone"
sync_args="$(cat "$IA_STUB/sync.log")"
assert_contains "$sync_args" "--run-dir $old_dir" "sync-base adopts the original run folder"
assert_contains "$sync_args" "--repo $HM_AUTO_WORKTREE_DIR/issue-" "sync-base runs in a new work clone"
assert_eq "feat/conflict" "$(cat "$IA_STUB/sync-branch.log")" "the fresh clone is on the PR head branch"
assert_eq '["harness:done"]|done' "$(ia_labels 204)|$(ia_rec 204 .status)" "the fresh-clone sync merges"
assert_contains "$(ia_rec 204 .runner_dir)" "/runs-adopt/" "the record follows the adopted run folder"
pass "issue-auto syncs in a fresh clone when the run's clone is gone"

# B3: 새 clone에 PR head 브랜치를 받지 못하면 sync-base를 부르지 않고 needs-review + conflict_unresolved(clone_failed).
ic_reset auto_merge_queued conflict
ia_pr "$IA_PR" OPEN feat/missing
ia_issue 205 alice "" "$ACC"
ia run >/dev/null 2>&1
rm -rf "$(ia_rec 205 .clone)"
ia run >/dev/null 2>&1
assert_eq 0 "$(ic_syncs)" "no sync-base without a clone"
assert_eq '["harness:needs-review"]|conflict_unresolved' "$(ia_labels 205)|$(ia_rec 205 .merge_gate_reason)" "a failed clone goes to needs-review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "clone_failed" "the comment names clone_failed"
pass "issue-auto hands the conflict to review when the fresh clone fails"

# B4: PR당 상한. 기록이 이미 2회면(기본 상한 2) sync-base를 부르지 않고 needs-review + limit_reached.
ic_reset auto_merge_queued conflict
ia_issue 206 alice "" "$ACC"
ia run >/dev/null 2>&1
jq --arg pr "$IA_PR" '.issues["acme#206"].conflict_syncs = {($pr): 2}' "$IA_DATA/issue-auto/state.json" >"$IA_DATA/issue-auto/state.tmp" \
  && mv "$IA_DATA/issue-auto/state.tmp" "$IA_DATA/issue-auto/state.json"
ia run >/dev/null 2>&1
assert_eq 0 "$(ic_syncs)" "no sync-base past the limit"
assert_eq '["harness:needs-review"]|conflict_unresolved' "$(ia_labels 206)|$(ia_rec 206 .merge_gate_reason)" "the limit goes to needs-review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "limit_reached" "the comment names limit_reached"
assert_eq 1 "$(ia_ev_count merge_gate_skipped conflict_unresolved)" "merge_gate_skipped conflict_unresolved is logged"
assert_eq null "$(ia_rec 206 .clone)" "the clone is removed with needs-review"
# HM_ISSUE_AUTO_CONFLICT_SYNC_MAX=1: 한 번 풀고 다시 충돌하면 넘긴다.
ic_reset 'auto_merge_skipped head_not_on_base:conflict' none ok 'HM_ISSUE_AUTO_CONFLICT_SYNC_MAX=1'
ia_issue 207 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "1|2" "$(ic_syncs)|$(grep -c '^enqueue ' "$IA_STUB/am.log")" "one sync, then the repeated conflict is not synced again"
assert_eq '["harness:needs-review"]|conflict_unresolved|1' "$(ia_labels 207)|$(ia_rec 207 .merge_gate_reason)|$(ic_conflict_syncs 207)" "the configured limit goes to needs-review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "limit_reached" "the comment names limit_reached"
pass "issue-auto caps conflict syncs per PR"

# B5: 충돌이 아닌 탈락 사유는 지금처럼 바로 needs-review이고 sync-base를 부르지 않는다.
ic_reset 'auto_merge_skipped review_failed' none
ia_issue 208 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "0|needs-review|review_failed" "$(ic_syncs)|$(ia_rec 208 .status)|$(ia_rec 208 .merge_gate_reason)" "other skip reasons go to review without a sync"
assert_eq 0 "$(ia_ev_count conflict_sync_started)" "no conflict sync is started"
pass "issue-auto leaves other gate skips as they were"

finish_tests
