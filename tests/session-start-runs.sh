#!/usr/bin/env bash
# 회귀 테스트 — SessionStart 미완료 러너 실행 안내(#165)
# run 디렉터리 키가 저장소 경로라 worktree에서 시작한 실행을 원본 체크아웃의 새 세션이 찾지 못한다.
# scripts/session-start.sh가 같은 저장소(common-dir·origin)의 미완료 실행 하나를 additionalContext 한 줄로 알리는지 본다.
# 실행: bash tests/run.sh session-start-runs
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SR_HOME="$TEST_TMP/home"
SR_RUNS="$TEST_TMP/runs"
mkdir -p "$SR_HOME"
make_repo "$TEST_TMP/repos/svc"
SR_MAIN="$(cd "$TEST_TMP/repos/svc" && pwd -P)"
SR_MAIN_BR="$(git -C "$SR_MAIN" symbolic-ref --short HEAD)"
git -C "$SR_MAIN" worktree add -q -b feat/165-resume "$TEST_TMP/wt-svc"
SR_WT="$(cd "$TEST_TMP/wt-svc" && pwd -P)"
SR_COMMON="$(git -C "$SR_MAIN" rev-parse --path-format=absolute --git-common-dir)"
SR_NOW="$(jq -rn 'now | floor | todate')"
SR_3D="$(jq -rn '(now - 3 * 86400) | floor | todate')"
SR_8D="$(jq -rn '(now - 8 * 86400) | floor | todate')"

sr_state() { # run_id [jq 객체 — 기본값을 덮는다] → $SR_RUNS/<key>/<run_id>/state.json
  local extra="${2:-}"
  [[ -n "$extra" ]] || extra='{}'
  mkdir -p "$SR_RUNS/wt-svc-0000/$1"
  jq -n --arg id "$1" --arg repo "$SR_WT" --arg cd "$SR_COMMON" --arg t "$SR_NOW" --argjson extra "$extra" \
    '{run_id:$id, workflow:"feature", repo:$repo, node:"approval", status:"waiting_approval", started_at:$t, branch:"feat/165-resume",
      git_common_dir:$cd, origin:null, findings:[{id:1}, {id:2}], history:[]} + $extra' >"$SR_RUNS/wt-svc-0000/$1/state.json"
}
sr_run() { # input-json [env...] → SR_OUT, SR_RC
  local input="$1"
  shift
  SR_RC=0
  SR_OUT="$(printf '%s' "$input" | env HOME="$SR_HOME" HARNESS_METRICS_DIR="$TEST_TMP/data" HM_UPDATE_RELEASE_URL="file://$ROOT/release.json" \
    HM_FEATURE_RUNS_DIR="$SR_RUNS" "$@" bash "$ROOT/scripts/session-start.sh" 2>/dev/null)" || SR_RC=$?
}
sr_ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$SR_OUT"; }

# A2: worktree 경로로 기록된 미완료 실행을 원본 체크아웃 세션이 한 줄로 받는다. 기존 systemMessage는 같은 JSON에 남는다.
sr_state r-165
sr_run "{\"cwd\":\"$SR_MAIN\",\"transcript_path\":\"$TEST_TMP/t.jsonl\"}"
assert_eq "0" "$SR_RC" "session start exits 0 with an unfinished run"
assert_eq "SessionStart" "$(jq -r '.hookSpecificOutput.hookEventName // empty' <<<"$SR_OUT")" "the notice is SessionStart hook output"
ctx="$(sr_ctx)"
[[ "$ctx" != *$'\n'* ]] || fail "the run notice is one line (actual=$ctx)"
for s in "run r-165" "node approval" "status waiting_approval" "남은 finding 2개" "resume --run r-165 --repo $SR_WT --workflow feature"; do
  assert_contains "$ctx" "$s" "the run notice names $s"
done
[[ "$ctx" != *"worktree 경로 없음"* ]] || fail "an existing worktree is not marked missing (actual=$ctx)"
assert_contains "$(jq -r '.systemMessage // empty' <<<"$SR_OUT")" "auto-update" "the existing systemMessage stays next to the run notice"
pass "session start tells the model about an unfinished run started in another worktree"

# A3: 끝난 실행(done·abandoned·polish fix_list — 러너 exit 0·보드 완료와 같은 묶음)은 알리지 않는다.
# 사람이 원인을 보고 이어야 하는 멈춤(incomplete·user_decision·invariant_violation)은 알린다.
for st in "done" abandoned fix_list; do
  sr_state r-165 "{\"status\":\"$st\"}"
  sr_run "{\"cwd\":\"$SR_MAIN\"}"
  assert_eq "0" "$SR_RC" "session start exits 0 with only a $st run"
  assert_eq "" "$(sr_ctx)" "a $st run is not announced"
done
for st in incomplete user_decision invariant_violation; do
  sr_state r-165 "{\"status\":\"$st\"}"
  sr_run "{\"cwd\":\"$SR_MAIN\"}"
  assert_contains "$(sr_ctx)" "status $st" "a $st run is announced"
done
pass "session start skips finished runs and keeps runs a person must continue"

# A3b: issue-auto 무인 실행(policy.unattended)은 같은 저장소여도 알리지 않는다 — 이슈 큐가 이어 간다.
sr_state r-165 '{"policy":{"unattended":true}}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_eq "" "$(sr_ctx)" "an unattended issue-auto run is not announced"
sr_state r-165 '{"policy":{"unattended":false}}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_contains "$(sr_ctx)" "run r-165" "an attended run with a policy is announced"
pass "session start skips unattended issue-auto runs"

# A3c: 러너가 살아 있는 running 실행은 resume이 아니라 wait로 안내한다. 러너가 죽은 running은 stale로 resume을 안내한다.
sr_lstart="$(LC_ALL=C TZ=UTC ps -o lstart= -p $$)"
sr_state r-165 "$(jq -cn --argjson p $$ --arg l "$sr_lstart" '{status:"running", node:"deliver", process:{pid:$p, lstart:$l}}')"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
ctx="$(sr_ctx)"
assert_contains "$ctx" "실행 중" "a live running run is described as running"
assert_contains "$ctx" "wait --run r-165 --repo $SR_WT" "a live running run points to wait"
[[ "$ctx" != *"resume --run"* ]] || fail "a live running run does not suggest resume (actual=$ctx)"
sr_state r-165 '{"status":"running","node":"deliver","process":{"pid":999999,"lstart":"Thu Jan  1 00:00:00 1970"}}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
ctx="$(sr_ctx)"
assert_contains "$ctx" "status stale" "a running run whose runner is gone is stale"
assert_contains "$ctx" "resume --run r-165" "a stale run points to resume"
pass "session start points a live run to wait and a stale run to resume"

# A4: 마지막 활동이 7일보다 오래면 알리지 않는다. 오래전에 시작했어도 최근 history가 있으면 알린다.
sr_state r-165 "{\"started_at\":\"$SR_8D\",\"history\":[{\"from\":\"brief\",\"to\":\"approval\",\"at\":\"$SR_8D\"}]}"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_eq "" "$(sr_ctx)" "a run idle for 8 days is not announced"
sr_state r-165 "{\"started_at\":\"$SR_8D\",\"history\":[{\"from\":\"brief\",\"to\":\"approval\",\"at\":\"$SR_NOW\"}]}"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_contains "$(sr_ctx)" "run r-165" "an old run with recent history is announced"
pass "session start skips runs idle for more than 7 days by their last history time"

# A5: 현재 브랜치와 같은 실행을 먼저, 없으면 마지막 활동이 최근인 실행을 고른다.
rm -rf "$SR_RUNS"
sr_state r-same "{\"branch\":\"$SR_MAIN_BR\",\"started_at\":\"$SR_3D\"}"
sr_state r-recent '{"branch":"feat/other"}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_contains "$(sr_ctx)" "run r-same" "the run on the current branch wins over a more recent one"
sr_state r-same "{\"branch\":\"feat/older\",\"started_at\":\"$SR_3D\"}"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_contains "$(sr_ctx)" "run r-recent" "without a branch match the most recent run wins"
pass "session start prefers the current branch, then the latest activity"

# A6: 다른 저장소 실행은 알리지 않는다. common-dir이 달라도 origin이 같으면 같은 저장소다. 옛 state는 .repo로 찾는다.
rm -rf "$SR_RUNS"
sr_state r-other '{"git_common_dir":"/nonexistent/other/.git","origin":"https://example.com/acme/other.git","repo":"/nonexistent/other"}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_eq "" "$(sr_ctx)" "a run of another repository is not announced"
git -C "$SR_MAIN" remote add origin "https://example.com/acme/svc.git"
sr_state r-clone '{"git_common_dir":"/nonexistent/clone/.git","origin":"https://example.com/acme/svc.git","repo":"/nonexistent/clone"}'
sr_run "{\"cwd\":\"$SR_MAIN\"}"
ctx="$(sr_ctx)"
assert_contains "$ctx" "run r-clone" "a run with the same origin is announced"
assert_contains "$ctx" "(worktree 경로 없음)" "a run whose worktree is gone is marked"
rm -rf "$SR_RUNS"
mkdir -p "$SR_RUNS/svc-0000/r-legacy"
jq -n --arg repo "$SR_MAIN" --arg t "$SR_NOW" '{run_id:"r-legacy", workflow:"bug-fix", repo:$repo, node:"review", status:"stopped", started_at:$t, findings:[]}' \
  >"$SR_RUNS/svc-0000/r-legacy/state.json"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_contains "$(sr_ctx)" "run r-legacy" "an old state without identifiers is found by its repo path"
assert_contains "$(sr_ctx)" "남은 finding 0개" "an empty finding list counts zero"
# 식별자가 있는 실행은 .repo가 같아도 식별자로만 판단한다(문서와 같은 규칙).
jq -n --arg repo "$SR_MAIN" --arg t "$SR_NOW" '{run_id:"r-moved", workflow:"feature", repo:$repo, node:"review", status:"stopped", started_at:$t,
  git_common_dir:"/nonexistent/other/.git", origin:"https://example.com/acme/other.git", findings:[]}' >"$SR_RUNS/svc-0000/r-legacy/state.json"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_eq "" "$(sr_ctx)" "a run with other identifiers is not matched by its repo path"
pass "session start matches runs by common git dir, origin, or the old repo path"

# A7: 무인 세션·git 저장소 밖·실행 루트 없음은 조용히 0으로 끝난다. 깨진 state가 섞여도 세션을 막지 않는다.
sr_state r-165
sr_run "{\"cwd\":\"$SR_MAIN\"}" HM_INTERNAL_SESSION=1
assert_eq "0" "$SR_RC" "an internal session exits 0"
assert_eq "" "$SR_OUT" "an internal session prints nothing"
mkdir -p "$TEST_TMP/plain"
sr_run "{\"cwd\":\"$TEST_TMP/plain\"}"
assert_eq "0" "$SR_RC" "a non-git cwd exits 0"
assert_eq "" "$(sr_ctx)" "a non-git cwd gets no run notice"
sr_run "{\"cwd\":\"$SR_MAIN\"}" HM_FEATURE_RUNS_DIR="$TEST_TMP/no-runs"
assert_eq "0" "$SR_RC" "a missing runs root exits 0"
assert_eq "" "$(sr_ctx)" "a missing runs root gets no run notice"
printf 'not json' >"$SR_RUNS/svc-0000/r-legacy/state.json"
sr_run "{\"cwd\":\"$SR_MAIN\"}"
assert_eq "0" "$SR_RC" "a broken state file does not fail the session start"
pass "session start stays quiet for internal sessions, non-git dirs, and missing runs"

# C9(#1304): 도장(.prune-runs.stamp)이 없거나 24시간 넘게 낡았으면 prune-runs를 분리 실행하고 도장을 새로 찍는다.
# 도장이 최근이면 실행하지 않는다 — 실행할 때는 늘 도장을 먼저 찍으므로 도장 수정 시각이 그대로면 실행하지 않은 것이다.
SR_PR="$TEST_TMP/prune-root"
sr_old_run() { # 20일 전 활동한 done run 하나와 그 안의 큰 산출물(trace.zip)
  local d="$SR_PR/svc-0000/r-old" at stamp
  at="$(jq -rn '(now - 20 * 86400) | floor | todate')"
  stamp="$(jq -rn '(now - 20 * 86400) | floor | strflocaltime("%Y%m%d%H%M")')"
  mkdir -p "$d"
  jq -n --arg at "$at" '{run_id:"r-old", status:"done", node:"done", started_at:$at, history:[{at:$at}]}' >"$d/state.json"
  echo log >"$d/progress.log"
  echo zip >"$d/trace.zip"
  find "$d" -exec touch -t "$stamp" {} +
}
sr_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
sr_old_run
sr_run "{\"cwd\":\"$TEST_TMP/plain\"}" HM_FEATURE_RUNS_DIR="$SR_PR"
assert_eq "0" "$SR_RC" "session start exits 0 while prune-runs runs detached"
assert_file "$SR_PR/.prune-runs.stamp"
for _ in $(seq 1 100); do [[ -e "$SR_PR/svc-0000/r-old/trace.zip" ]] || break; sleep 0.1; done
assert_not_file "$SR_PR/svc-0000/r-old/trace.zip"
assert_file "$SR_PR/svc-0000/r-old/state.json"
sr_old_run
touch -t "$(jq -rn '(now - 3600) | floor | strflocaltime("%Y%m%d%H%M")')" "$SR_PR/.prune-runs.stamp"
SR_STAMP="$(sr_mtime "$SR_PR/.prune-runs.stamp")"
sr_run "{\"cwd\":\"$TEST_TMP/plain\"}" HM_FEATURE_RUNS_DIR="$SR_PR"
assert_eq "$SR_STAMP" "$(sr_mtime "$SR_PR/.prune-runs.stamp")" "a recent stamp does not start prune-runs again"
touch -t "$(jq -rn '(now - 2 * 86400) | floor | strflocaltime("%Y%m%d%H%M")')" "$SR_PR/.prune-runs.stamp"
SR_STAMP="$(sr_mtime "$SR_PR/.prune-runs.stamp")"
sr_run "{\"cwd\":\"$TEST_TMP/plain\"}" HM_FEATURE_RUNS_DIR="$SR_PR"
[[ "$(sr_mtime "$SR_PR/.prune-runs.stamp")" -gt "$SR_STAMP" ]] || fail "a stale stamp is not refreshed"
for _ in $(seq 1 100); do [[ -e "$SR_PR/svc-0000/r-old/trace.zip" ]] || break; sleep 0.1; done
assert_not_file "$SR_PR/svc-0000/r-old/trace.zip"
pass "C9: session start runs prune-runs detached at most once a day"

finish_tests
