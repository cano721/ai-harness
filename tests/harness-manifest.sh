#!/usr/bin/env bash
# 회귀 테스트 — manifest 저장소 종류 스키마(kind·code_paths·code_repos·product_repo)의 검증·판정(scripts/harness-manifest.sh)과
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
code=0; "$HMF" validate >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "missing --root"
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
code=0; "$HMF" product-repo >/dev/null 2>"$TEST_TMP/hmf.err" || code=$?
assert_eq 2 "$code" "product-repo without --root"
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

finish_tests
