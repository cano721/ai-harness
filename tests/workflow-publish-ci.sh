#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 원격 CI 실패 수리·반복 실패·미확인
# 실행: bash tests/run.sh workflow-publish-ci
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 원격 CI 실패는 같은 수리 루프로 고쳐 일반 push 후 다시 본다. 볼 수 없으면 done이 아니라 미확인으로 사람에게 간다.
new_driver_repo ci_fail_once
with_policy pr-only auto
driver start --runtime codex --request "add feature"
assert_eq "0:done:passed:1" "$DRIVER_RC:$(run_state .status):$(run_state .remote_ci.status):$(run_state .attempts)" "a remote CI failure goes back through repair and is checked again"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "remote CI failed: test (ubuntu): expected 12:00:00.123456" "repair receives the failing remote check and its log lines"
assert_contains "$(run_state '[.history[].outcome] | join(",")')" "remote_ci_failed" "the failure follows the declared remote_ci -> repair edge"
assert_eq "2" "$(grep -c '^publish ' "$FAKE_LOG")" "the repaired commit is published again"
# 재publish는 러너가 열린 PR을 찾아 그 URL을 쓴다(#309): PR 생성은 처음 한 번뿐이고, 고친 커밋은 일반 push로 같은 브랜치에 오른다.
assert_eq "2:1" "$(grep -c '^gh pr list ' "$FAKE_LOG"):$(grep -c '^gh pr create ' "$FAKE_LOG")" "a repeated publish reuses the open PR"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(git -C "$DRIVER_TMP/remote-ci_fail_once.git" rev-parse feat/add-feature)" "the repaired commit is pushed to the same branch"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(git -C "$DRIVER_TMP/remote-ci_fail_once.git" rev-parse feat/add-feature)" "the repair is pushed with a normal push"
new_driver_repo ci_always_fail
with_policy pr-only auto
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq '.limits.max_repair_attempts = 2' "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m graph
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "remote CI that stays red stops at the graph repair limit"
new_driver_repo ci_unverified
with_policy pr-only auto
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "remote CI that cannot be observed is never done"
assert_contains "$DRIVER_OUT" "remote CI unverified: no CI tool or token for this host; PR: https://example.test/pr/7" "the outcome says remote CI is unverified and names the PR"
pass "remote CI failures are repaired and unobservable CI is never done"

# 환경 실패 분류(#1149): 원격 CI가 403 rate limit 같은 환경 신호로만 실패하고 이번 변경 경로가 실패 원문에 없으면, 코드를 고치지 않고
# 러너가 실패한 run만 다시 돌린 뒤 remote_ci를 다시 본다. repair를 거치지 않는다.
# 계약: 러너는 `gh run list --commit <head> --json databaseId,status,conclusion`으로 실패 run을 골라 `gh run rerun <id> --failed`를 부르고,
#   deliver·repair 프롬프트에는 고정 문구 "Do not change CI configuration, workflows, or test infrastructure"가 들어간다.
new_driver_repo ci_env_once
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "1" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "an environment-only remote CI failure reruns the failed run once"
assert_contains "$(grep '^gh run rerun ' "$FAKE_LOG")" "4242 --failed" "the runner reruns only the failed jobs of the failed run"
assert_eq "0:done:passed:0" "$DRIVER_RC:$(run_state .status):$(run_state .remote_ci.status):$(run_state .attempts)" "the rerun passes without any repair attempt ($DRIVER_OUT)"
[[ "$(run_state '[.history[].outcome] | join(",")')" != *remote_ci_failed* ]] || fail "an environment failure does not take the remote_ci_failed repair edge"
assert_eq "no" "$([[ -f "$FAKE_LOG.repair.prompt" ]] && echo yes || echo no)" "repair is never started for an environment failure"
assert_eq "1" "$(grep -c '^publish ' "$FAKE_LOG")" "nothing is published again after the rerun"
pass "environment-only remote CI failure reruns the failed run instead of repairing"

# 수정 지시 계약(#1149): 모델이 환경 실패를 CI 설정·워크플로 수정으로 우회하지 못하게 deliver 프롬프트가 막는다.
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "Do not change CI configuration, workflows, or test infrastructure" "deliver forbids working around CI by editing CI configuration"
pass "deliver prompt forbids changing CI configuration"

# 환경 실패가 재실행 상한(기본 2)을 넘겨도 풀리지 않으면 repair 대신 사람에게 가고, 상태에 환경 실패 표시와 원문을 남긴다.
new_driver_repo ci_env_always
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "2" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "reruns stop at the default limit of 2 per head"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a persistent environment failure asks the user ($DRIVER_OUT)"
assert_eq "environment_failure" "$(run_state '.history[-1].outcome')" "the last transition outcome is environment_failure"
assert_eq "true" "$(run_state '.remote_ci.environment_failure')" "the state marks the remote CI failure as environmental"
assert_contains "$(run_state '.remote_ci.failures | join("\n")')" "403 rate limit exceeded while downloading shellcheck" "the original failure lines are kept"
assert_eq "no" "$([[ -f "$FAKE_LOG.repair.prompt" ]] && echo yes || echo no)" "repair is never started for an environment failure"
pass "persistent environment failure stops at user_decision with the failure text preserved"

# 대조군: 환경 신호(403)여도 실패 원문에 이번 변경 파일이 나오면 코드 실패라 repair로 간다. 신호 없는 일반 실패도 같다. 재실행하지 않는다.
new_driver_repo ci_env_in_diff
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "0" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "a failure that names a changed file is not rerun"
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "the in-diff failure is repaired once and then passes ($DRIVER_OUT)"
assert_contains "$(run_state '[.history[].outcome] | join(",")')" "remote_ci_failed" "the in-diff failure follows the remote_ci -> repair edge"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "Do not change CI configuration, workflows, or test infrastructure" "repair forbids working around CI by editing CI configuration"
pass "a 403 failure that names a changed file goes to repair, not rerun"

new_driver_repo ci_plain_fail_once
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "0" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "a plain test failure is not rerun"
assert_contains "$(run_state '[.history[].outcome] | join(",")')" "remote_ci_failed" "a plain test failure follows the remote_ci -> repair edge"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "Do not change CI configuration, workflows, or test infrastructure" "repair prompt carries the CI configuration guard for ordinary failures too"
pass "a non-environment failure still goes to repair without a rerun"

# 환경 신호 확장(#1198): apt 형식 403 `403  Forbidden`·`Failed to fetch`·`exit code 100`은 http/status 접두어가 없어 환경 실패로 분류되지 않았다.
# 변경 파일(feature.txt)이 원문에 없으니 repair 없이 실패한 run만 한 번 다시 돌리고, 통과하면 끝난다.
new_driver_repo ci_loop_apt
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "1" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "an apt 403 Forbidden failure reruns the failed run once (outcomes: $(run_state '[.history[].outcome] | join(",")'))"
assert_contains "$(grep '^gh run rerun ' "$FAKE_LOG")" "4242 --failed" "the apt failure reruns only the failed jobs"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "the rerun passes without any repair attempt (outcomes: $(run_state '[.history[].outcome] | join(",")'))"
assert_eq "no" "$([[ -f "$FAKE_LOG.repair.prompt" ]] && echo yes || echo no)" "repair is never started for an apt 403 failure"
assert_eq "1" "$(run_state '.remote_ci_reruns.count')" "the state counts the rerun"
pass "apt 403 Forbidden failure reruns the failed run instead of repairing"

# 같은 head·같은 run(id·attempt)의 반복 실패(#1198): 환경 신호가 없어도 repair가 커밋 없이 끝났는데 같은 실패 run이 다시 보이면
# 코드를 또 고칠 것이 없으니 repair로 보내지 않고 재실행한다. 재실행 뒤 통과하면 done.
new_driver_repo ci_loop_flaky_pass
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a repeated identical failure is rerun and then passes (outcomes: $(run_state '[.history[].outcome] | join(",")'))"
[[ "$(grep -c '^gh run rerun ' "$FAKE_LOG")" -ge 1 ]] || fail "a repeated failure on the same head and run is rerun at least once"
[[ "$(run_state '.attempts')" -le 2 ]] || fail "repair is not repeated for the same head (attempts=$(run_state '.attempts'))"
assert_eq "4242" "$(run_state '.remote_ci_seen.runs[0].id')" "the runner remembers the failed run id ($(run_state '.remote_ci_seen'))"
pass "a repeated failure on the same head and run is rerun instead of repaired again, and passes after the rerun"

# 재실행해도 계속 실패하면(#1198) 재실행 상한(기본 2)에서 repair가 아닌 사람에게 가고, 사유에 실패 job과 재실행 횟수를 남긴다.
new_driver_repo ci_loop_flaky_always
with_policy pr-only auto
as_host_repo github.com/acme/app
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failure that survives reruns asks the user (outcomes: $(run_state '[.history[].outcome] | join(",")'))"
assert_eq "2" "$(grep -c '^gh run rerun ' "$FAKE_LOG")" "reruns stop at the default limit of 2"
assert_eq "environment_failure" "$(run_state '.history[-1].outcome')" "the last transition is environment_failure"
assert_contains "$(run_state '.environment_failure | tostring')" "flaky step exited 1" "the reason names the failing job"
assert_contains "$(run_state '.environment_failure | tostring')" "2" "the reason carries the rerun count"
assert_eq "2" "$(run_state '.remote_ci_reruns.count')" "the state counts both reruns"
pass "a failure that persists after reruns stops at user_decision with the failing job and rerun count"

# 같은 head에서 remote_ci→repair 바퀴 상한(#1198): 실패 원문이 매번 달라 같은 실패로 볼 수 없어도 repair가 커밋을 못 만드는 바퀴는
# limits.max_remote_ci_repairs에서 멈춘다. max_repair_attempts(10)까지 돌지 않는다.
new_driver_repo ci_loop_varying
with_policy pr-only auto
as_host_repo github.com/acme/app
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq '.limits.max_remote_ci_repairs = 2' "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m graph
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "repair rounds on one head stop at the limit (outcomes: $(run_state '[.history[].outcome] | join(",")'))"
[[ "$(run_state '.attempts')" -lt 10 ]] || fail "the loop stops before max_repair_attempts (attempts=$(run_state '.attempts'))"
assert_eq "2" "$(run_state '.remote_ci_repairs.count')" "the state counts the repair rounds on the head"
assert_contains "$DRIVER_OUT" "failure number" "the stop reason names the failing job"
assert_contains "$DRIVER_OUT" "$(run_state '.remote_ci_repairs.head' | cut -c1-7)" "the stop reason names the head"
pass "repair rounds on the same head are capped by limits.max_remote_ci_repairs"

finish_tests
