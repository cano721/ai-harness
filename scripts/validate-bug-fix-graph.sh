#!/usr/bin/env bash
set -euo pipefail

graph_path="${1:-}"
[[ -n "$graph_path" && -f "$graph_path" ]] || {
  printf 'usage: %s <bug-fix-graph.json>\n' "$0" >&2
  exit 2
}

jq -e '
  . as $graph
  | .version == 1
  and .name == "bug-fix"
  and .entry == "triage"
  and (.terminals | index("done"))
  and (.terminals | index("user_decision"))
  and (["triage", "reproduce", "brief", "approval", "regression", "fix", "verify", "review", "repair", "publish", "remote_ci", "done", "user_decision"] | all(.[]; . as $node | $graph.nodes | has($node)))
' "$graph_path" >/dev/null || {
  printf 'invalid bug-fix graph nodes\n' >&2
  exit 1
}

has_transition() {
  local from="$1" to="$2" when="${3:-}"
  if [[ -n "$when" ]]; then
    jq -e --arg from "$from" --arg to "$to" --arg when "$when" '.transitions[] | select(.from == $from and .to == $to and .when == $when)' "$graph_path" >/dev/null
  else
    jq -e --arg from "$from" --arg to "$to" '.transitions[] | select(.from == $from and .to == $to)' "$graph_path" >/dev/null
  fi
}

has_transition triage reproduce
has_transition reproduce brief reproduced_or_evidence_sufficient
has_transition reproduce user_decision cannot_reproduce_and_no_observation_plan
# 재현을 건너뛰는 전이는 조사 보고(/investigate)를 받았을 때만 있다. 옛 그래프에는 없어도 된다.
jq -e '[.transitions[] | select(.from == "triage" and .to != "reproduce")] | all(.to == "brief" and .when == "investigation_report_provided")' "$graph_path" >/dev/null || {
  printf 'triage may skip reproduce only with an investigation report\n' >&2
  exit 1
}
has_transition brief approval
has_transition approval regression user_explicitly_approved
has_transition approval regression auto_approved_by_policy
has_transition approval user_decision brief_coverage_incomplete
has_transition regression fix
has_transition fix verify
has_transition verify review required_checks_pass
# 검증 실패 엣지는 선택이다(없으면 러너가 사람에게 넘긴다). 있으면 repair로만 간다.
jq -e '[.transitions[] | select(.from == "verify" and .when == "required_checks_fail")] | all(.to == "repair")' "$graph_path" >/dev/null || {
  printf 'verify failure must go to repair\n' >&2
  exit 1
}
has_transition review publish no_blocking_findings
has_transition review repair blocking_findings
has_transition repair verify
has_transition repair user_decision repair_limit_reached_or_product_or_environment_decision
has_transition publish remote_ci published_or_not_required
has_transition publish user_decision publish_failed
has_transition remote_ci "done" remote_ci_passed_or_not_required
has_transition remote_ci repair remote_ci_failed
has_transition remote_ci user_decision remote_ci_unverified
# ui_review는 선택 노드다. 있으면 실제 화면 검증을 건너뛰는 경로가 없어야 한다.
if jq -e '.nodes | has("ui_review")' "$graph_path" >/dev/null; then
  has_transition review ui_review no_blocking_findings_ui_affected
  has_transition ui_review publish ui_verified
  has_transition ui_review repair ui_issues
  has_transition ui_review user_decision ui_unverified
  jq -e '.nodes.ui_review.write == false and .nodes.ui_review.browser == true and (.invariants | any(test("ui_review")))
    and ([.transitions[] | select(.from == "ui_review" and .to != "repair" and .to != "user_decision")]
      | all((.when == "ui_verified" and .to == "publish") or (.when == "ui_verified_interrogate" and .to == "interrogate")))
    and ([.transitions[] | select(.from == "ui_review") | .when] | length == (unique | length))' "$graph_path" >/dev/null || {
    printf 'invalid ui_review node\n' >&2
    exit 1
  }
fi

# behavior_review는 선택 노드다(#974). 있으면 화면 밖 동작 검증을 건너뛰는 경로가 없어야 한다: 읽기 노드이고, publish로 가는 출구는 behavior_verified 하나다.
if jq -e '(.nodes | has("behavior_review")) or any(.transitions[]; .from == "behavior_review" or .to == "behavior_review")' "$graph_path" >/dev/null; then
  has_transition review behavior_review no_blocking_findings_behavior_affected
  has_transition behavior_review publish behavior_verified
  # 화면 검증 노드가 있는 그래프면 둘 다 필요한 변경이 behavior_review → ui_review 순서로 간다.
  if jq -e '.nodes | has("ui_review")' "$graph_path" >/dev/null; then has_transition behavior_review ui_review behavior_verified_ui_affected; fi
  has_transition behavior_review repair behavior_issues
  has_transition behavior_review user_decision behavior_unverified
  jq -e '.nodes.behavior_review.write == false and (.invariants | any(test("behavior_review")))
    and ([.transitions[] | select(.from == "behavior_review" and .to == "publish") | .when] == ["behavior_verified"])
    and ([.transitions[] | select(.from == "behavior_review") | .to] | unique | . - ["interrogate"] | . == ["publish", "repair", "ui_review", "user_decision"] or . == ["publish", "repair", "user_decision"])
    and ([.transitions[] | select(.from == "behavior_review") | .when] | length == (unique | length))' "$graph_path" >/dev/null || {
    printf 'invalid behavior_review node\n' >&2
    exit 1
  }
fi

# interrogate는 선택 노드다(#969). 있으면 review·behavior_review·ui_review 통과 뒤에만 닿는 읽기 노드이고 publish·repair·user_decision으로만 나간다.
# 없는 예전 그래프는 그대로 받는다.
if jq -e '(.nodes | has("interrogate")) or any(.transitions[]; .from == "interrogate" or .to == "interrogate")' "$graph_path" >/dev/null; then
  has_transition review interrogate no_blocking_findings_interrogate
  has_transition interrogate publish no_verified_findings
  has_transition interrogate repair verified_findings
  has_transition interrogate user_decision interrogate_unverified_or_limit_reached
  # behavior_review·ui_review가 있으면 interrogate로 가는 전이도 있어야 한다 — 빠지면 러너가 조용히 interrogate를 건너뛴다(#1113).
  for iq_from in behavior_review:behavior_verified_interrogate ui_review:ui_verified_interrogate; do
    jq -e --arg n "${iq_from%%:*}" '.nodes | has($n)' "$graph_path" >/dev/null || continue
    has_transition "${iq_from%%:*}" interrogate "${iq_from#*:}" || {
      printf 'invalid interrogate node: %s must lead to interrogate when %s\n' "${iq_from%%:*}" "${iq_from#*:}" >&2
      exit 1
    }
  done
  jq -e '.nodes.interrogate.write == false
    and (.invariants | any(test("interrogate")))
    and ([.transitions[] | select(.to == "interrogate") | .from] | unique | . - ["review", "ui_review", "behavior_review"] | length == 0)
    and ([.transitions[] | select(.from == "interrogate") | .to] | unique == ["publish", "repair", "user_decision"])' "$graph_path" >/dev/null || {
    printf 'invalid interrogate node: write must be false, only review, behavior_review, and ui_review lead to it, it leads only to publish, repair, and user_decision, and an invariant must name it\n' >&2
    exit 1
  }
fi

# merge는 선택 노드다(개인 자동화 단계 merge·deploy). 있으면 원격 CI 통과 뒤에만 닿고, 병합 후 검증을 건너뛰는 경로가 없어야 한다.
if jq -e '.nodes | has("merge")' "$graph_path" >/dev/null; then
  has_transition remote_ci merge remote_ci_passed_and_merge_policy
  has_transition merge post_merge_verify merged
  has_transition merge user_decision merge_blocked
  has_transition post_merge_verify "done" post_merge_verified
  has_transition post_merge_verify user_decision post_merge_failed_or_unverified
  jq -e '.nodes.merge.write == false and .nodes.post_merge_verify.write == false
    and (.invariants | any(startswith("Only the merge node merges")))
    and ([.transitions[] | select(.to == "merge") | .from] == ["remote_ci"])
    and ([.transitions[] | select(.from == "merge") | .to] | unique | . == ["post_merge_verify", "user_decision"] or . == ["post_merge_verify", "sync_base", "user_decision"])
    and ([.transitions[] | select(.to == "post_merge_verify") | .from] == ["merge"])' "$graph_path" >/dev/null || {
    printf 'invalid merge node\n' >&2
    exit 1
  }
fi

# sync_base는 선택 노드다(#508). 있으면 merge가 충돌로만 막혔을 때, remote_ci 도중 바깥 base 병합 커밋을 받을 때,
# base 충돌로 원격 CI가 시작되지 않았을 때(선택 전이 base_conflict_ci_not_started, #1367)만 닿는 쓰기 노드이고,
# 다시 remote_ci(→ merge)를 거치거나 사람에게만 간다 — 병합·완료로 곧장 가는 길이 없다.
# 끝난 런은 바깥 병합 게이트가 base 충돌을 보고했을 때 sync-base 명령으로만 다시 연다(#1151): done → sync_base는 gate_base_conflict 하나뿐이다(선택).
if jq -e '.nodes | has("sync_base") or any(.transitions[]; .from == "sync_base" or .to == "sync_base")' "$graph_path" >/dev/null; then
  has_transition merge sync_base base_conflict
  has_transition remote_ci sync_base base_merged_outside
  has_transition sync_base remote_ci base_synced
  has_transition sync_base user_decision base_sync_failed_or_limit_reached
  jq -e '.nodes.sync_base.write == true and .nodes.merge.write == false
    and (.invariants | any(startswith("sync_base")))
    and ([.transitions[] | select(.to == "sync_base") | .from] | unique | . == ["merge", "remote_ci"] or . == ["done", "merge", "remote_ci"])
    and ([.transitions[] | select(.from == "remote_ci" and .to == "sync_base")] | all(.when | IN("base_merged_outside", "base_conflict_ci_not_started")))
    and ([.transitions[] | select(.from == "done")] | all(.to == "sync_base" and .when == "gate_base_conflict"))
    and ([.transitions[] | select(.from == "sync_base") | .to] | unique == ["remote_ci", "user_decision"])
    and ((.limits.max_base_syncs | type) == "number" and .limits.max_base_syncs >= 1)' "$graph_path" >/dev/null || {
    printf 'invalid sync_base node\n' >&2
    exit 1
  }
fi

jq -e '
  (.nodes.approval.write == false)
  and (.nodes.regression.write == true)
  and (.nodes.fix.write == true)
  and (.nodes.repair.write == true)
  and (.nodes.remote_ci.write == false)
  and (.invariants | any(startswith("No write-capable node is reachable before the current brief is approved")))
  and ((.limits.max_repair_attempts | type) == "number" and .limits.max_repair_attempts >= 1)
' "$graph_path" >/dev/null || {
  printf 'invalid bug-fix graph safety invariants\n' >&2
  exit 1
}

printf 'bug-fix graph is valid\n'
