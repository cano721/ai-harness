#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — release 워크플로의 최종 관문(#1025): CI 설정이 있으면 final_checks를 원격 CI에 맡기고, 없으면 로컬에서 돌린다
# 실행: bash tests/run.sh workflow-release-gate
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

# final_checks가 로컬에서 돌았는지 보는 표시 파일을 남기는 릴리스 저장소.
gate_repo() { # scenario [delivery level]
  REL_FINAL="$DRIVER_TMP/final-$1"
  rel_repo "$1" ".release_policy.final_checks = [\"touch $REL_FINAL\"]" "${2:-}"
}
check_runs() { wc -l <"$REL_CHECKS" | tr -d ' '; }

# G1. CI 설정이 있으면 checks만 로컬에서 돌고 final_checks는 릴리스 PR의 원격 CI가 관문이다. 맡긴 사실을 progress·PR 본문·보고·status에 남긴다.
gate_repo rel_gate_ci
rel_add_ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:remote_ci" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "a release in a repository with CI uses remote CI as the final gate"
assert_not_file "$REL_FINAL"
assert_eq "1" "$(check_runs)" "prepare still runs the checks locally"
assert_eq "remote_ci:touch $REL_FINAL" "$(run_state '"\(.final_gate.mode):\(.final_gate.deferred | join(","))"')" "the state records the deferred final checks"
GATE_LEFT="final checks left to remote CI: touch $REL_FINAL"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "$GATE_LEFT" "progress names the deferred final checks"
assert_contains "$(<"$(rel_run_dir)/brief.md")" "원격 CI에 맡긴다" "the plan says the final checks go to remote CI"
assert_contains "$(<"$FAKE_LOG.pr-body")" "Final checks left to remote CI: touch $REL_FINAL" "the PR body names the deferred final checks"
assert_contains "$DRIVER_OUT" "; $GATE_LEFT" "the done report names the deferred final checks"
driver status
assert_contains "$DRIVER_OUT" "$GATE_LEFT" "status names the deferred final checks"
pass "a release leaves the final checks to remote CI"

# G2. CI 설정이 없으면 예전처럼 prepare가 checks와 final_checks를 모두 로컬에서 돌린다.
gate_repo rel_gate_local
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:local" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "a release without CI configuration keeps the local final gate"
assert_file "$REL_FINAL"
assert_eq "1" "$(check_runs)" "prepare runs the checks"
assert_eq "null" "$(run_state .final_gate)" "nothing is recorded as deferred"
case "$DRIVER_OUT$(<"$(rel_run_dir)/progress.log")$(<"$FAKE_LOG.pr-body")" in *[Ff]"inal checks left to remote CI"*) fail "a local gate claims nothing about remote CI" ;; esac
pass "a release without CI runs the final checks locally"

# G3. 영역 이름 검사가 같이 있으면 --changed를 원격 CI로 미루는 규칙(#1065)은 release에 쓰지 않는다 — prepare의 checks는 늘 로컬이다.
GATE_AREAS="$DRIVER_TMP/areas.log"
rel_repo rel_gate_changed '.release_policy.checks = ["bash tests/run.sh core", "bash tests/run.sh --changed"]'
mkdir -p "$DRIVER_REPO/tests"
printf 'printf "%%s\\n" "$*" >>%q\n' "$GATE_AREAS" >"$DRIVER_REPO/tests/run.sh"
rel_add_ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:remote_ci" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "the release finishes with the remote gate"
assert_eq "--changed,core" "$(LC_ALL=C sort "$GATE_AREAS" | paste -sd ',' -)" "both checks run locally"
assert_eq "[]" "$(run_state '.checks_left_to_ci | tojson')" "no check is left to remote CI"
pass "a release never leaves its prepare checks to remote CI"

# G4. 작업 브랜치와 origin/develop의 CI 설정이 다르면 push할 릴리스 브랜치를 기준으로 관문을 확정한다.
# 작업 브랜치만 보면 검사가 로컬에서도 원격에서도 돌지 않을 수 있다.
gate_repo rel_gate_only_work
rel_add_ci work
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:local" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "CI only on the work branch does not move the gate"
assert_file "$REL_FINAL"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "final gate changed from remote_ci to local" "progress names the changed gate"
gate_repo rel_gate_only_source
rel_add_ci source
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:remote_ci" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "CI on the released branch sets the remote gate"
assert_not_file "$REL_FINAL"
assert_contains "$(<"$(rel_run_dir)/progress.log")" "final gate changed from local to remote_ci" "progress names the gate the release branch set"
pass "the release branch decides the final gate"

# G5. 릴리스 PR의 원격 CI가 실패하면 고치지 않고 병합·태그 없이 사람에게 넘긴다.
gate_repo rel_ci_fail merge
rel_add_ci
main_before="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failed release CI goes to a person"
assert_contains "$(run_state '.findings | join(" ")')" "remote CI failed: test (macos): still red" "the finding carries the failed check"
assert_eq "0" "$(grep -c '^gh merge\|^gh release' "$FAKE_LOG" || true)" "nothing is merged or released"
assert_eq "" "$(remote_ref refs/tags/v1.3.0)" "no tag is created"
assert_eq "$main_before" "$(remote_ref refs/heads/main)" "main does not move"
pass "a failed release CI stops before the merge"

# G6. checks가 실패하면 관문과 상관없이 prepare에서 멈추고 push하지 않는다.
gate_repo rel_gate_check_fail
rel_add_ci
FAKE_CHECK=false driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:prepare_failed" "$DRIVER_RC:$(run_state '.history | last | .outcome')" "a failed check stops the prepare step"
assert_eq "" "$(remote_ref refs/heads/release/v1.3.0)" "the release branch is not pushed"
pass "a failed release check stops before the push"

# G7. 미배정 러너 원문(#1251): GitHub의 "The job was not acquired by Runner of type hosted ..."는 어순이 반대라도 환경 실패다.
# 코드 실패로 보면 gh run rerun 없이 바로 사람에게 멈춘다. 한 번 실패하고 재실행 뒤 통과하면 병합·태그까지 끝난다.
gate_repo rel_ci_env_unacquired_once merge
rel_add_ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "1" "$(grep -c '^gh run rerun 4242 --failed' "$FAKE_LOG" || true)" "an unacquired-runner failure reruns the failed jobs once (rc=$DRIVER_RC outcomes: $(run_state '[.history[].outcome] | join(",")'))"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the release finishes after the rerun passes"
assert_eq "1" "$(grep -c '^gh merge' "$FAKE_LOG" || true)" "the release PR is merged once"
assert_eq "1" "$(remote_ref refs/tags/v1.3.0 | grep -c .)" "the release tag is created"
[[ "$(run_state '[.history[].outcome] | join(",")')" != *remote_ci_failed* ]] || fail "an unacquired-runner failure does not take the remote_ci_failed edge"
pass "an unacquired-runner failure is rerun as an environment failure"

# G8. 미배정 러너가 재실행 뒤에도 계속되면 상한(2회)까지만 다시 돌리고 병합·태그 없이 사람에게 넘긴다.
gate_repo rel_ci_env_unacquired_always merge
rel_add_ci
main_before="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "2" "$(grep -c '^gh run rerun 4242 --failed' "$FAKE_LOG" || true)" "an unacquired-runner failure is rerun up to the limit (rc=$DRIVER_RC)"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a persistent unacquired-runner failure goes to a person"
assert_eq "environment_failure" "$(run_state '.history | last | .outcome')" "the last transition is the environment failure"
assert_eq "0" "$(grep -c '^gh merge\|^gh release' "$FAKE_LOG" || true)" "nothing is merged or released"
assert_eq "" "$(remote_ref refs/tags/v1.3.0)" "no tag is created"
assert_eq "$main_before" "$(remote_ref refs/heads/main)" "main does not move"
pass "a persistent unacquired-runner failure stops before the merge"

# G9. remote_ci 실패로 user_decision에 멈춘 release 런은 같은 head의 CI가 통과하면 resume이 remote_ci를 다시 보고 병합·태그까지 이어 간다.
# 재판정만 하므로 gh run rerun은 부르지 않는다.
gate_repo rel_ci_fail_then_pass merge
rel_add_ci
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision:remote_ci_failed" "$DRIVER_RC:$(run_state .status):$(run_state '.history | last | .outcome')" "the red release CI stops at the person first"
REL_RESUME_ID="$(basename "$(rel_run_dir)")"
touch "$FAKE_LOG.ci-pass"
driver resume --runtime codex --workflow release --run "$REL_RESUME_ID"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "resume re-checks remote CI and finishes once it passes (out: ${DRIVER_OUT##*$'\n'})"
assert_contains "$(run_state '[.history[] | "\(.from)>\(.to)"] | join(" ")')" "user_decision>remote_ci" "the run goes back from user_decision to remote_ci"
assert_eq "1" "$(grep -c '^gh merge' "$FAKE_LOG" || true)" "the release PR is merged once"
assert_eq "1" "$(remote_ref refs/tags/v1.3.0 | grep -c .)" "the release tag is created"
assert_eq "0" "$(grep -c '^gh run rerun' "$FAKE_LOG" || true)" "a re-check does not rerun the CI"
pass "resume of a remote_ci failure re-checks the same head and releases when it passes"

# G10. 같은 상황에서 CI가 계속 실패하면 resume은 다시 사람에게 멈추고 병합·태그·재실행을 하지 않는다.
gate_repo rel_ci_fail_resume_red merge
rel_add_ci
main_before="$(remote_ref refs/heads/main)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "the red release CI stops at the person first"
REL_RESUME_ID="$(basename "$(rel_run_dir)")"
driver resume --runtime codex --workflow release --run "$REL_RESUME_ID"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a still-red CI keeps the run with the person"
assert_eq "0" "$(grep -c '^gh merge\|^gh release' "$FAKE_LOG" || true)" "nothing is merged or released"
assert_eq "" "$(remote_ref refs/tags/v1.3.0)" "no tag is created"
assert_eq "$main_before" "$(remote_ref refs/heads/main)" "main does not move"
assert_eq "0" "$(grep -c '^gh run rerun' "$FAKE_LOG" || true)" "a still-red re-check does not rerun the CI"
pass "resume of a still-red remote_ci stops again without releasing"

finish_tests
