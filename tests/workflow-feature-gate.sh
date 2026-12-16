#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 원격 CI 최종 관문(feature)
# 실행: bash tests/run.sh workflow-feature-gate
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

# 원격 CI가 있는 저장소(러너가 push하는 git_policy + CI 설정 파일)에서는 final_checks를 로컬에서 돌리지 않고
# 원격 CI를 최종 관문으로 삼는다. 시작 때 .policy.final_gate로 고정하고, 미룬 검사는 progress·상태·publish 프롬프트에 따로 남긴다. (#557)
gate_repo gate_remote pr-only yes
gate_run
assert_eq "0:done:remote_ci" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "a pushed run in a repository with CI fixes the final gate to remote CI"
assert_eq "" "$(cat "$GATE_LOG")" "the final checks do not run locally when remote CI is the final gate"
assert_contains "$(<"$(run_dir)/progress.log")" "final checks left to remote CI: printf 'final" "the deferred final checks are logged"
assert_eq "remote_ci:1" "$(run_state '"\(.final_gate.mode):\(.final_gate.deferred | length)"')" "the state records the deferred final checks"
GATE_PUBLISH="$(<"$FAKE_LOG.publish.prompt")"
assert_eq "Checks the driver ran: true" "$(grep '^Checks the driver ran:' <<<"$GATE_PUBLISH")" "publish lists only the checks the driver ran"
assert_contains "$GATE_PUBLISH" "Final checks left to remote CI: printf 'final" "publish names the final checks left to remote CI"
pass "remote CI is the final gate: final checks do not run locally"

gate_repo gate_no_ci pr-only no
gate_run
assert_eq "0:done:local" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "a repository without CI configuration keeps the local final gate"
assert_eq "final" "$(cat "$GATE_LOG")" "the final checks run locally without remote CI"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "Checks the driver ran: true ; printf 'final" "publish lists the final checks the driver ran"
gate_repo gate_no_push "" yes
gate_run
assert_eq "0:done:local" "$DRIVER_RC:$(run_state .status):$(run_state .policy.final_gate)" "a git_policy that does not push keeps the local final gate even with CI configuration"
assert_eq "final" "$(cat "$GATE_LOG")" "the final checks run locally when nothing is pushed"
pass "the final checks run locally when the run cannot reach remote CI"

# 원격 CI가 최종 관문이고 같은 checks에 영역 이름 tests/run.sh 검사가 있으면, 공용 파일 하나로 넓어지는 --changed는
# 로컬에서 돌리지 않고 원격 CI에 맡긴다. 관문이 local이거나 영역 검사가 없으면 --changed는 그대로 돈다. (#1065)
changed_run() { # scenario ci(yes|no) check extra → $GATE_LOG에 tests/run.sh 인자
  gate_repo "$1" pr-only "$2"
  mkdir -p "$DRIVER_REPO/tests"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>%q\n' "$GATE_LOG" >"$DRIVER_REPO/tests/run.sh"
  printf 'true\n' >"$DRIVER_REPO/tests/gone.sh"
  git -C "$DRIVER_REPO" add tests && git -C "$DRIVER_REPO" commit -qm "fake test runner"
  FAKE_CHECK="$3" FAKE_EXTRA_CHECK="$4" driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  FAKE_CHECK="$3" FAKE_EXTRA_CHECK="$4" driver resume
}
changed_run gate_changed_deferred yes 'bash tests/run.sh core' 'bash tests/run.sh --changed'
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a remote-CI run with a named-area check finishes"
assert_eq "core" "$(sort -u "$GATE_LOG")" "--changed does not run locally when a named-area check runs and remote CI is the final gate"
assert_contains "$(<"$(run_dir)/progress.log")" "check left to remote CI (named areas ran locally: bash tests/run.sh core): bash tests/run.sh --changed" "the deferred --changed is logged"
GATE_PUBLISH="$(<"$FAKE_LOG.publish.prompt")"
assert_eq "Checks the driver ran: bash tests/run.sh core" "$(grep '^Checks the driver ran:' <<<"$GATE_PUBLISH")" "publish lists only the checks the driver ran"
assert_contains "$GATE_PUBLISH" "Checks left to remote CI: bash tests/run.sh --changed" "publish names the --changed left to remote CI"
pass "remote CI final gate: --changed is left to remote CI when a named-area check runs"

changed_run gate_changed_local no 'bash tests/run.sh core' 'bash tests/run.sh --changed'
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a local-gate run finishes"
assert_eq "--changed;core" "$(sort -u "$GATE_LOG" | paste -sd ';' -)" "--changed runs locally without remote CI"
changed_run gate_changed_only yes 'bash tests/run.sh --changed' ''
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a remote-CI run with only --changed finishes"
assert_eq "--changed" "$(sort -u "$GATE_LOG")" "--changed runs locally when no named-area check would run"
pass "--changed still runs locally without remote CI or without a named-area check"

# Brief에 영역 이름 검사가 없어도, 이번 변경에 영역 파일(tests/<영역>.sh)이 있으면 러너가 그 영역 검사를 만들어 로컬에서 돌리고
# --changed는 원격 CI에 맡긴다. 공용 헬퍼(run·lib·lib-*)·하위 폴더·지운 영역은 영역 이름으로 쓰지 않는다. (#1231)
export FAKE_DELIVER_SH='echo v1 >feature.txt; mkdir -p tests/fixtures; touch tests/{foo,bar,lib,lib-x}.sh tests/fixtures/deep.sh; rm -f tests/gone.sh'
changed_run bc_gate_auto_area yes 'bash tests/run.sh --changed' ''
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a remote-CI run whose brief has only --changed finishes"
assert_eq "bar foo" "$(sort -u "$GATE_LOG")" "the driver runs the changed test areas instead of --changed"
assert_contains "$(<"$(run_dir)/progress.log")" "area check added by the driver (changed test areas): bash tests/run.sh bar foo" "the added check is logged with its origin"
assert_eq "bash tests/run.sh bar foo|true|remote_ci" "$(jq -r '[.[] | select(.source == "changed_test_areas") | .command, (.exit == 0)] + [.[] | select(.skipped == "remote_ci") | .skipped] | map(tostring) | join("|")' "$(find "$(run_dir)" -name 'review-0.checks.json')")" "checks.json records the added check and the deferred --changed"
GATE_PUBLISH="$(<"$FAKE_LOG.publish.prompt")"
assert_eq "Checks the driver ran: bash tests/run.sh bar foo" "$(grep '^Checks the driver ran:' <<<"$GATE_PUBLISH")" "publish lists the added area check as run"
assert_contains "$GATE_PUBLISH" "Checks left to remote CI: bash tests/run.sh --changed" "publish names the deferred --changed"
changed_run bc_gate_auto_local no 'bash tests/run.sh --changed' ''
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a local-gate run with changed test areas finishes"
assert_eq "--changed" "$(sort -u "$GATE_LOG")" "the local final gate keeps --changed and adds no area check"
unset FAKE_DELIVER_SH
pass "remote CI final gate: the driver runs the changed test areas and leaves --changed to remote CI"

finish_tests
