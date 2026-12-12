#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — release 워크플로(#1025): 원격 CI가 있는 저장소의 최종 관문(final_checks를 원격 CI에 맡김)·
# 릴리스 PR CI 실패의 사람 인계·병합 커밋 부모가 통과한 PR CI와 같으면 post_merge_verify가 main CI를 기다리지 않음
# 실행: bash tests/run.sh workflow-release-gate
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

# final_checks가 이 시나리오의 마커 파일을 만든다.
rel_final_filter() { # scenario
  printf '.release_policy.final_checks = ["touch %s/final-%s"]' "$DRIVER_TMP" "$1"
}

# A1·A3. CI 설정이 커밋된 저장소: prepare는 checks만 돌리고 final_checks는 원격 CI에 맡긴다.
rel_repo rel_gate_ci "$(rel_final_filter rel_gate_ci)" "" ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release with remote CI finishes"
assert_eq "remote_ci" "$(run_state .policy.final_gate)" "the release run takes remote CI as its final gate"
[[ ! -e "$DRIVER_TMP/final-rel_gate_ci" ]] || fail "final_checks do not run locally when remote CI is the gate"
assert_eq "1" "$(wc -l <"$REL_CHECKS" | tr -d ' ')" "checks still run locally in prepare"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "final checks left to remote CI: touch $DRIVER_TMP/final-rel_gate_ci" "progress names the deferred final checks"
assert_eq "remote_ci:[\"touch $DRIVER_TMP/final-rel_gate_ci\"]" "$(run_state '.final_gate | "\(.mode):\(.deferred | tojson)"')" "the state records the deferred final checks"
assert_contains "$(<"$(rel_run_dir)/brief.md")" "touch $DRIVER_TMP/final-rel_gate_ci (left to remote CI)" "the release plan marks final_checks as left to remote CI"
assert_contains "$(<"$FAKE_LOG.pr-body")" "Final checks left to remote CI: touch $DRIVER_TMP/final-rel_gate_ci" "the PR body names the deferred final checks"
assert_contains "$DRIVER_OUT" "final checks left to remote CI: touch $DRIVER_TMP/final-rel_gate_ci" "the done report names the deferred final checks"
pass "a release with remote CI leaves final_checks to remote CI"

# A2·A3. CI 설정이 없는 저장소: 지금처럼 prepare가 checks와 final_checks를 로컬에서 돌린다.
rel_repo rel_gate_noci "$(rel_final_filter rel_gate_noci)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release without remote CI finishes"
assert_eq "local" "$(run_state .policy.final_gate)" "the release run without CI configuration keeps the local gate"
assert_file "$DRIVER_TMP/final-rel_gate_noci"
assert_eq "1" "$(wc -l <"$REL_CHECKS" | tr -d ' ')" "checks run locally in prepare"
case "$(<"$(rel_run_dir)/progress.log")" in *"left to remote CI"*) fail "nothing is left to remote CI without CI configuration" ;; esac
pass "a release without remote CI runs final_checks locally"

# A4. 릴리스 PR 원격 CI가 실패하면 병합·태그 없이 사람에게 넘긴다(release는 코드를 고치지 않는다).
rel_repo rel_gate_ci_fail "$(rel_final_filter rel_gate_ci_fail)" merge ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failing release PR CI goes to a person"
assert_eq "failed" "$(run_state .remote_ci.status)" "the failing remote CI is recorded"
assert_eq "0" "$(grep -c '^gh merge\|^gh release' "$FAKE_LOG" || true)" "nothing is merged or released"
assert_eq "" "$(git ls-remote --tags "$(remote_of)" | grep 'v1.3.0' || true)" "no tag is pushed"
assert_eq "0" "$(grep -c '^repair \|^deliver ' "$FAKE_LOG" || true)" "the release run does not repair code"
pass "a failing release PR CI stops the release at a person"

# A5. 병합 커밋 부모가 (PR CI 통과 때의 main 끝, PR head)와 같으면 post_merge_verify가 main CI를 기다리지 않는다.
rel_repo rel_gate_same '.' merge ci
main_at_ci="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release merged on the tested tree finishes"
pr_head="$(remote_ref refs/heads/release/v1.3.0)"
assert_eq "$main_at_ci:$pr_head" "$(run_state '.remote_ci | "\(.base_head):\(.head)"')" "remote_ci records the base tip and the head it passed on"
merge_oid="$(<"$FAKE_LOG.merge-oid")"
assert_eq "$merge_oid" "$(run_state .merge.commit)" "the merge commit is the real merge the host reported"
assert_eq "0" "$(grep -c '^post_merge_verify ' "$FAKE_LOG" || true)" "post_merge_verify does not ask for CI on main"
[[ ! -e "$(rel_run_dir)/post-merge-ci.out" ]] || fail "no target CI prompt runs"
assert_eq "passed:same_tree" "$(run_state '.post_merge.target_ci | "\(.status):\(.reported)"')" "target CI is recorded as passed on the same tree"
tree="$(git --git-dir="$(remote_of)" rev-parse "$merge_oid^{tree}")"
REL_PROGRESS="$(<"$(rel_run_dir)/progress.log")"
assert_contains "$REL_PROGRESS" "$merge_oid" "progress names the merge commit"
assert_contains "$REL_PROGRESS" "$main_at_ci" "progress names the base tip"
assert_contains "$REL_PROGRESS" "$pr_head" "progress names the head"
assert_contains "$REL_PROGRESS" "$tree" "progress names the merge commit tree"
pass "a release merged on the tree its PR CI passed does not wait for CI on main"

# A6. PR CI 통과 뒤 main이 움직여 병합 커밋 첫 부모가 다르면 지금처럼 main CI를 기다린다.
rel_repo rel_gate_moved '.' merge ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release merged after main moved finishes"
assert_file "$(rel_run_dir)/post-merge-ci.out"
assert_eq "1" "$(grep -c '^post_merge_verify ' "$FAKE_LOG" || true)" "post_merge_verify asks for CI on main"
assert_eq "passed" "$(run_state .post_merge.target_ci.status)" "the CI on main is recorded"
[[ "$(run_state '.post_merge.target_ci.reported')" != same_tree ]] || fail "the moved main is not treated as the same tree"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "are not the base tip" "progress gives why the CI on main is awaited"
# 릴리스 PR CI가 도는 동안 main이 움직였으면 PR CI가 본 base가 아니므로 base 끝을 남기지 않고 main CI를 기다린다.
rel_repo rel_gate_ci_moved '.' merge ci
main_at_push="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release whose base moved during its PR CI finishes"
assert_eq "$main_at_push" "$(run_state .publish.base_head)" "publish records the base tip before the push"
assert_eq "passed:null" "$(run_state '.remote_ci | "\(.status):\(.base_head)"')" "remote_ci does not record a base tip that moved during CI"
assert_file "$(rel_run_dir)/post-merge-ci.out"
[[ "$(run_state '.post_merge.target_ci.reported')" != same_tree ]] || fail "a main that moved during the PR CI is not treated as the same tree"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "moved or was unreadable while the release PR CI ran" "progress gives why the base tip is not recorded"
# 호스트가 보고한 병합 커밋을 받아 올 수 없으면(판단할 수 없음) 기다린다.
rel_repo rel_gate_unknown '.' merge ci
driver start --runtime codex --workflow release --version 1.3.0
assert_file "$(rel_run_dir)/post-merge-ci.out"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "cannot read the merge commit" "progress gives why the CI on main is awaited"
pass "a release merged on another tree waits for CI on main"

finish_tests
