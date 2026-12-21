#!/usr/bin/env bash
set -euo pipefail
# manifest(.ai-harness/harness.json)의 저장소 종류 필드를 검증하고 판정한다(#763).
#   기획 저장소: kind:"product", code_paths(그 아래는 코드 규칙), code_repos("workspace" 또는 경로 목록)
#   기획 저장소 설정(#766): product {policy_glob(필수), template, issue_key(ERE), branch_rule, doc_protection{branches,owners},
#     guards(template-check·commit-issue-key·protected-push의 부분집합, 생략은 []), node_skills{policy_apply, story}(#798, 값은 "<스킬>" 또는 "<스킬> <인자>"(#1294), plan 그래프 노드 스킬
#     덮어쓰기, 둘 다 선택·비어 있지 않은 문자열)} — kind:"product"에서만, 켠 가드는 필요한 필드가 있어야 한다
#   코드 저장소: product_repo {path, policy_glob, branch:"same-as-code"}
#   두 종류 공통: design_system {rules, package, tokens, surfaces} — 디자인 규칙 문서·패키지·토큰 위치(#768),
#     surfaces (#1033) [{id, label, aliases, rules, tokens_mode, package, menu, viewport}] — 한 저장소의 제품 표면별 값(id만 필수·중복 불가,
#     빠진 rules·package는 최상위 값을 물려받고 tokens는 늘 최상위 값, menu는 저장소 안 JSON 데이터 파일 상대 경로),
#     ux_writing {rules} — UX 라이팅 규칙 문서 위치(#445, rules 규칙은 design_system.rules와 같다),
#     entrypoints (#799) {claude: ".claude/commands"(생략과 같음) | "none"} — "none"이면 Claude 진입점(.claude/commands)을 만들지 않는다,
#     related_repos (#970) [{name, path, contract_paths}] — 같은 계약을 쓰는 다른 저장소(name·path 필수, name 중복 불가, contract_paths는
#     선택이고 상대 경로 배열). reviewer가 경계 밖 영향을 볼 때 읽기 전용으로 조회한다,
#     framework_traps (#1008) {acknowledged: [{id, reason}]} — 의도된 구성으로 인정한 프레임워크 함정. id는 정의 폴더
#     (${HM_FRAMEWORK_TRAPS_DIR:-scripts/framework-traps}/*.json)에 있어야 하고 중복 불가, reason은 공백만이 아닌 문자열.
#     sync plan은 인정된 함정을 제안하지 않고 acknowledged_traps로 사유와 함께 보고한다,
#     skill_rules (#1224) {dir} — 저장소 안 스킬 규칙 문서 폴더(필수 상대 경로, product_repo: 접두어 불가, 필드 생략은 .ai-harness/docs/skill-rules)
# validate·kind·classify는 형식만 본다. product-repo는 코드 저장소의 기획 저장소 연결(path·policy_glob·branch)을 내고,
# product_repo.path가 이 PC에 git 저장소로 없으면 경고만 하고 진행한다(#764). 상대 경로는 --root 기준, 링크된 worktree면 메인
# worktree 루트 기준으로도 찾고 그렇게 찾았을 때만 path 줄이 절대 경로다(#955). code_repos 실재는 보지 않는다.
# design-system은 rules·package·tokens를 탭 구분 줄로 내고, rules가 product_repo:<경로>면 product-repo와 같은 경고 규칙을 쓴다.
# --surface <id>를 주면 그 표면의 상속을 풀어 같은 줄을 내고 값이 있는 tokens_mode·menu·viewport 줄을 덧붙인다(없는 id는 exit 1).
# --surface가 없으면 surfaces가 있어도 최상위 값만 낸다. design-surfaces는 표면마다 id<TAB>label<TAB>aliases(쉼표로 이음) 줄을 낸다.
# ux-writing은 rules 한 줄을 같은 형식으로 낸다(필드가 없으면 무출력, 기본값 적용은 소비처 몫). 경고 규칙도 같다.
# related-repos는 저장소마다 repo<TAB>name<TAB>path 줄과 이어서 contract<TAB>name<TAB>contract_path 줄을 낸다. path는 product-repo와
# 같은 규칙으로 해석하고, 이 PC에 git 저장소로 없으면 그 저장소는 stdout에 내지 않고 stderr 경고 한 줄 뒤 진행한다(exit 0).
# skill-rules --skill <name>(#1224)은 <폴더>/<name>.md가 있으면 rules<TAB>repo<TAB><상대 경로> 한 줄, 없으면 무출력(exit 0)이다. 규칙
# 문서만 둔 저장소에서도 쓰도록 이 명령만 manifest가 없어도 기본 폴더로 찾는다(잘못된 manifest는 다른 명령처럼 exit 1).
# product-root(#1288)는 기획 저장소 루트를 절대 경로 한 줄씩 낸다 — 기획 스킬이 <product>를 정하는 한 곳이다. <root>에 harness.json이 있으면
# 검증 뒤(잘못되면 exit 1) kind product일 때 <root>, manifest 없이 workspace.json(kind workspace)이면 members[] 중 kind product 멤버를
# manifest 순서로(kind 없는 옛 멤버는 멤버 자신을 같은 기준으로 판정, workspace 판정은 재귀하지 않음, 이 PC에 없는 멤버는 stderr 경고 뒤
# 건너뜀), 둘 다 없으면 기본 규칙 폴더(.ai-harness/docs/skill-rules/)에 *.md가 있을 때 <root>다. 그 밖(코드 저장소 등)은 무출력 exit 0이고
# 코드 저장소의 기획 저장소 연결은 product-repo가 맡는다. 이 명령도 manifest가 없어도 동작한다.
# product(#1224)는 product의 policy_glob·template·issue_key·branch_rule 중 있는 것만 이 순서로 <필드><TAB><값> 줄로 원문 그대로 낸다.
# manifest는 고치지 않는다. init은 인터뷰 답으로 kind·code_paths·code_repos·product를 쓰고(#766), sync(harness-sync-state.sh plan)는
# kind·code_paths로 카탈로그 kind 게이트를 계산할 뿐 이 필드를 바꾸지 않는다(design_system·ux_writing·related_repos·framework_traps·skill_rules는 init·sync 모두 쓰지 않고 보존, entrypoints는 init만 쓰고 sync는 보존). 가드 hook 등 소비처는 같은 명령으로 판정한다.
# validate는 issue_source의 라벨 설정(exclude_labels·priority_labels·state_labels, #777) 형식도 본다 — 규칙은 issue-labels.jq로
# 이슈 소스 어댑터(issue-source.sh)와 같다.
# --root를 생략하면 현재 git 저장소 루트(git rev-parse --show-toplevel, 링크된 worktree면 그 worktree 루트)를, git 밖이면 $PWD를 쓴다(#1059).

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  printf 'usage: %s <validate|kind|classify|product-repo|design-system|design-surfaces|ux-writing|related-repos|skill-rules|product-root|product> [--root <project-root> (default: git toplevel or current directory)] [--path <relative-path>] [--surface <id> (design-system only)] [--skill <name> (skill-rules only, required, a-z 0-9 -)]\n' "$0" >&2
  exit 2
}

# 위반 목록·종류·code_paths·product_repo를 jq 한 번으로 만든다. 첫 줄이 invalid면 나머지 줄은 위반, valid면 kind 다음에
# 기획 저장소는 code_paths, product_repo가 있는 코드 저장소는 path·policy_glob·branch 세 줄이다(두 필드는 함께 올 수 없다).
# shellcheck disable=SC2016  # jq 프로그램이라 $변수는 jq 쪽 변수다
FACTS_JQ='
def nonempty: type == "string" and length > 0;
def relpath: nonempty and (startswith("/") | not) and (split("/") | any(. == "..") | not);
def rules_violations($field; $linked):
  if (.rules | type) == "string" and (.rules | startswith("product_repo:")) then
    (if $linked then empty
     else "\($field): product_repo: prefix allowed only in a code repository with product_repo" end),
    (if (.rules | ltrimstr("product_repo:") | relpath) then empty
     else "\($field): invalid path \(.rules | tojson) (non-empty relative path, no leading / or .. segment)" end)
  elif (.rules | relpath) then empty
  else "\($field): invalid path \(.rules | tojson) (non-empty relative path or product_repo:<path>)" end;
def violations:
  if type != "object" then ["(root): must be a JSON object"] else
  (if has("kind") then .kind else "code" end) as $kind
  | [
      (if has("kind") and (.kind != "code" and .kind != "product")
        then "kind: must be \"code\" or \"product\" (got \(.kind | tojson))" else empty end),
      (if has("code_paths") then
        (if $kind != "product" then "code_paths: allowed only with kind \"product\"" else empty end),
        (if (.code_paths | type) != "array" then "code_paths: must be an array of relative glob strings"
         else .code_paths[]
           | select((nonempty | not) or startswith("/") or (split("/") | any(. == "..")))
           | "code_paths: invalid entry \(tojson) (non-empty relative path, no leading / or .. segment)"
         end)
       else empty end),
      (if has("code_repos") then
        (if $kind != "product" then "code_repos: allowed only with kind \"product\"" else empty end),
        (if .code_repos == "workspace" then empty
         elif (.code_repos | type) == "array" then
           (.code_repos[] | select(nonempty | not) | "code_repos: invalid entry \(tojson) (non-empty path string required)")
         else "code_repos: must be \"workspace\" or an array of paths (got \(.code_repos | tojson))" end)
       else empty end),
      (if has("product_repo") then
        (if $kind == "product" then "product_repo: not allowed with kind \"product\" (code repositories only)" else empty end),
        (if (.product_repo | type) != "object" then "product_repo: must be an object {path, policy_glob, branch}"
         else
           (if (.product_repo.path | nonempty) then empty else "product_repo.path: required non-empty string" end),
           (if (.product_repo.policy_glob | nonempty) then empty else "product_repo.policy_glob: required non-empty string" end),
           (if (.product_repo | has("branch")) and .product_repo.branch != "same-as-code"
             then "product_repo.branch: must be \"same-as-code\" or omitted (got \(.product_repo.branch | tojson))" else empty end)
         end)
       else empty end),
      (if has("product") then
        (if $kind != "product" then "product: allowed only with kind \"product\"" else empty end),
        (if (.product | type) != "object" then "product: must be an object {policy_glob, template, issue_key, branch_rule, doc_protection, guards, node_skills}"
         else .product as $p
           | (if ($p.policy_glob | nonempty) then empty else "product.policy_glob: required non-empty string" end),
             ($p | ("template", "issue_key", "branch_rule") as $f
               | select(has($f) and (.[$f] | nonempty | not)) | "product.\($f): must be a non-empty string when present"),
             (if ($p | has("doc_protection")) then
               (if ($p.doc_protection | type) != "object" then "product.doc_protection: must be an object {branches, owners}"
                else $p.doc_protection | ("branches", "owners") as $f
                  | select(has($f) and ((.[$f] | type) != "array" or (.[$f] | any(nonempty | not))))
                  | "product.doc_protection.\($f): must be an array of non-empty strings" end)
              else empty end),
             (if ($p | has("guards") | not) then empty
              elif ($p.guards | type) != "array" then "product.guards: must be an array (template-check, commit-issue-key, protected-push)"
              else
                ($p.guards[] | select(IN("template-check", "commit-issue-key", "protected-push") | not)
                  | "product.guards: unknown guard \(tojson) (allowed: template-check, commit-issue-key, protected-push)"),
                (if ($p.guards | index("template-check")) and ($p.template | nonempty | not)
                  then "product.template: required when guards has template-check" else empty end),
                (if ($p.guards | index("commit-issue-key")) and ($p.issue_key | nonempty | not)
                  then "product.issue_key: required when guards has commit-issue-key" else empty end),
                (if ($p.guards | index("protected-push"))
                    and ((($p.doc_protection.branches? // []) | length) == 0 or (($p.doc_protection.owners? // []) | length) == 0)
                  then "product.doc_protection: branches and owners must be non-empty when guards has protected-push" else empty end)
              end),
             (if ($p | has("node_skills") | not) then empty
              elif ($p.node_skills | type) != "object" then "product.node_skills: must be an object {policy_apply, story}"
              else $p.node_skills | to_entries[]
                | if (.key | IN("policy_apply", "story") | not)
                    then "product.node_skills: unknown node \(.key | tojson) (allowed: policy_apply, story)"
                  elif (.value | nonempty | not) then "product.node_skills.\(.key): must be a non-empty string"
                  elif (.value | test("^\\s*$") or test("[[:cntrl:]]"))
                    then "product.node_skills.\(.key): must be a skill name, optionally followed by arguments (\"<skill> <arguments>\"), without control characters"
                  else empty end
              end)
         end)
       else empty end),
      (if has("design_system") then
        (if (.design_system | type) != "object" or (.design_system | (has("rules") or has("package") or has("tokens") or has("surfaces")) | not)
          then "design_system: must be an object with at least one of rules, package, tokens, surfaces"
         else
           ($kind == "code" and has("product_repo")) as $linked
           | .design_system
           | (if has("rules") then rules_violations("design_system.rules"; $linked) else empty end),
             (if has("package") and (.package | nonempty | not)
               then "design_system.package: must be a non-empty string" else empty end),
             (if has("tokens") then
               (if (.tokens | type) == "array" and (.tokens | length) > 0 then
                 (.tokens[] | select((relpath | not) or startswith("product_repo:"))
                  | "design_system.tokens: invalid entry \(tojson) (non-empty relative path, no product_repo: prefix)")
                elif (.tokens | type) == "string" and (.tokens | relpath) and (.tokens | startswith("product_repo:") | not) then empty
                else "design_system.tokens: must be a relative path or a non-empty array of relative paths (got \(.tokens | tojson))" end)
              else empty end),
             (if has("surfaces") then
               (if (.surfaces | type) != "array" or (.surfaces | length) == 0
                 then "design_system.surfaces: must be a non-empty array of {id, label, aliases, rules, tokens_mode, package, menu, viewport}"
                else .surfaces as $ss
                  | $ss | to_entries[]
                  | .key as $i | "design_system.surfaces[\(.key)]" as $at | .value
                  | if type != "object" then "\($at): must be an object {id, label, aliases, rules, tokens_mode, package, menu, viewport}"
                    else
                      (if (.id | nonempty) then empty else "\($at).id: required non-empty string" end),
                      (if (.id | nonempty) and ([$ss[:$i][] | objects | select(.id == $ss[$i].id)] | length) > 0
                        then "\($at).id: duplicate id \(.id | tojson)" else empty end),
                      (if has("rules") then rules_violations("\($at).rules"; $linked) else empty end),
                      (("label", "tokens_mode", "package", "viewport") as $f
                        | select(has($f) and (.[$f] | nonempty | not)) | "\($at).\($f): must be a non-empty string"),
                      (if has("aliases") and ((.aliases | type) != "array" or (.aliases | any(nonempty | not)))
                        then "\($at).aliases: must be an array of non-empty strings" else empty end),
                      (if has("menu") and ((.menu | relpath | not) or (.menu | startswith("product_repo:")))
                        then "\($at).menu: invalid path \(.menu | tojson) (non-empty relative path, no leading / or .. segment, no product_repo: prefix)"
                        else empty end)
                    end
                end)
              else empty end)
         end)
       else empty end),
      (if has("ux_writing") then
        (if (.ux_writing | type) != "object" or (.ux_writing | has("rules") | not)
          then "ux_writing: must be an object with rules"
         else ($kind == "code" and has("product_repo")) as $linked
           | .ux_writing | rules_violations("ux_writing.rules"; $linked)
         end)
       else empty end),
      (if has("skill_rules") then
        (if (.skill_rules | type) != "object" or (.skill_rules | has("dir") | not)
          then "skill_rules: must be an object with dir"
         elif (.skill_rules.dir | relpath | not) or (.skill_rules.dir | startswith("product_repo:"))
          then "skill_rules.dir: invalid path \(.skill_rules.dir | tojson) (non-empty relative path, no leading / or .. segment, no product_repo: prefix)"
         else empty end)
       else empty end),
      (if has("entrypoints") then
        (if (.entrypoints | type) != "object" then "entrypoints: must be an object {claude}"
         else .entrypoints | to_entries[]
           | if .key != "claude" then "entrypoints: unknown integration \(.key | tojson) (allowed: claude)"
             elif (.value | IN(".claude/commands", "none") | not)
               then "entrypoints.claude: must be \".claude/commands\" or \"none\" (got \(.value | tojson))"
             else empty end
         end)
       else empty end),
      (if has("related_repos") then
        (if (.related_repos | type) != "array" then "related_repos: must be an array of {name, path, contract_paths}"
         else .related_repos as $rr
           | ($rr | to_entries[]
               | .key as $i | .value
               | if type != "object" then "related_repos[\($i)]: must be an object {name, path, contract_paths}"
                 else
                   (if (.name | nonempty) then empty else "related_repos[\($i)].name: required non-empty string" end),
                   (if (.path | nonempty) then empty else "related_repos[\($i)].path: required non-empty string" end),
                   (if has("contract_paths") | not then empty
                    elif (.contract_paths | type) != "array"
                      then "related_repos[\($i)].contract_paths: must be an array of relative paths (got \(.contract_paths | tojson))"
                    else .contract_paths[] | select(relpath | not)
                      | "related_repos[\($i)].contract_paths: invalid entry \(tojson) (non-empty relative path, no leading / or .. segment)"
                    end),
                   (if (.name | nonempty) and ([$rr[:$i][] | objects | select(.name == $rr[$i].name)] | length) > 0
                     then "related_repos[\($i)].name: duplicate name \(.name | tojson)" else empty end)
                 end)
         end)
       else empty end),
      (if has("framework_traps") then
        (if (.framework_traps | type) != "object" then "framework_traps: must be an object {acknowledged}"
         elif (.framework_traps | has("acknowledged") | not) then empty
         elif (.framework_traps.acknowledged | type) != "array" then "framework_traps.acknowledged: must be an array of {id, reason}"
         else .framework_traps.acknowledged as $ack
           | ($ack | to_entries[]
               | .key as $i | "framework_traps.acknowledged[\(.key)]" as $at | .value
               | if type != "object" then "\($at): must be an object {id, reason}"
                 else
                   (if (.id | nonempty | not) then "\($at).id: required non-empty string"
                    elif (.id as $id | $known_traps | any(.[]; . == $id) | not)
                      then "\($at).id: unknown trap \(.id | tojson) (known: \(if ($known_traps | length) > 0 then ($known_traps | join(", ")) else "none" end))"
                    elif ([$ack[:$i][] | objects | select(.id == $ack[$i].id)] | length) > 0
                      then "\($at).id: duplicate id \(.id | tojson)"
                    else empty end),
                   (if (.reason | type) == "string" and (.reason | gsub("\\s"; "") | length) > 0 then empty
                    else "\($at).reason: required non-empty string" end)
                 end)
         end)
       else empty end),
      (if has("issue_source") then (.issue_source | il_violations[]) else empty end)
    ]
  end;
violations as $v
| if ($v | length) > 0 then "invalid", ($v[] | "harness.json: \(.)")
  else "valid", (.kind // "code"), ((.code_paths // [])[]),
    (.product_repo // empty | .path, .policy_glob, (.branch // "same-as-code"))
  end
'

# 앞의 ./를 뗀다(여러 번 붙어 있어도).
strip_dot() {
  local p="$1"
  while [[ "$p" == ./* ]]; do p="${p#./}"; done
  printf '%s' "$p"
}

# code_paths 패턴 하나와 경로를 맞춘다. bash 셸 글롭이라 *가 /도 넘고(** 는 * 와 같다), 패턴이 디렉터리(pat 또는 pat/)면
# 그 아래 전부가 맞는다.
path_matches() { # path pattern
  local path="$1" pat base
  pat="$(strip_dot "$2")"
  base="${pat%/}"
  # shellcheck disable=SC2053  # 오른쪽은 code_paths 글롭이라 따옴표 없이 패턴으로 맞춘다
  [[ $path == $pat || $path == $base || $path == $base/* ]]
}

is_git_repo_dir() { # dir
  [[ -d "$1" ]] && git -C "$1" rev-parse --git-dir >/dev/null 2>&1
}

# --root가 링크된 worktree면 메인 worktree 루트를 낸다. --path-format=absolute(git 2.31+) 대신 cd+pwd -P로 절대화한다.
# root가 git 저장소가 아니거나 bare 저장소의 worktree이거나 메인 worktree 자신이면 실패한다.
main_worktree_root() {
  local common root_abs
  common="$(git -C "$root" rev-parse --git-common-dir 2>/dev/null)" || return 1
  [[ "$common" == /* ]] || common="$root/$common"
  common="$(cd "$common" 2>/dev/null && pwd -P)" || return 1
  [[ "$(basename "$common")" == .git ]] || return 1
  root_abs="$(cd "$root" && pwd -P)" || return 1
  [[ "$(dirname "$common")" != "$root_abs" ]] || return 1
  dirname "$common"
}

# manifest에 적힌 다른 저장소 경로(product_repo.path·related_repos[].path)를 이 PC의 git 저장소 디렉터리로 해석해 낸다(#955).
# 절대 경로는 그대로 확인하고, 상대 경로는 --root 기준, 없으면 메인 worktree 루트 기준으로 한 번 더 본다. 메인 worktree 기준으로
# 찾았을 때만 절대 경로(pwd -P)를 낸다. 못 찾으면 실패.
resolve_repo_path() { # repo_path
  local main
  if [[ "$1" == /* ]]; then
    is_git_repo_dir "$1" || return 1
    printf '%s\n' "$1"
    return 0
  fi
  if is_git_repo_dir "$root/$1"; then
    printf '%s\n' "$root/$1"
    return 0
  fi
  main="$(main_worktree_root)" || return 1
  is_git_repo_dir "$main/$1" || return 1
  (cd "$main/$1" && pwd -P)
}

warn_product_repo_missing() { # product_path
  local checked="$1"
  [[ "$checked" == /* ]] || checked="$root/$checked"
  printf 'harness.json: product_repo.path: %s is not a git repository on this machine (checked %s); continuing without the product repo\n' \
    "$1" "$checked" >&2
}

# product_repo.path가 이 PC에 git 저장소로 없으면 경고만 한다.
warn_missing_product_repo() { # product_path
  resolve_repo_path "$1" >/dev/null || warn_product_repo_missing "$1"
}

# 해석한 경로를 출력용으로 고른다: 절대 경로이거나 --root 기준으로 찾았으면 적힌 값 그대로, 메인 worktree 기준이면 찾은 절대 경로.
display_repo_path() { # written resolved
  if [[ "$1" == /* || "$2" == "$root/$1" ]]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

# 규칙 폴더에 그 스킬의 문서가 있으면 위치를 한 줄로 낸다.
print_skill_rules() { # dir
  local file="${1%/}/$skill.md"
  [[ ! -f "$root/$file" ]] || printf 'rules\trepo\t%s\n' "$file"
}

# 한 디렉터리가 기획 저장소면(manifest kind product, 또는 manifest 없이 기본 규칙 폴더에 *.md) 절대 경로를 낸다. workspace는 보지 않는다.
print_product_root_self() { # dir
  local dir="$1" self_kind rule_doc
  if [[ -e "$dir/.ai-harness/harness.json" ]]; then
    self_kind="$(bash "$DIR/harness-manifest.sh" kind --root "$dir")" || return 1
    [[ "$self_kind" == product ]] || return 0
  else
    for rule_doc in "$dir/$default_skill_rules_dir"/*.md; do
      [[ -f "$rule_doc" ]] || return 0
      break
    done
  fi
  (cd "$dir" && pwd)
}

command_name="${1:-}"
[[ -n "$command_name" ]] || usage
shift
case "$command_name" in validate|kind|classify|product-repo|design-system|design-surfaces|ux-writing|related-repos|skill-rules|product-root|product) ;; *) usage ;; esac

root=""
path=""
has_path=false
surface=""
has_surface=false
skill=""
has_skill=false
while (($#)); do
  case "$1" in
    --root) (($# >= 2)) || usage; root="$2"; shift 2 ;;
    --path) (($# >= 2)) || usage; path="$2"; has_path=true; shift 2 ;;
    --surface) (($# >= 2)) || usage; surface="$2"; has_surface=true; shift 2 ;;
    --skill) (($# >= 2)) || usage; skill="$2"; has_skill=true; shift 2 ;;
    *) usage ;;
  esac
done
if [[ -z "$root" ]]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || root=""
  [[ -n "$root" ]] || root="$PWD"
fi
if [[ "$command_name" == classify ]]; then
  [[ "$has_path" == true && -n "$path" ]] || usage
else
  [[ "$has_path" == false ]] || usage
fi
if [[ "$has_surface" == true ]]; then
  [[ "$command_name" == design-system && -n "$surface" ]] || usage
fi
if [[ "$command_name" == skill-rules ]]; then
  # 글자를 늘어놓는다 — a-z 범위는 로케일에 따라 대문자도 맞는다.
  case "$skill" in ""|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*) usage ;; esac
else
  [[ "$has_skill" == false ]] || usage
fi

default_skill_rules_dir=".ai-harness/docs/skill-rules"
manifest="$root/.ai-harness/harness.json"
if [[ "$command_name" == skill-rules && ! -e "$manifest" ]]; then
  print_skill_rules "$default_skill_rules_dir"
  exit 0
fi
if [[ "$command_name" == product-root && ! -e "$manifest" ]]; then
  workspace_manifest="$root/.ai-harness/workspace.json"
  workspace_kind=""
  if [[ -f "$workspace_manifest" ]]; then
    workspace_kind="$(jq -r 'if type == "object" then .kind // "" else "" end' "$workspace_manifest" 2>/dev/null)" || {
      printf 'workspace.json: (root): not valid JSON\n' >&2
      exit 1
    }
  fi
  if [[ "$workspace_kind" != workspace ]]; then
    print_product_root_self "$root"
    exit 0
  fi
  members="$(jq -r '(.members // []) | if type == "array" then .[] else empty end | select(type == "object" and ((.path // "") | tostring) != "")
    | [(.path // "" | tostring), (if has("kind") then (.kind | tostring) else "" end)] | @tsv' "$workspace_manifest")"
  [[ -n "$members" ]] || exit 0
  while IFS=$'\t' read -r member_path member_kind; do
    [[ -n "$member_path" && "$member_kind" != code ]] || continue
    [[ -z "$member_kind" || "$member_kind" == product ]] || continue
    member_dir="$member_path"
    [[ "$member_dir" == /* ]] || member_dir="$root/$member_dir"
    if [[ ! -d "$member_dir" ]]; then
      printf 'workspace.json: members.path: %s is not a directory on this machine (checked %s); continuing without it\n' \
        "$member_path" "$member_dir" >&2
      continue
    fi
    if [[ "$member_kind" == product ]]; then
      (cd "$member_dir" && pwd)
    else
      print_product_root_self "$member_dir" || true
    fi
  done <<<"$members"
  exit 0
fi
[[ -f "$manifest" ]] || {
  printf 'harness manifest not found: %s\n' "$manifest" >&2
  usage
}

# framework_traps.acknowledged[].id 검증 기준: 함정 정의 폴더의 *.json 이름(sync 스캐너와 같은 덮어쓰기). 폴더가 없으면 빈 목록이다.
known_traps="[]"
for trap_def in "${HM_FRAMEWORK_TRAPS_DIR:-$DIR/framework-traps}"/*.json; do
  [[ -f "$trap_def" ]] || continue
  trap_id="$(basename "$trap_def" .json)"
  known_traps="$(jq -c --arg id "$trap_id" '. + [$id]' <<<"$known_traps")"
done

facts="$(jq -r --argjson known_traps "$known_traps" "$(cat "$DIR/issue-labels.jq")$FACTS_JQ" "$manifest" 2>/dev/null)" || {
  printf 'harness.json: (root): not valid JSON\n' >&2
  exit 1
}
status="${facts%%$'\n'*}"
rest=""
[[ "$facts" != *$'\n'* ]] || rest="${facts#*$'\n'}"

if [[ "$status" == invalid ]]; then
  printf '%s\n' "$rest" >&2
  exit 1
fi

kind="${rest%%$'\n'*}"
case "$command_name" in
  validate) ;;
  kind) printf '%s\n' "$kind" ;;
  classify)
    if [[ "$kind" != product ]]; then
      printf 'code\n'
      exit 0
    fi
    path="$(strip_dot "$path")"
    patterns=""
    [[ "$rest" != *$'\n'* ]] || patterns="${rest#*$'\n'}"
    if [[ -n "$patterns" ]]; then
      while IFS= read -r pattern; do
        if path_matches "$path" "$pattern"; then
          printf 'code\n'
          exit 0
        fi
      done <<<"$patterns"
    fi
    printf 'policy\n'
    ;;
  product-repo)
    [[ "$kind" != product && "$rest" == *$'\n'* ]] || exit 0
    link="${rest#*$'\n'}"
    product_path="${link%%$'\n'*}"
    if resolved="$(resolve_repo_path "$product_path")"; then
      link="$(display_repo_path "$product_path" "$resolved")${link#"$product_path"}"
    else
      warn_product_repo_missing "$product_path"
    fi
    printf '%s\n' "$link"
    ;;
  design-system)
    if [[ "$has_surface" == true ]] \
      && ! jq -e --arg s "$surface" '(.design_system.surfaces // []) | any(.id == $s)' "$manifest" >/dev/null; then
      printf 'harness.json: design_system.surfaces: unknown surface "%s"\n' "$surface" >&2
      exit 1
    fi
    ds_out="$(jq -r --arg s "$surface" '
      def lines:
        (if has("rules") then
           if (.rules | startswith("product_repo:")) then "rules\tproduct_repo\t\(.rules | ltrimstr("product_repo:"))"
           else "rules\trepo\t\(.rules)" end
         else empty end),
        (if has("package") then "package\t\(.package)" else empty end),
        (if has("tokens") then (.tokens | if type == "array" then .[] else . end | "tokens\t\(.)") else empty end);
      .design_system // empty
      | if $s == "" then lines
        else . as $top | (.surfaces[] | select(.id == $s)) as $sf
          | ($top | with_entries(select(.key | IN("rules", "package", "tokens")))
             + ($sf | with_entries(select(.key | IN("rules", "package")))) | lines),
            ($sf | ("tokens_mode", "menu", "viewport") as $f | select(has($f)) | "\($f)\t\(.[$f])")
        end' "$manifest")"
    [[ -z "$ds_out" ]] || printf '%s\n' "$ds_out"
    if [[ "$ds_out" == rules$'\t'product_repo$'\t'* ]]; then
      warn_missing_product_repo "$(jq -r '.product_repo.path' "$manifest")"
    fi
    ;;
  design-surfaces)
    jq -r '(.design_system.surfaces // [])[] | "\(.id)\t\(.label // "")\t\((.aliases // []) | join(","))"' "$manifest"
    ;;
  ux-writing)
    ux_rules="$(jq -r '.ux_writing.rules // empty' "$manifest")"
    [[ -n "$ux_rules" ]] || exit 0
    if [[ "$ux_rules" == product_repo:* ]]; then
      printf 'rules\tproduct_repo\t%s\n' "${ux_rules#product_repo:}"
      warn_missing_product_repo "$(jq -r '.product_repo.path' "$manifest")"
    else
      printf 'rules\trepo\t%s\n' "$ux_rules"
    fi
    ;;
  skill-rules)
    print_skill_rules "$(jq -r --arg d "$default_skill_rules_dir" '.skill_rules.dir // $d' "$manifest")"
    ;;
  product-root)
    [[ "$kind" != product ]] || (cd "$root" && pwd)
    ;;
  product)
    jq -r '.product // empty | ("policy_glob", "template", "issue_key", "branch_rule") as $f | select(has($f)) | "\($f)\t\(.[$f])"' "$manifest"
    ;;
  related-repos)
    rr_lines="$(jq -r '(.related_repos // [])[] | "repo\t\(.name)\t\(.path)", ((.contract_paths // [])[] | "contract\t\(.)")' "$manifest")"
    [[ -n "$rr_lines" ]] || exit 0
    rr_keep=false
    while IFS=$'\t' read -r rr_kind rr_a rr_b; do
      if [[ "$rr_kind" == repo ]]; then
        rr_name="$rr_a"
        if rr_resolved="$(resolve_repo_path "$rr_b")"; then
          rr_keep=true
          printf 'repo\t%s\t%s\n' "$rr_name" "$(display_repo_path "$rr_b" "$rr_resolved")"
        else
          rr_keep=false
          rr_checked="$rr_b"
          [[ "$rr_checked" == /* ]] || rr_checked="$root/$rr_checked"
          printf 'harness.json: related_repos.path: %s is not a git repository on this machine (checked %s); continuing without %s\n' \
            "$rr_b" "$rr_checked" "$rr_name" >&2
        fi
      elif [[ "$rr_keep" == true ]]; then
        printf 'contract\t%s\t%s\n' "$rr_name" "$rr_a"
      fi
    done <<<"$rr_lines"
    ;;
esac
