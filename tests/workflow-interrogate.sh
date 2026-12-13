#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 선택형 interrogate 노드(#969): 켜는 조건·관점 사본·러너 재실행 검증·미증명 우려·한도, 나란히 비교 도우미(driver_side_by_side)
# 실행: bash tests/run.sh workflow-interrogate
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

run_dir() { (cd "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" && pwd -P); }
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "$3 (unexpected: $2)"; }
transitions() { run_state '[.history[] | .from + "->" + .to] | join(" ")'; }
# manifest interrogate 값(빈 값이면 키 없음)과 개인 승인 auto, PR까지 가는 저장소. 기준 브랜치 develop은 시작 커밋이다.
iq_repo() { # scenario interrogate-mode
  new_driver_repo "$1"
  with_policy pr-only auto
  jq --arg i "$2" '.merge_policy = {base: "develop"} | if $i == "" then . else .interrogate = $i end' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add -A
  git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
}
# 가짜 CLI가 읽는 값은 driver()가 넘기지 않으므로 내보낸다. FAKE_BRIEF_EXTRA는 Brief 출력 위를 덮는다(interrogate 표시·결정·화면 시나리오).
export FAKE_INTERROGATE="" FAKE_BRIEF_EXTRA=""
RISKY='{"interrogate":{"enabled":true,"reason":"changes the runner"}}'
TWO_DECISIONS='{"interrogate":{"enabled":true,"reason":"changes the runner"},"decisions":[{"question":"retry key","choice":"run id","rationale":"stable"},{"question":"lock scope","choice":"repo","rationale":"one runner per repo"}]}'

# AC2: manifest에 interrogate 키가 없으면 기준 러너(merge-base)와 현재 러너의 ok 시나리오 전이가 같다. 기준을 못 구하면(얕은 checkout) 기록된 기대 전이와 비교한다.
OFF_EXPECTED="discover->brief brief->approval approval->deliver deliver->review review->publish publish->remote_ci remote_ci->done"
iq_off_scenario() { new_driver_repo ok; driver start --runtime codex --request "add feature"; say_in_claude "승인"; driver resume; }
SBS_RC=0
driver_side_by_side "" iq_off_scenario 2>"$TEST_TMP/sbs.err" || SBS_RC=$?
if [[ "$SBS_RC" == 77 ]]; then
  driver_side_by_side "$DRIVER" iq_off_scenario
  assert_eq "$OFF_EXPECTED" "$HEAD_TRANSITIONS" "without a base runner, the off run follows the recorded transitions"
else
  assert_eq "0" "$SBS_RC" "the side-by-side helper ran both runners"
  assert_eq "$BASE_RC:$BASE_TRANSITIONS" "$HEAD_RC:$HEAD_TRANSITIONS" "the base and current runners take the same transitions when interrogate is off"
fi
assert_eq "0:$OFF_EXPECTED" "$HEAD_RC:$HEAD_TRANSITIONS" "the off run goes review -> publish -> remote_ci -> done"
pass "AC2: with no interrogate key the runner takes the same transitions as the base runner"

# AC2: risky인데 Brief가 위험 경로로 표시하지 않았거나(enabled:false), off면 interrogate는 돌지 않는다.
FAKE_BRIEF_EXTRA='{"interrogate":{"enabled":false,"reason":""}}' FAKE_INTERROGATE=always
iq_repo iq_risky_off risky
driver start --runtime codex --request "add feature"
assert_eq "0:done:false" "$DRIVER_RC:$(run_state .status):$(run_state '.interrogate.on')" "risky with an unmarked brief is done without interrogate"
assert_not_contains "$(transitions)" "interrogate" "risky + enabled:false never reaches interrogate"
FAKE_BRIEF_EXTRA="$RISKY"
iq_repo iq_mode_off off
driver start --runtime codex --request "add feature"
assert_eq "0:done:null" "$DRIVER_RC:$(run_state .status):$(run_state '.interrogate')" "off leaves no interrogate state"
assert_not_contains "$(transitions)" "interrogate" "off never reaches interrogate"
if grep -q '^interrogate ' "$FAKE_LOG"; then fail "an interrogate session ran while interrogate was off"; fi
pass "AC2: risky with an unmarked brief and off do not run interrogate"

# AC3·AC5: risky + 위험 표시 Brief(결정 2개)면 관점 3개가 작업 트리 밖 사본에서 돌고, 러너가 재현한 finding만 repair로 간다.
# 수리 뒤 다시 리뷰가 깨끗하면 interrogate를 다시 돌고 finding이 없어 publish로 간다. 관점 사본은 끝나면 남지 않는다.
FAKE_BRIEF_EXTRA="$TWO_DECISIONS" FAKE_INTERROGATE=verified
iq_repo iq_verified risky
driver start --runtime codex --request "add feature"
IQ_RUN="$(run_dir)"
assert_eq "0:done:true" "$DRIVER_RC:$(run_state .status):$(run_state '.interrogate.on')" "the verified run is done after the repair"
assert_contains "$(transitions)" "review->interrogate interrogate->repair repair->review review->interrogate interrogate->publish" "review -> interrogate -> repair -> review -> interrogate -> publish"
assert_contains "$(run_state '.repaired_findings | join(";")')" "feature.txt keeps the old value (command: cat feature.txt; required: feature.txt must hold the fixed value)" "the repaired finding carries its title, command, and required change"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "required: feature.txt must hold the fixed value" "repair is told what to fix"
assert_eq "3" "$(jq length "$IQ_RUN/interrogate/1/perspectives.json")" "two brief decisions and the diff paths make three perspectives"
assert_eq "decision decision diff" "$(jq -r 'map(.kind) | join(" ")' "$IQ_RUN/interrogate/1/perspectives.json")" "perspectives come from the decisions and the diff paths"
assert_contains "$(jq -r '.[2].paths | join(" ")' "$IQ_RUN/interrogate/1/perspectives.json")" "feature.txt" "the diff perspective lists the changed paths"
assert_eq "verified" "$(<"$IQ_RUN/interrogate/1/p1-f1.result")" "the driver reran the finding command and got the same output"
assert_file "$IQ_RUN/interrogate/1/p1-f1.rerun.out"
assert_file "$IQ_RUN/interrogate-1-p1.out"
# 노드가 도는 동안의 사본: $RUN 아래, 메인 저장소의 worktree로 등록. 끝난 뒤에는 목록에 없다.
assert_contains "$(<"$FAKE_LOG.interrogate")" "cwd=$IQ_RUN/interrogate/1/p1 common=$DRIVER_REPO/.git" "the perspective copy is under the run directory, outside the working tree"
assert_contains "$(<"$FAKE_LOG.interrogate")" "worktree $IQ_RUN/interrogate/1/p1" "the copy is a worktree while the node runs"
assert_not_contains "$(git -C "$DRIVER_REPO" worktree list)" "/interrogate/" "no perspective copy is left after the node"
assert_not_contains "$(<"$IQ_RUN/progress.log")" "changed the working tree" "the main working tree fingerprint did not change"
pass "AC3/AC5: verified findings go to repair, perspectives run in copies outside the working tree, and the copies are removed"

# AC4: 출력이 다른 finding뿐이면 publish로 가고, PR 본문에 미증명 우려로 남는다.
FAKE_BRIEF_EXTRA="" FAKE_INTERROGATE=unproven
iq_repo iq_unproven always
driver start --runtime codex --request "add feature"
IQ_RUN="$(run_dir)"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "an unreproduced finding does not block"
assert_contains "$(transitions)" "review->interrogate interrogate->publish" "interrogate goes to publish with no verified finding"
assert_eq "2" "$(jq length "$IQ_RUN/interrogate/1/perspectives.json")" "with no decisions the diff and regression perspectives make two"
assert_eq "diff regression" "$(jq -r 'map(.kind) | join(" ")' "$IQ_RUN/interrogate/1/perspectives.json")" "the regression perspective fills the second slot"
assert_contains "$(<"$IQ_RUN/pr-body.md")" "## 미증명 우려" "the PR body has the unproven concerns section"
assert_contains "$(<"$IQ_RUN/pr-body.md")" "empty input may hang" "the unproven finding is in the PR body"
assert_contains "$(<"$IQ_RUN/pr-body.md")" "non-blocking" "the section is marked non-blocking"
pass "AC4: unreproduced findings go to publish and the PR body as unproven concerns"

# AC4: guard 허용 목록 밖 명령은 다시 실행하지 않고 미증명으로 남긴다.
IQ_GUARD="$DRIVER_TMP/iq-guard.json"
jq -n '{allow: ["Read", "Grep", "Glob", "Edit", "Write", "Bash(true)", "Bash(cat feature.txt)"], disallow: ["Read(~/.ssh/**)"], unset_env: ["SENTRY_AUTH_TOKEN"], settings: {}, branch_prefix: "feat/"}' >"$IQ_GUARD"
FAKE_INTERROGATE=guard
iq_repo iq_guard always
driver start --runtime claude --request "add feature" --guard "$IQ_GUARD"
IQ_RUN="$(run_dir)"
assert_contains "$(transitions)" "review->interrogate interrogate->publish" "a finding outside the guard does not block"
assert_contains "$(<"$IQ_RUN/interrogate/unproven.md")" "outside the guard allow list" "the guard-outside finding is an unproven concern"
assert_not_file "$IQ_RUN/interrogate/1/p1-f1.rerun.out"
pass "AC4: a finding command outside the guard allow list is not rerun and stays unproven"

# AC5: 에이전트가 메인 작업 트리를 고치면 run_node의 지문 비교가 런을 멈춘다. 사본은 그래도 지운다.
FAKE_INTERROGATE=touch_main
iq_repo iq_touch always
driver start --runtime codex --request "add feature"
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "a perspective that writes the main working tree stops the run"
assert_contains "$(run_state .message)" "read-only node 'interrogate' changed the working tree" "the stop names the interrogate node"
assert_not_contains "$(git -C "$DRIVER_REPO" worktree list)" "/interrogate/" "the copy is removed even when the run stops"
pass "AC5: changing the main working tree from interrogate stops the run and still removes the copies"

# AC6: 스키마가 틀린 출력은 user_decision, 한도(max_interrogations 2) 회차에도 재현되는 finding이 남으면 user_decision.
FAKE_INTERROGATE=bad
iq_repo iq_bad always
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a malformed interrogate output goes to a person"
assert_eq "interrogate->user_decision" "$(run_state '.history | last | .from + "->" + .to')" "through the interrogate escalation edge"
assert_contains "$(run_state '.findings | join(";")')" "does not match the schema" "the reason names the schema"
FAKE_INTERROGATE=always
iq_repo iq_limit always
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$DRIVER_RC:$(run_state .status):$(run_state .interrogate.rounds)" "verified findings in the last allowed round go to a person"
assert_contains "$(transitions)" "review->interrogate interrogate->repair repair->review review->interrogate interrogate->user_decision" "one repair round, then the limit"
assert_contains "$(run_state '.findings | join(";")')" "always reproduces" "the remaining verified finding is reported"
pass "AC6: a malformed output and the round limit go to user_decision"

# AC6: interrogate는 런마다 최대 max_interrogations번이다 — 한도를 쓴 뒤 원격 CI 실패를 수리한 리뷰는 interrogate 없이 publish로 간다.
FAKE_INTERROGATE=verified
iq_repo ci_fail_once always
driver start --runtime codex --request "add feature"
assert_eq "0:done:2" "$DRIVER_RC:$(run_state .status):$(run_state .interrogate.rounds)" "the run is done after two interrogate rounds"
assert_contains "$(transitions)" "interrogate->publish publish->remote_ci remote_ci->repair repair->review review->publish" "after the limit the review goes straight to publish"
assert_contains "$(<"$(run_dir)/progress.log")" "interrogate already ran limits.max_interrogations (2) rounds" "the skipped round is logged"
pass "AC6: interrogate runs at most max_interrogations times in a run"

# AC7: bug-fix 그래프에서 재현된 finding은 repair -> verify -> review로 이어진다.
FAKE_BRIEF_EXTRA="$RISKY" FAKE_INTERROGATE=verified
iq_repo iq_bug risky
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the bug-fix run is done after the repair"
assert_contains "$(transitions)" "review->interrogate interrogate->repair repair->verify verify->review review->interrogate interrogate->publish" "bug-fix: interrogate -> repair -> verify -> review"
pass "AC7: bug-fix verified findings go through repair, verify, and review"

# AC8: 화면 시나리오가 있으면 ui_review가 검증한 뒤 interrogate를 거쳐 publish로 간다.
FAKE_BRIEF_EXTRA='{"interrogate":{"enabled":true,"reason":"runner"},"ui_scenarios":["심사자: 목록 진입 -> 반려 -> 반려됨 확인 (데스크톱, 라이트)"]}' FAKE_INTERROGATE=none
iq_repo iq_ui risky
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the screen run is done"
assert_contains "$(transitions)" "review->ui_review ui_review->interrogate interrogate->publish" "review -> ui_review -> interrogate -> publish"
pass "AC8: with UI scenarios, interrogate runs after ui_review"
FAKE_BRIEF_EXTRA="" FAKE_INTERROGATE=""

# AC9: 러너 파일 경로를 기준으로 주면 두 쪽 결과를 모두 채우고, 풀 수 없는 ref는 77이다.
BASE_RC="" HEAD_RC="" BASE_TRANSITIONS="" HEAD_TRANSITIONS=""
driver_side_by_side "$DRIVER" iq_off_scenario
assert_eq "0:0" "$BASE_RC:$HEAD_RC" "both runners finished"
assert_eq "$OFF_EXPECTED" "$BASE_TRANSITIONS" "the base side is filled"
assert_eq "$OFF_EXPECTED" "$HEAD_TRANSITIONS" "the head side is filled"
assert_contains "$BASE_OUT" "done" "the base output is kept"
SBS_RC=0
driver_side_by_side "no-such-ref-969" iq_off_scenario 2>"$TEST_TMP/sbs-bad.err" || SBS_RC=$?
assert_eq "77" "$SBS_RC" "an unknown base ref returns 77"
assert_contains "$(<"$TEST_TMP/sbs-bad.err")" "no-such-ref-969" "the reason names the ref"
pass "AC9: driver_side_by_side fills both sides and returns 77 for a base it cannot resolve"

# AC10(#1113): behavior_checks만 있으면 behavior_review가 검증한 뒤 interrogate를 거쳐 publish로 간다.
# behavior_review 노드는 플러그인 scripts/behavior-probe.sh를 쓴다. 테스트는 이 저장소를 플러그인 위치로 준다.
export HM_PLUGIN_ROOT="$ROOT"
# 가짜 CLI의 behavior_* Brief에는 개인 승인 auto가 요구하는 필드가 없어 위험 표시와 함께 덮는다.
FAKE_BRIEF_EXTRA='{"interrogate":{"enabled":true,"reason":"changes the runner"},"acceptance_map":[{"criterion":"add feature","covered_by":"feature.txt exists (checks)","out_of_scope_reason":""}],"decisions":[],"needs_human":[]}'
FAKE_INTERROGATE=none
iq_repo behavior_ok risky
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the behavior run is done"
assert_contains "$(transitions)" "review->behavior_review behavior_review->interrogate interrogate->publish" "review -> behavior_review -> interrogate -> publish"
assert_not_contains "$(transitions)" "behavior_review->publish" "behavior_review does not skip interrogate"
assert_not_contains "$(transitions)" "behavior_review->ui_review" "no UI scenarios, so no ui_review"
pass "AC10: with behavior checks only, interrogate runs after behavior_review"

# AC11(#1113): behavior·ui·interrogate가 모두 켜지면 interrogate는 ui_review 뒤에서 정확히 한 번 돈다.
iq_repo behavior_ui risky
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the behavior and screen run is done"
assert_contains "$(transitions)" "behavior_review->ui_review ui_review->interrogate interrogate->publish" "behavior_review -> ui_review -> interrogate -> publish"
assert_not_contains "$(transitions)" "behavior_review->interrogate" "interrogate does not run before ui_review"
assert_eq "1" "$(run_state '[.history[] | select(.to=="interrogate")] | length')" "interrogate runs once"
pass "AC11: with behavior and UI checks, interrogate runs once after ui_review"
FAKE_BRIEF_EXTRA="" FAKE_INTERROGATE=""

finish_tests
