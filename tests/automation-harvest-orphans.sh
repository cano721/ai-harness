#!/usr/bin/env bash
# 회귀 테스트 — 무인 clone 경로(삭제된 worktree) 귀속과 고아 harvest batch 처리 (#1053)
# 실행: bash tests/run.sh automation-harvest-orphans
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$HM_AUTO_WORKTREE_DIR"
CLONE_EPOCH=1700000000

ORPH_STUB="$TEST_TMP/orph-stub.sh"
cat >"$ORPH_STUB" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$1" >>"$ORPH_OUT"
STUB
chmod +x "$ORPH_STUB"
ORPH_OUT="$TEST_TMP/orph-stub.out"

# grep 호출을 기록한 뒤 실제 grep으로 넘기는 shim — 이벤트 디렉토리 전체 스캔 횟수를 센다.
ORPH_SHIM="$TEST_TMP/orph-shim"
ORPH_GREP_LOG="$TEST_TMP/orph-grep.log"
ORPH_REAL_GREP="$(command -v grep)"
mkdir -p "$ORPH_SHIM"
cat >"$ORPH_SHIM/grep" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ORPH_GREP_LOG"
exec "$ORPH_REAL_GREP" "$@"
SHIM
chmod +x "$ORPH_SHIM/grep"

orph_sweep() { # $1=data dir — 에이전트는 띄우지 않는 스텁으로 sweep
  env HARNESS_METRICS_DIR="$1" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_DAILY_MAX=9 \
    HM_HARVEST_GLOBAL_DAYS=0 HM_HARVEST_AUTO_CMD="$ORPH_STUB" HM_HARVEST_AUTO_AGENT=claude \
    ORPH_OUT="$ORPH_OUT" ORPH_GREP_LOG="$ORPH_GREP_LOG" ORPH_REAL_GREP="$ORPH_REAL_GREP" PATH="$ORPH_SHIM:$PATH" \
    "$ROOT/scripts/harvest-auto.sh" sweep
}

orph_grep_calls() { # $1=-l|-ho → 이벤트 디렉토리를 훑은 그 종류의 grep 호출 수
  awk -v kind="$1" '$1 == kind && index($0, "/events/")' "$ORPH_GREP_LOG" | wc -l | tr -d ' '
}

orph_batch() { # data project sid cwd created_at — 큐에 대기 세션 하나와 그 batch를 만든다
  local data="$1" project="$2" sid="$3" cwd="$4" at="$5" qdir="" ev="" marker=""
  qdir="$data/harvest-queue/$(hm_project_key "$project")"
  ev="$data/events/claude-$sid.jsonl"
  marker="claude-$sid.json"
  mkdir -p "$qdir/sessions" "$qdir/seen" "$data/events"
  jq -cn --arg p "$project" --arg sid "$sid" --arg cwd "$cwd" '{kind:"session",src:"claude",sid:$sid,project:$p,cwd:$cwd}' >"$ev"
  jq -cn --arg p "$project" --arg sid "$sid" --arg ev "$ev" --arg m "$marker" \
    '{v:1,project:$p,src:"claude",sid:$sid,event_file:$ev,marker:$m,queued_at:"2026-01-01T00:00:00Z",corrections:0,errors:3,guard_blocks:0,permission_denials:0,insights:0,
      totals:{corrections:0,errors:3,guard_blocks:0,permission_denials:0,insights:0},event_revision:"{}"}' >"$qdir/sessions/$marker"
  jq -cn --arg p "$project" --arg b "b-$sid" --arg at "$at" --arg ev "$ev" --arg m "$marker" \
    '{project:$p,batch_id:$b,created_at:$at,reasons:["errors"],markers:[$m],event_files:[$ev]}' >"$qdir/analysis-batch.json"
}

orph_noise() { # data n — 다른 프로젝트의 지워진 경로 세션 기록(이벤트 디렉토리를 채운다)
  local i=0
  mkdir -p "$1/events"
  while (( i < $2 )); do
    jq -cn --arg i "$i" '{kind:"session",src:"claude",sid:("noise-"+$i),project:("noise-"+$i),cwd:("/gone/noise/"+$i)}' >"$1/events/claude-noise-$i.jsonl"
    i=$((i + 1))
  done
}

orph_record_session() { # data cwd sid — transcript를 추출해 큐에 기록한다(backfill이 하는 일)
  local t="$TEST_TMP/orph-claude/$3.jsonl"
  mkdir -p "${t%/*}"
  jq -cn --arg cwd "$2" '{type:"user",uuid:"u1",cwd:$cwd,timestamp:"2026-07-29T00:00:00Z",message:{content:"hello"}}' >"$t"
  env HARNESS_METRICS_DIR="$1" "$ROOT/scripts/extract-claude.sh" "$t"
  env HARNESS_METRICS_DIR="$1" "$ROOT/scripts/harvest-queue.sh" record "$1/events/claude-$3.jsonl" >/dev/null
}

# 삭제된 무인 clone 경로는 clone 이름의 <key>를 원래 project id로 되돌린다. 살아 있는 git 경로가 이긴다.
assert_eq "ai-harness" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/issue-p-ai-harness-$CLONE_EPOCH-4242")" "deleted issue clone decodes to the origin project"
assert_eq "ai-harness" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/issue-p-ai-harness-$CLONE_EPOCH-4242/scripts/board")" "a subdirectory of a deleted issue clone decodes the same"
assert_eq "foo" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/autofix-p-foo-$CLONE_EPOCH-aB3xYz")" "deleted autofix clone decodes to the origin project"
assert_eq "foo" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/issue-verify-p-foo-$CLONE_EPOCH-4242")" "deleted verify clone decodes to the origin project"
assert_eq "foo" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/p-foo-$CLONE_EPOCH")" "deleted harvest clone decodes to the origin project"
assert_eq "my repo" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/issue-p-my%20repo-$CLONE_EPOCH-4242")" "URI-encoded project names are decoded"
assert_eq "foo" "$(project_id_for_cwd_raw "$TEST_TMP/other-cache/ai-harness/worktrees/issue-p-foo-$CLONE_EPOCH-4242")" "any path containing /ai-harness/worktrees/ is an auto worktree dir"
assert_eq "random-dir" "$(project_id_for_cwd_raw "$HM_AUTO_WORKTREE_DIR/random-dir")" "a non-clone leaf keeps the path heuristic"
ORPH_LIVE="$HM_AUTO_WORKTREE_DIR/issue-p-ai-harness-$((CLONE_EPOCH + 1))-7"
mkdir -p "${ORPH_LIVE%/*}"
make_repo "$ORPH_LIVE" git@github.com:acme/realname.git
assert_eq "realname" "$(project_id_for_cwd_raw "$ORPH_LIVE")" "a live git clone path keeps its git-derived project id"
pass "deleted auto clone paths decode to the origin project id"

# 삭제된 clone 경로 세션을 기록하면 원래 프로젝트 큐로 가고 가짜 p-issue-* 큐는 생기지 않는다.
ORPH_D1="$TEST_TMP/orph-d1"
orph_record_session "$ORPH_D1" "$HM_AUTO_WORKTREE_DIR/issue-p-ai-harness-$((CLONE_EPOCH + 5))-99" "clone-sid"
assert_file "$ORPH_D1/harvest-queue/p-ai-harness/sessions/claude-clone-sid.json"
assert_eq "ai-harness" "$(jq -r '.project' "$ORPH_D1/harvest-queue/p-ai-harness/sessions/claude-clone-sid.json")" "session of a deleted clone is queued under the origin project"
assert_eq "0" "$(find "$ORPH_D1/harvest-queue" -mindepth 1 -maxdepth 1 -name 'p-issue-*' | wc -l | tr -d ' ')" "no fake p-issue-* queue is created"
pass "session of a deleted clone lands in the origin queue"

# <key>가 해시로 줄어든(60자 초과) clone 세션은 원래 프로젝트를 알 수 없어 harvest에서 제외한다.
ORPH_LONG="$(printf 'a%.0s' $(seq 1 70))"
ORPH_D1H="$TEST_TMP/orph-d1h"
orph_record_session "$ORPH_D1H" "$HM_AUTO_WORKTREE_DIR/issue-$(hm_short_key "$ORPH_LONG")-$((CLONE_EPOCH + 6))-99" "hashed-sid"
assert_eq "0" "$(find "$ORPH_D1H/harvest-queue" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')" "a hashed-key clone session creates no queue entry"
assert_eq "0" "$(find "$ORPH_D1H/harvest-queue" -mindepth 1 -maxdepth 1 -name 'p-issue-*' 2>/dev/null | wc -l | tr -d ' ')" "a hashed-key clone session creates no fake project queue"
pass "hashed-key clone sessions are excluded from harvest"

# 어디에도 귀속되지 않는 지워진 경로 batch는 첫 sweep에서 orphaned로 끝나고, 다음 sweep은 이벤트 디렉토리를 다시 훑지 않는다.
ORPH_D2="$TEST_TMP/orph-d2"
orph_noise "$ORPH_D2" 5
orph_batch "$ORPH_D2" "gone-svc" "g1" "$TEST_TMP/deleted/not-a-clone" "2026-01-01T00:00:00Z"
: >"$ORPH_OUT"
: >"$ORPH_GREP_LOG"
orph_sweep "$ORPH_D2"
ORPH_MARKER="$ORPH_D2/harvest-queue/p-gone-svc/auto-attempted-batch"
assert_eq "orphaned" "$(jq -r '.result // empty' "$ORPH_MARKER" 2>/dev/null)" "an unattributable missing-path batch gets an orphaned attempt marker"
assert_eq "b-g1" "$(jq -r '.batch_id // empty' "$ORPH_MARKER")" "the orphaned marker names the batch"
assert_eq "yes" "$(jq -r 'if (.orphaned_at // "") != "" then "yes" else "no" end' "$ORPH_MARKER")" "the orphaned marker records orphaned_at"
assert_eq "1" "$(jq -sr '[.[] | select(.event == "skipped" and .reason == "orphaned" and .project == "gone-svc")] | length' "$ORPH_D2/harvest-auto/runs.jsonl")" "runs.jsonl gets one orphaned skip record"
assert_file "$ORPH_D2/harvest-queue/p-gone-svc/analysis-batch.json"
assert_file "$ORPH_D2/harvest-queue/p-gone-svc/sessions/claude-g1.json"
assert_eq "0" "$(wc -l <"$ORPH_OUT" | tr -d ' ')" "an orphan batch never launches the agent"
: >"$ORPH_GREP_LOG"
orph_sweep "$ORPH_D2"
assert_eq "0" "$(orph_grep_calls -l)" "second sweep skips the orphaned batch without a grep -l over events"
assert_eq "0" "$(orph_grep_calls -ho)" "second sweep skips the orphaned batch without a grep -ho over events"
assert_eq "1" "$(jq -sr '[.[] | select(.reason == "orphaned")] | length' "$ORPH_D2/harvest-auto/runs.jsonl")" "the orphaned batch is not logged again"
pass "unattributable orphan batch terminates as orphaned and is skipped cheaply"

# 원래 프로젝트로 되돌릴 수 있는 고아 batch는 원래 큐로 합친다(세션 이동 + 이벤트 project 재작성).
ORPH_D2M="$TEST_TMP/orph-d2m"
orph_noise "$ORPH_D2M" 3
orph_batch "$ORPH_D2M" "issue-p-foo-$CLONE_EPOCH-4242" "m1" "$HM_AUTO_WORKTREE_DIR/issue-p-foo-$CLONE_EPOCH-4242" "2026-01-01T00:00:00Z"
: >"$ORPH_OUT"
orph_sweep "$ORPH_D2M"
assert_file "$ORPH_D2M/harvest-queue/p-foo/sessions/claude-m1.json"
assert_eq "foo" "$(jq -r '.project' "$ORPH_D2M/harvest-queue/p-foo/sessions/claude-m1.json")" "merged session is relabeled to the origin project"
assert_eq "foo" "$(jq -r '.project' "$ORPH_D2M/events/claude-m1.jsonl")" "the event file project is rewritten to the origin project"
assert_not_file "$ORPH_D2M/harvest-queue/$(hm_project_key "issue-p-foo-$CLONE_EPOCH-4242")/sessions/claude-m1.json"
assert_not_file "$ORPH_D2M/harvest-queue/$(hm_project_key "issue-p-foo-$CLONE_EPOCH-4242")/analysis-batch.json"
assert_eq "0" "$(wc -l <"$ORPH_OUT" | tr -d ' ')" "merging an orphan batch does not launch the agent"
pass "decodable orphan batch is merged into the origin queue"

# 고아 후보가 여러 개여도 이벤트 디렉토리 전체 스캔은 sweep당 한 번만 한다.
ORPH_D3="$TEST_TMP/orph-d3"
orph_noise "$ORPH_D3" 5
orph_batch "$ORPH_D3" "gone-a" "a1" "$TEST_TMP/deleted/a" "2026-01-01T00:00:00Z"
orph_batch "$ORPH_D3" "gone-b" "b1" "$TEST_TMP/deleted/b" "2026-01-02T00:00:00Z"
orph_batch "$ORPH_D3" "gone-c" "c1" "$TEST_TMP/deleted/c" "2026-01-03T00:00:00Z"
: >"$ORPH_GREP_LOG"
orph_sweep "$ORPH_D3"
assert_eq "yes" "$([[ "$(orph_grep_calls -l)" -le 1 ]] && echo yes || echo "no($(orph_grep_calls -l))")" "grep -l over events runs at most once per sweep"
assert_eq "yes" "$([[ "$(orph_grep_calls -ho)" -le 1 ]] && echo yes || echo "no($(orph_grep_calls -ho))")" "grep -ho over events runs at most once per sweep"
assert_eq "0" "$(find "$ORPH_D3" -name '*index*' -o -name '.batch-origin*' | wc -l | tr -d ' ')" "the per-sweep events index is removed at sweep end"
pass "events fallback scan is shared across batches in one sweep"

# prune-orphans: 기본은 목록만 보이고 파일을 바꾸지 않으며, --apply는 harvest-orphans/로 옮기되 지우지 않는다.
ORPH_D4="$TEST_TMP/orph-d4"
ORPH_LIVE_REPO="$TEST_TMP/orph-live-repo"
make_repo "$ORPH_LIVE_REPO"
mkdir -p "$ORPH_LIVE_REPO/.ai-harness"
jq -n '{project_id:"live-svc"}' >"$ORPH_LIVE_REPO/.ai-harness/harness.json"
orph_noise "$ORPH_D4" 3
orph_batch "$ORPH_D4" "gone-a" "pa" "$TEST_TMP/deleted/pa" "2026-01-01T00:00:00Z"
jq -cn '{batch_id:"b-pa",at:"2026-01-02T00:00:00Z",result:"orphaned",orphaned_at:"2026-01-02T00:00:00Z",fails:0,auth_checked:true}' \
  >"$ORPH_D4/harvest-queue/p-gone-a/auto-attempted-batch"
orph_batch "$ORPH_D4" "gone-c" "pc" "$TEST_TMP/deleted/pc" "2026-01-03T00:00:00Z"
orph_batch "$ORPH_D4" "live-svc" "pl" "$ORPH_LIVE_REPO" "2026-01-04T00:00:00Z"

tree_snapshot() { # dir — 경로 목록과 파일 내용 체크섬
  (cd "$1" && find . | LC_ALL=C sort && find . -type f | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done)
}
ORPH_PRUNE_OUT="$(env HARNESS_METRICS_DIR="$ORPH_D4" "$ROOT/scripts/harvest-auto.sh" prune-orphans 2>&1 || true)"
assert_contains "$ORPH_PRUNE_OUT" "p-gone-a" "prune-orphans lists the orphaned-marker batch"
assert_contains "$ORPH_PRUNE_OUT" "p-gone-c" "prune-orphans lists the missing-path batch with no harness"
[[ "$ORPH_PRUNE_OUT" != *p-live-svc* ]] || fail "prune-orphans must not list a batch whose repo is alive ($ORPH_PRUNE_OUT)"
ORPH_BEFORE="$(tree_snapshot "$ORPH_D4")"
env HARNESS_METRICS_DIR="$ORPH_D4" "$ROOT/scripts/harvest-auto.sh" prune-orphans >/dev/null 2>&1 || true
assert_eq "$ORPH_BEFORE" "$(tree_snapshot "$ORPH_D4")" "prune-orphans without --apply changes no files"
env HARNESS_METRICS_DIR="$ORPH_D4" "$ROOT/scripts/harvest-auto.sh" prune-orphans --apply >/dev/null 2>&1 || true
assert_eq "1" "$(find "$ORPH_D4/harvest-orphans" -type f -name analysis-batch.json -path '*/p-gone-a-*' | wc -l | tr -d ' ')" "--apply keeps the orphaned batch file under harvest-orphans/"
assert_eq "1" "$(find "$ORPH_D4/harvest-orphans" -type f -name claude-pa.json -path '*/p-gone-a-*' | wc -l | tr -d ' ')" "--apply keeps the pending session under harvest-orphans/"
assert_eq "1" "$(find "$ORPH_D4/harvest-orphans" -type f -name analysis-batch.json -path '*/p-gone-c-*' | wc -l | tr -d ' ')" "--apply also moves the missing-path batch"
assert_not_file "$ORPH_D4/harvest-queue/p-gone-a/analysis-batch.json"
assert_not_file "$ORPH_D4/harvest-queue/p-gone-a/sessions/claude-pa.json"
assert_not_file "$ORPH_D4/harvest-queue/p-gone-c/analysis-batch.json"
assert_eq "yes" "$(grep -rq orphaned "$ORPH_D4/harvest-queue/p-gone-a/seen" 2>/dev/null && echo yes || echo no)" "--apply writes an orphaned record in the queue's seen/"
assert_file "$ORPH_D4/harvest-queue/p-live-svc/analysis-batch.json"
pass "prune-orphans lists by default and moves (never deletes) with --apply"

# 지워진 Orca 이슈 worktree에서 옛 규칙으로 leaf 이름(p-1040-acme 큐)에 귀속된 batch는 prune-orphans로 확인한 뒤
# --apply 때만 저장소 큐(p-acme)로 합친다. sweep은 자동으로 합치지 않고, git에서 얻은 이름은 덮지 않는다(#1192).
ORPH_D5="$TEST_TMP/orph-d5"
orph_batch "$ORPH_D5" "1040-acme" "oa" "$TEST_TMP/gone/acme/1040-acme" "2026-01-01T00:00:00Z"
: >"$ORPH_OUT"
orph_sweep "$ORPH_D5"
assert_eq "orphaned" "$(jq -r '.result // empty' "$ORPH_D5/harvest-queue/p-1040-acme/auto-attempted-batch" 2>/dev/null)" "sweep marks an Orca-shaped batch orphaned instead of merging it"
assert_file "$ORPH_D5/harvest-queue/p-1040-acme/analysis-batch.json"
assert_eq "1040-acme" "$(jq -r '.project' "$ORPH_D5/events/claude-oa.jsonl")" "sweep does not rewrite the Orca-shaped session project"
assert_not_file "$ORPH_D5/harvest-queue/p-acme/sessions/claude-oa.json"
# 표시되지 않은 batch(다른 큐)와 git 이름 batch도 함께 둔다.
orph_batch "$ORPH_D5" "2050-acme" "ob" "$TEST_TMP/gone/acme/2050-acme" "2026-01-02T00:00:00Z"
orph_batch "$ORPH_D5" "acme-core" "oc" "$TEST_TMP/gone/shop/1040-x" "2026-01-03T00:00:00Z"
ORPH_PRUNE5="$(env HARNESS_METRICS_DIR="$ORPH_D5" "$ROOT/scripts/harvest-auto.sh" prune-orphans 2>/dev/null)"
assert_contains "$ORPH_PRUNE5" "$(printf 'p-1040-acme\t1040-acme\tmerge:acme\t%s' "$TEST_TMP/gone/acme/1040-acme")" "prune-orphans lists an orphaned Orca batch as merge:acme"
assert_contains "$ORPH_PRUNE5" "$(printf 'p-2050-acme\t2050-acme\tmerge:acme\t')" "prune-orphans lists an unmarked Orca batch as merge:acme"
assert_contains "$ORPH_PRUNE5" "$(printf 'p-acme-core\tacme-core\torphaned\t')" "a git-derived project name is not merged"
ORPH_BEFORE5="$(tree_snapshot "$ORPH_D5")"
env HARNESS_METRICS_DIR="$ORPH_D5" "$ROOT/scripts/harvest-auto.sh" prune-orphans >/dev/null 2>&1
assert_eq "$ORPH_BEFORE5" "$(tree_snapshot "$ORPH_D5")" "prune-orphans without --apply leaves Orca batches untouched"
env HARNESS_METRICS_DIR="$ORPH_D5" "$ROOT/scripts/harvest-auto.sh" prune-orphans --apply >/dev/null 2>&1
for ORPH_SID in oa ob; do
  assert_eq "acme" "$(jq -r '.project' "$ORPH_D5/events/claude-$ORPH_SID.jsonl")" "--apply rewrites the Orca session project to the repo ($ORPH_SID)"
  assert_eq "yes" "$([[ -f "$ORPH_D5/harvest-queue/p-acme/sessions/claude-$ORPH_SID.json" || -f "$ORPH_D5/harvest-queue/p-acme/seen/claude-$ORPH_SID.json" ]] && echo yes || echo no)" "--apply moves the Orca session into the repo queue ($ORPH_SID)"
done
assert_not_file "$ORPH_D5/harvest-queue/p-1040-acme/analysis-batch.json"
assert_not_file "$ORPH_D5/harvest-queue/p-2050-acme/analysis-batch.json"
assert_eq "0" "$(find "$ORPH_D5/harvest-orphans" -path '*p-1040-acme-*' -o -path '*p-2050-acme-*' 2>/dev/null | wc -l | tr -d ' ')" "merged Orca batches are not moved to harvest-orphans/"
assert_eq "acme-core" "$(jq -r '.project' "$ORPH_D5/events/claude-oc.jsonl")" "--apply keeps a git-derived project name"
assert_eq "0" "$(wc -l <"$ORPH_OUT" | tr -d ' ')" "Orca batch handling never launches the agent"
pass "prune-orphans merges deleted Orca worktree batches only with --apply"

finish_tests
