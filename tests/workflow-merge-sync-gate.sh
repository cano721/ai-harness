#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — sync-base 명령(#1151): 바깥 병합 게이트가 보고한 base 충돌로 끝난(done) 런을 sync_base부터 다시 연다.
# PR 단계(병합 없음) 런이 done으로 끝난 뒤 원격 base에 충돌 커밋이 들어오면 sync-base가 일반 merge·검사·일반 push·remote_ci를 다시 거친다.
# 실행: bash tests/run.sh workflow-merge-sync-gate
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge-sync.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge-sync.sh"

# PR 단계 사용자: 승인 auto, 병합 단계 없음 → publish → remote_ci → done.
GS_DATA="$DRIVER_TMP/gate-sync-data"
mkdir -p "$GS_DATA"
printf 'HM_APPROVAL=auto\n' >"$GS_DATA/config"
gs_start() { DRIVER_DATA_OVERRIDE="$GS_DATA" HARNESS_METRICS_DIR="$GS_DATA" driver start --workflow feature --runtime codex --request "add feature"; }
gs_sync() { DRIVER_DATA_OVERRIDE="$GS_DATA" HARNESS_METRICS_DIR="$GS_DATA" driver sync-base "$@"; }
gs_state() { find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1; }
gs_sum() { { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1"; } | cut -d' ' -f1; }
gs_hist() { jq -r '[.history[] | "\(.from)>\(.to):\(.outcome)"] | join(",")' "$1"; }

# A1·A2: done 런 + PR 브랜치가 origin/main과 내용 충돌 → sync-base가 에이전트 해결·merge 커밋·일반 push·remote_ci를 거쳐 done.
sync_repo gate_sync
gs_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a pull-request level run ends as done"
GS_RUN="$(run_state .run_id)"
GS_STATE="$(gs_state)"
GS_OLD="$(remote_head)"
[[ -n "$GS_OLD" ]] || fail "the run pushed its branch"

# A2: 받지 않는 런은 아무것도 바꾸지 않고 exit 2와 사유 한 줄.
gs_sync --run no-such-run
assert_eq 2 "$DRIVER_RC" "an unknown run is refused"
assert_contains "$DRIVER_OUT" "run not found" "the refusal names the missing run"
git -C "$DRIVER_REPO" commit -q --allow-empty -m other
GS_SUM="$(gs_sum "$GS_STATE")"
gs_sync --run "$GS_RUN"
assert_eq 2 "$DRIVER_RC" "a clone whose HEAD is not the run's branch is refused"
assert_contains "$DRIVER_OUT" "is not the run's branch" "the refusal names the HEAD mismatch"
assert_eq "$GS_SUM" "$(gs_sum "$GS_STATE")" "a refused sync-base leaves the state as it was"
git -C "$DRIVER_REPO" reset -q --hard HEAD~1
cp "$GS_STATE" "$DRIVER_TMP/gate-sync-state.json"
jq '.status = "user_decision" | .node = "user_decision"' "$DRIVER_TMP/gate-sync-state.json" >"$GS_STATE"
GS_SUM="$(gs_sum "$GS_STATE")"
gs_sync --run "$GS_RUN"
assert_eq 2 "$DRIVER_RC" "a run that did not end as done is refused"
assert_contains "$DRIVER_OUT" "not finished as done" "the refusal names the status"
assert_eq "$GS_SUM" "$(gs_sum "$GS_STATE")" "the refused run keeps its state"
jq 'del(.publish.branch)' "$DRIVER_TMP/gate-sync-state.json" >"$GS_STATE"
gs_sync --run "$GS_RUN"
assert_eq 2 "$DRIVER_RC" "a run without a pushed branch is refused"
assert_contains "$DRIVER_OUT" "publish.branch" "the refusal names the missing branch"
cp "$DRIVER_TMP/gate-sync-state.json" "$GS_STATE"
assert_eq "$GS_OLD" "$(remote_head)" "refusals push nothing"
pass "sync-base refuses runs it cannot reopen and changes nothing"

base_commit feature.txt base
gs_sync --run "$GS_RUN"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "sync-base resolves the base conflict and ends as done again"
assert_eq "$GS_OLD" "$(remote_head '^1')" "the pushed merge commit's first parent is the previous head"
assert_eq "$(git --git-dir "$(sy_remote)" rev-parse refs/heads/main)" "$(remote_head '^2')" "the pushed merge commit's second parent is origin/main"
git --git-dir "$(sy_remote)" merge-base --is-ancestor "$GS_OLD" "$(remote_head)" || fail "the previous head is an ancestor of the pushed head (a normal push)"
assert_eq "1:agent" "$(run_state '"\(.base_syncs | length):\(.base_syncs[0].resolved_by)"')" "the base sync is recorded once"
assert_contains "$(gs_hist "$GS_STATE")" "done>sync_base:gate_base_conflict" "history records the reopening edge"
assert_contains "$(gs_hist "$GS_STATE")" "sync_base>remote_ci:base_synced" "sync_base goes back through remote CI"
assert_contains "$(<"$FAKE_LOG")" "sync_base workspace-write" "an agent session resolves the conflict"
pass "sync-base reopens a done run at sync_base and pushes a normal merge commit"

# A4: 에이전트가 풀지 못하면 exit 20, merge abort, push 없음.
sync_repo gate_sync_unresolved
gs_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run ends as done"
GS_RUN="$(run_state .run_id)"
GS_OLD="$(remote_head)"
base_commit feature.txt base
gs_sync --run "$GS_RUN"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "an unresolved conflict goes to a person"
assert_eq "$GS_OLD" "$(remote_head)" "nothing is pushed"
if git -C "$DRIVER_REPO" rev-parse -q --verify MERGE_HEAD >/dev/null; then fail "the unresolved merge was not aborted"; fi
assert_contains "$(run_state .base_sync_failed)" "not resolved" "the failure is recorded"
pass "sync-base with an unresolved conflict aborts the merge and pushes nothing"

# 게이트 update_branch(#1096)가 PR 브랜치에 base merge 커밋을 push한 뒤 base가 다시 충돌하면, 남은 clone(옛 head)에서도
# 그 커밋으로 fast-forward한 뒤 merge·일반 push한다. base merge가 아닌 바깥 커밋은 받지 않는다(push 거절 → 사람).
gs_outside_update() { # file content: 충돌 없는 base 커밋 뒤 다른 clone에서 PR 브랜치에 merge origin/main을 push한다
  local u="$DRIVER_TMP/gate-sync-upd-$RANDOM"
  base_commit "$1" "$2"
  git clone -q -b feat/add-feature "$(sy_remote)" "$u"
  git -C "$u" config user.email t@t
  git -C "$u" config user.name t
  git -C "$u" merge -q --no-edit origin/main
  git -C "$u" push -q origin HEAD:refs/heads/feat/add-feature
}
sync_repo gate_sync_ahead
gs_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run ends as done"
GS_RUN="$(run_state .run_id)"
GS_OLD="$(remote_head)"
gs_outside_update other.txt other
GS_UPD="$(remote_head)"
[[ "$GS_UPD" != "$GS_OLD" ]] || fail "the outside update moved the pull request branch"
base_commit feature.txt base
gs_sync --run "$GS_RUN"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "sync-base from the stale clone fast-forwards to the gate's base merge and syncs"
assert_eq "$GS_UPD" "$(remote_head '^1')" "the pushed merge sits on top of the gate's base merge"
assert_eq "$(git --git-dir "$(sy_remote)" rev-parse refs/heads/main)" "$(remote_head '^2')" "the pushed merge's second parent is origin/main"
pass "sync-base fast-forwards over base merges the gate pushed to the branch"

sync_repo gate_sync_ahead_foreign
gs_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run ends as done"
GS_RUN="$(run_state .run_id)"
GS_U="$DRIVER_TMP/gate-sync-foreign"
git clone -q -b feat/add-feature "$(sy_remote)" "$GS_U"
git -C "$GS_U" config user.email t@t
git -C "$GS_U" config user.name t
printf 'x\n' >"$GS_U/foreign.txt"
git -C "$GS_U" add foreign.txt
git -C "$GS_U" commit -q -m foreign
git -C "$GS_U" push -q origin HEAD:refs/heads/feat/add-feature
GS_UPD="$(remote_head)"
base_commit feature.txt base
gs_sync --run "$GS_RUN"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a foreign commit on the branch is not taken over"
assert_eq "$GS_UPD" "$(remote_head)" "nothing is pushed over the foreign commit"
pass "sync-base does not fast-forward over commits that are not base merges"

# A3: 원래 clone 대신 새 clone에서 --run-dir로 실행 폴더를 받아(adopt) 같은 결과를 낸다. 원래 실행 폴더는 그대로다.
sync_repo gate_sync_adopt
gs_start
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run ends as done"
GS_RUN="$(run_state .run_id)"
GS_STATE="$(gs_state)"
GS_SUM="$(gs_sum "$GS_STATE")"
GS_OLD="$(remote_head)"
base_commit feature.txt base
GS_CLONE="$DRIVER_TMP/gate-sync-new-clone"
git clone -q -b feat/add-feature "$(sy_remote)" "$GS_CLONE"
git -C "$GS_CLONE" config user.email t@t
git -C "$GS_CLONE" config user.name t
GS_CLONE="$(cd "$GS_CLONE" && pwd -P)"
GS_ORIG_REPO="$DRIVER_REPO"
DRIVER_REPO="$GS_CLONE"
gs_sync --run "$GS_RUN" --run-dir "$(dirname "$GS_STATE")"
GS_NEW_STATE="$(gs_state)"
DRIVER_REPO="$GS_ORIG_REPO"
assert_eq 0 "$DRIVER_RC" "sync-base in a fresh clone succeeds"
[[ -n "$GS_NEW_STATE" && "$GS_NEW_STATE" != "$GS_STATE" ]] || fail "the run folder is adopted under the new clone's runs folder"
assert_eq "done:1:$GS_RUN" "$(jq -r '"\(.status):\(.base_syncs | length):\(.run_id)"' "$GS_NEW_STATE")" "the adopted run synced once and ended as done"
assert_eq "$GS_OLD" "$(remote_head '^1')" "the adopted run pushes a merge on top of the previous head"
assert_contains "$(gs_hist "$GS_NEW_STATE")" "done>sync_base:gate_base_conflict" "the adopted run records the reopening edge"
assert_eq "$GS_SUM" "$(gs_sum "$GS_STATE")" "the original run folder is not changed"
pass "sync-base --run-dir adopts the run folder into a fresh clone"

# bug-fix 런도 같은 전이로 다시 열린다: issue-auto는 bug 이슈를 --workflow bug-fix로 돌린다.
sync_repo gate_sync_bugfix
DRIVER_DATA_OVERRIDE="$GS_DATA" HARNESS_METRICS_DIR="$GS_DATA" driver start --workflow bug-fix --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a pull-request level bug-fix run ends as done"
GS_RUN="$(run_state .run_id)"
GS_STATE="$(gs_state)"
base_commit feature.txt base
gs_sync --run "$GS_RUN"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "sync-base reopens a bug-fix run and ends as done again"
assert_contains "$(gs_hist "$GS_STATE")" "done>sync_base:gate_base_conflict" "the bug-fix run records the reopening edge"
assert_eq 1 "$(run_state '.base_syncs | length')" "the bug-fix base sync is recorded once"
bash "$ROOT/scripts/validate-bug-fix-graph.sh" "$ROOT/templates/fix-bug/references/bug-fix-graph.json" >/dev/null || fail "the bug-fix graph with done -> sync_base is valid"
pass "sync-base reopens a done bug-fix run at sync_base"

# 그래프 검증: done → sync_base는 gate_base_conflict 전이 하나만 받는다(없어도 유효).
bash "$ROOT/scripts/validate-feature-graph.sh" "$FEATURE_GRAPH" >/dev/null || fail "the template graph with done -> sync_base is valid"
jq 'del(.transitions[] | select(.from == "done"))' "$FEATURE_GRAPH" >"$DRIVER_TMP/gs-graph-no-done.json"
bash "$ROOT/scripts/validate-feature-graph.sh" "$DRIVER_TMP/gs-graph-no-done.json" >/dev/null || fail "a graph without the done edge stays valid"
jq '(.transitions[] | select(.from == "done") | .when) = "anything"' "$FEATURE_GRAPH" >"$DRIVER_TMP/gs-graph-bad-when.json"
if bash "$ROOT/scripts/validate-feature-graph.sh" "$DRIVER_TMP/gs-graph-bad-when.json" >/dev/null 2>&1; then fail "done -> sync_base needs gate_base_conflict"; fi
jq '.transitions += [{"from": "done", "to": "publish", "when": "gate_base_conflict"}]' "$FEATURE_GRAPH" >"$DRIVER_TMP/gs-graph-bad-to.json"
if bash "$ROOT/scripts/validate-feature-graph.sh" "$DRIVER_TMP/gs-graph-bad-to.json" >/dev/null 2>&1; then fail "a done run reopens only at sync_base"; fi
pass "the feature graph validator accepts only done -> sync_base on gate_base_conflict"

finish_tests
