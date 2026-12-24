#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 수리 한도로 user_decision에 멈춘 feature 런을 revise로 Brief부터 이어 간다(#1301)
# 실행: bash tests/run.sh workflow-feature-revise-limit
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

RL_FAIL="printf 'src/app.ts: error broken check\\n' >&2; false"
RL_EDGE="user_decision --brief_revised--> brief"
rl_result() { printf '%s:%s:%s' "$DRIVER_RC" "$(run_state .status)" "$(run_state .attempts)"; }
rl_auto() { new_driver_repo "$1"; printf 'HM_APPROVAL=auto\n' >"$DRIVER_TMP/data/config"; }
rl_graph() { # jq-filter → 저장소 그래프를 고쳐 커밋한다
  mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
  jq "$1" "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
  git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -qm graph
}
# 가짜 대화의 "승인"은 시각이 미래라, 새 Brief가 다시 승인을 기다리는지 보려면 지우고 revise한다.
rl_forget_approval() { rm -f "$DRIVER_TMP/claude/projects/p/$FAKE_SCENARIO.jsonl"; }
rl_refused() { # 설명 → 방금 멈춘 런이 revise를 2로 거부하고 state.json이 그대로인지 본다
  cp "$(run_dir)/state.json" "$TEST_TMP/state-before.json"
  driver revise --feedback "검사 명령을 고쳐 달라"
  assert_eq "2" "$DRIVER_RC" "$1: revise is refused ($DRIVER_OUT)"
  cmp -s "$TEST_TMP/state-before.json" "$(run_dir)/state.json" || fail "$1: a refused revise leaves the state unchanged"
}

# A1·A2. 같은 실패 반복으로 멈춘 런: revise가 피드백으로 Brief를 다시 쓰고, 다시 승인하면 같은 런이 지금 작업 트리에서 done까지 간다.
FAKE_CHECK="$RL_FAIL" start_and_approve rl_repeat
assert_eq "20:user_decision:2" "$(rl_result)" "a check that keeps failing stops the run ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "revise --feedback" "the stop says the run can go on with revise"
RL_RUN_ID="$(run_state .run_id)"
rl_forget_approval
FAKE_CHECK="$RL_FAIL" FAKE_CHECK_REWRITE=true driver revise --feedback "검사 명령이 틀렸다"
assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "revise rebuilds the brief and waits for approval again ($DRIVER_OUT)"
assert_contains "$(brief_history)" "$RL_EDGE" "revise follows the user_decision -> brief edge"
assert_contains "$(<"$FAKE_LOG.revise")" "검사 명령이 틀렸다" "the new brief gets the feedback"
assert_contains "$(<"$FAKE_LOG.revise")" "Changes already made in this run" "the new brief is told about the changes already made"
assert_eq '["true"]:null' "$(run_state '"\(.checks | tojson):\(.approval)"')" "the new check waits for approval; the earlier approval no longer holds"
assert_eq '[]:false:null:[]::0:null:null' \
  "$(run_state '[(.findings | tojson), .needs_user_decision, .repair_stall, (.repair_checks | tojson), .repair_failure_signature, .repair_failure_streak, .checks_verified_attempt, .check_command_error] | map(tostring) | join(":")')" \
  "revise clears the repair record of the stop"
assert_eq "null:null" "$(run_state '"\(.message):\(.finished_at)"')" "the old result does not stay on a waiting run"
assert_eq "2:2" "$(run_state '"\(.attempts):\(.repair_base)"')" "attempts stay cumulative and the budget restarts from here"
say_in_claude "승인"
FAKE_CHECK="$RL_FAIL" driver resume
assert_eq "0:done:2" "$(rl_result)" "after the approval the same run ends done ($DRIVER_OUT)"
assert_eq "$RL_RUN_ID:null" "$(run_state '"\(.run_id):\(.abandoned)"')" "the run was not abandoned or replaced"
assert_eq "1" "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | wc -l | tr -d ' ')" "no second run was started"
pass "a run stopped at the repair limit goes on after revise and a new approval (#1301)"

# A3. 최대 수리 한도로 멈춘 런: 승인 뒤 finding이 나와도 바로 멈추지 않고 한도만큼 다시 수리한다. 첫 한도 때의 리뷰 출력은 남는다.
# 한도를 2로 줄여 시간을 아끼고, auto라 revise 한 번으로 다음 멈춤까지 간다.
rl_auto review_blocks
rl_graph '.limits.max_repair_attempts = 2'
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$(rl_result)" "blocking findings stop at the repair limit ($DRIVER_OUT)"
jq '.summary = "first limit"' "$(run_dir)/review-2.out" >"$TEST_TMP/review-2.out" && cp "$TEST_TMP/review-2.out" "$(run_dir)/review-2.out"
driver revise --feedback "빈 입력은 범위 밖이다"
assert_eq "20:user_decision:4" "$(rl_result)" "after revise the run repairs again up to the limit, then stops ($DRIVER_OUT)"
assert_eq "6" "$(grep -c '^review workspace-write' "$FAKE_LOG")" "the new brief is reviewed before its repairs, and every repair is re-reviewed"
assert_eq "first limit" "$(jq -r .summary "$(run_dir)/review-2.revised-1.out")" "the review output of the first limit is kept"
driver revise --feedback "한 번 더"
assert_eq "20:user_decision:6" "$(rl_result)" "a second revise gives the same budget again ($DRIVER_OUT)"
assert_file "$(run_dir)/review-4.revised-1.out"
pass "revise restarts the repair budget and keeps the earlier review record (#1301)"

# A4. 검사를 고치지 않은 Brief를 승인하면 같은 실패가 다시 수리 2회를 쓰고 멈춘다.
rl_auto rl_same_check
FAKE_CHECK="$RL_FAIL" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$(rl_result)" "the first repeat limit ($DRIVER_OUT)"
FAKE_CHECK="$RL_FAIL" driver revise --feedback "그대로 다시"
assert_eq "20:user_decision:4" "$(rl_result)" "an unfixed check uses two more repairs before it stops ($DRIVER_OUT)"
pass "an unfixed check stops again at the repeat limit after revise (#1301)"

# A5. auto: 정책 승인을 다시 거쳐 revise 한 번으로 done까지 간다.
rl_auto rl_auto_done
FAKE_CHECK="$RL_FAIL" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$(rl_result)" "auto stops at the same limit ($DRIVER_OUT)"
FAKE_CHECK="$RL_FAIL" FAKE_CHECK_REWRITE=true driver revise --feedback "검사 명령을 고쳐 달라"
assert_eq "0:done:2" "$(rl_result)" "auto goes from revise to done ($DRIVER_OUT)"
assert_eq "2" "$(run_state '[.history[] | select(.outcome == "auto_approved_by_policy")] | length')" "the new brief gets its own policy approval"
pass "revise at the repair limit goes through the auto approval again (#1301)"

# A6. repair가 넘기지 않은 user_decision은 받지 않는다.
start_and_approve behavior_unverified
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "unverified behavior stops the run ($DRIVER_OUT)"
[[ "$(run_state .message)" != *"revise --feedback"* ]] || fail "a stop revise does not take must not offer revise: $(run_state .message)"
rl_refused "a stop from behavior_review"
assert_contains "$DRIVER_OUT" "only when repair handed the run to a person" "the refusal says which user_decision takes revise"
pass "a user_decision that repair did not hand over refuses revise (#1301)"

# A7. 새 엣지가 없는 저장소 그래프(동기화 전)는 지금처럼 거부하고, 안내도 하지 않는다.
rl_auto rl_old_graph
rl_graph 'del(.transitions[] | select(.from == "user_decision"))'
FAKE_CHECK="$RL_FAIL" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$(rl_result)" "the old graph stops at the same limit ($DRIVER_OUT)"
[[ "$(run_state .message)" != *"revise --feedback"* ]] || fail "a graph without the edge must not offer revise: $(run_state .message)"
rl_refused "a graph without the edge"
pass "a graph without the user_decision -> brief edge refuses revise (#1301)"

# A8. 명령 재작성 한도로 멈춘 런도 받는다. 남은 명령 오류 기록이 다음 repair를 Brief로 돌려보내지 않는다.
RL_TOOL="$DRIVER_TMP/check-paths.sh"
printf '%s\n' '#!/usr/bin/env bash' 'if (($# == 0)); then printf "usage: check-paths.sh --all\n" >&2; exit 2; fi' >"$RL_TOOL"
rl_auto rl_command
FAKE_CHECK="bash $RL_TOOL" FAKE_EXTRA_CHECK="grep -q fixed feature.txt" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:0" "$(rl_result)" "a command that stays wrong stops at the rewrite limit ($DRIVER_OUT)"
RL_REWRITES="$(brief_history | tr ';' '\n' | grep -c check_command_error)"
FAKE_CHECK="bash $RL_TOOL" FAKE_CHECK_REWRITE="bash $RL_TOOL --all" FAKE_EXTRA_CHECK="grep -q fixed feature.txt" driver revise --feedback "--all을 붙인다"
assert_eq "0:done:1" "$(rl_result)" "the fixed command leaves only the real failure to repair ($DRIVER_OUT)"
assert_eq "$RL_REWRITES" "$(brief_history | tr ';' '\n' | grep -c check_command_error)" "the old command error does not send the run back again"
assert_contains "$(<"$(jq -r '.[0].log' "$(run_dir)/review-0.revised-1.checks.json")")" "usage: check-paths.sh" "the check record of the stop is kept with its log"
pass "a run stopped at the command rewrite limit goes on after revise (#1301)"

finish_tests
