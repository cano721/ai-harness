#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — PR이 기준 브랜치와 충돌해 원격 CI가 시작되지 않으면 sync_base로 넘긴다(#1367)
# 실행: bash tests/run.sh workflow-remote-ci-conflict
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge-sync.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge-sync.sh"

# 병합 단계가 아니라 PR 단계(HM_DELIVERY_LEVEL 없음)다.
printf 'HM_APPROVAL=auto\n' >"$SY_DATA/config"
BUG_FIX_GRAPH="$ROOT/templates/fix-bug/references/bug-fix-graph.json"
NEW_EDGE=base_conflict_ci_not_started
DROP_NEW_EDGE='del(.transitions[] | select(.from == "remote_ci" and .when == "base_conflict_ci_not_started"))'

# CI 설정이 있는 저장소에서 런 하나를 돌린다. conflict면 런이 만드는 feature.txt를 원격 main에도 더해 둔다.
# NOCI_GRAPH_FILTER: 템플릿 그래프를 이 jq로 바꿔 프로젝트 그래프로 둔다.
# NOCI_MOVES_AGAIN=1: sync 뒤 첫 CI 관찰 때 원격 main에 feature.txt를 다시 고친 커밋을 더한다.
noci_run() { # scenario workflow conflict|clean
  local graph="$FEATURE_GRAPH" later="" clone
  [[ "$2" != bug-fix ]] || graph="$BUG_FIX_GRAPH"
  sync_repo "$1"
  mkdir -p "$DRIVER_REPO/.github/workflows"
  printf 'on: pull_request\n' >"$DRIVER_REPO/.github/workflows/test.yml"
  if [[ -n "${NOCI_GRAPH_FILTER:-}" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$NOCI_GRAPH_FILTER" "$graph" >"$DRIVER_REPO/.ai-harness/workflows/$(basename "$graph")"
  fi
  git -C "$DRIVER_REPO" add -A
  git -C "$DRIVER_REPO" commit -qm "ci and graph"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/main
  [[ "$3" != conflict ]] || base_commit feature.txt base
  if [[ -n "${NOCI_MOVES_AGAIN:-}" ]]; then
    clone="$DRIVER_TMP/later-$1"
    later="git clone -q -b main '$(sy_remote)' '$clone' && printf 'later\n' >'$clone/feature.txt' && git -C '$clone' -c user.email=t@t -c user.name=t commit -qam later && git -C '$clone' push -q origin HEAD:refs/heads/main"
  fi
  FAKE_ON_SYNCED_CI="$later" sync_start "$2"
}
findings() { run_state '(.findings // []) | join("\n")'; }
syncs() { run_state '.base_syncs // [] | length'; }

assert_synced() { # label
  assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "$1: a conflicting pull request without CI is synced and finishes"
  assert_eq "pr-only" "$(run_state .policy.git)" "$1: the run is at the pull request level"
  assert_eq "remote_ci,sync_base,remote_ci" "$(sync_path)" "$1: remote CI goes to sync_base and back"
  assert_eq "$NEW_EDGE" "$(run_state 'first(.history[] | select(.from == "remote_ci")) | .outcome')" "$1: the declared transition is taken"
  assert_eq "1:agent:feature.txt" "$(run_state '"\(.base_syncs | length):\(.base_syncs[0].resolved_by):\(.base_syncs[0].conflicts | join(","))"')" "$1: the sync is recorded"
  assert_eq "$(run_state '.base_syncs[0].from')" "$(remote_head '^1')" "$1: the pushed merge commit's first parent is the previous head"
  assert_eq "$(git --git-dir "$(sy_remote)" rev-parse refs/heads/main)" "$(remote_head '^2')" "$1: the pushed merge commit's second parent is origin/main"
  assert_eq "passed:$(remote_head)" "$(run_state '"\(.remote_ci.status):\(.remote_ci.head)"')" "$1: remote CI passed on the new head"
  [[ "$DRIVER_OUT" != *"remote CI unverified"* ]] || fail "$1: the finished run still says remote CI unverified"
}

# R1·R2
noci_run noci_feature feature conflict
assert_synced "R1 feature"
pass "R1 feature: an unverified report on a conflicting pull request syncs the base and finishes"
noci_run noci_bugfix bug-fix conflict
assert_synced "R2 bug-fix"
pass "R2 bug-fix: an unverified report on a conflicting pull request syncs the base and finishes"

# R3: 세션이 none(CI 설정이 있어 unverified로 바뀐다)·pending으로 보고해도 같다.
FAKE_NOCI_STATUS=none noci_run noci_none bug-fix conflict
assert_synced "R3 none"
FAKE_NOCI_STATUS=pending noci_run noci_pending feature conflict
assert_synced "R3 pending"
pass "R3: none and pending reports on a conflicting pull request also sync the base"

# R4: 호스트가 충돌 여부를 계산 중이면 다시 묻는다.
FAKE_UNKNOWN_N=1 HM_MERGE_PENDING_POLL_SECONDS=0 noci_run noci_late feature conflict
assert_synced "R4"
[[ "$(<"$FAKE_LOG.views")" -ge 2 ]] || fail "R4: the runner did not ask the host again (views=$(<"$FAKE_LOG.views"))"
pass "R4: a conflict the host reports late still syncs the base"

# R5: 풀지 못한 충돌은 충돌 파일을 적고 사람에게 간다.
for wf in feature bug-fix; do
  noci_run "noci_${wf}_unresolved" "$wf" conflict
  assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "R5 $wf: an unresolved conflict goes to a person"
  assert_contains "$DRIVER_OUT" "origin/main" "R5 $wf: the message names the base branch"
  assert_contains "$DRIVER_OUT" "feature.txt" "R5 $wf: the message names the conflicting file"
  assert_contains "$(findings)" "origin/main" "R5 $wf: the findings name the base branch"
  assert_contains "$(findings)" "feature.txt" "R5 $wf: the findings name the conflicting file"
  [[ "$DRIVER_OUT$(findings)" != *"remote CI unverified"* ]] || fail "R5 $wf: the stop reason says remote CI unverified"
  assert_eq "$(run_state .head)" "$(remote_head)" "R5 $wf: nothing is pushed"
  assert_eq "$(run_state .head)" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "R5 $wf: the local branch stays at the reviewed head"
  git -C "$DRIVER_REPO" rev-parse -q --verify MERGE_HEAD >/dev/null && fail "R5 $wf: the unresolved merge was not aborted"
  pass "R5 $wf: an unresolved conflict stops with the base branch and the file"
done

# R6: 한도를 넘으면 지금의 충돌과 파일을 적고, 저장소는 마지막 sync 그대로다.
for wf in feature bug-fix; do
  NOCI_GRAPH_FILTER='.limits.max_base_syncs = 1' NOCI_MOVES_AGAIN=1 noci_run "noci_limit_$wf" "$wf" conflict
  assert_eq "20:user_decision:1" "$DRIVER_RC:$(run_state .status):$(syncs)" "R6 $wf: the second conflict hits the base sync limit"
  assert_contains "$(findings)" "base sync limit (1) reached" "R6 $wf: the limit is named"
  assert_contains "$(findings)" "origin/main" "R6 $wf: the base branch is named"
  assert_contains "$(findings)" "conflict" "R6 $wf: the reason is a base conflict"
  assert_contains "$(findings)" "feature.txt" "R6 $wf: the conflicting file is named"
  assert_contains "$DRIVER_OUT" "feature.txt" "R6 $wf: the message names the conflicting file"
  [[ "$DRIVER_OUT$(findings)" != *"remote CI unverified"* ]] || fail "R6 $wf: the stop reason says remote CI unverified"
  assert_eq "$(run_state '.base_syncs[0].to')" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "R6 $wf: HEAD stays at the first sync"
  assert_eq "$(run_state '.base_syncs[0].to')" "$(remote_head)" "R6 $wf: the remote branch is not moved again"
  assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "R6 $wf: the working tree stays clean"
  git -C "$DRIVER_REPO" rev-parse -q --verify MERGE_HEAD >/dev/null && fail "R6 $wf: the trial merge was not aborted"
  assert_eq "1" "$(grep -c '^sync_base ' "$FAKE_LOG")" "R6 $wf: no agent session past the limit"
  pass "R6 $wf: past the limit the run stops with the conflict and leaves the repository alone"
done

# R7 대조군: 충돌이 확인되지 않으면 판정은 그대로다.
assert_unverified() { # label
  assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "$1: the run still goes to a person"
  assert_contains "$DRIVER_OUT" "remote CI unverified: 0 checks reported for the pull request" "$1: the reason is unchanged"
  assert_eq "remote_ci:remote_ci_unverified" "$(run_state '.history[-1] | "\(.from):\(.outcome)"')" "$1: the unverified transition is taken"
  assert_eq "0:remote_ci" "$(syncs):$(sync_path)" "$1: the base is not synced"
}
FAKE_HOST_CHECKS=none noci_run noci_clean bug-fix clean
assert_unverified "R7 no conflict"
# 기준 브랜치가 이미 head에 들어 있는데 호스트가 아직 충돌이라고 답하는 경우.
FAKE_HOST_CHECKS=none FAKE_HOST_MERGEABLE=CONFLICTING noci_run noci_stale feature clean
assert_unverified "R7 stale conflict answer"
FAKE_HOST_DOWN=1 noci_run noci_down bug-fix conflict
assert_unverified "R7 host lookup failure"
FAKE_UNKNOWN_N=100 HM_MERGE_PENDING_RETRIES=2 HM_MERGE_PENDING_POLL_SECONDS=0 noci_run noci_unknown feature conflict
assert_unverified "R7 mergeable stays unknown"
views=0
[[ ! -f "$FAKE_LOG.views" ]] || views="$(<"$FAKE_LOG.views")"
[[ "$views" -le 3 ]] || fail "R7 mergeable stays unknown: the host was asked past the retry limit (views=$views)"
FAKE_HOST_HEAD=2222222222222222222222222222222222222222 noci_run noci_head bug-fix conflict
assert_unverified "R7 pull request head mismatch"
FAKE_HOST_CHECKS=success noci_run noci_checked feature conflict
assert_unverified "R7 conflict with checks"
FAKE_NOCI_STATUS=pending FAKE_HOST_CHECKS=none noci_run noci_running bug-fix clean
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "R7 pending without conflict: the run is still incomplete"
assert_contains "$DRIVER_OUT" "is still running" "R7 pending without conflict: the reason is unchanged"
assert_eq "0" "$(syncs)" "R7 pending without conflict: the base is not synced"
pass "R7: without a confirmed conflict the verdict is unchanged"

# R8: 새 전이가 없는 옛 그래프는 그대로 유효하고 동작도 같다.
for pair in "validate-feature-graph.sh:$FEATURE_GRAPH" "validate-bug-fix-graph.sh:$BUG_FIX_GRAPH"; do
  jq "$DROP_NEW_EDGE" "${pair#*:}" >"$TEST_TMP/old-graph.json"
  "$ROOT/scripts/${pair%%:*}" "$TEST_TMP/old-graph.json" >/dev/null || fail "R8: ${pair%%:*} rejects a graph without the new transition"
done
NOCI_GRAPH_FILTER="$DROP_NEW_EDGE" noci_run noci_old feature conflict
assert_unverified "R8 old graph"
pass "R8: a graph without the new transition stays valid and keeps the verdict"

# R9: 검증기는 remote_ci -> sync_base의 when을 둘만 받는다.
for pair in "validate-feature-graph.sh:$FEATURE_GRAPH" "validate-bug-fix-graph.sh:$BUG_FIX_GRAPH"; do
  validator="${pair%%:*}"
  jq "$DROP_NEW_EDGE" "${pair#*:}" >"$TEST_TMP/old-graph.json"
  jq --arg w "$NEW_EDGE" '.transitions += [{from: "remote_ci", to: "sync_base", when: $w}]' "$TEST_TMP/old-graph.json" >"$TEST_TMP/new-graph.json"
  "$ROOT/scripts/$validator" "$TEST_TMP/new-graph.json" >/dev/null || fail "R9: $validator rejects the new transition"
  for bad in '{"from":"remote_ci","to":"sync_base","when":"anything"}' '{"from":"remote_ci","to":"sync_base"}'; do
    jq --argjson bad "$bad" '.transitions += [$bad]' "$TEST_TMP/old-graph.json" >"$TEST_TMP/bad-graph.json"
    if "$ROOT/scripts/$validator" "$TEST_TMP/bad-graph.json" >/dev/null 2>&1; then fail "R9: $validator accepts $bad"; fi
  done
  jq '(.transitions[] | select(.from == "remote_ci" and .to == "sync_base" and .when == "base_merged_outside") | .when) = "base_conflict_ci_not_started"' \
    "$TEST_TMP/old-graph.json" >"$TEST_TMP/bad-graph.json"
  if "$ROOT/scripts/$validator" "$TEST_TMP/bad-graph.json" >/dev/null 2>&1; then fail "R9: $validator accepts a graph without base_merged_outside"; fi
done
pass "R9: the validators accept only the two remote_ci -> sync_base conditions"

finish_tests
