#!/usr/bin/env bash
# 회귀 테스트 — 기획 저장소(kind:"product") 생성물(#766): product-scan.sh 후보 판정, 카탈로그 kind 게이트(harness-sync-state.sh plan),
# 선택형 가드(skills/harness-init/references/product-guard.sh), harness-init SKILL.md 계약 문구, /product-plan 진입점 렌더
# 다루는 파일: scripts/product-scan.sh scripts/harness-sync-state.sh templates/managed-files.json templates/product-plan
#   skills/harness-init/SKILL.md skills/harness-init/references/product-guard.sh
# 실행: bash tests/run.sh init-product
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SCAN="$ROOT/scripts/product-scan.sh"
SYNC="$ROOT/scripts/harness-sync-state.sh"
# kind 게이트는 stack 게이트와 독립이라 stack 항목을 뺀 카탈로그로 계획한다(항목마다 jq를 돌려 전체 카탈로그는 느리다).
CATALOG="$TEST_TMP/catalog.json"
jq '.artifacts |= map(select(.stack == null))' "$ROOT/templates/managed-files.json" >"$CATALOG"
GUARD="$ROOT/skills/harness-init/references/product-guard.sh"

# AC1 빌드 파일 없이 문서 폴더(.md 3개 이상)만 있으면 기획 저장소 후보다. 빌드 파일이 생기면 후보가 아니다.
SCAN_ROOT="$TEST_TMP/scan-product"
mkdir -p "$SCAN_ROOT/policies/billing" "$SCAN_ROOT/templates" "$SCAN_ROOT/.hidden" "$SCAN_ROOT/node_modules/pkg"
for f in policies/refund.md policies/billing/invoice.md policies/signup.md templates/policy-template.md .hidden/a.md .hidden/b.md .hidden/c.md node_modules/pkg/package.json; do
  printf '# x\n' >"$SCAN_ROOT/$f"
done
out="$("$SCAN" scan --root "$SCAN_ROOT")"
assert_eq true "$(jq -r '.candidate' <<<"$out")" "docs-only repository is a product candidate"
assert_eq '[]' "$(jq -c '.build_files' <<<"$out")" "node_modules package.json is not a build file"
assert_eq 3 "$(jq -r '.doc_dirs[] | select(.path == "policies") | .md_count' <<<"$out")" "policies counts its markdown recursively"
assert_eq '["invoice.md","refund.md","signup.md"]' "$(jq -c '.doc_dirs[] | select(.path == "policies") | .samples | sort' <<<"$out")" "policies samples are file names"
assert_eq '' "$(jq -r '.doc_dirs[] | select(.path | startswith(".")) | .path' <<<"$out")" "hidden directories are not doc dirs"
assert_contains "$(jq -r '.template_candidates[]' <<<"$out")" "templates/policy-template.md" "template file is a template candidate"
printf '{}\n' >"$SCAN_ROOT/package.json"
out="$("$SCAN" scan --root "$SCAN_ROOT")"
assert_eq false "$(jq -r '.candidate' <<<"$out")" "a build file makes it a code repository"
assert_eq '["package.json"]' "$(jq -c '.build_files' <<<"$out")" "build_files names the build file"
code=0; "$SCAN" scan >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "scan without --root"
code=0; "$SCAN" list --root "$SCAN_ROOT" >/dev/null 2>&1 || code=$?
assert_eq 2 "$code" "unknown subcommand"
pass "product-scan reports build files, doc dirs, samples, and the product candidate"

# 카탈로그 kind 게이트용 프로젝트. 두 번째 인자는 harness.json에 덧붙일 jq 식이다.
plan_project() { # name jq-expr
  local dir="$TEST_TMP/$1"
  mkdir -p "$dir/.ai-harness"
  jq -n "{project_id: \"acme\", level: \"standard\", integrations: [\"codex\", \"claude\"]} | $2" >"$dir/.ai-harness/harness.json"
  printf '%s' "$dir"
}
plan_paths() { jq -r '[.items[].path] | sort | .[]' <<<"$1"; }

# AC3 kind가 없는 기존 코드 저장소: product-plan 생성물은 없고, 계획(경로·state·action)은 kind 게이트 전 카탈로그와 같다.
CODE_ROOT="$(plan_project code-repo '.')"
mkdir -p "$CODE_ROOT/.ai-harness/workflows"
cp "$ROOT/templates/fix-bug/references/bug-fix-graph.json" "$CODE_ROOT/.ai-harness/workflows/bug-fix-graph.json"
"$SYNC" record --root "$CODE_ROOT" --version 0.1.0 --file .ai-harness/workflows/bug-fix-graph.json
CODE_PLAN="$("$SYNC" plan --root "$CODE_ROOT" --catalog "$CATALOG")"
assert_eq '' "$(plan_paths "$CODE_PLAN" | grep product-plan || true)" "code repository plan has no product-plan artifact"
assert_eq add "$(jq -r '.items[] | select(.path == ".ai-harness/workflows/feature-delivery-graph.json") | .action' <<<"$CODE_PLAN")" "implement-feature graph is still added"
assert_eq refresh "$(jq -r '.items[] | select(.path == ".ai-harness/workflows/bug-fix-graph.json") | .action' <<<"$CODE_PLAN")" "fix-bug graph is still refreshed"
LEGACY_CATALOG="$TEST_TMP/legacy-catalog.json"
jq '.artifacts |= map(select(.kind != "product") | del(.kind))' "$CATALOG" >"$LEGACY_CATALOG"
LEGACY_PLAN="$("$SYNC" plan --root "$CODE_ROOT" --catalog "$LEGACY_CATALOG")"
assert_eq "$(jq -c '[.items[] | [.path, .state, .action]] | sort' <<<"$LEGACY_PLAN")" "$(jq -c '[.items[] | [.path, .state, .action]] | sort' <<<"$CODE_PLAN")" \
  "code repository plan matches the catalog without kind gates"
assert_eq '[]' "$(jq -c '.orphaned' <<<"$CODE_PLAN")" "code repository has no kind orphans"
pass "kind gate leaves the sync plan of an existing code repository unchanged"

# AC4 기획 저장소: product-plan은 add, 구현 워크플로는 code_paths가 있을 때만. product → code로 바꾸면 product-plan은 kind_changed 고아.
PRODUCT_ROOT="$(plan_project product-repo '.kind = "product" | .product = {policy_glob: "policies/**/*.md"}')"
PRODUCT_PLAN="$("$SYNC" plan --root "$PRODUCT_ROOT" --catalog "$CATALOG")"
for path in .ai-harness/workflows/product-plan-graph.json .agents/skills/product-plan/SKILL.md .claude/commands/product-plan.md; do
  assert_eq add "$(jq -r --arg p "$path" '.items[] | select(.path == $p) | .action' <<<"$PRODUCT_PLAN")" "product repository adds $path"
done
for path in .ai-harness/workflows/feature-delivery-graph.json .ai-harness/workflows/bug-fix-graph.json .claude/commands/implement-feature.md; do
  assert_eq '' "$(jq -r --arg p "$path" '.items[] | select(.path == $p) | .path' <<<"$PRODUCT_PLAN")" "product repository without code_paths skips $path"
done
assert_eq add "$(jq -r '.items[] | select(.path == ".ai-harness/workflows/workflow-driver.sh") | .action' <<<"$PRODUCT_PLAN")" "product repository still gets the runner"
jq '.code_paths = ["prototype/**"]' "$PRODUCT_ROOT/.ai-harness/harness.json" >"$TEST_TMP/m.json" && mv "$TEST_TMP/m.json" "$PRODUCT_ROOT/.ai-harness/harness.json"
MIXED_PLAN="$("$SYNC" plan --root "$PRODUCT_ROOT" --catalog "$CATALOG")"
for path in .ai-harness/workflows/feature-delivery-graph.json .ai-harness/workflows/bug-fix-graph.json .ai-harness/workflows/product-plan-graph.json; do
  assert_eq add "$(jq -r --arg p "$path" '.items[] | select(.path == $p) | .action' <<<"$MIXED_PLAN")" "mixed repository adds $path"
done
mkdir -p "$PRODUCT_ROOT/.ai-harness/workflows"
cp "$ROOT/templates/product-plan/references/product-plan-graph.json" "$PRODUCT_ROOT/.ai-harness/workflows/"
"$SYNC" record --root "$PRODUCT_ROOT" --version 0.1.0 --file .ai-harness/workflows/product-plan-graph.json
jq 'del(.kind, .product, .code_paths)' "$PRODUCT_ROOT/.ai-harness/harness.json" >"$TEST_TMP/m.json" && mv "$TEST_TMP/m.json" "$PRODUCT_ROOT/.ai-harness/harness.json"
SWITCHED_PLAN="$("$SYNC" plan --root "$PRODUCT_ROOT" --catalog "$CATALOG")"
assert_eq kind_changed "$(jq -r '.orphaned[] | select(.path == ".ai-harness/workflows/product-plan-graph.json") | .reason' <<<"$SWITCHED_PLAN")" "product-plan becomes a kind_changed orphan"
pass "kind gate gives product repositories the plan workflow and implementation workflows only with code_paths"

# AC6 가드: manifest product.guards에 켠 모드만 동작하고, 판정할 수 없으면 막지 않는다. 이슈 키 정규식은 런타임에 만든다.
GUARD_ROOT="$TEST_TMP/guard-product"
make_repo "$GUARD_ROOT"
mkdir -p "$GUARD_ROOT/.ai-harness" "$GUARD_ROOT/policies/billing" "$GUARD_ROOT/templates" "$GUARD_ROOT/prototype"
upper='A-Z'
digit='0-9'
ISSUE_KEY="^[${upper}]+-[${digit}]+"
guard_manifest() { # guards-json
  jq -n --arg key "$ISSUE_KEY" --argjson guards "$1" '{kind: "product", code_paths: ["prototype/**"],
    product: {policy_glob: "policies/**/*.md", template: "templates/policy.md", issue_key: $key,
      doc_protection: {branches: ["main"], owners: ["owner@example.com"]}, guards: $guards}}' >"$GUARD_ROOT/.ai-harness/harness.json"
}
printf '%s\n' '# 개요' '' '## 규칙' '```' '# 코드 블록 안은 제목이 아니다' '```' '## 예외' >"$GUARD_ROOT/templates/policy.md"
printf '%s\n' '# 개요' '## 규칙' >"$GUARD_ROOT/policies/billing/refund.md"
printf '%s\n' '# 개요' '## 규칙' '## 예외' >"$GUARD_ROOT/policies/signup.md"
printf '%s\n' '# 프로토타입' >"$GUARD_ROOT/prototype/notes.md"
guard_run() { # mode tool-name key value
  jq -n --arg cwd "$GUARD_ROOT" --arg tool "$2" --arg key "$3" --arg value "$4" '{tool_name: $tool, cwd: $cwd, tool_input: {($key): $value}}' \
    | "$GUARD" "$1" >"$TEST_TMP/guard.out" 2>"$TEST_TMP/guard.err"
}
guard_expect() { # code mode tool key value description
  local code=0
  guard_run "$2" "$3" "$4" "$5" || code=$?
  assert_eq "$1" "$code" "$6"
}

guard_manifest '[]'
guard_expect 0 template-check Write file_path policies/billing/refund.md "template-check is off when not listed"
guard_expect 0 commit-issue-key Bash command 'git commit -m "no key"' "commit-issue-key is off when not listed"
guard_expect 0 protected-push Bash command 'git push origin main' "protected-push is off when not listed"

guard_manifest '["template-check", "commit-issue-key", "protected-push"]'
guard_expect 2 template-check Write file_path policies/billing/refund.md "policy missing a template heading is fed back"
assert_eq '[Policy template check] ' "$(head -n 1 "$TEST_TMP/guard.err" | cut -c1-24)" "template-check message prefix"
assert_contains "$(cat "$TEST_TMP/guard.err")" "## 예외" "template-check lists the missing heading"
[[ "$(cat "$TEST_TMP/guard.err")" != *"코드 블록"* ]] || fail "headings inside code fences are not required"
guard_expect 0 template-check Write file_path "$GUARD_ROOT/policies/signup.md" "policy with every template heading passes"
guard_expect 0 template-check Edit file_path prototype/notes.md "files under code_paths are not policies"

guard_expect 2 commit-issue-key Bash command 'git add -A && git commit -m "fix refund wording"' "commit without an issue key is blocked"
assert_eq '[Commit issue key guard] ' "$(head -n 1 "$TEST_TMP/guard.err" | cut -c1-25)" "commit-issue-key message prefix"
guard_expect 0 commit-issue-key Bash command 'git commit -m "ACME-12 fix refund wording"' "commit with an issue key passes"
guard_expect 0 commit-issue-key Bash command 'git commit' "commit without -m is not judged"
guard_expect 0 commit-issue-key Bash command 'git status' "other git commands pass"

git -C "$GUARD_ROOT" checkout -q -b main
git -C "$GUARD_ROOT" config user.email writer@example.com
guard_expect 2 protected-push Bash command 'git push origin main' "non-owner push to a protected branch is blocked"
assert_eq '[Protected branch guard] ' "$(head -n 1 "$TEST_TMP/guard.err" | cut -c1-25)" "protected-push message prefix"
guard_expect 2 protected-push Bash command 'git push' "push without a refspec uses the current branch"
guard_expect 2 protected-push Bash command 'git push -u origin HEAD:main' "refspec destination is the target branch"
guard_expect 0 protected-push Bash command 'git push origin docs/refund' "push to an unprotected branch passes"
git -C "$GUARD_ROOT" config user.email owner@example.com
guard_expect 0 protected-push Bash command 'git push origin main' "owner push to a protected branch passes"
rm "$GUARD_ROOT/.ai-harness/harness.json"
guard_expect 0 protected-push Bash command 'git push origin main' "no manifest fails open"
pass "product guards run only when listed and block with their prefixes"

# AC8 harness-init SKILL.md 계약 문구.
SKILL_DOC="$(<"$ROOT/skills/harness-init/SKILL.md")"
for token in 'product-scan.sh scan --root .' '사용자가 확정' '자동으로 정하지 않는다' \
  '정책 문서 경로 패턴' '템플릿 위치' '이슈 키 형식' '연결 코드 저장소' '코드 경로' '브랜치 규칙' '문서 보호 여부' \
  '저장 위치 결정 순서' '찾는 순서' '이름 규칙' '실측으로 정할 수 없는 항목' '인터뷰에서 묻는다' 'policy-format.md' \
  '기본 꺼짐' 'explorer(리서치·사실 확인' 'reviewer(페르소나 검증' "developer·test-engineer는 \`code_paths\`가 있을 때만" \
  "이 절은 기획 저장소(\`kind: \"product\"\`)에도 그대로 적용한다" '매핑을 제안한다' 'SOURCE_RE' \
  'product-guard.sh' '호스트' 'kind_changed' '카탈로그 kind 게이트'; do
  assert_contains "$SKILL_DOC" "$token" "harness-init SKILL.md documents $token"
done
[[ "$(grep -F '생성물이 달라진다' "$ROOT/skills/harness-init/SKILL.md")" != *'init·sync는 이 필드를 묻거나 쓰지 않고'* ]] || fail "SKILL.md still says init and sync never write the kind fields"
[[ "$(<"$ROOT/scripts/harness-manifest.sh")" != *'init·sync(harness-sync-state.sh)는 이 필드를 쓰지 않고 보존'* ]] || fail "harness-manifest.sh header still says init never writes the kind fields"
pass "harness-init describes kind detection, the product interview, AGENTS sections, guards, and roles"

# AC9 /product-plan 진입점: 렌더 결과가 워크플로 본문·그래프·러너를 가리키고, #767 plan-start 스킬이 이 진입점과 함께 있다.
RENDERED="$("$ROOT/scripts/render-managed-file.sh" --path .claude/commands/product-plan.md)"
for token in '@.ai-harness/workflows/product-plan.md' '@.ai-harness/workflows/product-plan-graph.json' '--workflow plan' 'policy-sync' 'node_skills' 'dev-request' "\$ARGUMENTS"; do
  assert_contains "$RENDERED" "$token" "claude /product-plan names $token"
done
CODEX_ENTRY="$("$ROOT/scripts/render-managed-file.sh" --path .agents/skills/product-plan/SKILL.md)"
assert_eq "$(<"$ROOT/templates/product-plan/SKILL.md")" "$CODEX_ENTRY" "codex /product-plan is the template as is"
assert_file "$ROOT/templates/product-plan/agents/openai.yaml"
assert_file "$ROOT/skills/plan-start/SKILL.md"
pass "product-plan entry points render and the #767 plan-start skill ships alongside"

# AC10 공개 저장소: 새 예시는 acme·example.com·policies/**/*.md만 쓰고, 이슈 키 정규식 리터럴은 소스에 없다.
for f in "$ROOT/templates/product-plan/SKILL.md" "$ROOT/skills/harness-init/references/product-guard.sh" "$ROOT/scripts/product-scan.sh"; do
  if grep -nE '\[A-Z\]|\[0-9\]\+|\\d\+' "$f"; then fail "$f has no issue key pattern literal"; fi
done
bad="$(grep -ohE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[a-z]+' "$ROOT/skills/harness-init/SKILL.md" "$ROOT/tests/init-product.sh" | grep -v '@example\.com$' || true)"
[ -z "$bad" ] || fail "examples use only example.com emails (found: $bad)"
pass "product examples use placeholders only"

finish_tests
