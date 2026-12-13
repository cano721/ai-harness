#!/usr/bin/env bash
# general(기능도 결함 수정도 아닌 저장소 변경) 그래프의 계약을 검사한다. 러너가 노드·전이를 이 이름으로 실행하므로 바뀌면 실행이 깨진다.
#   - 승인 전에는 쓰기 노드가 없다: brief에서 쓰기 노드로 가는 길은 approval의 승인 전이뿐이다.
#   - 새 동작·결함 수정은 승인 전에 routed_to_other_workflow로 사람에게 돌아간다.
#   - 검사 통과만으로 publish하지 않는다: publish는 모델 review(와 그 뒤의 ui_review)에서만 닿는다.
# shellcheck disable=SC2016  # 작은따옴표 안의 $이름은 모두 jq 변수다
set -euo pipefail

graph_path="${1:-}"
[[ -n "$graph_path" && -f "$graph_path" ]] || { printf 'usage: %s <general-graph.json>\n' "$0" >&2; exit 2; }
invalid() { printf 'invalid general graph: %s\n' "$1" >&2; exit 1; }
check() { jq -e "$2" "$graph_path" >/dev/null 2>&1 || invalid "$1"; }

check "name, entry, terminals, or required nodes" '
  . as $g
  | .version == 1 and .name == "general" and .entry == "discover"
  and (.terminals | sort) == ["done", "user_decision"]
  and (["discover", "brief", "approval", "deliver", "verify", "review", "ui_review", "repair", "publish", "remote_ci", "merge", "sync_base", "post_merge_verify", "done", "user_decision"]
    | all(.[]; . as $n | $g.nodes | has($n)))
  and all(.transitions[]; .from as $f | .to as $t | ($g.nodes | has($f)) and ($g.nodes | has($t)))'
check "a node the general workflow does not run (design_options, behavior_review, interrogate)" \
  '.nodes | (has("design_options") or has("behavior_review") or has("interrogate")) | not'

# 전이는 빠짐도 추가도 계약 위반이다. 필요한 전이를 한 번에 대조해 무엇이 빠졌는지 알린다.
missing="$(jq -r '
  [.transitions[] | [.from, .to, (.when // "")]] as $have
  | [["discover","brief",""], ["brief","approval",""], ["brief","user_decision","routed_to_other_workflow"],
     ["approval","brief","brief_changed_or_not_approved"], ["approval","deliver","user_explicitly_approved"], ["approval","deliver","auto_approved_by_policy"],
     ["approval","user_decision","brief_coverage_incomplete"], ["deliver","verify",""],
     ["verify","review","required_checks_pass"], ["verify","repair","required_checks_fail"],
     ["review","publish","no_blocking_findings"], ["review","repair","blocking_findings"], ["review","ui_review","no_blocking_findings_ui_affected"],
     ["ui_review","publish","ui_verified"], ["ui_review","repair","ui_issues"], ["ui_review","user_decision","ui_unverified"],
     ["repair","verify",""], ["repair","user_decision","repair_limit_reached_or_product_or_environment_decision"],
     ["publish","remote_ci","published_or_not_required"], ["publish","user_decision","publish_failed"],
     ["remote_ci","done","remote_ci_passed_or_not_required"], ["remote_ci","repair","remote_ci_failed"], ["remote_ci","user_decision","remote_ci_unverified"],
     ["remote_ci","merge","remote_ci_passed_and_merge_policy"], ["remote_ci","sync_base","base_merged_outside"],
     ["merge","post_merge_verify","merged"], ["merge","sync_base","base_conflict"], ["merge","user_decision","merge_blocked"],
     ["sync_base","remote_ci","base_synced"], ["sync_base","user_decision","base_sync_failed_or_limit_reached"],
     ["post_merge_verify","done","post_merge_verified"], ["post_merge_verify","user_decision","post_merge_failed_or_unverified"]]
  | map(select(. as $w | $have | index([$w]) | not) | "\(.[0]) -> \(.[1])\(if .[2] == "" then "" else " (" + .[2] + ")" end)") | join(", ")' "$graph_path" 2>/dev/null)" \
  || invalid "the file is not a workflow graph"
[[ -z "$missing" ]] || invalid "missing transition: $missing"

check "publish is reached only from review (no_blocking_findings) and ui_review (ui_verified)" \
  '[.transitions[] | select(.to == "publish") | [.from, .when]] | sort == [["review", "no_blocking_findings"], ["ui_review", "ui_verified"]]'
check "verify leads only to review and repair" '[.transitions[] | select(.from == "verify") | .to] | sort == ["repair", "review"]'
check "review and ui_review lead only to publish, ui_review, repair, and user_decision" \
  '[.transitions[] | select(.from == "review" or .from == "ui_review") | .to] | unique - ["publish", "repair", "ui_review", "user_decision"] | length == 0'
check "deliver and repair go to verify before review" \
  '[.transitions[] | select(.from == "deliver" or .from == "repair") | .to] | unique == ["user_decision", "verify"]'
check "a write-capable node is reachable before approval" '
  . as $g
  | def reach($seen): ([$g.transitions[] | select(.from != "approval" and (.from | IN($seen[]))) | .to] + $seen | unique) as $n | if $n == $seen then $seen else reach($n) end;
    reach([.entry]) | all(.[]; . as $n | $g.nodes[$n] | .write == false and ((.commands // false) | not) and ((.network // false) | not))'
check "approval leads to a write-capable node only by the two approval outcomes" '
  . as $g | all(.transitions[] | select(.from == "approval" and $g.nodes[.to].write); .to == "deliver" and (.when | IN("user_explicitly_approved", "auto_approved_by_policy")))'
check "done is reached only from remote_ci and post_merge_verify" '[.transitions[] | select(.to == "done") | .from] | sort == ["post_merge_verify", "remote_ci"]'
check "merge is reached only from remote_ci, and post_merge_verify only from merge" '
  ([.transitions[] | select(.to == "merge") | .from] == ["remote_ci"]) and ([.transitions[] | select(.to == "post_merge_verify") | .from] == ["merge"])'
check "sync_base is reached only from merge and remote_ci and leads only to remote_ci and user_decision" '
  ([.transitions[] | select(.to == "sync_base") | .from] | sort == ["merge", "remote_ci"]) and ([.transitions[] | select(.from == "sync_base") | .to] | sort == ["remote_ci", "user_decision"])'
check "node permissions" '
  .nodes | (.deliver.write and .repair.write and .publish.write and .sync_base.write)
  and all(.discover, .brief, .approval, .verify, .review, .ui_review, .remote_ci, .merge, .post_merge_verify; .write == false) and .ui_review.browser == true'
check "safety invariants or limits" '
  (.invariants | any(startswith("No write-capable node is reachable before the current brief is approved")) and any(contains("routed_to_other_workflow"))
    and any(startswith("verify fails while an old reference")) and any(startswith("publish is reached only from a model review")) and any(startswith("Only the merge node merges")) and any(startswith("sync_base")) and any(test("ui_review has rendered")))
  and all(.limits.max_repair_attempts, .limits.max_brief_rewrites, .limits.max_base_syncs; type == "number" and . >= 1)'

printf 'general graph is valid\n'
