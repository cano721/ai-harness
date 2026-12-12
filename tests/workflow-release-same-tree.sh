#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — release 워크플로의 병합 뒤 CI(#1025): 병합 커밋이 릴리스 PR CI가 검사한 병합 결과와 같은 트리면 main CI를 기다리지 않는다
# 실행: bash tests/run.sh workflow-release-same-tree
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"
export FAKE_REAL_MERGE=1

main_ci_calls() { grep -c '^post_merge_verify ' "$FAKE_LOG" || true; }
progress() { cat "$(rel_run_dir)/progress.log"; }

# T1. 병합 커밋의 부모가 [CI 시점 main, PR head]이고 트리가 refs/pull/7/merge와 같으면 세션 없이 통과하고 비교 근거를 남긴다.
rel_repo rel_same '.' merge
rel_add_ci
main_before="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the release finishes"
assert_eq "0" "$(main_ci_calls)" "no session waits for the CI on main"
merged="$(remote_ref refs/heads/main)"
head_sha="$(remote_ref refs/heads/release/v1.3.0)"
tree="$(remote_ref "refs/heads/main^{tree}")"
assert_eq "$merged $main_before $head_sha" "$(git --git-dir="$(remote_of)" rev-list --parents -n 1 "$merged")" "the fixture makes a real merge commit"
assert_eq "passed:same_tree:$merged" "$(run_state '.post_merge.target_ci | "\(.status):\(.reported):\(.commit)"')" "the target CI passes as the same tree"
assert_eq "$main_before:$head_sha:$(remote_ref refs/pull/7/merge):$tree" "$(run_state '.post_merge.target_ci.evidence | "\(.base):\(.head):\(.merge_ref):\(.tree)"')" "the state keeps the compared objects"
same_line="$(progress | grep 'same tree' || true)"
for sha in "$main_before" "$head_sha" "$merged" "$tree"; do assert_contains "$same_line" "$sha" "progress names every compared SHA"; done
[[ -n "$(remote_ref refs/tags/v1.3.0)" ]] || fail "the release is tagged"
pass "a release merged as the tree its CI tested does not wait for the CI on main"

# 다르거나 판단할 수 없으면 이유를 남기고 예전처럼 세션이 main CI를 본다.
assert_waits() { # reason description
  assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "$2: the release finishes"
  assert_eq "1" "$(main_ci_calls)" "$2: a session checks the CI on main"
  assert_eq "passed:passed" "$(run_state '.post_merge.target_ci | "\(.status):\(.reported)"')" "$2: the CI on main decides"
  assert_contains "$(progress | grep 'waiting for the CI on main' || true)" "$1" "$2: progress names the reason"
}

# T2. 원격 CI 도중 main이 움직이면 CI가 본 base를 확정할 수 없다.
rel_repo rel_moved_in_ci '.' merge
rel_add_ci
FAKE_ON_REMOTE_CI="$(move_develop_cmd hotfix.txt fix main)" driver start --runtime codex --workflow release --version 1.3.0
assert_waits "origin/main moved" "main moved during the PR CI"
pass "a release waits for the CI on main when main moved during its CI"

# T3. CI가 끝난 뒤 병합 직전에 main이 움직이면 병합 커밋의 부모가 CI 시점 base가 아니다.
rel_repo rel_moved_before_merge '.' merge
rel_add_ci
FAKE_ON_MERGE="$(move_develop_cmd hotfix.txt fix main)" driver start --runtime codex --workflow release --version 1.3.0
assert_waits "parents" "main moved before the merge"
pass "a release waits for the CI on main when main moved before the merge"

# T4. merge ref를 읽을 수 없거나, PR 이벤트 run이 없으면(병합 결과를 검사한 CI가 없다) 판단하지 않는다.
rel_repo rel_no_merge_ref '.' merge
rel_add_ci
FAKE_NO_MERGE_REF=1 driver start --runtime codex --workflow release --version 1.3.0
assert_waits "refs/pull/7/merge" "no merge ref"
rel_repo rel_no_pr_runs '.' merge
rel_add_ci
FAKE_NO_PR_RUNS=1 driver start --runtime codex --workflow release --version 1.3.0
assert_waits "pull_request" "no pull_request run"
pass "a release waits for the CI on main when the tested merge is unknown"

# T5. 판단할 수 없을 때 main CI가 실패하면 예전처럼 태그 없이 사람에게 넘긴다.
rel_repo rel_main_red '.' merge
rel_add_ci
FAKE_NO_MERGE_REF=1 FAKE_MAIN_CI=failed driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failed CI on main goes to a person"
assert_eq "1" "$(main_ci_calls)" "a session read the CI on main"
assert_eq "" "$(remote_ref refs/tags/v1.3.0)" "no tag is created"
assert_eq "0" "$(grep -c '^gh release' "$FAKE_LOG" || true)" "no release is created"
pass "a failed CI on main still stops the release"

finish_tests
