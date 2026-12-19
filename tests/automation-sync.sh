#!/usr/bin/env bash
# 회귀 테스트 — 자동 sync: 버전 알림·opt-in 자동 sync
# 실행: bash tests/run.sh automation-sync
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-auto-sync.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-auto-sync.sh"

# 하네스 생성물 버전 차이: SessionStart 알림과 opt-in 자동 sync (#137)
SYNC_OUT="$(sync_cmd outdated --root "$SYNC_REPO" --root "$SYNC_CUR" --root "$SYNC_PLAIN")"
assert_eq "1" "$(jq -s 'length' <<<"$SYNC_OUT")" "only the repo behind the plugin is outdated"
assert_eq "$SYNC_REPO_REAL|sync-svc|origin/develop|0.1.0|$SYNC_PLUGIN" \
  "$(jq -r '"\(.repo)|\(.project)|\(.base)|\(.version)|\(.plugin)"' <<<"$SYNC_OUT")" "outdated row names repo, base and versions"
# 버전은 harness가 실제로 들어 있는 기준 브랜치에서 읽는다 — 사용자 체크아웃이 어디에 있든.
git -C "$SYNC_REPO" checkout -q master
assert_eq "0.1.0" "$(sync_cmd outdated --root "$SYNC_REPO" | jq -r '.version')" "version comes from the base branch, not the checkout"
# --fetch는 저장소마다 HM_SYNC_FETCH_TTL_MINUTES(기본 60분) 안에 한 번만 fetch한다(정기 실행이 10분마다라도).
FETCH_BIN="$TEST_TMP/fetch-bin"; mkdir -p "$FETCH_BIN"
REAL_GIT="$(command -v git)"
printf '#!/bin/bash\n[[ " $* " == *" fetch "* ]] && echo fetch >>"%s"\nexec "%s" "$@"\n' "$TEST_TMP/fetch.log" "$REAL_GIT" >"$FETCH_BIN/git"
chmod +x "$FETCH_BIN/git"
fetches() { wc -l <"$TEST_TMP/fetch.log" 2>/dev/null | tr -d ' ' || echo 0; }
PATH="$FETCH_BIN:$PATH" sync_cmd outdated --fetch --root "$SYNC_REPO" >/dev/null
first="$(fetches)"
PATH="$FETCH_BIN:$PATH" sync_cmd outdated --fetch --root "$SYNC_REPO" >/dev/null
assert_eq "$first" "$(fetches)" "a second --fetch inside the TTL does not fetch again"
PATH="$FETCH_BIN:$PATH" HM_SYNC_FETCH_TTL_MINUTES=0 sync_cmd outdated --fetch --root "$SYNC_REPO" >/dev/null
[[ "$(fetches)" -gt "$first" ]] || fail "a zero TTL fetches every time"
[[ "$first" -ge 1 ]] || fail "the first --fetch fetches"
git -C "$SYNC_REPO" checkout -q develop

# 루트를 주지 않으면 수집된 세션 기록의 작업 경로에서 찾는다. 같은 저장소의 worktree는 하나로 접는다.
git -C "$SYNC_REPO" worktree add -q -b sync-wt "$TEST_TMP/sync-repo-wt"
mkdir -p "$SYNC_DATA/events" "$SYNC_REPO/sub"
jq -cn --arg a "$SYNC_REPO/sub" --arg b "$TEST_TMP/sync-repo-wt" --arg c "$SYNC_PLAIN" --arg d "$TEST_TMP/gone" \
  '{kind:"session",cwd:$a},{kind:"session",cwd:$b},{kind:"session",cwd:$c},{kind:"session",cwd:$d}' >"$SYNC_DATA/events/sync.jsonl"
assert_eq "$SYNC_REPO_REAL" "$(sync_cmd outdated | jq -sr 'map(.repo) | join(",")')" "discovery dedupes worktrees to the main checkout"
# 같은 저장소의 별도 clone(또는 NFC·NFD로 갈라진 한글 경로)은 프로젝트 ID로 접는다 — 같은 sync PR이 두 번 열리지 않게.
git clone -q "$SYNC_ORIGIN" "$TEST_TMP/sync-repo-clone" 2>/dev/null
git -C "$TEST_TMP/sync-repo-clone" checkout -q develop
jq -cn --arg a "$TEST_TMP/sync-repo-clone" '{kind:"session",cwd:$a}' >>"$SYNC_DATA/events/sync.jsonl"
assert_eq "1" "$(sync_cmd outdated | jq -s 'map(select(.project=="sync-svc")) | length')" "separate clones of one project yield one row"
# 접을 때는 PR을 열 수 있는 원격(GitHub·Bitbucket URL)을 가진 clone을 고른다 — 로컬 경로를 origin으로 둔
# 임시 사본이 정렬상 앞서도 그 사본으로 sync하면 open-pr.sh --check가 실패해 매번 left_for_user로 끝난다.
git clone -q "$SYNC_ORIGIN" "$TEST_TMP/sync-pick-a-local" 2>/dev/null
git clone -q "$SYNC_ORIGIN" "$TEST_TMP/sync-pick-z-hosted" 2>/dev/null
git -C "$TEST_TMP/sync-pick-z-hosted" remote set-url origin "https://github.com/example/sync-svc.git"
SYNC_PICK_HOSTED="$(cd "$TEST_TMP/sync-pick-z-hosted" && pwd -P)"
assert_eq "$SYNC_PICK_HOSTED" "$(sync_cmd outdated --root "$TEST_TMP/sync-pick-a-local" --root "$TEST_TMP/sync-pick-z-hosted" | jq -r '.repo')" \
  "outdated prefers the clone whose origin can open a PR"
assert_eq "$SYNC_PICK_HOSTED" "$(sync_cmd repos --root "$TEST_TMP/sync-pick-a-local" --root "$TEST_TMP/sync-pick-z-hosted" | jq -r '.repo')" \
  "repos prefers the clone whose origin can open a PR"
assert_eq "$(cd "$TEST_TMP/sync-pick-a-local" && pwd -P)" "$(sync_cmd outdated --root "$TEST_TMP/sync-pick-a-local" | jq -r '.repo')" \
  "a clone with only a local origin is still found when it is the only one"

# 알림: 저장소·플러그인 버전 조합당 한 번. 자동 sync가 꺼져 있으면 수동 명령과 켜는 법을 안내한다.
sync_notify() { printf '{"cwd":"%s"}' "$1" | sync_cmd notify; }
SYNC_MSG="$(sync_notify "$SYNC_REPO/sub" | jq -r '.systemMessage // empty')"
assert_contains "$SYNC_MSG" "0.1.0" "notice names the repo harness version"
assert_contains "$SYNC_MSG" "/harness-init --sync" "notice names the sync command"
assert_contains "$SYNC_MSG" "HM_SYNC_AUTO=1" "notice explains how to turn on auto sync"
assert_eq "" "$(sync_notify "$SYNC_REPO")" "notice is shown once per repo and plugin version"
assert_eq "" "$(sync_notify "$SYNC_CUR")" "no notice for a current harness"
assert_eq "" "$(sync_notify "$SYNC_PLAIN")" "no notice without a harness"
HM_SYNC_AUTO=1 sync_notify "$SYNC_MIN" >"$TEST_TMP/sync-notice-auto"
assert_contains "$(jq -r '.systemMessage' "$TEST_TMP/sync-notice-auto")" "draft PR" "auto mode says a draft PR will follow"
SYNC_WS="$TEST_TMP/sync-ws"
mkdir -p "$SYNC_WS/.ai-harness"
jq -n '{kind:"workspace",workspace_id:"ws",harness_version:"0.1.0",members:[]}' >"$SYNC_WS/.ai-harness/workspace.json"
assert_contains "$(sync_notify "$SYNC_WS" | jq -r '.systemMessage')" "workspace" "workspace manifest behind the plugin is noticed"
assert_contains "$(<"$ROOT/scripts/session-start.sh")" "sync-auto.sh" "SessionStart runs the sync notice"

# 자동 sync: opt-in, 작업 전용 worktree에서 headless sync, 결과·버전 마커 기록, 버전당 1회.
sync_sweep
assert_not_file "$SYNC_DATA/harvest-auto/runs.jsonl"
HM_SYNC_AUTO=1 sync_sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sync-stub.out" | tr -d ' ')" "auto sync launches one headless run"
SYNC_RUN_LINE="$(sed -n 1p "$TEST_TMP/sync-stub.out")"
assert_eq "sync-svc|1" "${SYNC_RUN_LINE%|*}" "sync run gets project and recursion guard"
assert_contains "${SYNC_RUN_LINE##*|}" "/auto-worktrees/" "sync runs in a dedicated worktree"
[[ "${SYNC_RUN_LINE##*|}" != "$SYNC_DATA"/* ]] || fail "the sync work tree must be outside the data directory"
assert_eq "develop" "$(git -C "$SYNC_REPO" branch --show-current)" "user checkout is untouched"
assert_eq "1" "$(git -C "$SYNC_REPO" worktree list | grep -vc sync-repo-wt | tr -d ' ')" "sync worktree is removed"
assert_eq "sync|improved|https://example.com/pr/9|0.2" \
  "$(sync_runs '[.[] | select(.event=="finished")] | last | "\(.scope)|\(.result)|\(.artifact)|\(.cost_usd)"')" "sync outcome and PR recorded"
assert_eq "$SYNC_PLUGIN|improved" "$(jq -r '"\(.plugin)|\(.result)"' "$SYNC_DATA/sync-auto/p-sync-svc.json")" "sync marker keeps the plugin version"
HM_SYNC_AUTO=1 sync_sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sync-stub.out" | tr -d ' ')" "same plugin version is synced once"

# 적용할 관리 생성물이 없으면 에이전트를 띄우지 않는다(LLM 비용 0).
jq -cn --arg a "$SYNC_MIN" '{kind:"session",cwd:$a}' >>"$SYNC_DATA/events/sync.jsonl"
HM_SYNC_AUTO=1 sync_sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sync-stub.out" | tr -d ' ')" "no-op sync skips the agent"
assert_eq "no-change" "$(jq -r '.result' "$SYNC_DATA/sync-auto/p-sync-min.json")" "no-op sync is recorded as no-change"
assert_contains "$(grep -rh '켤 수 있는 stack' "$SYNC_DATA/harvest-auto/logs" 2>/dev/null)" "켤 수 있는 stack: ui (근거: report.html)" "no-op auto sync logs the stacks it could enable"

# 자동 harvest와 별개인 하루 상한.
jq '.result = "failed" | .fails = 1' "$SYNC_DATA/sync-auto/p-sync-svc.json" >"$TEST_TMP/sync-marker" \
  && mv "$TEST_TMP/sync-marker" "$SYNC_DATA/sync-auto/p-sync-svc.json"
HM_SYNC_AUTO=1 HM_SYNC_AUTO_DAILY_MAX=1 sync_sweep
assert_eq "daily_max" "$(sync_runs 'last | .reason')" "sync daily cap"
HM_SYNC_AUTO=1 HM_SYNC_AUTO_DAILY_MAX=5 sync_sweep
assert_eq "2" "$(wc -l <"$TEST_TMP/sync-stub.out" | tr -d ' ')" "failed sync is retried"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" '--sync --apply --auto --base $base' "agent is told to sync unattended"
assert_contains "$(<"$ROOT/skills/harness-init/SKILL.md")" "AI_HARNESS_SYNC_RESULT" "harness-init reports the unattended result"
assert_contains "$(<"$ROOT/scripts/backfill-due.sh")" "HM_SYNC_AUTO" "scheduled run includes auto sync"
# 에이전트를 띄우지 않은 no-op sync는 하루 상한에서 빠진다(started 2건 중 1건이 no_agent).
assert_eq "true" "$(sync_runs '[.[] | select(.event=="finished" and .result=="no-change")] | last | .no_agent')" "no-op sync is marked no_agent"
# 실행 lock을 못 잡아도 실패 횟수는 보존된다.
mkdir -p "$SYNC_DATA/harvest-auto/running.lock" && printf '%s\n' "$$" >"$SYNC_DATA/harvest-auto/running.lock/pid"
jq -cn --arg p "$SYNC_PLUGIN" '{plugin:$p,result:"launched",fails:2}' >"$SYNC_DATA/sync-auto/p-sync-svc.json"
HARNESS_METRICS_DIR="$SYNC_DATA" HM_HARVEST_AUTO_CMD="$SYNC_STUB" "$ROOT/scripts/harvest-auto.sh" run sync-svc "sync-$SYNC_PLUGIN" "$SYNC_REPO" claude sync
assert_eq "failed|2" "$(jq -r '"\(.result)|\(.fails)"' "$SYNC_DATA/sync-auto/p-sync-svc.json")" "busy sync keeps the failure count"
find "$SYNC_DATA/harvest-auto/running.lock" -depth -delete
# 무인 에이전트는 origin 형태의 force push·+refspec도 금지된다.
for SYNC_DENY in 'git push origin --force*' 'git push origin +*' 'git push -u origin -f*'; do
  assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" "\"Bash($SYNC_DENY)\"" "unattended agent cannot $SYNC_DENY"
done
# 저장소가 정한 base_branch는 브랜치 이름 형태만 받는다(무인 에이전트 지시문까지 가는 값).
jq '.base_branch = "--upload-pack=x"' "$SYNC_REPO/.ai-harness/harness.json" >"$TEST_TMP/sync-hj" && mv "$TEST_TMP/sync-hj" "$SYNC_REPO/.ai-harness/harness.json"
assert_eq "origin/develop" "$(HARNESS_METRICS_DIR="$SYNC_DATA" bash -c 'source "$1/scripts/lib.sh"; hm_resolve_base "$2" --no-fetch' _ "$ROOT" "$SYNC_REPO")" "invalid base_branch is ignored"
git -C "$SYNC_REPO" checkout -q -- .ai-harness/harness.json
# hm_base_manifest는 hm_resolve_base --no-fetch가 고른 ref의 manifest와 같은 내용이다(#1063) — origin 있는 저장소와 없는 저장소 모두.
SYNC_NOORIGIN="$TEST_TMP/sync-noorigin"
make_repo "$SYNC_NOORIGIN"
mkdir -p "$SYNC_NOORIGIN/.ai-harness" && printf '{"project_id":"noorigin"}\n' >"$SYNC_NOORIGIN/.ai-harness/harness.json"
git -C "$SYNC_NOORIGIN" add -A && git -C "$SYNC_NOORIGIN" commit -qm m
# origin/develop이 없고 origin/HEAD만 있는 clone — origin/HEAD 후보까지 내려가는 경로.
SYNC_HEADONLY="$TEST_TMP/sync-headonly"
git -C "$SYNC_NOORIGIN" branch -qm trunk
git clone -q "$SYNC_NOORIGIN" "$SYNC_HEADONLY" 2>/dev/null
for SYNC_BM_REPO in "$SYNC_REPO" "$SYNC_NOORIGIN" "$SYNC_HEADONLY"; do
  # shellcheck disable=SC2016  # 바깥 셸이 아니라 bash -c 안에서 펼친다
  assert_eq "$(bash -c 'source "$1/scripts/lib.sh"; git -C "$2" show "$(hm_resolve_base "$2" --no-fetch):.ai-harness/harness.json"' _ "$ROOT" "$SYNC_BM_REPO")" \
    "$(bash -c 'source "$1/scripts/lib.sh"; hm_base_manifest "$2"' _ "$ROOT" "$SYNC_BM_REPO")" "hm_base_manifest matches hm_resolve_base ($(basename "$SYNC_BM_REPO"))"
done
# 알림은 체크아웃이 아니라 기준 브랜치 ref를 본다 — 하네스 없는 브랜치에 있어도 같은 판정.
git -C "$SYNC_REPO" checkout -q master
SYNC_DATA2="$TEST_TMP/sync-data2"
assert_contains "$(printf '{"cwd":"%s"}' "$SYNC_REPO" | HARNESS_METRICS_DIR="$SYNC_DATA2" "$ROOT/scripts/sync-auto.sh" notify | jq -r '.systemMessage')" "0.1.0" "notice reads the base branch, not the checkout"
git -C "$SYNC_REPO" checkout -q develop
pass "harness version notice and opt-in auto sync"

# 무인 sync도 같은 command_run 경로라 작업 디렉터리가 독립 clone이어야 한다(#277): .git이 원본 .git/worktrees를 가리키는 파일이면
# macOS TCC 보호 폴더에서 launchd 에이전트의 git이 실패한다. 이 블록 전용 데이터·stub으로 기존 마커·상한과 섞이지 않게 한다.
SYNC_CLONE_OUT="$TEST_TMP/sync-clone-stub.out"
SYNC_CLONE_STUB="$TEST_TMP/sync-clone-stub.sh"
cat >"$SYNC_CLONE_STUB" <<'STUB'
#!/usr/bin/env bash
dotgit=file; [[ -d .git ]] && dotgit=dir
listed="$(git -C "$SYNC_CLONE_ORIGIN" worktree list | grep -c auto-worktrees || true)"
printf '%s|%s|%s\n' "$dotgit" "$listed" "$(pwd -P)" >"$SYNC_CLONE_OUT"
STUB
chmod +x "$SYNC_CLONE_STUB"
HARNESS_METRICS_DIR="$TEST_TMP/sync-clone-data" HM_HARVEST_AUTO_CMD="$SYNC_CLONE_STUB" SYNC_CLONE_ORIGIN="$SYNC_REPO" SYNC_CLONE_OUT="$SYNC_CLONE_OUT" \
  "$ROOT/scripts/harvest-auto.sh" run sync-svc "sync-clone" "$SYNC_REPO" claude sync
assert_file "$SYNC_CLONE_OUT"
IFS='|' read -r SYNC_CLONE_DOTGIT SYNC_CLONE_LISTED SYNC_CLONE_DIR <"$SYNC_CLONE_OUT"
assert_contains "$SYNC_CLONE_DIR" "/auto-worktrees/" "the sync clone is created under the work directory root"
assert_eq "dir" "$SYNC_CLONE_DOTGIT" "the sync work directory .git is a directory, not a worktree link file"
assert_eq "0" "$SYNC_CLONE_LISTED" "the original repository has no auto worktree registered while the sync agent runs"
assert_eq "0" "$(git -C "$SYNC_REPO" worktree list | grep -c auto-worktrees || true)" "no auto worktree stays registered after the sync run"
[[ ! -d "$SYNC_CLONE_DIR" ]] || fail "the sync work directory is removed after the run: $SYNC_CLONE_DIR"
pass "unattended sync runs in an independent clone, not a linked worktree"

# 자동 병합 판정은 작업 clone이 남아 있을 때 그 clone의 객체(--objects)로 한다 — head 커밋은 원본 저장소에 없다(#277 리뷰).
AMH_STUB="$TEST_TMP/amh-stub"; mkdir -p "$AMH_STUB"
cat >"$AMH_STUB/auto-merge" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$AMH_LOG"
prev=""; for a in "$@"; do [[ "$prev" != --objects ]] || git -C "$a" rev-parse HEAD >>"$AMH_LOG.head" 2>/dev/null; prev="$a"; done
STUB
chmod +x "$AMH_STUB/auto-merge"
cat >"$AMH_STUB/agent" <<'STUB'
#!/usr/bin/env bash
git commit -q --allow-empty -m "sync stub" >/dev/null 2>&1
echo '{"type":"result","total_cost_usd":0.1,"result":"done\nAI_HARNESS_SYNC_RESULT outcome=improved artifact=https://example.com/pr/77"}'
STUB
chmod +x "$AMH_STUB/agent"
sync_prime
jq -cn '{plugin:"0.0.1",result:"partial",fails:0}' >"$SYNC_DATA/sync-auto/p-sync-svc.json"
AMH_LOG="$TEST_TMP/amh.log" HM_AUTO_MERGE_CMD="$AMH_STUB/auto-merge" HM_SYNC_AUTO=1 HM_SYNC_AUTO_DAILY_MAX=99 \
  HARNESS_METRICS_DIR="$SYNC_DATA" HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_CMD="$AMH_STUB/agent" HM_HARVEST_AUTO_AGENT=claude \
  HARNESS_CLAUDE_PROJECTS_DIR="$TEST_TMP/chain-claude" HARNESS_CODEX_SESSIONS_DIR="$TEST_TMP/chain-codex" HM_HARVEST_GLOBAL_DAYS=0 \
  "$ROOT/scripts/harvest-auto.sh" sweep >/dev/null 2>&1
assert_contains "$(cat "$TEST_TMP/amh.log" 2>/dev/null)" "--scope sync" "the sync run hands its PR to the merge gate"
assert_contains "$(cat "$TEST_TMP/amh.log" 2>/dev/null)" "--objects " "the merge gate reads the work clone's objects"
head_logged="$(sed -n '1p' "$TEST_TMP/amh.log.head" 2>/dev/null)"
[[ -n "$head_logged" ]] || fail "the work clone still exists while the merge gate reads it"
assert_contains "$(cat "$TEST_TMP/amh.log")" "--head $head_logged" "the gate gets the clone's head commit"
if git -C "$SYNC_REPO" cat-file -e "$head_logged^{commit}" 2>/dev/null; then fail "the head commit exists only in the work clone"; fi
pass "auto sync passes the work clone to the merge gate before removing it"

# 무인 작업 clone은 sync 대상이 아니다(#1213): 같은 project_id의 원본과 autofix clone이 둘 다 PR 가능한 https origin이면
# 이름순으로 앞선 clone이 골라져 clone 경로로 sync가 도는 문제가 있었다. 원본만 내야 한다.
SYNC_CL_WT="$TEST_TMP/cache/ai-harness/worktrees"
mkdir -p "$SYNC_CL_WT"
SYNC_CL_CLONE="$SYNC_CL_WT/autofix-p-sync-svc-1234567890-abc123"
SYNC_CL_ORIG="$TEST_TMP/sync-cl-orig"
git clone -q "$SYNC_ORIGIN" "$SYNC_CL_CLONE" 2>/dev/null
git clone -q "$SYNC_ORIGIN" "$SYNC_CL_ORIG" 2>/dev/null
git -C "$SYNC_CL_CLONE" checkout -q develop
git -C "$SYNC_CL_ORIG" checkout -q develop
git -C "$SYNC_CL_CLONE" remote set-url origin "https://github.com/example/sync-svc.git"
git -C "$SYNC_CL_ORIG" remote set-url origin "https://github.com/example/sync-svc.git"
SYNC_CL_ORIG_REAL="$(cd "$SYNC_CL_ORIG" && pwd -P)"
assert_eq "$SYNC_CL_ORIG_REAL" "$(HM_AUTO_WORKTREE_DIR="$SYNC_CL_WT" sync_cmd outdated --root "$SYNC_CL_CLONE" --root "$SYNC_CL_ORIG" | jq -r '.repo')" \
  "outdated skips an unattended work clone and picks the original checkout"
assert_eq "$SYNC_CL_ORIG_REAL" "$(HM_AUTO_WORKTREE_DIR="$SYNC_CL_WT" sync_cmd repos --root "$SYNC_CL_CLONE" --root "$SYNC_CL_ORIG" | jq -r '.repo')" \
  "repos skips an unattended work clone and picks the original checkout"
pass "sync discovery excludes unattended work clones of the same project"

# 사용량 한도 휴지 중에는 sync를 띄우지 않는다(#1213): 한도 기록이 리셋 전이면 새 started 없이 usage_backoff로 건너뛴다.
SYNC_BO_DATA="$TEST_TMP/sync-bo-data"
mkdir -p "$SYNC_BO_DATA/events" "$SYNC_BO_DATA/harvest-auto"
jq -cn --arg a "$SYNC_REPO" '{kind:"session",cwd:$a}' >"$SYNC_BO_DATA/events/sync.jsonl"
jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at,event:"finished",project:"other",scope:"sync",result:"failed",exit_code:1,reason:"usage_limit"}' \
  >"$SYNC_BO_DATA/harvest-auto/runs.jsonl"
rm -f "$TEST_TMP/sync-bo-stub.out"
HM_SYNC_AUTO=1 HM_SYNC_AUTO_DAILY_MAX=99 HM_LLM_BACKOFF_HOURS=5 HARNESS_METRICS_DIR="$SYNC_BO_DATA" HM_HARVEST_AUTO_FOREGROUND=1 \
  HM_HARVEST_AUTO_CMD="$SYNC_STUB" HM_HARVEST_AUTO_AGENT=claude SYNC_STUB_OUT="$TEST_TMP/sync-bo-stub.out" \
  HARNESS_CLAUDE_PROJECTS_DIR="$TEST_TMP/chain-claude" HARNESS_CODEX_SESSIONS_DIR="$TEST_TMP/chain-codex" HM_HARVEST_GLOBAL_DAYS=0 \
  "$ROOT/scripts/harvest-auto.sh" sweep >/dev/null 2>&1
assert_eq "0" "$(jq -s '[.[] | select(.event=="started")] | length' "$SYNC_BO_DATA/harvest-auto/runs.jsonl")" "no sync run starts during a usage limit backoff"
assert_eq "usage_backoff" "$(jq -sr '[.[] | select(.event=="skipped")] | last | .reason' "$SYNC_BO_DATA/harvest-auto/runs.jsonl")" "the sync sweep logs usage_backoff"
assert_not_file "$TEST_TMP/sync-bo-stub.out"
pass "sync sweep rests during a usage limit backoff"

# 한도로 실패한 sync는 마커에 사유를 남기고 실패 횟수를 늘리지 않는다(#1213).
SYNC_LM_DATA="$TEST_TMP/sync-lm-data"
SYNC_LM_STUB="$TEST_TMP/sync-lm-stub.sh"
cat >"$SYNC_LM_STUB" <<'STUB'
#!/usr/bin/env bash
echo '{"type":"result","is_error":true,"api_error_status":429,"api_error":"usage_limit_reached","total_cost_usd":0,"result":"limit"}'
exit 1
STUB
chmod +x "$SYNC_LM_STUB"
mkdir -p "$SYNC_LM_DATA/sync-auto"
jq -cn --arg p "$SYNC_PLUGIN" '{plugin:$p,result:"launched",fails:1}' >"$SYNC_LM_DATA/sync-auto/p-sync-svc.json"
HARNESS_METRICS_DIR="$SYNC_LM_DATA" HM_HARVEST_AUTO_CMD="$SYNC_LM_STUB" "$ROOT/scripts/harvest-auto.sh" run sync-svc "sync-$SYNC_PLUGIN" "$SYNC_REPO" claude sync
assert_eq "usage_limit" "$(jq -sr '[.[] | select(.event=="finished")] | last | .reason' "$SYNC_LM_DATA/harvest-auto/runs.jsonl")" "the finished record names the usage limit"
assert_eq "failed|1|usage_limit" "$(jq -r '"\(.result)|\(.fails)|\(.reason)"' "$SYNC_LM_DATA/sync-auto/p-sync-svc.json")" "the sync marker keeps the usage_limit reason and does not count a failure"
pass "a usage-limited sync records its reason in the marker without counting a failure"

# 이벤트 파일 글롭이 ARG_MAX를 넘어도 repos가 저장소를 낸다(#1276) — 글롭 전체를 grep 인자 하나로 넘기면 E2BIG을 삼켜 빈 목록이 됐다.
SYNC_AM_DATA="$TEST_TMP/sync-argmax-data"
mkdir -p "$SYNC_AM_DATA/events"
jq -cn --arg a "$SYNC_REPO" '{kind:"session",cwd:$a}' >"$SYNC_AM_DATA/events/a-session.jsonl"
SYNC_AM_PAD="$(printf '%0190d' 0 | tr 0 x)"
SYNC_AM_COUNT=$(( $(getconf ARG_MAX) / 200 + 500 ))
seq 1 "$SYNC_AM_COUNT" | awk -v d="$SYNC_AM_DATA/events" -v p="$SYNC_AM_PAD" '{printf "%s/e%06d-%s.jsonl\n", d, $1, p}' \
  | tr '\n' '\0' | xargs -0 touch
SYNC_AM_DIRECT="$(grep -ho '"cwd":"[^"]*"' "$SYNC_AM_DATA"/events/*.jsonl 2>&1 >/dev/null || true)"
assert_contains "$SYNC_AM_DIRECT" "Argument list too long" "the fixture glob exceeds ARG_MAX for a direct grep"
SYNC_AM_OUT="$(HARNESS_METRICS_DIR="$SYNC_AM_DATA" "$ROOT/scripts/sync-auto.sh" repos)"
assert_eq "sync-svc" "$(jq -r 'select(.project=="sync-svc") | .project' <<<"$SYNC_AM_OUT")" "repos finds the session repo when the event glob exceeds ARG_MAX"
pass "sync repos discovers repos beyond ARG_MAX event files"

# 이벤트 grep이 진짜로 실패하면 빈 목록으로 삼키지 않고 원인을 stderr에 남긴다(#1276). 일치 없음(grep 1)은 실패가 아니다.
SYNC_GF_BIN="$TEST_TMP/sync-grepfail-bin"
SYNC_GF_DATA="$TEST_TMP/sync-grepfail-data"
mkdir -p "$SYNC_GF_BIN" "$SYNC_GF_DATA/events"
jq -cn --arg a "$SYNC_REPO" '{kind:"session",cwd:$a}' >"$SYNC_GF_DATA/events/sync.jsonl"
printf '#!/bin/bash\ncase "$*" in *'"'"'"cwd"'"'"'*) echo "grep: fake-grep-boom" >&2; exit 2 ;; esac\nexec "%s" "$@"\n' "$(command -v grep)" >"$SYNC_GF_BIN/grep"
chmod +x "$SYNC_GF_BIN/grep"
SYNC_GF_RC=0
SYNC_GF_ERR="$(PATH="$SYNC_GF_BIN:$PATH" HARNESS_METRICS_DIR="$SYNC_GF_DATA" "$ROOT/scripts/sync-auto.sh" repos 2>&1 >/dev/null)" || SYNC_GF_RC=$?
assert_contains "$SYNC_GF_ERR" "sync-auto:" "a failed event grep is reported with the sync-auto prefix"
assert_contains "$SYNC_GF_ERR" "fake-grep-boom" "a failed event grep reports the command's own error"
assert_eq "0" "$SYNC_GF_RC" "repos keeps its exit code when the event grep fails"
SYNC_NM_DATA="$TEST_TMP/sync-nomatch-data"
mkdir -p "$SYNC_NM_DATA/events"
jq -cn '{kind:"other"}' >"$SYNC_NM_DATA/events/none.jsonl"
SYNC_NM_ERR="$(HARNESS_METRICS_DIR="$SYNC_NM_DATA" "$ROOT/scripts/sync-auto.sh" repos 2>&1 >/dev/null)"
assert_eq "" "$SYNC_NM_ERR" "no cwd match in events is not reported as a failure"
pass "sync repos reports a failed event grep on stderr"

finish_tests
