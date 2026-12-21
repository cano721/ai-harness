#!/usr/bin/env bash
# 회귀 테스트 — manifest 저장소 종류 스키마(kind·code_paths·code_repos·product·product_repo)의 검증·판정(scripts/harness-manifest.sh)과
# 새 필드에 대한 sync 보존(harness-sync-state.sh plan·record), 문서 계약
# 실행: bash tests/run.sh harness-manifest
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

HMF="$ROOT/scripts/harness-manifest.sh"

# manifest 하나를 가진 프로젝트 디렉터리를 만든다. 두 번째 인자는 harness.json 내용 그대로다.
hmf_project() { # name json
  local dir="$TEST_TMP/$1"
  mkdir -p "$dir/.ai-harness"
  printf '%s\n' "$2" >"$dir/.ai-harness/harness.json"
  printf '%s' "$dir"
}

# 검증이 exit 1과 함께 stderr에 필드명을 남기는지 본다.
hmf_invalid() { # json field message
  local dir code=0
  dir="$(hmf_project "invalid-$TESTS-$RANDOM" "$1")"
  "$HMF" validate --root "$dir" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || code=$?
  assert_eq 1 "$code" "$3: validate exit"
  assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: $2" "$3: stderr names the field"
  assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "$3: stdout stays empty"
}

# AC1 기존 manifest는 새 필드 없이 그대로 통과하고 code 저장소로 읽힌다.
LEGACY='{"project_id":"acme","level":"standard","managed_files":{}}'
LEGACY_ROOT="$(hmf_project legacy "$LEGACY")"
code=0
out="$("$HMF" validate --root "$LEGACY_ROOT")" || code=$?
assert_eq 0 "$code" "legacy manifest validates"
assert_eq "" "$out" "legacy validate prints nothing"
assert_eq code "$("$HMF" kind --root "$LEGACY_ROOT")" "missing kind reads as code"
assert_eq code "$("$HMF" classify --root "$LEGACY_ROOT" --path src/a.js)" "code repo classifies every path as code"
pass "legacy manifest validates and reads as code"

# AC2·AC3 기획 저장소 manifest: code_repos는 workspace 또는 경로 배열.
PRODUCT='{"project_id":"acme-product","kind":"product","code_paths":["prototype/**","tools/"],"code_repos":"workspace"}'
PRODUCT_ROOT="$(hmf_project product "$PRODUCT")"
"$HMF" validate --root "$PRODUCT_ROOT" || fail "product manifest validates"
assert_eq product "$("$HMF" kind --root "$PRODUCT_ROOT")" "product kind"
PATHS_ROOT="$(hmf_project product-paths '{"kind":"product","code_repos":["../acme-api","../acme-web"]}')"
"$HMF" validate --root "$PATHS_ROOT" || fail "code_repos path list validates"
pass "product manifest with workspace or path-list code_repos validates"

# AC4 코드 저장소 manifest의 product_repo — branch는 생략할 수 있다.
CODE_ROOT="$(hmf_project code-product-repo '{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md","branch":"same-as-code"}}')"
"$HMF" validate --root "$CODE_ROOT" || fail "product_repo validates"
NOBRANCH_ROOT="$(hmf_project code-no-branch '{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md"}}')"
"$HMF" validate --root "$NOBRANCH_ROOT" || fail "product_repo without branch validates"
assert_eq code "$("$HMF" kind --root "$CODE_ROOT")" "code repo with product_repo stays code"
pass "code manifest product_repo validates with or without branch"

# AC5~AC10 형식 위반은 exit 1과 필드명이 든 stderr 한 줄.
hmf_invalid '{"kind":"service"}' kind "unknown kind"
hmf_invalid '{"kind":"product","code_paths":"prototype/**"}' code_paths "code_paths string"
hmf_invalid '{"kind":"product","code_paths":[""]}' code_paths "code_paths empty entry"
hmf_invalid '{"kind":"product","code_paths":["/abs/**"]}' code_paths "code_paths absolute"
hmf_invalid '{"kind":"product","code_paths":["a/../b"]}' code_paths "code_paths dotdot"
hmf_invalid '{"kind":"product","code_repos":"all"}' code_repos "code_repos unknown string"
hmf_invalid '{"kind":"product","code_repos":[1]}' code_repos "code_repos non-string entry"
hmf_invalid '{"code_paths":["tools/"]}' code_paths "code_paths without product kind"
hmf_invalid '{"code_repos":"workspace"}' code_repos "code_repos without product kind"
hmf_invalid '{"kind":"product","product_repo":{"path":"../acme-product","policy_glob":"p/**"}}' product_repo "product_repo on product kind"
hmf_invalid '{"product_repo":{"policy_glob":"p/**"}}' product_repo.path "product_repo missing path"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":""}}' product_repo.policy_glob "product_repo empty policy_glob"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**","branch":"main"}}' product_repo.branch "product_repo unknown branch"
hmf_invalid '{"product_repo":"../acme-product"}' product_repo "product_repo not an object"
pass "invalid fields exit 1 and name the field on stderr"

# AC11 위반이 여럿이면 모두 보고한다.
MULTI_ROOT="$(hmf_project multi '{"kind":"service","product_repo":{"path":""}}')"
code=0
"$HMF" validate --root "$MULTI_ROOT" 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 1 "$code" "multi violation exit"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: kind:" "multi reports kind"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path:" "multi reports product_repo.path"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.policy_glob:" "multi reports product_repo.policy_glob"
pass "validate reports every violation"

# AC12 기획 저장소의 경로 판정: code_paths 글롭·디렉터리 접두에 맞으면 code, 나머지는 policy.
assert_eq code "$("$HMF" classify --root "$PRODUCT_ROOT" --path prototype/app/main.js)" "glob ** matches nested"
assert_eq code "$("$HMF" classify --root "$PRODUCT_ROOT" --path tools/gen.sh)" "directory prefix with slash"
assert_eq code "$("$HMF" classify --root "$PRODUCT_ROOT" --path ./tools/x)" "leading ./ is normalized"
assert_eq policy "$("$HMF" classify --root "$PRODUCT_ROOT" --path policies/refund.md)" "policy doc"
assert_eq policy "$("$HMF" classify --root "$PRODUCT_ROOT" --path README.md)" "root doc"
assert_eq policy "$("$HMF" classify --root "$PRODUCT_ROOT" --path toolsx/a.sh)" "prefix needs a path boundary"
BARE_ROOT="$(hmf_project product-bare '{"kind":"product","code_paths":["design"]}')"
assert_eq code "$("$HMF" classify --root "$BARE_ROOT" --path design/a/b.css)" "bare directory pattern covers subtree"
assert_eq code "$("$HMF" classify --root "$BARE_ROOT" --path design)" "bare directory pattern matches itself"
NOPATHS_ROOT="$(hmf_project product-nopaths '{"kind":"product"}')"
assert_eq policy "$("$HMF" classify --root "$NOPATHS_ROOT" --path src/a.js)" "product without code_paths is all policy"
pass "classify follows code_paths globs and directory prefixes"

# AC13 잘못된 manifest에서 kind·classify는 exit 1, 인자 오류·manifest 없음은 exit 2와 usage.
BAD_ROOT="$(hmf_project bad '{"kind":"service"}')"
code=0; "$HMF" kind --root "$BAD_ROOT" >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 1 "$code" "kind on invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: kind:" "kind explains the violation"
code=0; "$HMF" classify --root "$BAD_ROOT" --path a >/dev/null 2>&1 || code=$?
assert_eq 1 "$code" "classify on invalid manifest"
code=0; "$HMF" classify --root "$PRODUCT_ROOT" >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "classify without --path"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "missing --path prints usage"
code=0; "$HMF" frobnicate --root "$PRODUCT_ROOT" >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "unknown subcommand"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "unknown subcommand prints usage"
# --root 없는 호출은 cwd 저장소를 보므로, git 밖 빈 폴더(상위 탐색은 GIT_CEILING_DIRECTORIES로 막는다)에서 부른다(#1059).
NOGIT_DIR="$TEST_TMP/nogit/empty"
mkdir -p "$NOGIT_DIR"
hmf_nogit() { # args... — git 밖·manifest 없는 폴더에서 --root 없이 부른다
  ( cd "$NOGIT_DIR" && GIT_CEILING_DIRECTORIES="$TEST_TMP/nogit" "$HMF" "$@" )
}
code=0; hmf_nogit validate >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "no --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness manifest not found" "no --root outside a repository reports the missing manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "no --root outside a repository prints usage"
code=0; "$HMF" validate --root "$TEST_TMP/nowhere" >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "missing manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "missing manifest prints usage"
pass "invalid manifest exits 1, usage errors exit 2"

# AC14 새 필드가 없는 manifest는 sync(plan·record) 뒤에도 새 키가 생기지 않고, plan은 manifest를 바꾸지 않는다.
SYNC_ROOT="$(hmf_project sync-legacy '{"project_id":"acme","level":"standard","integrations":["codex"],"harness_version":"0.1.0"}')"
mkdir -p "$SYNC_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$SYNC_ROOT/.agents/skills/example/SKILL.md"
cp "$SYNC_ROOT/.ai-harness/harness.json" "$TEST_TMP/sync-before.json"
"$ROOT/scripts/harness-sync-state.sh" plan --root "$SYNC_ROOT" --catalog "$ROOT/templates/managed-files.json" >/dev/null
cmp -s "$TEST_TMP/sync-before.json" "$SYNC_ROOT/.ai-harness/harness.json" || fail "plan leaves the manifest bytes unchanged"
"$ROOT/scripts/harness-sync-state.sh" record --root "$SYNC_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq "[]" "$(jq -c '[keys[] | select(. == "kind" or . == "code_paths" or . == "code_repos" or . == "product_repo")]' "$SYNC_ROOT/.ai-harness/harness.json")" "record adds no repo-kind keys"
"$HMF" validate --root "$SYNC_ROOT" || fail "synced legacy manifest still validates"
pass "sync on a legacy manifest adds no repo-kind fields"

# AC15 새 필드가 있는 manifest는 record 뒤에도 값이 그대로 남는다.
KEEP_ROOT="$(hmf_project sync-keep '{"project_id":"acme","level":"standard","integrations":["codex"],"kind":"product","code_paths":["prototype/**"],"code_repos":["../acme-api"]}')"
mkdir -p "$KEEP_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$KEEP_ROOT/.agents/skills/example/SKILL.md"
KEEP_BEFORE="$(jq -c '{kind, code_paths, code_repos}' "$KEEP_ROOT/.ai-harness/harness.json")"
"$ROOT/scripts/harness-sync-state.sh" record --root "$KEEP_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq "$KEEP_BEFORE" "$(jq -c '{kind, code_paths, code_repos}' "$KEEP_ROOT/.ai-harness/harness.json")" "record keeps product fields"
PR_ROOT="$(hmf_project sync-keep-code '{"project_id":"acme","level":"standard","integrations":["codex"],"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md","branch":"same-as-code"}}')"
mkdir -p "$PR_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$PR_ROOT/.agents/skills/example/SKILL.md"
PR_BEFORE="$(jq -c '.product_repo' "$PR_ROOT/.ai-harness/harness.json")"
"$ROOT/scripts/harness-sync-state.sh" record --root "$PR_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq "$PR_BEFORE" "$(jq -c '.product_repo' "$PR_ROOT/.ai-harness/harness.json")" "record keeps product_repo"
pass "sync record preserves repo-kind fields"

# AC16 문서 계약: harness-init 매니페스트 형식·sync 절차, 사용자 문서의 필드 표.
SKILL_DOC="$(cat "$ROOT/skills/harness-init/SKILL.md")"
for token in "\`kind\`" code_paths code_repos product_repo same-as-code 'harness-manifest.sh validate' 'classify --root'; do
  assert_contains "$SKILL_DOC" "$token" "harness-init SKILL.md documents $token"
done
WORKFLOWS_DOC="$(cat "$ROOT/docs/workflows.md")"
assert_contains "$WORKFLOWS_DOC" "| 저장소 종류: \`kind\`" "workflows.md field table has kind row"
assert_contains "$WORKFLOWS_DOC" "\`product_repo\`" "workflows.md field table has product_repo row"
CONFIG_DOC="$(cat "$ROOT/docs/configuration.md")"
for token in '"kind": "product"' code_paths code_repos product_repo same-as-code 'harness-manifest.sh validate'; do
  assert_contains "$CONFIG_DOC" "$token" "configuration.md documents $token"
done
pass "docs describe the repo-kind manifest fields"

# product-repo를 돌려 exit·stdout·stderr를 남긴다.
hmf_product_repo() { # root
  hmf_code=0
  "$HMF" product-repo --root "$1" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}

# AC17-a product_repo.path가 git 저장소면 세 줄을 내고 경고가 없다.
PRODUCT_JSON='{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md","branch":"same-as-code"}}'
PR_LINK_ROOT="$(hmf_project linked/acme "$PRODUCT_JSON")"
mkdir -p "$TEST_TMP/linked/acme-product"
git -C "$TEST_TMP/linked/acme-product" init -q
hmf_product_repo "$PR_LINK_ROOT"
assert_eq 0 "$hmf_code" "product-repo exit with existing repo"
assert_eq "../acme-product
policies/**/*.md
same-as-code" "$(cat "$TEST_TMP/hmf.out")" "product-repo prints path, policy_glob, branch"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "existing product repo prints no warning"
ABS_ROOT="$(hmf_project linked-abs "{\"product_repo\":{\"path\":\"$TEST_TMP/linked/acme-product\",\"policy_glob\":\"policies/**/*.md\"}}")"
hmf_product_repo "$ABS_ROOT"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "absolute product path is checked as-is"
pass "product-repo prints the link for an existing product repo"

# AC17-b 경로가 없거나 git 저장소가 아니면 stderr 경고, exit 0, stdout은 같다.
PR_MISSING_ROOT="$(hmf_project missing/acme "$PRODUCT_JSON")"
hmf_product_repo "$PR_MISSING_ROOT"
assert_eq 0 "$hmf_code" "product-repo exit with missing path"
assert_eq "../acme-product
policies/**/*.md
same-as-code" "$(cat "$TEST_TMP/hmf.out")" "missing path still prints the link"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path" "missing path warns"
PR_PLAIN_ROOT="$(hmf_project plain/acme "$PRODUCT_JSON")"
mkdir -p "$TEST_TMP/plain/acme-product"
hmf_product_repo "$PR_PLAIN_ROOT"
assert_eq 0 "$hmf_code" "product-repo exit with non-git directory"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path" "non-git directory warns"
pass "product-repo warns and continues when the product repo is absent"

# AC17-c branch를 생략하면 same-as-code로 읽는다.
hmf_product_repo "$NOBRANCH_ROOT"
assert_eq same-as-code "$(sed -n 3p "$TEST_TMP/hmf.out")" "omitted branch reads as same-as-code"
pass "product-repo defaults branch to same-as-code"

# AC17-d product_repo가 없거나 기획 저장소면 아무것도 내지 않는다.
for root in "$LEGACY_ROOT" "$PRODUCT_ROOT"; do
  hmf_product_repo "$root"
  assert_eq 0 "$hmf_code" "product-repo exit without product_repo ($root)"
  assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "no product_repo prints nothing ($root)"
  assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "no product_repo warns nothing ($root)"
done
pass "product-repo is silent without product_repo"

# AC17-e 잘못된 manifest는 exit 1, 인자 오류는 exit 2와 usage.
BAD_PR_ROOT="$(hmf_project bad-product-repo '{"product_repo":{"path":"../acme-product","policy_glob":""}}')"
hmf_product_repo "$BAD_PR_ROOT"
assert_eq 1 "$hmf_code" "product-repo on invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.policy_glob" "invalid manifest names the field"
code=0; "$HMF" product-repo --root "$PR_LINK_ROOT" --path a >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "product-repo with --path"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "product-repo --path prints usage"
code=0; hmf_nogit product-repo >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "product-repo without --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "product-repo" "usage lists product-repo"
pass "product-repo exits 1 on invalid manifest and 2 on usage errors"

# AC18 harness-init 생성 규칙: product_repo가 있을 때만 Preflight·domain.md·docs-updater가 달라진다.
for token in 'harness-manifest.sh product-repo' 'git -C <product> show <branch>:<path>' '정책 절' '정책 쪽 변경' "\`product_repo\`가 없으면 지금 생성물과 같다"; do
  assert_contains "$SKILL_DOC" "$token" "harness-init SKILL.md documents $token"
done
[[ "$SKILL_DOC" != *'#764에서 다룬다'* ]] || fail "SKILL.md still defers to #764"
pass "harness-init describes the product_repo generation rules"

# AC19 사용자 문서: product-repo 명령과 Preflight 효과.
for token in 'product-repo --root' 'Preflight' 'git -C <product> show <branch>:<path>'; do
  assert_contains "$CONFIG_DOC" "$token" "configuration.md documents $token"
done
[[ "$CONFIG_DOC" != *'#764에서 다룹니다'* ]] || fail "configuration.md still defers to #764"
pass "configuration.md describes the product_repo effect"

# AC20 sync: product-repo 경고와 보호 파일 개선 diff 행.
SYNC_SECTION="$(sed -n '/저장소 종류 필드 검증/,/후속 제안(.suggestions.)/p' "$ROOT/skills/harness-init/SKILL.md")"
for token in 'product-repo --root .' '보호 파일 후속 조치' '개선 diff' '--apply'; do
  assert_contains "$SYNC_SECTION" "$token" "sync section documents $token"
done
pass "sync reports product_repo warnings and protected-file diffs"

# AC21 기획 저장소 설정 product(#766): kind product에서만, policy_glob 필수, 켠 가드는 필요한 필드가 있어야 한다.
PRODUCT_CFG='{"kind":"product","product":{"policy_glob":"policies/**/*.md"}}'
code=0
"$HMF" validate --root "$(hmf_project product-cfg "$PRODUCT_CFG")" >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 0 "$code" "product with only policy_glob validates"
hmf_invalid '{"product":{"policy_glob":"policies/**/*.md"}}' 'product: allowed only with kind "product"' "product without kind"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","guards":["template-check"]}}' 'product.template: required' "template-check without template"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","guards":["commit-issue-key"]}}' 'product.issue_key: required' "commit-issue-key without issue_key"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","guards":["protected-push"]}}' 'product.doc_protection' "protected-push without doc_protection"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","guards":["unknown"]}}' 'product.guards: unknown guard' "unknown guard"
hmf_invalid '{"kind":"product","product":{"template":"t.md"}}' 'product.policy_glob: required' "product without policy_glob"
pass "manifest product settings validate guards against their required fields"

# #798 product.node_skills: policy_apply·story 노드 스킬 덮어쓰기(둘 다 선택, 비어 있지 않은 문자열).
for skills in '{"policy_apply":"acme-policy-apply"}' '{"policy_apply":"acme-policy-apply","story":"acme-story"}' '{"story":"issue story-sync"}'; do
  NS_ROOT="$(hmf_project "node-skills-$RANDOM" "{\"kind\":\"product\",\"product\":{\"policy_glob\":\"p\",\"node_skills\":$skills}}")"
  NS_CODE=0
  "$HMF" validate --root "$NS_ROOT" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || NS_CODE=$?
  assert_eq "0::" "$NS_CODE:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "valid node_skills $skills passes silently"
done
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":"acme-story"}}' 'product.node_skills: must be an object {policy_apply, story}' "node_skills string"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":["acme-story"]}}' 'product.node_skills: must be an object {policy_apply, story}' "node_skills array"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":{"research":"acme-research"}}}' 'product.node_skills: unknown node "research" (allowed: policy_apply, story)' "node_skills unknown node"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":{"story":""}}}' 'product.node_skills.story: must be a non-empty string' "node_skills empty value"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":{"policy_apply":3}}}' 'product.node_skills.policy_apply: must be a non-empty string' "node_skills number value"
hmf_invalid '{"product":{"policy_glob":"p","node_skills":{"story":"acme-story"}}}' 'product: allowed only with kind "product"' "node_skills on a code repository"
pass "manifest product.node_skills validates node names and skill values (#798)"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":{"story":"   "}}}' 'product.node_skills.story: must be a skill name, optionally followed by arguments ("<skill> <arguments>"), without control characters' "node_skills blank value (#1294)"
hmf_invalid '{"kind":"product","product":{"policy_glob":"p","node_skills":{"story":"issue\tstory-sync"}}}' 'product.node_skills.story: must be a skill name, optionally followed by arguments ("<skill> <arguments>"), without control characters' "node_skills control character (#1294)"
pass "manifest product.node_skills rejects blank values and control characters (#1294)"

# design-system을 돌려 exit·stdout·stderr를 남긴다(#768).
hmf_design_system() { # root
  hmf_code=0
  "$HMF" design-system --root "$1" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}

# AC-M1 design_system이 없는 manifest는 validate·design-system 모두 조용하다.
"$HMF" validate --root "$LEGACY_ROOT" >"$TEST_TMP/hmf.out" 2>&1 || fail "legacy manifest validates without design_system"
assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "legacy validate stays silent"
hmf_design_system "$LEGACY_ROOT"
assert_eq 0 "$hmf_code" "design-system exit without the field"
assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "design-system prints nothing without the field"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "design-system warns nothing without the field"
pass "design-system is silent without design_system"

# AC-M2 rules·package·tokens(배열)는 탭 구분 줄로, tokens 문자열은 한 줄로 나온다.
DS_ROOT="$(hmf_project ds-full '{"design_system":{"rules":"docs/design-system.md","package":"@acme/ui","tokens":["src/tokens.css","tokens.json"]}}')"
"$HMF" validate --root "$DS_ROOT" || fail "full design_system validates"
hmf_design_system "$DS_ROOT"
assert_eq 0 "$hmf_code" "design-system exit with full field"
assert_eq "$(printf 'rules\trepo\tdocs/design-system.md\npackage\t@acme/ui\ntokens\tsrc/tokens.css\ntokens\ttokens.json')" "$(cat "$TEST_TMP/hmf.out")" "design-system prints rules, package, tokens lines"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "repo rules print no warning"
DS_STR_ROOT="$(hmf_project ds-tokens-str '{"design_system":{"tokens":"src/tokens.css"}}')"
hmf_design_system "$DS_STR_ROOT"
assert_eq "$(printf 'tokens\tsrc/tokens.css')" "$(cat "$TEST_TMP/hmf.out")" "string tokens print one line"
pass "design-system prints the location lines"

# AC-M3 product_repo: 규칙 문서는 product_repo 출처로 나오고, 기획 저장소가 있으면 경고가 없다.
DS_PR_JSON='{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md"},"design_system":{"rules":"product_repo:design/rules.md"}}'
DS_PR_ROOT="$(hmf_project ds-linked/acme "$DS_PR_JSON")"
mkdir -p "$TEST_TMP/ds-linked/acme-product"
git -C "$TEST_TMP/ds-linked/acme-product" init -q
"$HMF" validate --root "$DS_PR_ROOT" || fail "product_repo rules validate"
hmf_design_system "$DS_PR_ROOT"
assert_eq 0 "$hmf_code" "design-system exit with product_repo rules"
assert_eq "$(printf 'rules\tproduct_repo\tdesign/rules.md')" "$(cat "$TEST_TMP/hmf.out")" "product_repo rules line"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "existing product repo prints no warning"
pass "design-system resolves product_repo: rules"

# AC-M4 기획 저장소가 없으면 같은 출력에 경고 한 줄, exit 0.
DS_PR_MISSING_ROOT="$(hmf_project ds-missing/acme "$DS_PR_JSON")"
hmf_design_system "$DS_PR_MISSING_ROOT"
assert_eq 0 "$hmf_code" "design-system exit with missing product repo"
assert_eq "$(printf 'rules\tproduct_repo\tdesign/rules.md')" "$(cat "$TEST_TMP/hmf.out")" "missing product repo keeps stdout"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path:" "missing product repo warns"
assert_eq 1 "$(wc -l <"$TEST_TMP/hmf.err" | tr -d ' ')" "missing product repo warns once"
pass "design-system warns and continues without the product repo"

# AC-M5 design_system 형식 위반은 exit 1과 필드명이 든 stderr.
hmf_invalid '{"design_system":["docs/a.md"]}' design_system "design_system array"
hmf_invalid '{"design_system":"docs/a.md"}' design_system "design_system string"
hmf_invalid '{"design_system":{}}' design_system "design_system empty object"
hmf_invalid '{"design_system":{"rules":""}}' design_system.rules "rules empty"
hmf_invalid '{"design_system":{"rules":"/abs.md"}}' design_system.rules "rules absolute"
hmf_invalid '{"design_system":{"rules":"../x.md"}}' design_system.rules "rules dotdot"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"design_system":{"rules":"product_repo:"}}' design_system.rules "rules empty product_repo path"
hmf_invalid '{"design_system":{"rules":"product_repo:a.md"}}' design_system.rules "rules prefix without product_repo"
hmf_invalid '{"kind":"product","design_system":{"rules":"product_repo:a.md"}}' design_system.rules "rules prefix on product kind"
hmf_invalid '{"design_system":{"package":""}}' design_system.package "package empty"
hmf_invalid '{"design_system":{"tokens":[]}}' design_system.tokens "tokens empty array"
hmf_invalid '{"design_system":{"tokens":[""]}}' design_system.tokens "tokens empty entry"
hmf_invalid '{"design_system":{"tokens":"/abs"}}' design_system.tokens "tokens absolute"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"design_system":{"tokens":"product_repo:t.css"}}' design_system.tokens "tokens product_repo prefix"
pass "invalid design_system exits 1 and names the field"

# AC-M6 기획 저장소는 접두어 없는 rules를 쓸 수 있다.
DS_PRODUCT_ROOT="$(hmf_project ds-product '{"kind":"product","design_system":{"rules":"design/rules.md"}}')"
"$HMF" validate --root "$DS_PRODUCT_ROOT" || fail "product kind with plain rules validates"
pass "product kind accepts plain design_system.rules"

# AC-M7 design-system 인자 오류는 exit 2와 usage, usage에 design-system이 있다.
code=0; "$HMF" design-system --root "$DS_ROOT" --path a >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "design-system with --path"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "design-system --path prints usage"
code=0; hmf_nogit design-system >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "design-system without --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "design-system" "usage lists design-system"
BAD_DS_ROOT="$(hmf_project bad-ds '{"design_system":{}}')"
hmf_design_system "$BAD_DS_ROOT"
assert_eq 1 "$hmf_code" "design-system on invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: design_system" "design-system names the violation"
pass "design-system exits 1 on invalid manifest and 2 on usage errors"

# AC-M8 sync record는 design_system을 보존하고, 없으면 만들지 않는다.
DS_KEEP_ROOT="$(hmf_project sync-keep-ds '{"project_id":"acme","level":"standard","integrations":["codex"],"design_system":{"rules":"docs/design-system.md","package":"@acme/ui","tokens":["src/tokens.css"]}}')"
mkdir -p "$DS_KEEP_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$DS_KEEP_ROOT/.agents/skills/example/SKILL.md"
DS_KEEP_BEFORE="$(jq -c '.design_system' "$DS_KEEP_ROOT/.ai-harness/harness.json")"
"$ROOT/scripts/harness-sync-state.sh" record --root "$DS_KEEP_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq "$DS_KEEP_BEFORE" "$(jq -c '.design_system' "$DS_KEEP_ROOT/.ai-harness/harness.json")" "record keeps design_system"
DS_NONE_ROOT="$(hmf_project sync-no-ds '{"project_id":"acme","level":"standard","integrations":["codex"]}')"
mkdir -p "$DS_NONE_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$DS_NONE_ROOT/.agents/skills/example/SKILL.md"
"$ROOT/scripts/harness-sync-state.sh" record --root "$DS_NONE_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq false "$(jq 'has("design_system")' "$DS_NONE_ROOT/.ai-harness/harness.json")" "record adds no design_system"
pass "sync record preserves design_system and never adds it"

# AC-D1 문서 계약: design_system 필드와 design-system 명령.
for token in design_system 'product_repo:' 'harness-manifest.sh design-system'; do
  assert_contains "$CONFIG_DOC" "$token" "configuration.md documents $token"
done
assert_contains "$WORKFLOWS_DOC" "| 디자인 시스템 위치: \`design_system\`" "workflows.md field table has design_system row"
assert_contains "$SKILL_DOC" design_system "harness-init SKILL.md documents design_system"
pass "docs describe the design_system manifest field"

# T12(#777) issue_source 라벨 설정: exclude_labels·priority_labels는 문자열 배열(빈 문자열·쉼표 불가), state_labels는 8개 상태 키의
# 객체(값은 같은 형식, 중복·제어 라벨 불가 — 규칙은 scripts/issue-labels.jq). 위반은 harness.json: issue_source.<키>와 exit 1, 올바른 세 키는 valid.
hmf_invalid '{"issue_source":{"source":"github","exclude_labels":"blocked"}}' issue_source.exclude_labels "exclude_labels string"
hmf_invalid '{"issue_source":{"source":"github","exclude_labels":["blocked",""]}}' issue_source.exclude_labels "exclude_labels empty entry"
hmf_invalid '{"issue_source":{"source":"github","priority_labels":["p0",1]}}' issue_source.priority_labels "priority_labels number entry"
hmf_invalid '{"issue_source":{"source":"github","state_labels":["in-progress"]}}' issue_source.state_labels "state_labels array"
hmf_invalid '{"issue_source":{"source":"github","state_labels":{"wip":"in-progress"}}}' issue_source.state_labels "state_labels unknown state"
hmf_invalid '{"issue_source":{"source":"github","state_labels":{"working":""}}}' issue_source.state_labels "state_labels empty value"
hmf_invalid '{"issue_source":{"source":"github","state_labels":{"working":"wip","needs-review":"wip"}}}' issue_source.state_labels "state_labels duplicate value"
hmf_invalid '{"issue_source":{"source":"github","state_labels":{"working":"a,b"}}}' issue_source.state_labels "state_labels comma value"
hmf_invalid '{"issue_source":{"source":"github","state_labels":{"working":"harness:auto"}}}' issue_source.state_labels "state_labels control label"
LABELS_ROOT="$(hmf_project issue-labels '{"issue_source":{"source":"github","exclude_labels":[],"priority_labels":["p0","p1"],"state_labels":{"working":"in-progress","needs-review":"in-review"}}}')"
"$HMF" validate --root "$LABELS_ROOT" || fail "issue_source label settings validate"
pass "issue_source label settings are validated"

# T13(#799) entrypoints: Claude 진입점 위치. {claude: ".claude/commands" | "none"} 객체만 받고 두 저장소 종류 공통이다.
EP_ROOT="$(hmf_project entrypoints-none '{"entrypoints":{"claude":"none"}}')"
code=0; out="$("$HMF" validate --root "$EP_ROOT")" || code=$?
assert_eq 0 "$code" "entrypoints none validates"
assert_eq "" "$out" "entrypoints none prints nothing"
EP_DEFAULT_ROOT="$(hmf_project entrypoints-default '{"entrypoints":{"claude":".claude/commands"}}')"
"$HMF" validate --root "$EP_DEFAULT_ROOT" || fail "entrypoints default location validates"
EP_PRODUCT_ROOT="$(hmf_project entrypoints-product '{"kind":"product","entrypoints":{"claude":"none"}}')"
"$HMF" validate --root "$EP_PRODUCT_ROOT" || fail "entrypoints on product kind validates"
hmf_invalid '{"entrypoints":"none"}' 'entrypoints: must be an object {claude}' "entrypoints string"
hmf_invalid '{"entrypoints":{"claude":"x"}}' 'entrypoints.claude: must be ".claude/commands" or "none"' "entrypoints unknown value"
hmf_invalid '{"entrypoints":{"codex":"none"}}' 'entrypoints: unknown integration "codex" (allowed: claude)' "entrypoints unknown integration"
# shellcheck disable=SC2016  # 백틱은 마크다운 리터럴, 확장 의도 아님
assert_contains "$CONFIG_DOC" '| `entrypoints`' "configuration.md field table has entrypoints row"
pass "entrypoints manifest field is validated"

# T14(#445) ux_writing.rules: UX 라이팅 규칙 문서 위치. ux-writing은 design-system과 같은 rules 줄을 내고, 필드가 없으면 조용하다.
hmf_ux_writing() { # root
  hmf_code=0
  "$HMF" ux-writing --root "$1" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}
hmf_ux_writing "$LEGACY_ROOT"
assert_eq 0 "$hmf_code" "ux-writing exit without the field"
assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "ux-writing prints nothing without the field"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "ux-writing warns nothing without the field"
UXW_ROOT="$(hmf_project uxw-repo '{"ux_writing":{"rules":"docs/copy.md"}}')"
"$HMF" validate --root "$UXW_ROOT" || fail "repo-relative ux_writing.rules validates"
hmf_ux_writing "$UXW_ROOT"
assert_eq 0 "$hmf_code" "ux-writing exit with a repo path"
assert_eq "$(printf 'rules\trepo\tdocs/copy.md')" "$(cat "$TEST_TMP/hmf.out")" "ux-writing repo rules line"
UXW_PR_JSON='{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md"},"ux_writing":{"rules":"product_repo:ux-writing/b2b.md"}}'
UXW_PR_ROOT="$(hmf_project uxw-linked/acme "$UXW_PR_JSON")"
mkdir -p "$TEST_TMP/uxw-linked/acme-product"
git -C "$TEST_TMP/uxw-linked/acme-product" init -q
hmf_ux_writing "$UXW_PR_ROOT"
assert_eq 0 "$hmf_code" "ux-writing exit with product_repo rules"
assert_eq "$(printf 'rules\tproduct_repo\tux-writing/b2b.md')" "$(cat "$TEST_TMP/hmf.out")" "ux-writing product_repo rules line"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "ux-writing: existing product repo prints no warning"
pass "ux-writing prints the rules location line"

# T15(#445) 기획 저장소가 이 PC에 없으면 같은 출력에 기존 경고 한 줄, exit 0.
UXW_PR_MISSING_ROOT="$(hmf_project uxw-missing/acme "$UXW_PR_JSON")"
hmf_ux_writing "$UXW_PR_MISSING_ROOT"
assert_eq 0 "$hmf_code" "ux-writing exit with missing product repo"
assert_eq "$(printf 'rules\tproduct_repo\tux-writing/b2b.md')" "$(cat "$TEST_TMP/hmf.out")" "ux-writing: missing product repo keeps stdout"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path: ../acme-product is not a git repository on this machine" "ux-writing: missing product repo warns"
assert_eq 1 "$(wc -l <"$TEST_TMP/hmf.err" | tr -d ' ')" "ux-writing: missing product repo warns once"
pass "ux-writing warns and continues without the product repo"

# T16(#445) ux_writing 형식 위반은 exit 1과 필드명이 든 stderr. 규칙은 design_system.rules와 같다.
hmf_invalid '{"ux_writing":{"rules":""}}' ux_writing.rules "ux rules empty"
hmf_invalid '{"ux_writing":{"rules":"/abs.md"}}' ux_writing.rules "ux rules absolute"
hmf_invalid '{"ux_writing":{"rules":"a/../b.md"}}' ux_writing.rules "ux rules dotdot"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"ux_writing":{"rules":"product_repo:"}}' ux_writing.rules "ux rules empty product_repo path"
hmf_invalid '{"ux_writing":{"rules":"product_repo:x.md"}}' ux_writing.rules "ux rules prefix without product_repo"
hmf_invalid '{"kind":"product","ux_writing":{"rules":"product_repo:x.md"}}' ux_writing.rules "ux rules prefix on product kind"
hmf_invalid '{"ux_writing":"docs/copy.md"}' ux_writing "ux_writing string"
hmf_invalid '{"ux_writing":{}}' ux_writing "ux_writing without rules"
UXW_BAD_ROOT="$(hmf_project uxw-bad '{"ux_writing":{}}')"
hmf_ux_writing "$UXW_BAD_ROOT"
assert_eq 1 "$hmf_code" "ux-writing on invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: ux_writing" "ux-writing names the violation"
code=0; hmf_nogit ux-writing >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "ux-writing without --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "ux-writing" "usage lists ux-writing"
UXW_PRODUCT_ROOT="$(hmf_project uxw-product '{"kind":"product","ux_writing":{"rules":"ux-writing/b2c.md"}}')"
"$HMF" validate --root "$UXW_PRODUCT_ROOT" || fail "product kind accepts plain ux_writing.rules"
pass "invalid ux_writing exits 1 and names the field"

# T17(#445) 문서 계약: ux_writing 필드.
assert_contains "$CONFIG_DOC" 'ux_writing' "configuration.md documents ux_writing"
assert_contains "$CONFIG_DOC" 'harness-manifest.sh ux-writing' "configuration.md documents the ux-writing command"
assert_contains "$WORKFLOWS_DOC" "\`ux_writing\`" "workflows.md field table has ux_writing row"
assert_contains "$SKILL_DOC" ux_writing "harness-init SKILL.md documents ux_writing"
pass "docs describe the ux_writing manifest field"

# #549 이 저장소 .ai-harness/harness.json의 managed_files 기록 hash가 실제 파일과 같다. 생성물만 고치고 hash를 다시 기록하지 않으면
# 다음 sync가 사용자가 고친 파일로 오인한다. 단 copy 생성물이 원본(templates/)과 바이트가 같으면 sync plan이 최신으로 보므로(#1030)
# 기록 hash가 낡아도 된다 — 생성물을 고치는 PR이 hash 줄을 다시 쓰지 않아야 같은 생성물을 고친 PR끼리 그 줄에서 충돌하지 않는다.
MH_FILES="$(jq -r '.managed_files // {} | keys[]' "$ROOT/.ai-harness/harness.json")"
[[ -n "$MH_FILES" ]] || fail "harness.json lists managed_files"
while IFS= read -r MH_PATH; do
  [[ -f "$ROOT/$MH_PATH" ]] || fail "managed file is missing: $MH_PATH"
  MH_SUM="$({ shasum -a 256 "$ROOT/$MH_PATH" 2>/dev/null || sha256sum "$ROOT/$MH_PATH"; } | awk '{print $1}')"
  MH_REC="$(jq -r --arg p "$MH_PATH" '.managed_files[$p].content_sha256' "$ROOT/.ai-harness/harness.json")"
  MH_SRC="$(jq -r --arg p "$MH_PATH" '[.artifacts[] | select(.path == $p and .mode == "copy") | .source][0] // empty' "$ROOT/templates/managed-files.json")"
  [[ "$MH_SUM" == "$MH_REC" ]] || { [[ -n "$MH_SRC" ]] && cmp -s "$ROOT/$MH_PATH" "$ROOT/$MH_SRC"; } || fail "managed file hash differs from harness.json: $MH_PATH (recorded=$MH_REC actual=$MH_SUM) — re-record with harness-sync-state.sh record --keep-version --file $MH_PATH"
done <<<"$MH_FILES"
pass "every managed file in this repository matches its recorded content_sha256 or, for a copy, its source (#549, #1030)"

# #955 링크된 git worktree(<ws>/worktrees/X-1/acme-web)에서 상대 product_repo.path(../acme-product)는 worktree 옆에 없으므로
# 메인 worktree 루트 기준으로 한 번 더 찾는다. 그렇게 찾았을 때만 path 줄이 절대 경로이고, 메인 체크아웃 출력은 그대로다.
WT_JSON='{"product_repo":{"path":"../acme-product","policy_glob":"policies/**/*.md"},"ux_writing":{"rules":"product_repo:ux/rules.md"},"design_system":{"rules":"product_repo:design/rules.md"}}'
hmf_worktree_ws() { # ws-name
  local main="$TEST_TMP/$1/acme-web"
  mkdir -p "$main/.ai-harness"
  printf '%s\n' "$WT_JSON" >"$main/.ai-harness/harness.json"
  git -C "$main" init -q
  git -C "$main" add -A
  git -C "$main" -c user.email=test@example.com -c user.name=t commit -qm init
  git -C "$main" worktree add -q -b X-1 "$TEST_TMP/$1/worktrees/X-1/acme-web" 2>/dev/null
}
hmf_worktree_ws wt
mkdir -p "$TEST_TMP/wt/acme-product"
git -C "$TEST_TMP/wt/acme-product" init -q
WT_ROOT="$TEST_TMP/wt/worktrees/X-1/acme-web"
WT_PRODUCT_ABS="$(cd "$TEST_TMP/wt/acme-product" && pwd -P)"
for sub in product-repo ux-writing design-system; do
  code=0
  "$HMF" "$sub" --root "$WT_ROOT" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || code=$?
  assert_eq 0 "$code" "worktree $sub exit"
  assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "worktree $sub finds the product repo next to the main worktree"
done
hmf_product_repo "$WT_ROOT"
assert_eq "$WT_PRODUCT_ABS" "$(sed -n 1p "$TEST_TMP/hmf.out")" "worktree product-repo prints the resolved absolute path"
assert_eq "policies/**/*.md" "$(sed -n 2p "$TEST_TMP/hmf.out")" "worktree product-repo keeps policy_glob"
hmf_product_repo "$TEST_TMP/wt/acme-web"
assert_eq "0|../acme-product|" "$hmf_code|$(sed -n 1p "$TEST_TMP/hmf.out")|$(cat "$TEST_TMP/hmf.err")" "main checkout keeps the written relative path"
pass "product_repo relative path resolves against the main worktree from a linked worktree (#955)"

# #955 worktree 옆에도 메인 worktree 옆에도 기획 저장소가 없으면 지금과 같은 경고 한 줄, exit 0, path는 적힌 값 그대로다.
hmf_worktree_ws wt-none
WT_NONE_ROOT="$TEST_TMP/wt-none/worktrees/X-1/acme-web"
hmf_product_repo "$WT_NONE_ROOT"
assert_eq 0 "$hmf_code" "worktree without product repo exit"
assert_eq "../acme-product" "$(sed -n 1p "$TEST_TMP/hmf.out")" "worktree without product repo prints the written path"
assert_eq 1 "$(grep -c 'harness.json: product_repo.path' "$TEST_TMP/hmf.err")" "worktree without product repo warns once"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "(checked $WT_NONE_ROOT/../acme-product)" "warning names the root-relative path"
pass "linked worktree without a product repo anywhere keeps the existing warning (#955)"

# #970 V1 related_repos: 같은 계약을 쓰는 다른 저장소 목록. 두 저장소 종류 공통이고 contract_paths는 선택이다.
RR_JSON='{"related_repos":[{"name":"acme-api","path":"../acme-api","contract_paths":["src/main/java/com/acme/api/dto"]}]}'
for rr_json in "$RR_JSON" \
  '{"kind":"product","related_repos":[{"name":"acme-api","path":"../acme-api","contract_paths":["src/main/java/com/acme/api/dto"]}]}' \
  '{"related_repos":[{"name":"acme-api","path":"/abs/acme-api"},{"name":"acme-web","path":"../acme-web","contract_paths":[]}]}'; do
  code=0
  "$HMF" validate --root "$(hmf_project "rr-valid-$RANDOM" "$rr_json")" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || code=$?
  assert_eq "0::" "$code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "related_repos validates silently: $rr_json"
done
pass "related_repos validates on code and product repositories (#970)"

# #970 V2 related_repos 형식 위반은 exit 1과 harness.json: related_repos… 줄.
hmf_invalid '{"related_repos":{"name":"acme-api","path":"../acme-api"}}' 'related_repos: must be an array of {name, path, contract_paths}' "related_repos object"
hmf_invalid '{"related_repos":["../acme-api"]}' 'related_repos[0]: must be an object' "related_repos string entry"
hmf_invalid '{"related_repos":[{"path":"../acme-api"}]}' 'related_repos[0].name: required non-empty string' "related_repos missing name"
hmf_invalid '{"related_repos":[{"name":"acme-api","path":""}]}' 'related_repos[0].path: required non-empty string' "related_repos empty path"
hmf_invalid '{"related_repos":[{"name":"acme-api","path":"../acme-api","contract_paths":["/etc"]}]}' 'related_repos[0].contract_paths' "contract_paths absolute"
hmf_invalid '{"related_repos":[{"name":"acme-api","path":"../acme-api","contract_paths":["../x"]}]}' 'related_repos[0].contract_paths' "contract_paths dotdot"
hmf_invalid '{"related_repos":[{"name":"acme-api","path":"../acme-api","contract_paths":"src/dto"}]}' 'related_repos[0].contract_paths' "contract_paths string"
hmf_invalid '{"related_repos":[{"name":"acme-api","path":"../a"},{"name":"acme-api","path":"../b"}]}' 'related_repos[1].name: duplicate' "related_repos duplicate name"
pass "invalid related_repos exits 1 and names the field (#970)"

# #970 V4 sync(plan·record)는 related_repos를 바이트 그대로 남긴다.
RR_KEEP_ROOT="$(hmf_project sync-keep-rr "{\"project_id\":\"acme\",\"level\":\"standard\",\"integrations\":[\"codex\"],${RR_JSON#\{}")"
mkdir -p "$RR_KEEP_ROOT/.agents/skills/example"
printf '%s\n' 'generated' >"$RR_KEEP_ROOT/.agents/skills/example/SKILL.md"
cp "$RR_KEEP_ROOT/.ai-harness/harness.json" "$TEST_TMP/rr-before.json"
"$ROOT/scripts/harness-sync-state.sh" plan --root "$RR_KEEP_ROOT" --catalog "$ROOT/templates/managed-files.json" >/dev/null
cmp -s "$TEST_TMP/rr-before.json" "$RR_KEEP_ROOT/.ai-harness/harness.json" || fail "plan leaves related_repos bytes unchanged"
RR_BEFORE="$(jq -c '.related_repos' "$RR_KEEP_ROOT/.ai-harness/harness.json")"
"$ROOT/scripts/harness-sync-state.sh" record --root "$RR_KEEP_ROOT" --version 0.2.0 --file .agents/skills/example/SKILL.md
assert_eq "$RR_BEFORE" "$(jq -c '.related_repos' "$RR_KEEP_ROOT/.ai-harness/harness.json")" "record keeps related_repos"
pass "sync plan and record preserve related_repos (#970)"

# related-repos를 돌려 exit·stdout·stderr를 남긴다.
hmf_related_repos() { # root
  hmf_code=0
  "$HMF" related-repos --root "$1" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}

# #970 V3-a path가 git 저장소면 repo 줄과 contract 줄을 내고 경고가 없다.
RR_LINK_ROOT="$(hmf_project rr-linked/acme "$RR_JSON")"
mkdir -p "$TEST_TMP/rr-linked/acme-api"
git -C "$TEST_TMP/rr-linked/acme-api" init -q
hmf_related_repos "$RR_LINK_ROOT"
assert_eq 0 "$hmf_code" "related-repos exit with existing repo"
assert_eq "$(printf 'repo\tacme-api\t../acme-api\ncontract\tacme-api\tsrc/main/java/com/acme/api/dto')" "$(cat "$TEST_TMP/hmf.out")" "related-repos prints repo and contract lines"
assert_eq "" "$(cat "$TEST_TMP/hmf.err")" "existing related repo prints no warning"
pass "related-repos prints the repo and its contract paths (#970)"

# #970 V3-b path가 없으면 stdout은 비고 stderr에 경고 한 줄, exit 0. 여러 저장소 중 없는 것만 빠진다.
RR_MISSING_ROOT="$(hmf_project rr-missing/acme "$RR_JSON")"
hmf_related_repos "$RR_MISSING_ROOT"
assert_eq 0 "$hmf_code" "related-repos exit with missing path"
assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "missing related repo prints nothing on stdout"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: related_repos.path: ../acme-api is not a git repository on this machine (checked $RR_MISSING_ROOT/../acme-api); continuing without acme-api" "missing related repo warns"
assert_eq 1 "$(wc -l <"$TEST_TMP/hmf.err" | tr -d ' ')" "missing related repo warns once"
RR_MIX_ROOT="$(hmf_project rr-linked/acme-mix '{"related_repos":[{"name":"acme-web","path":"../acme-web"},{"name":"acme-api","path":"../acme-api"}]}')"
hmf_related_repos "$RR_MIX_ROOT"
assert_eq "0|$(printf 'repo\tacme-api\t../acme-api')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "only the existing related repo is printed"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "continuing without acme-web" "the missing related repo is named"
pass "related-repos warns and continues without a missing repo (#970)"

# #970 V3-c 필드가 없으면 무출력, 잘못된 manifest는 exit 1, 인자 오류는 exit 2와 usage.
hmf_related_repos "$LEGACY_ROOT"
assert_eq "0||" "$hmf_code|$(cat "$TEST_TMP/hmf.out")|$(cat "$TEST_TMP/hmf.err")" "related-repos is silent without the field"
hmf_related_repos "$(hmf_project rr-bad '{"related_repos":[{"name":"acme-api"}]}')"
assert_eq 1 "$hmf_code" "related-repos on invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: related_repos[0].path" "related-repos names the violation"
code=0; hmf_nogit related-repos >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "related-repos without --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "related-repos" "usage lists related-repos"
pass "related-repos is silent without the field and exits 1 on invalid manifest (#970)"

# #970 V3-d 링크된 worktree에서 상대 path는 메인 worktree 기준 절대 경로로 낸다(product-repo와 같은 규칙, #955).
RR_WT_MAIN="$TEST_TMP/rr-wt/acme-web"
mkdir -p "$RR_WT_MAIN/.ai-harness"
printf '%s\n' "$RR_JSON" >"$RR_WT_MAIN/.ai-harness/harness.json"
git -C "$RR_WT_MAIN" init -q
git -C "$RR_WT_MAIN" add -A
git -C "$RR_WT_MAIN" -c user.email=test@example.com -c user.name=t commit -qm init
git -C "$RR_WT_MAIN" worktree add -q -b X-1 "$TEST_TMP/rr-wt/worktrees/X-1/acme-web" 2>/dev/null
mkdir -p "$TEST_TMP/rr-wt/acme-api"
git -C "$TEST_TMP/rr-wt/acme-api" init -q
hmf_related_repos "$TEST_TMP/rr-wt/worktrees/X-1/acme-web"
assert_eq "0|" "$hmf_code|$(cat "$TEST_TMP/hmf.err")" "worktree related-repos finds the repo next to the main worktree"
assert_eq "$(printf 'repo\tacme-api\t%s' "$(cd "$TEST_TMP/rr-wt/acme-api" && pwd -P)")" "$(sed -n 1p "$TEST_TMP/hmf.out")" "worktree related-repos prints the resolved absolute path"
pass "related_repos relative path resolves against the main worktree (#970)"

# #970 V5 문서 계약: related_repos 필드와 related-repos 명령.
for token in related_repos 'harness-manifest.sh related-repos' 'git -C <path> show <ref>:<file>'; do
  assert_contains "$SKILL_DOC" "$token" "harness-init SKILL.md documents $token"
done
for token in related_repos 'harness-manifest.sh related-repos'; do
  assert_contains "$CONFIG_DOC" "$token" "configuration.md documents $token"
done
assert_contains "$WORKFLOWS_DOC" "\`related_repos\`" "workflows.md field table has related_repos row"
assert_contains "$SYNC_SECTION" related_repos "sync field validation lists related_repos"
pass "docs describe the related_repos manifest field (#970)"

# design-system --surface·design-surfaces를 돌려 exit·stdout·stderr를 남긴다(#1033).
hmf_surface() { # root id
  hmf_code=0
  "$HMF" design-system --root "$1" --surface "$2" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}
hmf_surfaces() { # root
  hmf_code=0
  "$HMF" design-surfaces --root "$1" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}

# #1033 S1 surfaces가 없으면 design-system 출력은 그대로이고 design-surfaces는 조용하다. 없는 표면은 exit 1.
hmf_design_system "$DS_ROOT"
assert_eq "0|$(printf 'rules\trepo\tdocs/design-system.md\npackage\t@acme/ui\ntokens\tsrc/tokens.css\ntokens\ttokens.json')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "design-system output unchanged without surfaces"
hmf_surfaces "$DS_ROOT"
assert_eq "0||" "$hmf_code|$(cat "$TEST_TMP/hmf.out")|$(cat "$TEST_TMP/hmf.err")" "design-surfaces is silent without surfaces"
hmf_surface "$LEGACY_ROOT" x
assert_eq 1 "$hmf_code" "design-system --surface on a manifest without surfaces"
pass "manifest without surfaces keeps the design-system output (#1033)"

# #1033 S2 표면 두 개: admin은 자기 값, customer는 rules·package를 물려받는다. tokens는 늘 최상위 값이다.
SURF_JSON='{"design_system":{"rules":"docs/ds.md","package":"@acme/ui","tokens":["src/tokens.css"],"surfaces":[{"id":"admin","label":"관리자","aliases":["backoffice","어드민"],"rules":"docs/admin.md","package":"@acme/admin-ui","tokens_mode":"admin","menu":"prototypes/menu/admin.json","viewport":"1440x900"},{"id":"customer","label":"고객","tokens_mode":"light"}]}}'
SURF_ROOT="$(hmf_project surfaces "$SURF_JSON")"
"$HMF" validate --root "$SURF_ROOT" || fail "surfaces manifest validates"
hmf_surface "$SURF_ROOT" admin
assert_eq "0|$(printf 'rules\trepo\tdocs/admin.md\npackage\t@acme/admin-ui\ntokens\tsrc/tokens.css\ntokens_mode\tadmin\nmenu\tprototypes/menu/admin.json\nviewport\t1440x900')|" "$hmf_code|$(cat "$TEST_TMP/hmf.out")|$(cat "$TEST_TMP/hmf.err")" "admin surface prints its own values"
hmf_surface "$SURF_ROOT" customer
assert_eq "0|$(printf 'rules\trepo\tdocs/ds.md\npackage\t@acme/ui\ntokens\tsrc/tokens.css\ntokens_mode\tlight')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "customer surface inherits rules and package"
pass "design-system --surface resolves inheritance (#1033)"

# #1033 S3 --surface 없는 design-system은 최상위 줄만 낸다.
hmf_design_system "$SURF_ROOT"
assert_eq "0|$(printf 'rules\trepo\tdocs/ds.md\npackage\t@acme/ui\ntokens\tsrc/tokens.css')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "design-system without --surface prints top-level lines only"
pass "design-system without --surface ignores surfaces (#1033)"

# #1033 S4 design-surfaces는 id<TAB>label<TAB>aliases(쉼표)를 낸다.
hmf_surfaces "$SURF_ROOT"
assert_eq "0|$(printf 'admin\t관리자\tbackoffice,어드민\ncustomer\t고객\t')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "design-surfaces lists surfaces"
pass "design-surfaces prints id, label, aliases (#1033)"

# #1033 S5 surfaces 형식 위반은 exit 1과 필드명.
hmf_invalid '{"design_system":{"surfaces":[{"id":"admin"},{"id":"admin"}]}}' 'design_system.surfaces[1].id: duplicate id "admin"' "surfaces duplicate id"
hmf_invalid '{"design_system":{"surfaces":[{"id":""}]}}' 'design_system.surfaces[0].id: required non-empty string' "surfaces empty id"
hmf_invalid '{"design_system":{"surfaces":[{"label":"x"}]}}' 'design_system.surfaces[0].id: required non-empty string' "surfaces missing id"
hmf_invalid '{"design_system":{"surfaces":{"id":"admin"}}}' design_system.surfaces "surfaces not an array"
hmf_invalid '{"design_system":{"surfaces":[]}}' design_system.surfaces "surfaces empty array"
hmf_invalid '{"design_system":{"surfaces":["admin"]}}' 'design_system.surfaces[0]' "surfaces entry not an object"
hmf_invalid '{"design_system":{"surfaces":[{"id":"a","menu":"../menu.json"}]}}' 'design_system.surfaces[0].menu' "surfaces menu dotdot"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"design_system":{"surfaces":[{"id":"a","menu":"product_repo:menu.json"}]}}' 'design_system.surfaces[0].menu' "surfaces menu product_repo prefix"
hmf_invalid '{"design_system":{"surfaces":[{"id":"a","rules":"product_repo:a.md"}]}}' 'design_system.surfaces[0].rules' "surfaces rules prefix without product_repo"
hmf_invalid '{"design_system":{"surfaces":[{"id":"a","label":""}]}}' 'design_system.surfaces[0].label' "surfaces empty label"
hmf_invalid '{"design_system":{"surfaces":[{"id":"a","aliases":["x",""]}]}}' 'design_system.surfaces[0].aliases' "surfaces empty alias"
hmf_invalid '{"design_system":{"surfaces":[{"id":"a","viewport":3}]}}' 'design_system.surfaces[0].viewport' "surfaces viewport number"
pass "invalid design_system.surfaces exits 1 and names the field (#1033)"

# #1033 S6 인자 처리: 없는 id는 exit 1, --surface 오용은 exit 2.
hmf_surface "$SURF_ROOT" nope
assert_eq 1 "$hmf_code" "unknown surface exit"
assert_contains "$(cat "$TEST_TMP/hmf.err")" 'harness.json: design_system.surfaces: unknown surface "nope"' "unknown surface message"
assert_eq "" "$(cat "$TEST_TMP/hmf.out")" "unknown surface prints nothing on stdout"
code=0; "$HMF" validate --root "$SURF_ROOT" --surface admin >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "validate --surface"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "validate --surface prints usage"
code=0; "$HMF" design-system --root "$SURF_ROOT" --surface >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "design-system --surface without a value"
code=0; "$HMF" design-system --root "$SURF_ROOT" --surface "" >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "design-system --surface with an empty value"
code=0; "$HMF" design-surfaces --root "$SURF_ROOT" --surface admin >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "design-surfaces --surface"
code=0; hmf_nogit design-surfaces >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "design-surfaces without --root outside a repository"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "design-surfaces" "usage lists design-surfaces"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "--surface" "usage lists --surface"
pass "design-system --surface argument handling (#1033)"

# #1033 S7 surfaces만 있어도 valid. 표면 rules의 product_repo:는 기획 저장소가 없을 때 경고만 하고 진행한다.
SURF_ONLY_ROOT="$(hmf_project surfaces-only '{"design_system":{"surfaces":[{"id":"admin","tokens_mode":"admin"}]}}')"
"$HMF" validate --root "$SURF_ONLY_ROOT" || fail "surfaces-only design_system validates"
hmf_surface "$SURF_ONLY_ROOT" admin
assert_eq "0|$(printf 'tokens_mode\tadmin')" "$hmf_code|$(cat "$TEST_TMP/hmf.out")" "surfaces-only --surface prints the surface values"
SURF_PR_ROOT="$(hmf_project surfaces-pr/acme '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"design_system":{"rules":"docs/ds.md","surfaces":[{"id":"admin","rules":"product_repo:design/admin.md"},{"id":"plain"}]}}')"
hmf_surface "$SURF_PR_ROOT" admin
assert_eq 0 "$hmf_code" "surface product_repo rules exit"
assert_eq "$(printf 'rules\tproduct_repo\tdesign/admin.md')" "$(cat "$TEST_TMP/hmf.out")" "surface product_repo rules line"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product_repo.path:" "surface product_repo rules warns without the product repo"
hmf_surface "$SURF_PR_ROOT" plain
assert_eq "0|" "$hmf_code|$(cat "$TEST_TMP/hmf.err")" "inherited plain rules does not warn"
pass "surfaces-only manifest and surface product_repo rules warning (#1033)"

# #1008 framework_traps.acknowledged: 의도된 구성으로 인정한 함정. id는 정의 폴더에 있어야 하고 reason은 비어 있지 않아야 한다.
FT_OK='{"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":"multi datasource by design"}]}}'
FT_ROOT="$(hmf_project ft-ok "$FT_OK")"
code=0; "$HMF" validate --root "$FT_ROOT" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq "0::" "$code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "framework_traps.acknowledged validates silently"
FT_EMPTY_ROOT="$(hmf_project ft-empty '{"framework_traps":{"acknowledged":[]}}')"
"$HMF" validate --root "$FT_EMPTY_ROOT" || fail "empty acknowledged validates"
pass "framework_traps.acknowledged validates with a known id and reason (#1008)"

hmf_invalid '{"framework_traps":{"acknowledged":[{"id":"no-such-trap","reason":"x"}]}}' 'framework_traps.acknowledged[0].id: unknown trap "no-such-trap"' "framework_traps unknown id"
hmf_invalid '{"framework_traps":{"acknowledged":[{"reason":"x"}]}}' 'framework_traps.acknowledged[0].id: required non-empty string' "framework_traps missing id"
hmf_invalid '{"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":""}]}}' 'framework_traps.acknowledged[0].reason: required non-empty string' "framework_traps empty reason"
hmf_invalid '{"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":"  "}]}}' 'framework_traps.acknowledged[0].reason: required non-empty string' "framework_traps blank reason"
hmf_invalid '{"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager"}]}}' 'framework_traps.acknowledged[0].reason: required non-empty string' "framework_traps missing reason"
hmf_invalid '{"framework_traps":{"acknowledged":[{"id":"chained-transaction-manager","reason":"a"},{"id":"chained-transaction-manager","reason":"b"}]}}' 'framework_traps.acknowledged[1].id: duplicate id "chained-transaction-manager"' "framework_traps duplicate id"
hmf_invalid '{"framework_traps":[]}' 'framework_traps: must be an object {acknowledged}' "framework_traps array"
hmf_invalid '{"framework_traps":{"acknowledged":{}}}' 'framework_traps.acknowledged: must be an array of {id, reason}' "framework_traps acknowledged object"
hmf_invalid '{"framework_traps":{"acknowledged":["chained-transaction-manager"]}}' 'framework_traps.acknowledged[0]: must be an object {id, reason}' "framework_traps string entry"
pass "framework_traps.acknowledged rejects unknown ids, blank reasons, duplicates and wrong shapes (#1008)"

mkdir -p "$TEST_TMP/ft-defs"
printf '{"title":"custom"}\n' >"$TEST_TMP/ft-defs/custom-trap.json"
FT_CUSTOM_ROOT="$(hmf_project ft-custom '{"framework_traps":{"acknowledged":[{"id":"custom-trap","reason":"r"}]}}')"
HM_FRAMEWORK_TRAPS_DIR="$TEST_TMP/ft-defs" "$HMF" validate --root "$FT_CUSTOM_ROOT" || fail "custom defs dir id validates"
code=0; HM_FRAMEWORK_TRAPS_DIR="$TEST_TMP/ft-defs" "$HMF" validate --root "$FT_ROOT" 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 1 "$code" "id outside custom defs dir"
assert_contains "$(cat "$TEST_TMP/hmf.err")" 'unknown trap "chained-transaction-manager" (known: custom-trap)' "known list from custom defs dir"
code=0; HM_FRAMEWORK_TRAPS_DIR="$TEST_TMP/ft-missing" "$HMF" validate --root "$FT_CUSTOM_ROOT" 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 1 "$code" "missing defs dir reports every id unknown"
pass "framework_traps known ids follow HM_FRAMEWORK_TRAPS_DIR (#1008)"

# #1059 --root 없이 부르면 cwd의 git 최상위(링크된 worktree 포함, 하위 폴더에서도)를 root로 쓴다. 같은 위치의 --root . 결과와 같아야 한다.
# 위치 하나에서 세 호출의 stdout·exit를 --root 유무로 비교한다(stderr 경로 표기는 절대 경로로 달라져 비교하지 않는다). --root . 쪽이 exit 0·비어 있지 않아야 비교가 공허하지 않다.
hmf_same_without_root() { # dir label
  local sub rc_a rc_b out_a out_b
  for sub in "design-system --surface admin" "design-system" "design-surfaces"; do
    # shellcheck disable=SC2086  # 하위 명령과 옵션을 단어로 나눈다
    out_a="$(cd "$1" && "$HMF" $sub --root . 2>/dev/null)" && rc_a=0 || rc_a=$?
    # shellcheck disable=SC2086
    out_b="$(cd "$1" && "$HMF" $sub 2>/dev/null)" && rc_b=0 || rc_b=$?
    assert_eq 0 "$rc_a" "$2: $sub --root . exit"
    [[ -n "$out_a" ]] || fail "$2: $sub --root . prints something"
    assert_eq "$rc_a|$out_a" "$rc_b|$out_b" "$2: $sub without --root matches --root ."
  done
}
GIT_ROOT_REPO="$TEST_TMP/hmf-gitroot"
make_repo "$GIT_ROOT_REPO"
mkdir -p "$GIT_ROOT_REPO/.ai-harness"
printf '%s\n' "$SURF_JSON" >"$GIT_ROOT_REPO/.ai-harness/harness.json"
git -C "$GIT_ROOT_REPO" add .ai-harness/harness.json
git -C "$GIT_ROOT_REPO" commit -q -m manifest
hmf_same_without_root "$GIT_ROOT_REPO" "repo root"
pass "no --root at a repository root equals --root . (#1059)"

# #1059 링크된 worktree 루트에서도 같다.
GIT_ROOT_WT="$TEST_TMP/hmf-gitroot-wt"
git -C "$GIT_ROOT_REPO" worktree add -q -b hmf-gitroot-br "$GIT_ROOT_WT"
hmf_same_without_root "$GIT_ROOT_WT" "linked worktree"
pass "no --root at a linked worktree root equals --root . (#1059)"

# #1059 저장소 하위 폴더에서 --root 없이 부르면 루트 manifest를 찾아 루트의 --root . 결과와 같다.
mkdir -p "$GIT_ROOT_REPO/sub/dir"
for sub in "design-surfaces" "design-system --surface admin"; do
  # shellcheck disable=SC2086
  out_a="$(cd "$GIT_ROOT_REPO" && "$HMF" $sub --root . 2>/dev/null)" || fail "subdir: $sub --root . at root"
  # shellcheck disable=SC2086
  out_b="$(cd "$GIT_ROOT_REPO/sub/dir" && "$HMF" $sub 2>/dev/null)" && rc_b=0 || rc_b=$?
  assert_eq 0 "$rc_b" "subdir: $sub without --root exit"
  assert_eq "$out_a" "$out_b" "subdir: $sub without --root finds the root manifest"
done
pass "no --root in a subdirectory finds the root manifest (#1059)"

# #1224 skill-rules: 저장소 안 스킬 규칙 문서의 위치. 저장소에 문서만 있어도 쓸 수 있게 manifest가 없으면 기본 폴더로 찾는다.
hmf_run() { # args... → hmf_code, $TEST_TMP/hmf.out, $TEST_TMP/hmf.err
  hmf_code=0
  "$HMF" "$@" >"$TEST_TMP/hmf.out" 2>"$TEST_TMP/hmf.err" || hmf_code=$?
}
SR_BARE="$TEST_TMP/sr-bare"
mkdir -p "$SR_BARE/.ai-harness/docs/skill-rules"
printf 'rule\n' >"$SR_BARE/.ai-harness/docs/skill-rules/policy-lookup.md"
SR_DEFAULT_LINE="$(printf 'rules\trepo\t.ai-harness/docs/skill-rules/policy-lookup.md')"
hmf_run skill-rules --skill policy-lookup --root "$SR_BARE"
assert_eq "0:$SR_DEFAULT_LINE:" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "skill-rules without a manifest"
SR_WITH="$(hmf_project sr-with "$LEGACY")"
mkdir -p "$SR_WITH/.ai-harness/docs/skill-rules"
printf 'rule\n' >"$SR_WITH/.ai-harness/docs/skill-rules/policy-lookup.md"
hmf_run skill-rules --skill policy-lookup --root "$SR_WITH"
assert_eq "0:$SR_DEFAULT_LINE" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "skill-rules default folder with a manifest"
hmf_run kind --root "$SR_BARE"
assert_eq 2 "$hmf_code" "other commands still need a manifest"
pass "skill-rules finds the default rule document with or without a manifest (#1224)"

# #1224 규칙 문서가 없으면 조용히 exit 0 — 스킬은 기존 절차를 그대로 쓴다.
for SR_ROOT in "$SR_BARE" "$SR_WITH" "$LEGACY_ROOT" "$NOGIT_DIR"; do
  hmf_run skill-rules --skill testcase-write --root "$SR_ROOT"
  assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "skill-rules without a rule document ($SR_ROOT)"
done
pass "skill-rules is silent when there is no rule document (#1224)"

# #1224 skill_rules.dir이 있으면 그 폴더만 본다(기본 폴더로 되돌아가지 않는다).
SR_DIR="$(hmf_project sr-dir '{"kind":"product","skill_rules":{"dir":"rules/"}}')"
mkdir -p "$SR_DIR/rules" "$SR_DIR/.ai-harness/docs/skill-rules"
printf 'rule\n' >"$SR_DIR/rules/qa.md"
printf 'rule\n' >"$SR_DIR/.ai-harness/docs/skill-rules/issue.md"
"$HMF" validate --root "$SR_DIR" || fail "skill_rules.dir validates on a product repository"
hmf_run skill-rules --skill qa --root "$SR_DIR"
assert_eq "0:$(printf 'rules\trepo\trules/qa.md')" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "skill-rules reads the configured folder"
hmf_run skill-rules --skill issue --root "$SR_DIR"
assert_eq "0:" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "skill-rules ignores the default folder when dir is set"
pass "skill_rules.dir moves the rule folder (#1224)"

# #1224 형식 위반은 exit 1과 필드 이름. skill-rules도 잘못된 manifest에서는 exit 1이다.
hmf_invalid '{"skill_rules":{"dir":"/abs"}}' skill_rules.dir: "skill_rules absolute"
hmf_invalid '{"skill_rules":{"dir":"../outside"}}' skill_rules.dir: "skill_rules dotdot"
hmf_invalid '{"skill_rules":{"dir":""}}' skill_rules.dir: "skill_rules empty"
hmf_invalid '{"product_repo":{"path":"../acme-product","policy_glob":"p/**"},"skill_rules":{"dir":"product_repo:rules"}}' skill_rules.dir: "skill_rules product_repo prefix"
hmf_invalid '{"skill_rules":{"dir":["rules"]}}' skill_rules.dir: "skill_rules array dir"
hmf_invalid '{"skill_rules":{}}' skill_rules: "skill_rules without dir"
hmf_invalid '{"skill_rules":"rules"}' skill_rules: "skill_rules string"
hmf_run skill-rules --skill qa --root "$(hmf_project sr-bad '{"skill_rules":{"dir":"../outside"}}')"
assert_eq "1:" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "skill-rules on an invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: skill_rules.dir:" "skill-rules names the violation"
pass "invalid skill_rules exits 1 and names the field (#1224)"

# #1224 --skill은 skill-rules 전용이고 이름은 [a-z0-9-]만 — 경로로 폴더를 벗어날 수 없다.
hmf_usage() { # label args...
  local label="$1"
  shift
  hmf_run "$@"
  assert_eq "2:" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "$label: exit"
  assert_contains "$(cat "$TEST_TMP/hmf.err")" "usage:" "$label: usage"
}
hmf_usage "skill-rules without --skill" skill-rules --root "$SR_BARE"
hmf_usage "skill-rules without a value" skill-rules --root "$SR_BARE" --skill
for SR_NAME in "" "../x" "a/b" "QA" "qa.md" "qa x"; do
  hmf_usage "skill name '$SR_NAME'" skill-rules --skill "$SR_NAME" --root "$SR_BARE"
done
hmf_usage "kind --skill" kind --skill qa --root "$SR_WITH"
hmf_usage "product --skill" product --skill qa --root "$SR_WITH"
hmf_usage "skill-rules --path" skill-rules --skill qa --path a --root "$SR_WITH"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "skill-rules" "usage lists skill-rules"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "--skill <name>" "usage lists --skill"
pass "skill-rules rejects missing and unsafe skill names (#1224)"

# #1224 product: 검증만 하던 네 값을 있는 것만 정해진 순서로 낸다. issue_key의 역슬래시는 원문 그대로다.
PV_ALL="$(hmf_project pv-all '{"kind":"product","product":{"branch_rule":"policy/<topic>","issue_key":"ACME-\\d+","template":"templates/policy.md","policy_glob":"policies/**/*.md","guards":[]}}')"
hmf_run product --root "$PV_ALL"
assert_eq "0:$(printf 'policy_glob\tpolicies/**/*.md\ntemplate\ttemplates/policy.md\nissue_key\tACME-\\d+\nbranch_rule\tpolicy/<topic>')" \
  "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product prints all four values in order"
PV_SOME="$(hmf_project pv-some '{"kind":"product","product":{"branch_rule":"policy/<topic>","policy_glob":"policies/**/*.md"}}')"
hmf_run product --root "$PV_SOME"
assert_eq "0:$(printf 'policy_glob\tpolicies/**/*.md\nbranch_rule\tpolicy/<topic>')" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product prints only the values present"
for PV_ROOT in "$LEGACY_ROOT" "$PRODUCT_ROOT"; do
  hmf_run product --root "$PV_ROOT"
  assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product without the field is silent"
done
hmf_run product --root "$(hmf_project pv-bad '{"kind":"product","product":{}}')"
assert_eq "1:" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product on an invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: product.policy_glob" "product names the violation"
hmf_usage "product without a manifest" product --root "$SR_BARE"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "|product>" "usage lists product"
pass "product prints policy_glob, template, issue_key and branch_rule (#1224)"

# #1224 문서 계약: 필드·두 명령·우선순위.
for SR_W in "| \`skill_rules\`" 'harness-manifest.sh skill-rules' 'harness-manifest.sh product ' '개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값'; do
  assert_contains "$(<"$ROOT/docs/configuration.md")" "$SR_W" "configuration.md documents $SR_W"
done
assert_contains "$(grep -F '저장소 종류 필드 검증' "$ROOT/skills/harness-init/SKILL.md")" skill_rules "harness-init sync validation lists skill_rules"
assert_contains "$(<"$ROOT/skills/harness-init/SKILL.md")" "\`skill_rules\`(선택" "harness-init documents the skill_rules manifest field"
pass "docs describe skill_rules and the skill-rules and product commands (#1224)"

# #1288 product-root: 기획 저장소를 찾는 판단을 한 명령에 모은다. 기획 저장소 자신이면 그 경로, workspace 루트면 product 멤버의
# 절대 경로(manifest 순서, 여럿이면 모두), 코드 저장소·아무것도 없는 폴더는 빈 출력(exit 0)이다.
PR_PROD="$(hmf_project pr-prod '{"kind":"product"}')"
PR_PROD_ABS="$(cd "$PR_PROD" && pwd)"
PR_PROD_SUM="$(cksum <"$PR_PROD/.ai-harness/harness.json")"
hmf_run product-root --root "$PR_PROD"
assert_eq "0:$PR_PROD_ABS:" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root in a planning repository"
assert_eq "$PR_PROD_SUM" "$(cksum <"$PR_PROD/.ai-harness/harness.json")" "product-root leaves harness.json unchanged"
(cd "$PR_PROD" && "$HMF" product-root) >"$TEST_TMP/hmf.out" 2>/dev/null || fail "product-root without --root exits 0"
assert_eq "$PR_PROD_ABS" "$(cat "$TEST_TMP/hmf.out")" "product-root defaults to the current directory outside git"
PR_RULES="$TEST_TMP/pr-rules-only"
mkdir -p "$PR_RULES/.ai-harness/docs/skill-rules"
printf 'rule\n' >"$PR_RULES/.ai-harness/docs/skill-rules/plan-start.md"
hmf_run product-root --root "$PR_RULES"
assert_eq "0:$(cd "$PR_RULES" && pwd):" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root in a planning repository without a manifest"
pass "product-root prints a planning repository's own absolute path (#1288)"

pr_workspace() { # name members-json
  local dir="$TEST_TMP/$1"
  mkdir -p "$dir/.ai-harness"
  jq -n --argjson m "$2" '{kind:"workspace", workspace_id:"acme", members:$m}' >"$dir/.ai-harness/workspace.json"
  printf '%s' "$dir"
}
PR_WS1="$(pr_workspace pr-ws1 '[{"path":"app","kind":"code"},{"path":"prod","kind":"product"}]')"
mkdir -p "$PR_WS1/app" "$PR_WS1/prod"
PR_WS1_SUM="$(cksum <"$PR_WS1/.ai-harness/workspace.json")"
hmf_run product-root --root "$PR_WS1"
assert_eq "0:$(cd "$PR_WS1/prod" && pwd):" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root at a workspace root with one product member"
assert_eq "$PR_WS1_SUM" "$(cksum <"$PR_WS1/.ai-harness/workspace.json")" "product-root leaves workspace.json unchanged"
PR_WS2="$(pr_workspace pr-ws2 '[{"path":"p2","kind":"product"},{"path":"app","kind":"code"},{"path":"p1","kind":"product"}]')"
mkdir -p "$PR_WS2/p1" "$PR_WS2/p2" "$PR_WS2/app"
hmf_run product-root --root "$PR_WS2"
assert_eq "0:$(cd "$PR_WS2/p2" && pwd)
$(cd "$PR_WS2/p1" && pwd)" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product-root prints every product member in manifest order"
PR_OLD="$(pr_workspace pr-old '[{"path":"app"},{"path":"p1","kind":"product"},{"path":"p2"},{"path":"rules"},{"path":"raw"}]')"
mkdir -p "$PR_OLD/app/.ai-harness" "$PR_OLD/p1" "$PR_OLD/p2/.ai-harness" "$PR_OLD/rules/.ai-harness/docs/skill-rules" "$PR_OLD/raw"
printf '%s\n' '{"product_repo":{"path":"../p2","policy_glob":"policies/**/*.md"}}' >"$PR_OLD/app/.ai-harness/harness.json"
printf '%s\n' '{"kind":"product"}' >"$PR_OLD/p2/.ai-harness/harness.json"
printf 'rule\n' >"$PR_OLD/rules/.ai-harness/docs/skill-rules/policy-sync.md"
hmf_run product-root --root "$PR_OLD"
assert_eq "0:$(cd "$PR_OLD/p1" && pwd)
$(cd "$PR_OLD/p2" && pwd)
$(cd "$PR_OLD/rules" && pwd):" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root judges members without kind by themselves"
PR_NONE="$(pr_workspace pr-none '[{"path":"app","kind":"code"}]')"
mkdir -p "$PR_NONE/app"
hmf_run product-root --root "$PR_NONE"
assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root at a workspace without a product member"
PR_GONE="$(pr_workspace pr-gone '[{"path":"gone","kind":"product"},{"path":"prod","kind":"product"}]')"
mkdir -p "$PR_GONE/prod"
hmf_run product-root --root "$PR_GONE"
assert_eq "0:$(cd "$PR_GONE/prod" && pwd)" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product-root skips a member missing on this machine"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "gone" "product-root warns about the missing member"
pass "product-root at a workspace root prints its product members (#1288)"

hmf_run product-root --root "$CODE_ROOT"
assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root in a code repository with product_repo"
hmf_run product-repo --root "$CODE_ROOT"
assert_contains "$(cat "$TEST_TMP/hmf.out")" "policies/**/*.md" "product-repo output stays as before"
hmf_run product-root --root "$LEGACY_ROOT"
assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root in a code repository without kind"
PR_EMPTY="$TEST_TMP/pr-empty"
mkdir -p "$PR_EMPTY/.ai-harness/docs/skill-rules"
hmf_run product-root --root "$PR_EMPTY"
assert_eq "0::" "$hmf_code:$(cat "$TEST_TMP/hmf.out"):$(cat "$TEST_TMP/hmf.err")" "product-root without a manifest, rules, or workspace"
hmf_run product-root --root "$(hmf_project pr-bad '{"kind":"planning"}')"
assert_eq "1:" "$hmf_code:$(cat "$TEST_TMP/hmf.out")" "product-root on an invalid manifest"
assert_contains "$(cat "$TEST_TMP/hmf.err")" "harness.json: kind" "product-root names the violation"
for PR_ARG in "--skill plan-start" "--path a.md" "--surface web"; do
  # shellcheck disable=SC2086  # 인자 두 개로 나눈다
  hmf_usage "product-root with $PR_ARG" product-root --root "$PR_PROD" $PR_ARG
  assert_contains "$(cat "$TEST_TMP/hmf.err")" "product-root" "usage lists product-root"
done
pass "product-root is silent outside planning repositories and rejects other options (#1288)"

for PR_W in 'harness-manifest.sh product-root' 'product-root --root'; do
  assert_contains "$(<"$ROOT/docs/configuration.md")" "$PR_W" "configuration.md documents $PR_W"
done
pass "docs describe the product-root command (#1288)"

finish_tests
