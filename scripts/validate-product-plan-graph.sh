#!/usr/bin/env bash
# product-plan 그래프 계약 검사(#766). 기획 흐름은 요청 → 리서치 → PRD → (사람 확정) → 프로토타입 → (선택) 페르소나 검증 →
# 정책 반영 → (사람 확정) → 스토리로 간다. 사람 게이트는 PRD 확정·정책 반영 두 곳뿐이고, 게이트에는 그 초안을 쓴 노드만 들어온다.
set -euo pipefail

graph_path="${1:-}"
[[ -n "$graph_path" && -f "$graph_path" ]] || {
  printf 'usage: %s <product-plan-graph.json>\n' "$0" >&2
  exit 2
}

invalid() {
  printf 'invalid product-plan graph: %s\n' "$1" >&2
  exit 1
}

jq -e '
  . as $g
  | .version == 1
  and .name == "product-plan"
  and .entry == "intake"
  and (.terminals | index("done"))
  and (.terminals | index("user_decision"))
  and (["intake", "research", "prd", "prd_approval", "prototype", "persona_review", "policy_apply", "policy_approval", "story", "done", "user_decision"]
       | all(.[]; . as $n | $g.nodes | has($n)))
  and ([.nodes | keys[] | select(IN("deliver", "repair", "publish", "remote_ci", "merge", "sync_base"))] | length == 0)
' "$graph_path" >/dev/null || invalid "node set (intake, research, prd, prd_approval, prototype, persona_review, policy_apply, policy_approval, story, done, user_decision; no publish or merge nodes)"

# 사람 게이트는 정확히 두 곳이다(user_decision은 종착이라 세지 않는다).
jq -e '
  ([.nodes | to_entries[] | select(.value.actor == "human" and .key != "user_decision") | .key] | sort == ["policy_approval", "prd_approval"])
  and .nodes.prd_approval.write == false and .nodes.policy_approval.write == false
' "$graph_path" >/dev/null || invalid "human gates must be exactly prd_approval and policy_approval, both read-only"

# 게이트 앞에는 초안을 쓴 노드 하나뿐이다: 첫 게이트 전에 쓰는 노드는 prd뿐이고, 게이트로 들어오는 전이는 초안 노드에서만 온다.
jq -e '
  .nodes.intake.write == false and .nodes.research.write == false
  and ([.transitions[] | select(.to == "prd_approval") | .from] | unique == ["prd"])
  and ([.transitions[] | select(.to == "policy_approval") | .from] | unique == ["policy_apply"])
' "$graph_path" >/dev/null || invalid "a write node sits before a human gate (only prd feeds prd_approval and only policy_apply feeds policy_approval; intake and research are read-only)"

jq -e '
  .nodes.research.role == "explorer"
  and .nodes.persona_review.role == "reviewer"
  and .nodes.persona_review.write == false
  and .nodes.policy_apply.skill == "policy-code-check"
  and .nodes.story.skill == "dev-request"
' "$graph_path" >/dev/null || invalid "role/skill mapping (research=explorer, persona_review=reviewer, policy_apply=policy-code-check, story=dev-request)"

has_transition() {
  local from="$1" to="$2" when="${3:-}"
  if [[ -n "$when" ]]; then
    jq -e --arg from "$from" --arg to "$to" --arg when "$when" '.transitions[] | select(.from == $from and .to == $to and .when == $when)' "$graph_path" >/dev/null
  else
    jq -e --arg from "$from" --arg to "$to" '.transitions[] | select(.from == $from and .to == $to)' "$graph_path" >/dev/null
  fi || invalid "missing transition $from -> $to${when:+ ($when)}"
}

has_transition intake research
has_transition research prd
has_transition prd prd_approval
has_transition prd_approval prototype user_explicitly_approved
has_transition prototype persona_review
has_transition prototype policy_apply persona_review_skipped
has_transition persona_review policy_apply
has_transition policy_apply policy_approval
has_transition policy_approval story user_explicitly_approved
has_transition story "done"

# 게이트를 건너뛰는 전이가 없어야 한다: prototype은 PRD 확정 뒤에만, story는 정책 확정 뒤에만 닿는다.
jq -e '
  ([.transitions[] | select(.to == "prototype") | .from] | unique == ["prd_approval"])
  and ([.transitions[] | select(.to == "story") | .from] | unique == ["policy_approval"])
' "$graph_path" >/dev/null || invalid "a human gate is skipped"

# done은 entry에서 닿아야 한다.
jq -e '
  . as $g
  | {seen: [$g.entry], frontier: [$g.entry]}
  | until((.frontier | length) == 0;
      .seen as $s | .frontier as $fr
      | ([$g.transitions[] | select(.from as $f | $fr | index($f)) | .to] | unique | map(select(. as $t | $s | index($t) | not))) as $next
      | {seen: ($s + $next), frontier: $next})
  | .seen | index("done") != null
' "$graph_path" >/dev/null || invalid "done is not reachable from intake"

printf 'product-plan graph is valid\n'
