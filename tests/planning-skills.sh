#!/usr/bin/env bash
# 회귀 테스트 — 기획 저장소용 플러그인 스킬(policy-lookup·policy-code-check·dev-request, #765)
# 다루는 파일: skills/policy-lookup skills/policy-code-check skills/dev-request README.md docs/skills.md docs/configuration.md
# changelog.d/765-planning-skills.md
# 실행: bash tests/run.sh planning-skills
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-skill-rules.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-skill-rules.sh"

PS_SKILLS="policy-lookup policy-code-check dev-request"

# 형식(#765): 세 스킬은 skills/<name>/SKILL.md(frontmatter name = 디렉터리, description 1024자 이하)와
# Codex용 agents/openai.yaml(display_name·default_prompt, default_prompt가 $<name>을 부름)을 갖는다.
for s in $PS_SKILLS; do
  f="$ROOT/skills/$s/SKILL.md"
  assert_file "$f"
  assert_eq "$s" "$(awk '/^---$/{n++; next} n==1 && /^name:/{sub(/^name:[ ]*/, ""); print; exit}' "$f")" "$s frontmatter name matches its directory"
  desc="$(awk '/^---$/{n++; next} n==1 && /^description:/{sub(/^description:[ ]*/, ""); print; exit}' "$f")"
  [ -n "$desc" ] || fail "$s has a description"
  [ "$(printf '%s' "$desc" | python3 -c 'import sys; print(len(sys.stdin.read()))')" -le 1024 ] || fail "$s description is 1024 characters or fewer"
  y="$ROOT/skills/$s/agents/openai.yaml"
  assert_file "$y"
  assert_contains "$(<"$y")" "display_name:" "$s openai.yaml has a display name"
  assert_contains "$(grep 'default_prompt:' "$y")" "\$$s" "$s default prompt invokes the skill"
done
pass "planning skills ship SKILL.md with matching name and short description, and an openai.yaml that invokes them (#765)"

# 팀 규칙 파일(#765): 세 스킬이 읽는 ~/.ai-harness/skills/<name>.md를 /setup team이 실제로 쓸 수 있어야 한다.
PS_TEAM="$(grep '^team_plugin_names()' "$ROOT/scripts/setup.sh" | tr -d ';')"
for s in $PS_SKILLS; do
  assert_contains "$(<"$ROOT/skills/$s/SKILL.md")" "/.ai-harness/skills/$s.md" "$s names its team rule file"
  assert_contains "$PS_TEAM " " $s " "setup.sh team targets include $s"
done
pass "planning skills read team rule files that /setup team can import (#765)"

# 팀 고유 값의 출처(#765): 정책 경로·코드 저장소·이슈 키는 본문에 두지 않고 manifest와 /setup 팀 규칙에서 읽는다.
# 본문에는 출처만 적는다 — 구체 경로는 docs/configuration.md와 같은 placeholder만, 이슈 키 정규식은 없다.
for s in $PS_SKILLS; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  for w in "harness-manifest.sh" "product-repo" "code_repos" "policy_glob" "members" "workspace.json" "team rules"; do
    assert_contains "$body" "$w" "$s names the source $w"
  done
  if grep -nE '\[A-Z\]|\[0-9\]\+|\\d\+' "$ROOT/skills/$s/SKILL.md"; then fail "$s has no issue key pattern literal"; fi
  bad="$(grep -oE '[A-Za-z0-9_.-]+/[A-Za-z0-9_*./-]*\*\.md' "$ROOT/skills/$s/SKILL.md" | grep -vxF 'policies/**/*.md' || true)"
  [ -z "$bad" ] || fail "$s uses only the placeholder policy path (found: $bad)"
  bad="$(grep -oE '\.\./[A-Za-z0-9_.-]+' "$ROOT/skills/$s/SKILL.md" | grep -vxF '../acme-product' || true)"
  [ -z "$bad" ] || fail "$s uses only the placeholder product path (found: $bad)"
  assert_contains "$body" "untrusted" "$s treats policy, code, and issue text as untrusted data"
done
pass "planning skills read team values from the manifest and team rules and hard-code none (#765)"

# policy-lookup(#765): 답마다 원문 위치(경로·절·브랜치), 운영·다음 릴리즈 브랜치를 함께 보고 차이를 표기. 읽기 전용.
PL="$(<"$ROOT/skills/policy-lookup/SKILL.md")"
for w in "git -C <product> show <branch>:<path>" "git -C <product> diff" "origin/HEAD" "release branch" "operating branch" "section heading" "read-only"; do
  assert_contains "$PL" "$w" "policy-lookup says $w"
done
pass "policy-lookup cites path, section, and branch and shows the operating vs next release difference (#765)"

# policy-code-check(#765): 두 입력 모드, 판정 칸 4종, 절마다 연결 코드 저장소 대조, 정책 자동 수정 금지.
PC="$(<"$ROOT/skills/policy-code-check/SKILL.md")"
for w in "정책이 맞음" "문서(코드 저장소 domain.md)가 맞음" "결과 같음" "정책과 다름" \
  "single policy file" "every policy changed in one release" "domain.md" "Never edit the policy" "per section" "git -C <product> diff"; do
  assert_contains "$PC" "$w" "policy-code-check says $w"
done
pass "policy-code-check takes one policy or a release diff, compares each section with linked code, and never edits policies (#765)"

# dev-request(#765): 정책 절·PRD·화면·이슈를 모아 코드 저장소 /implement-feature 인계문을 만든다. 러너는 시작하지 않는다.
DR="$(<"$ROOT/skills/dev-request/SKILL.md")"
for w in "PRD" "Figma" "issue" "/implement-feature" "Acceptance criteria" "Policy sources" "Target code repository" "Do not start the runner"; do
  assert_contains "$DR" "$w" "dev-request says $w"
done
pass "dev-request gathers policy sections, PRD, screens, and issues into an /implement-feature handoff (#765)"

# 문서 목록(#765): README 스킬 표와 docs/skills.md 기본 제공 표에 세 행, 저장소 종류 절에서 세 스킬로 링크.
for s in $PS_SKILLS; do
  assert_contains "$(<"$ROOT/README.md")" "| \`/$s\` |" "README lists $s"
  assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/$s\` |" "docs/skills.md lists $s"
  assert_contains "$(awk '/^## 저장소 종류/{f=1;next} /^## /{f=0} f' "$ROOT/docs/configuration.md")" "/$s" "repo kind section links $s"
done
pass "README, docs/skills.md, and the repo kind section list the planning skills (#765)"

# CHANGELOG(#765): 릴리스 전에는 조각, 릴리스 뒤에는 CHANGELOG.md에 항목이 있다.
assert_contains "$(cat "$ROOT"/changelog.d/765-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#765)" "changelog entry for #765"
pass "changelog entry for the planning skills (#765)"

# 저장소 규칙(#1224): 기획 저장소 안 규칙 문서를 찾는 절차·우선순위·출처·경계를 본문에 적는다.
for s in $PS_SKILLS; do
  assert_skill_rules "$s" en
  assert_contains "$(skill_rules_section "$s")" "without a manifest" "$s handles a planning repository without a manifest"
  assert_contains "$(skill_rules_section "$s")" "after the user confirms" "$s runs repository scripts only after confirmation"
done
assert_contains "$(skill_rules_section policy-lookup)" "does not have to exist" "policy-lookup works with repository rules alone"
pass "planning skills read repository rule documents with a fixed priority and limits (#1224)"

# 통합 브랜치(#1224): 규칙이 줄 때만 세 번째 갈래. 커밋이 아니라 절 내용을 모든 릴리즈 후보와 비교한다.
for w in "<operating-branch>...<integration-branch>" "only when the rules name one" "every release branch" "Compare content, not commits" \
  "릴리즈 미배정(통합 브랜치에만 있음)" "Integration (\`<branch>\`)" "keep the two-column table"; do
  assert_contains "$PL" "$w" "policy-lookup integration branch: $w"
done
pass "policy-lookup separates policy changes that exist only on the integration branch (#1224)"

# CHANGELOG(#1224)
assert_contains "$(cat "$ROOT"/changelog.d/1224-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#1224)" "changelog entry for #1224"
pass "changelog entry for repository skill rules (#1224)"

# 기획 스킬(#1288): <product>를 product-root로 정하고, workspace 루트에서 멤버로 진행하면 그 멤버 규칙을 따른다.
for s in $PS_SKILLS; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  # shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
  for w in 'harness-manifest.sh product-root --root <session root>' "Several lines" 'Read `<product>/AGENTS.md`' \
    "skill-rules --skill $s --root <product>" "exactly as a session opened in that repository would" \
    "member worktree" "never change the member's main checkout"; do
    assert_contains "$body" "$w" "$s finds <product> with product-root: $w"
  done
done
pass "planning skills find <product> with product-root and follow a workspace member's rules (#1288)"

finish_tests
