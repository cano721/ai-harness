#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — plan 워크플로(기획 흐름: 두 사람 게이트·커밋 없음·role/skill 프롬프트) (#766)
# 러너: templates/workflow-driver/workflow-driver.sh, 그래프: templates/product-plan/references/product-plan-graph.json
# 실행: bash tests/run.sh workflow-plan
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

PLAN_GRAPH="$ROOT/templates/product-plan/references/product-plan-graph.json"
plan_repo() { # scenario [HM_APPROVAL] — kind product 저장소에 그래프를 둔다
  new_driver_repo "$1"
  mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
  cp "$PLAN_GRAPH" "$DRIVER_REPO/.ai-harness/workflows/product-plan-graph.json"
  jq -n --arg id "$(basename "$DRIVER_REPO")" '{project_id:$id, level:"standard", git_policy:"pr-only", kind:"product", product:{policy_glob:"policies/**/*.md"}}' \
    >"$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m manifest
  if [[ -n "${2:-}" ]]; then printf 'HM_APPROVAL=%s\n' "$2" >"$DRIVER_TMP/data/config"; else : >"$DRIVER_TMP/data/config"; fi
}
plan_history() { run_state '[.history[] | .to] | join(">")'; }
commit_count() { git -C "$DRIVER_REPO" rev-list --count HEAD; }

# 요청 → 리서치 → PRD 뒤 PRD 확정 게이트에서 멈춘다. 대기 게이트와 산출물 경로가 status에 보인다.
plan_repo plan_ok
COMMITS_BEFORE="$(commit_count)"
driver start --workflow plan --runtime codex --request "checkout coupon"
assert_eq "10:prd_approval:waiting_approval" "$DRIVER_RC:$(run_state .node):$(run_state .status)" "plan stops at prd_approval"
assert_eq "research>prd>prd_approval" "$(plan_history)" "intake, research, prd run before the gate"
assert_eq "false" "$(run_state .policy.commits)" "plan never commits"
assert_contains "$(<"$FAKE_LOG")" "research read-only" "research is a read-only session"
assert_contains "$(<"$FAKE_LOG")" "prd workspace-write" "prd writes"
driver status
assert_contains "$DRIVER_OUT" "node prd_approval" "status names the waiting gate"
assert_contains "$DRIVER_OUT" "prd/checkout-coupon.md" "status shows the artifact path at the gate"
assert_contains "$(<"$FAKE_LOG.research.prompt")" "explorer" "research runs as the explorer role"
assert_contains "$(<"$FAKE_LOG.research.prompt")" "저장 위치 결정 순서" "node prompts carry the AGENTS.md storage rules"
assert_contains "$(<"$FAKE_LOG.research.prompt")" ".ai-harness/workflows/product-plan.md" "node prompts read the plan workflow body"
pass "plan runs intake, research, prd and waits for a person at prd_approval"

# 승인 → 프로토타입 → 정책 반영 뒤 정책 확정 게이트에서 다시 멈춘다. 페르소나 검증은 요청하지 않아 건너뛴다.
driver_tty_approve
assert_eq "10:policy_approval" "$DRIVER_RC:$(run_state .node)" "plan stops again at policy_approval"
assert_eq "research>prd>prd_approval>prototype>policy_apply>policy_approval" "$(plan_history)" "persona_review is skipped when not requested"
assert_contains "$(run_state '[.history[] | .outcome] | join(",")')" "persona_review_skipped" "the skip edge is persona_review_skipped"
assert_contains "$(<"$FAKE_LOG.policy_apply.prompt")" "Use the policy-sync skill" "policy_apply uses the policy-sync skill (#798)"
[[ "$(<"$FAKE_LOG.policy_apply.prompt")" != *"policy-sync role"* ]] || fail "a skill-only node is not read as a role (#798)"
driver status
assert_contains "$DRIVER_OUT" "policies/checkout.md" "policy gate shows the changed policy file"
pass "approval at prd_approval runs prototype and policy_apply, then waits at policy_approval"

# 승인 → 스토리 → done. 실행 동안 커밋은 하나도 생기지 않고, done이 바뀐 파일을 보인다.
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "plan reaches done"
assert_eq "research>prd>prd_approval>prototype>policy_apply>policy_approval>story>done" "$(plan_history)" "story runs after policy_approval"
assert_contains "$(<"$FAKE_LOG.story.prompt")" "Use the dev-request skill" "story uses the dev-request skill"
assert_eq "$COMMITS_BEFORE" "$(commit_count)" "the plan run makes no commit"
assert_contains "$DRIVER_OUT" "stories/checkout-coupon.md" "done lists the changed files"
assert_contains "$(run_state '.plan.changed_files | join(",")')" "policies/checkout.md" "state keeps the changed files"
pass "plan finishes after policy_approval with no commit and lists the changed files"

# HM_APPROVAL=auto여도 두 사람 게이트는 멈춘다.
plan_repo plan_auto auto
driver start --workflow product-plan --runtime codex --request "checkout coupon"
assert_eq "10:prd_approval:auto" "$DRIVER_RC:$(run_state .node):$(run_state .policy.approval)" "auto approval still stops at prd_approval"
assert_eq "plan" "$(run_state .workflow)" "product-plan is an alias of plan"
pass "the plan gates stop whatever the approval mode"

# 게이트에서 거절하면 피드백을 가지고 초안 노드(prd)로 돌아가 다시 게이트에서 멈춘다.
driver revise --feedback "대상을 회원으로 좁혀라"
assert_eq "10:prd_approval" "$DRIVER_RC:$(run_state .node)" "revise returns to prd and stops at the gate again"
assert_contains "$(plan_history)" "prd_approval>prd>prd_approval" "revise follows prd_revised"
assert_contains "$(<"$FAKE_LOG.prd.prompt")" "대상을 회원으로 좁혀라" "prd receives the feedback"
pass "revise at a plan gate returns to the draft node"

# 요청이 페르소나 검증을 원하면 reviewer 역할로 persona_review를 지난다.
plan_repo plan_persona
driver start --workflow plan --runtime codex --request "checkout coupon, persona review"
driver_tty_approve
assert_contains "$(plan_history)" "prototype>persona_review>policy_apply" "persona_review runs when requested"
assert_contains "$(<"$FAKE_LOG.persona_review.prompt")" "reviewer" "persona_review runs as the reviewer role"
assert_contains "$(<"$FAKE_LOG")" "persona_review read-only" "persona_review is read-only"
pass "persona_review runs as the reviewer when the request asks for it"

# 요청이 모자라면 사람에게 묻고 끝난다.
plan_repo plan_unclear
driver start --workflow plan --runtime codex --request "coupon"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .node)" "an unclear request goes to user_decision"
pass "an unclear plan request goes to a person"

# #798: manifest product.node_skills가 policy_apply·story 노드의 skill을 덮어쓴다(role은 그대로). 한 키만 주면 그 노드만 바뀐다.
plan_node_skills() { # json — product.node_skills를 manifest에 넣고 커밋한다
  jq --argjson s "$1" '.product.node_skills = $s' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_TMP/harness.json"
  mv "$DRIVER_TMP/harness.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -q -am node-skills
}
plan_to_done() { # 두 게이트를 승인해 done까지 간다
  driver start --workflow plan --runtime codex --request "checkout coupon"
  driver_tty_approve
  driver_tty_approve
  assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "plan reaches done with node_skills"
}
plan_repo plan_node_skills
plan_node_skills '{"policy_apply":"acme-policy-apply","story":"acme-story"}'
plan_to_done
POLICY_PROMPT="$(<"$FAKE_LOG.policy_apply.prompt")" STORY_PROMPT="$(<"$FAKE_LOG.story.prompt")"
assert_contains "$POLICY_PROMPT" "Use the acme-policy-apply skill" "policy_apply uses the manifest skill"
[[ "$POLICY_PROMPT" != *"policy-sync"* ]] || fail "policy_apply prompt still names the default policy-sync skill"
assert_contains "$STORY_PROMPT" "Use the acme-story skill" "story uses the manifest skill"
[[ "$STORY_PROMPT" != *"dev-request"* ]] || fail "story prompt still names the default dev-request skill"
assert_contains "$(<"$FAKE_LOG.research.prompt")" "explorer" "research keeps the explorer role"
pass "manifest product.node_skills overrides the policy_apply and story skills (#798)"

plan_repo plan_node_skills_one
plan_node_skills '{"policy_apply":"acme-policy-apply"}'
plan_to_done
assert_contains "$(<"$FAKE_LOG.policy_apply.prompt")" "Use the acme-policy-apply skill" "policy_apply alone is overridden"
assert_contains "$(<"$FAKE_LOG.story.prompt")" "Use the dev-request skill" "story keeps the default when not overridden"
pass "a single node_skills key overrides only that node (#798)"

plan_repo plan_node_skills_bad
plan_node_skills '{"policy_apply":"","story":3,"research":"acme-research"}'
plan_to_done
assert_contains "$(<"$FAKE_LOG.policy_apply.prompt")" "Use the policy-sync skill" "an empty override falls back to the graph"
assert_contains "$(<"$FAKE_LOG.story.prompt")" "Use the dev-request skill" "a non-string override falls back to the graph"
assert_contains "$(<"$FAKE_LOG.research.prompt")" "explorer" "unknown node keys are ignored"
pass "malformed node_skills fall back to the graph defaults without failing the run (#798)"

# #1294: "<skill> <arguments>" 값은 첫 단어가 스킬, 나머지가 인자로 프롬프트에 들어간다.
plan_repo plan_node_skills_args
plan_node_skills '{"story":"issue  story-sync"}'
plan_to_done
STORY_PROMPT="$(<"$FAKE_LOG.story.prompt")"
assert_contains "$STORY_PROMPT" 'Use the issue skill with the arguments "story-sync" for this step.' "story names the skill and its arguments"
[[ "$STORY_PROMPT" != *"Use the issue  story-sync skill"* ]] || fail "story prompt reads the whole value as one skill name"
assert_contains "$(<"$FAKE_LOG.policy_apply.prompt")" "Use the policy-sync skill for this step." "a node without an override keeps the single-word form"
pass "a node_skills value with arguments names the skill and passes the arguments (#1294)"

# 모르는 워크플로는 여전히 사용법 오류다.
driver start --workflow unknown --runtime codex --request "x"
assert_eq "2" "$DRIVER_RC" "unknown workflow exits 2"
pass "an unknown workflow is still a usage error"

finish_tests
