#!/usr/bin/env bash
set -euo pipefail
graph_path="${1:-}"
[[ -n "$graph_path" && -f "$graph_path" ]] || { printf 'usage: %s <review-graph.json>\n' "$0" >&2; exit 2; }
jq -e '
  . as $g
  | $g.name == "change-review" and $g.entry == "scope"
  and ($g.terminals | index("done")) and ($g.terminals | index("user_decision"))
  and (["scope","inspect","classify","repair","verify","re_review","done","user_decision"] | all(.[]; . as $n | $g.nodes | has($n)))
  and $g.nodes.scope.write == false and $g.nodes.inspect.write == false and $g.nodes.repair.write == true
  and ($g.invariants | index("A blocking finding cannot transition directly to done."))
  and (($g.limits.max_repair_attempts | type) == "number" and $g.limits.max_repair_attempts >= 1)
' "$graph_path" >/dev/null || { printf 'invalid review graph\n' >&2; exit 1; }
for edge in 'scope inspect' 'inspect classify' 'repair verify' 'verify re_review'; do
  read -r from to <<<"$edge"
  jq -e --arg from "$from" --arg to "$to" '.transitions[] | select(.from == $from and .to == $to)' "$graph_path" >/dev/null
done
jq -e '.transitions[] | select(.from == "classify" and .to == "done" and .when == "no_blocking_findings")' "$graph_path" >/dev/null
jq -e '.transitions[] | select(.from == "re_review" and .to == "repair" and .when == "blocking_findings")' "$graph_path" >/dev/null
# 검증 실패 엣지는 선택이다(없으면 러너가 사람에게 넘긴다). 있으면 repair로만 간다.
jq -e '[.transitions[] | select(.from == "verify" and .when == "required_checks_fail")] | all(.to == "repair")' "$graph_path" >/dev/null
if jq -e '.nodes | has("ui_review")' "$graph_path" >/dev/null; then
  for edge in 'classify ui_review no_blocking_findings_ui_affected' 're_review ui_review no_blocking_findings_ui_affected' \
    'ui_review done ui_verified' 'ui_review repair ui_issues_and_repair_authorized' 'ui_review user_decision ui_issues_need_user_decision_or_ui_unverified'; do
    read -r from to when <<<"$edge"
    jq -e --arg from "$from" --arg to "$to" --arg when "$when" '.transitions[] | select(.from == $from and .to == $to and .when == $when)' "$graph_path" >/dev/null
  done
  jq -e '.nodes.ui_review.write == false and .nodes.ui_review.browser == true and (.invariants | any(test("ui_review")))
    and ([.transitions[] | select(.from == "ui_review" and .to != "repair" and .to != "user_decision")]
      | all((.when == "ui_verified" and .to == "done") or (.when == "ui_verified_and_delivery" and .to == "publish")))
    and ([.transitions[] | select(.from == "ui_review") | .when] | length == (unique | length))' "$graph_path" >/dev/null \
    || { printf 'invalid ui_review node\n' >&2; exit 1; }
fi
# 전달 단계(#701)는 선택이다. publish 노드가 있으면 검토 통과마다 전달 엣지가 있고, publish 뒤 전이는 feature 그래프와 같아야 한다.
if jq -e '.nodes | has("publish")' "$graph_path" >/dev/null; then
  jq -e '. as $g | (["publish", "remote_ci", "merge", "sync_base", "post_merge_verify"] | all(.[]; . as $n | $g.nodes | has($n)))
    and .nodes.publish.write == true and .nodes.publish.network == true and .nodes.remote_ci.write == false
    and .nodes.merge.write == false and .nodes.sync_base.write == true and .nodes.post_merge_verify.write == false
    and (.limits.max_base_syncs | type) == "number" and .limits.max_base_syncs >= 1' "$graph_path" >/dev/null \
    || { printf 'invalid review delivery nodes\n' >&2; exit 1; }
  delivery_edges='classify publish no_blocking_findings_and_delivery
re_review publish no_blocking_findings_and_delivery
publish remote_ci published_or_not_required
publish user_decision publish_failed
remote_ci done remote_ci_passed_or_not_required
remote_ci repair remote_ci_failed
remote_ci user_decision remote_ci_unverified
remote_ci remote_ci remote_ci_environment_rerun
remote_ci user_decision environment_failure
remote_ci merge remote_ci_passed_and_merge_policy
remote_ci sync_base base_merged_outside
merge post_merge_verify merged
merge sync_base base_conflict
merge user_decision merge_blocked
sync_base remote_ci base_synced
sync_base user_decision base_sync_failed_or_limit_reached
post_merge_verify done post_merge_verified
post_merge_verify user_decision post_merge_failed_or_unverified'
  if jq -e '.nodes | has("ui_review")' "$graph_path" >/dev/null; then
    delivery_edges+=$'\nui_review publish ui_verified_and_delivery'
  fi
  while read -r from to when; do
    jq -e --arg from "$from" --arg to "$to" --arg when "$when" '.transitions[] | select(.from == $from and .to == $to and .when == $when)' "$graph_path" >/dev/null \
      || { printf 'review delivery edge missing: %s -> %s (%s)\n' "$from" "$to" "$when" >&2; exit 1; }
  done <<<"$delivery_edges"
  # publish 뒤 노드는 위 전이만 갖는다(feature와 같은 집합).
  [[ "$(jq -r '[.transitions[] | select(.from | IN("publish", "remote_ci", "merge", "sync_base", "post_merge_verify")) | "\(.from) \(.to) \(.when)"] | sort | join("\n")' "$graph_path")" \
    == "$(grep -E '^(publish|remote_ci|merge|sync_base|post_merge_verify) ' <<<"$delivery_edges" | LC_ALL=C sort)" ]] \
    || { printf 'review delivery transitions differ from the feature delivery graph\n' >&2; exit 1; }
fi
printf 'review graph is valid\n'
