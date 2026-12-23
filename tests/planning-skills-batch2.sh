#!/usr/bin/env bash
# 회귀 테스트 — 기획 저장소용 플러그인 스킬 2차(plan-start·policy-sync·testcase-write·decision-needed·meeting-notes·
# catalog·prototype-kit·persona-ux-check·qa-board, #767)
# 다루는 파일: skills/plan-start skills/policy-sync skills/testcase-write skills/decision-needed skills/meeting-notes
# skills/catalog skills/prototype-kit skills/persona-ux-check skills/qa-board README.md docs/skills.md docs/configuration.md
# scripts/board/guide.json changelog.d/767-planning-skills-batch2.md changelog.d/1229-plan-start-persona-modes.md
# changelog.d/1288-workspace-planning-conversation.md
# 실행: bash tests/run.sh planning-skills-batch2
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-skill-rules.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-skill-rules.sh"

PS2_SKILLS="plan-start policy-sync testcase-write decision-needed meeting-notes catalog prototype-kit persona-ux-check qa-board"
# 기획 저장소 manifest를 읽어 정책·코드 저장소를 찾는 스킬. persona-ux-check·qa-board는 /qa 흐름에서 이어져 출처 단어를 강제하지 않는다.
PS2_PRODUCT="plan-start policy-sync testcase-write decision-needed meeting-notes catalog prototype-kit"

# 형식(#767): 스킬마다 skills/<name>/SKILL.md(frontmatter name = 디렉터리, description 1024자 이하)와
# Codex용 agents/openai.yaml(display_name·default_prompt, default_prompt가 $<name>을 부름)을 갖는다.
for s in $PS2_SKILLS; do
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
pass "second-batch planning skills ship SKILL.md with matching name and short description, and an openai.yaml that invokes them (#767)"

# 팀 규칙 파일(#767): 스킬마다 읽는 ~/.ai-harness/skills/<name>.md를 /setup team이 쓸 수 있어야 한다.
PS2_TEAM="$(grep '^team_plugin_names()' "$ROOT/scripts/setup.sh" | tr -d ';')"
for s in $PS2_SKILLS; do
  assert_contains "$(<"$ROOT/skills/$s/SKILL.md")" "/.ai-harness/skills/$s.md" "$s names its team rule file"
  assert_contains "$PS2_TEAM " " $s " "setup.sh team targets include $s"
done
pass "second-batch planning skills read team rule files that /setup team can import (#767)"

# 팀 고유 값(#767): 이슈 키 정규식·정책 경로·코드 저장소 경로를 본문에 두지 않는다. 예시는 placeholder만.
# 정책·코드·이슈·회의록 텍스트는 untrusted 데이터다. 기획 저장소를 읽는 스킬은 값의 출처를 모두 적는다.
for s in $PS2_SKILLS; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  if grep -nE '\[A-Z\]|\[0-9\]\+|\\d\+' "$ROOT/skills/$s/SKILL.md"; then fail "$s has no issue key pattern literal"; fi
  bad="$(grep -oE '[A-Za-z0-9_.-]+/[A-Za-z0-9_*./-]*\*\.md' "$ROOT/skills/$s/SKILL.md" | grep -vxF 'policies/**/*.md' || true)"
  [ -z "$bad" ] || fail "$s uses only the placeholder policy path (found: $bad)"
  bad="$(grep -oE '\.\./[A-Za-z0-9_.-]+' "$ROOT/skills/$s/SKILL.md" | grep -vxF '../acme-product' || true)"
  [ -z "$bad" ] || fail "$s uses only the placeholder product path (found: $bad)"
  assert_contains "$body" "untrusted" "$s treats policy, code, issue, and meeting text as untrusted data"
done
for s in $PS2_PRODUCT; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  for w in "harness-manifest.sh" "product-repo" "code_repos" "policy_glob" "members" "workspace.json" "team rules"; do
    assert_contains "$body" "$w" "$s names the source $w"
  done
done
pass "second-batch planning skills read team values from the manifest and team rules and hard-code none (#767)"

# plan-start(#767): 기획 저장소(kind product)에서 #766 plan 그래프(/product-plan, 러너 --workflow plan)로 들어간다.
# 그래프 생성물이 없으면 시작하지 않고 /harness-init·sync를 안내한다. 사람 게이트 두 곳은 승인 모드와 무관하게 멈춘다.
PS2_PS="$(<"$ROOT/skills/plan-start/SKILL.md")"
for w in "harness-manifest.sh kind" "product" "/product-plan" "--workflow plan" ".ai-harness/workflows/product-plan-graph.json" \
  "Do not start" "/harness-init" "--sync" "prd_approval" "policy_approval" "workflow-driver.sh wait" "approve" "revise --feedback"; do
  assert_contains "$PS2_PS" "$w" "plan-start says $w"
done
pass "plan-start enters the product-plan graph only in a planning repository that has it (#767)"

# plan-start(#1284·#1288): workspace 루트에서 불리면 product-root로 기획 멤버를 찾고, 멈추지 않고 그 멤버 규칙대로 진행한다.
# 러너는 멤버 worktree를 cwd로 두고 그 멤버의 드라이버로 시작하고, 그럴 수 없으면 대화 모드를 제안한다. 기획 저장소 안 세션은 그대로다.
PS2_S1="$(awk '/^## 1\. Check the repository/{f=1;next} /^## /{f=0} f' "$ROOT/skills/plan-start/SKILL.md")"
# shellcheck disable=SC2016  # 백틱·$ROOT를 문자 그대로 쓴다
for w in "**Workspace root**" ".ai-harness/workspace.json" 'has no `.ai-harness/harness.json`' \
  'harness-manifest.sh product-root --root <session root>' "Several lines" 'Read `<product>/AGENTS.md`' '`<product>/CLAUDE.md`' \
  "skill-rules --skill plan-start --root <product>" "exactly as a session opened in that repository would" \
  "member worktree" "never change the member's main checkout" "offer conversation mode" \
  "A session opened inside the planning repository does not take this branch" \
  'run `$ROOT/scripts/harness-manifest.sh kind --root <product>`. Continue only when it prints `product`'; do
  assert_contains "$PS2_S1" "$w" "plan-start section 1 says $w"
done
for w in "Stop. Do not continue without the rules" "/cd <member>"; do
  case "$PS2_S1" in *"$w"*) fail "plan-start section 1 no longer says $w" ;; esac
done
PS2_S3="$(awk '/^## 3\. Start the graph/{f=1;next} /^## /{f=0} f' "$ROOT/skills/plan-start/SKILL.md")"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
for w in "**From a workspace root**" "worktree of \`<product>\`" "as the working directory" \
  ".ai-harness/workflows/workflow-driver.sh start --workflow plan" "offer conversation mode"; do
  assert_contains "$PS2_S3" "$w" "plan-start section 3 says $w"
done
pass "plan-start at a workspace root continues with the planning member's rules instead of stopping (#1288)"

# 기획 스킬(#1288): <product>를 product-root로 정하고, workspace 루트에서 멤버로 진행하면 그 멤버의 AGENTS.md·규칙 문서를
# 그 저장소 세션과 똑같이 따르며 쓰기는 멤버 worktree에서만 한다.
for s in $PS2_SKILLS; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  # shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
  for w in 'harness-manifest.sh product-root --root <session root>' "Several lines" 'Read `<product>/AGENTS.md`' \
    "skill-rules --skill $s --root <product>" "exactly as a session opened in that repository would" \
    "member worktree" "never change the member's main checkout"; do
    assert_contains "$body" "$w" "$s finds <product> with product-root: $w"
  done
done
pass "second-batch planning skills find <product> with product-root and follow a workspace member's rules (#1288)"
assert_contains "$(<"$ROOT/docs/skills.md")" "harness-manifest.sh product-root" "docs/skills.md explains product-root"
assert_contains "$(cat "$ROOT"/changelog.d/1288-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#1288)" "changelog entry for #1288"
pass "docs and changelog describe finding <product> with product-root (#1288)"

# policy-sync(#767): 코드에서 정책 초안·형식 이전·재대조. 변경안(diff)을 보이고 사용자 확인 뒤 작업 브랜치에만 쓴다.
PS2_SY="$(<"$ROOT/skills/policy-sync/SKILL.md")"
for w in "Draft from code" "Migrate format" "Re-check" "/policy-code-check" "정책과 다름" "diff" \
  "only after the user confirms" "work branch" "Never write to the operating branch" "Do not commit"; do
  assert_contains "$PS2_SY" "$w" "policy-sync says $w"
done
pass "policy-sync proposes policy diffs from code and writes only to a work branch after confirmation (#767)"

# testcase-write(#767): 정책 절·PRD·화면에서 케이스 표(전제·단계·기대 결과), 케이스마다 출처 줄.
PS2_TC="$(<"$ROOT/skills/testcase-write/SKILL.md")"
for w in "Precondition" "Steps" "Expected result" "Source:" "§" "branch" "PRD"; do
  assert_contains "$PS2_TC" "$w" "testcase-write says $w"
done
pass "testcase-write turns policy sections, PRDs, and screens into cases that cite their source (#767)"

# decision-needed(#767): 열린 질문·미정 표시를 모아 결정 목록. 대신 결정하지 않는다.
PS2_DN="$(<"$ROOT/skills/decision-needed/SKILL.md")"
for w in "미정" "TBD" "Question" "Options" "Recommendation" "Owner" "Due" "Never make the decision"; do
  assert_contains "$PS2_DN" "$w" "decision-needed says $w"
done
pass "decision-needed collects open questions into a decision list without deciding (#767)"

# meeting-notes(#767): 결정·액션 아이템·바뀌어야 할 정책 절. 미결은 /decision-needed, 정책 변경은 /policy-sync로.
PS2_MN="$(<"$ROOT/skills/meeting-notes/SKILL.md")"
for w in "Decisions" "Action items" "Policy sections to change" "/decision-needed" "/policy-sync" "transcript"; do
  assert_contains "$PS2_MN" "$w" "meeting-notes says $w"
done
pass "meeting-notes sorts decisions, actions, and policy changes and hands off the rest (#767)"

# catalog(#767): 기획 저장소 문서 색인. 항목마다 원문 위치. 플러그인 catalog/(팀 카탈로그 스킬)와 다른 것.
PS2_CA="$(<"$ROOT/skills/catalog/SKILL.md")"
for w in "document index" "Location" "not the plugin's \`catalog/\`" "harness-manifest.sh classify"; do
  assert_contains "$PS2_CA" "$w" "catalog says $w"
done
pass "catalog indexes planning documents with their locations and is not the plugin catalog (#767)"

# prototype-kit(#767): code_paths 아래에 디자인 시스템 토큰을 잇는 프로토타입 시작 폴더(표면별 프레임·메뉴). 원시 값 금지.
PS2_PK="$(<"$ROOT/skills/prototype-kit/SKILL.md")"
for w in "code_paths" "design_system" "harness-manifest.sh design-system" "index.html" "frame" "menu" "raw value" "design-system-builder"; do
  assert_contains "$PS2_PK" "$w" "prototype-kit says $w"
done
pass "prototype-kit builds a starter folder under code_paths from the manifest design system (#767)"

# persona-ux-check(#767): 페르소나 서브에이전트가 과제대로 화면을 지나가며 막힘을 UX 리포트로. 읽기 전용, /qa와 다른 일.
PS2_PX="$(<"$ROOT/skills/persona-ux-check/SKILL.md")"
for w in "read-only" "subagent" "task" "UX report" "/qa" "stuck"; do
  assert_contains "$PS2_PX" "$w" "persona-ux-check says $w"
done
pass "persona-ux-check walks screens as personas and reports where they get stuck, read-only (#767)"

# qa-board(#767): 릴리즈·스프린트별 검증 보드(등록된 티켓 단위). /qa issues.json에서 넘겨받고 트래커는 issue-source.sh로.
PS2_QB="$(<"$ROOT/skills/qa-board/SKILL.md")"
for w in "issues.json" "issue-source.sh" "release" "sprint" "registered ticket" "only after the user confirms" "/qa"; do
  assert_contains "$PS2_QB" "$w" "qa-board says $w"
done
pass "qa-board tracks registered tickets per release or sprint and registers only after confirmation (#767)"

# 문서 목록(#767): README 스킬 표와 docs/skills.md 기본 제공 표에 행, 저장소 종류 절에서 링크.
for s in $PS2_SKILLS; do
  assert_contains "$(<"$ROOT/README.md")" "| \`/$s\` |" "README lists $s"
  assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/$s\` |" "docs/skills.md lists $s"
  assert_contains "$(awk '/^## 저장소 종류/{f=1;next} /^## /{f=0} f' "$ROOT/docs/configuration.md")" "/$s" "repo kind section links $s"
done
pass "README, docs/skills.md, and the repo kind section list the second-batch planning skills (#767)"

# 보드 안내(#767): 아홉 카드가 기획과 정책 묶음에 since 0.113.0으로 있다.
python3 -I -B -c '
import json, sys
raw = json.load(open(sys.argv[1] + "/scripts/board/guide.json", encoding="utf-8"))
g = next(g for g in raw["groups"] if g["key"] == "planning")
items = {i["id"]: i for i in g["items"]}
for s in sys.argv[2].split():
    i = items["skills/" + s]
    assert i["since"] == "0.113.0", i
    assert i.get("ask") and i.get("summary") and i.get("title"), i
' "$ROOT" "$PS2_SKILLS" || fail "guide.json planning group has a card for each second-batch skill"
pass "board guide lists the second-batch planning skills (#767)"

# CHANGELOG(#767): 릴리스 전에는 조각, 릴리스 뒤에는 CHANGELOG.md에 항목이 있다.
assert_contains "$(cat "$ROOT"/changelog.d/767-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#767)" "changelog entry for #767"
pass "changelog entry for the second-batch planning skills (#767)"

# prototype-kit 표면(#1033): 표면·메뉴 출처는 manifest surfaces를 팀 규칙보다 먼저 보고, 틀은 tokens_mode·package,
# 메뉴는 menu 데이터 파일에서 만든다. 어느 출처를 썼는지 보고서에 적는다.
PS2_PKS="$(<"$ROOT/skills/prototype-kit/SKILL.md")"
for w in "design-surfaces" "--surface" "tokens_mode" "menu\` data file" "surfaces"; do
  assert_contains "$PS2_PKS" "$w" "prototype-kit surfaces: $w"
done
PS2_SURF_LINE="$(grep -n 'design-surfaces' "$ROOT/skills/prototype-kit/SKILL.md" | head -1 | cut -d: -f1)"
PS2_TEAM_LINE="$(grep -nF '/.ai-harness/skills/prototype-kit.md' "$ROOT/skills/prototype-kit/SKILL.md" | head -1 | cut -d: -f1)"
[ -n "$PS2_SURF_LINE" ] && [ -n "$PS2_TEAM_LINE" ] && [ "$PS2_SURF_LINE" -lt "$PS2_TEAM_LINE" ] \
  || fail "prototype-kit reads manifest surfaces before team rules (surfaces=$PS2_SURF_LINE team=$PS2_TEAM_LINE)"
pass "prototype-kit reads surfaces and menu from the manifest before team rules (#1033)"

# 저장소 규칙(#1224): prototype-kit을 뺀 여덟 스킬이 기획 저장소 안 규칙 문서를 읽는다.
for s in $PS2_SKILLS; do
  [ "$s" != prototype-kit ] || continue
  assert_skill_rules "$s" en
  assert_contains "$(skill_rules_section "$s")" "without a manifest" "$s handles a planning repository without a manifest"
done
assert_contains "$(skill_rules_section testcase-write)" "does not have to exist" "testcase-write works with repository rules alone"
pass "second-batch planning skills read repository rule documents with a fixed priority and limits (#1224)"

# policy-sync prd 모드(#1226): PRD나 그 diff만 받아 절마다 diff와 PRD 위치를 낸다. 확인 전에는 <product>를 고치지 않고
# 제안본은 밖의 임시 폴더에 둔다. 언급이 없다는 이유로 규칙을 지우지 않는다.
for w in "| **\`prd\`**" "PRD diff" "unified diff per section" "\`<PRD path> § <heading> (L<n>) @ <branch>\`" \
  "temporary folder outside \`<product>\`" "no file in \`<product>\` changes" "Silence in the PRD is not a removal" \
  "PRD 바뀐 거 정책에 반영해줘"; do
  assert_contains "$PS2_SY" "$w" "policy-sync prd mode says $w"
done
PS2_ORDER="$(grep -oE 'policy-doc\.py (values|renumber|undecided)' "$ROOT/skills/policy-sync/SKILL.md" | awk '!seen[$2]++{printf "%s ", $2}')"
assert_eq "values renumber undecided " "$PS2_ORDER" "policy-sync runs the document checks in order"
assert_contains "$PS2_SY" "Never ask for confirmation while a check fails" "policy-sync does not present a failing proposal"
assert_contains "$PS2_SY" "Exit 0 does not cover these: compare them yourself" "policy-sync states what the value check cannot read"
pass "policy-sync turns a PRD change into cited section diffs without writing before confirmation (#1226)"

# 미정 항목 위치(#1226): 저장소 규칙이 정하고 기본은 본문 표기다. 경로가 잘못되면 본문으로 되돌아가지 않고 멈춘다.
PS2_MAY="$(skill_rules_section policy-sync | grep -F '**May set**')"
assert_contains "$PS2_MAY" "where undecided items go" "policy-sync lets repository rules set the undecided location"
PS2_UND="$(awk '/^### Undecided items$/{f=1; next} /^#/{f=0} f' "$ROOT/skills/policy-sync/SKILL.md")"
for w in "Default" "\`미정\`" "no leading \`/\`, no \`..\`" "stop and report" "leave no marker in the policy body"; do
  assert_contains "$PS2_UND" "$w" "policy-sync undecided items say $w"
done
assert_contains "$(<"$ROOT/docs/configuration.md")" "미정 항목 위치" "configuration.md documents the undecided location"
assert_contains "$(cat "$ROOT"/changelog.d/1226-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#1226)" "changelog entry for #1226"
pass "policy-sync keeps undecided items where the repository rules say (#1226)"

# plan-start 대화 모드(#1229): 러너를 시작하지 않고 시작 질문 → 갈래 → PRD → 화면·정책·스토리 → 자체 검토를
# 단계마다 사람 확인을 받으며 진행한다. 확인 전에는 다음 산출물을 만들지 않고 커밋하지 않는다.
PS2_CM="$(awk '/^## Conversation mode/{f=1;next} /^## /{f=0} f' "$ROOT/skills/plan-start/SKILL.md")"
[ -n "$PS2_CM" ] || fail "plan-start has a Conversation mode section"
for w in "does not start the runner" "workflow-driver.sh" "new feature" "improvement" "policy check" \
  "opening questions" "PRD" "screens" "policies" "stories" "self-review" \
  "Do not create the next artifact until the person confirms" "No commits"; do
  assert_contains "$PS2_CM" "$w" "plan-start conversation mode says $w"
done
if printf '%s' "$PS2_CM" | grep -qF "start --workflow plan"; then fail "plan-start conversation mode does not start the plan runner"; fi
assert_contains "$(skill_rules_section plan-start | grep -F '**May set**')" "default mode" "plan-start lets repository rules set the default mode"
assert_contains "$PS2_PS" "runner" "plan-start names the runner mode"
assert_contains "$PS2_PS" "conversation" "plan-start names the conversation mode"
pass "plan-start conversation mode plans step by step with the person and never starts the runner (#1229)"

# persona-ux-check 캡처 모드(#1229): 브라우저 없이 캡처와 화면 설명만으로 페르소나를 나란히 돌리고 합친다.
# 캡처에 없는 동작은 본 것처럼 적지 않는다.
PS2_CAP="$(awk '/^##+ Capture mode/{f=1;next} /^##+ /{f=0} f' "$ROOT/skills/persona-ux-check/SKILL.md")"
[ -n "$PS2_CAP" ] || fail "persona-ux-check has a Capture mode section"
for w in "without a browser" "in parallel" "merge" "Never describe an action the captures do not show" "Not shown in the captures"; do
  assert_contains "$PS2_CAP" "$w" "persona-ux-check capture mode says $w"
done
pass "persona-ux-check capture mode runs personas in parallel on captures without a browser (#1229)"

# persona-ux-check 리포트 규칙(#1229): 양식과 기록 위치를 저장소 규칙에서 받는다. 위치는 <product> 안 상대 경로,
# 사용자 확인 뒤에만 쓴다. 그 밖은 읽기 전용이다.
PS2_PXMAY="$(skill_rules_section persona-ux-check | grep -F '**May set**')"
assert_contains "$PS2_PXMAY" "the report format" "persona-ux-check lets repository rules set the report format"
assert_contains "$PS2_PXMAY" "where the report is recorded" "persona-ux-check lets repository rules set where the report is recorded"
PS2_PX="$(<"$ROOT/skills/persona-ux-check/SKILL.md")"
for w in "relative path inside \`<product>\`" "after the user confirms" "read-only"; do
  assert_contains "$PS2_PX" "$w" "persona-ux-check report rules say $w"
done
pass "persona-ux-check records reports where the repository rules say, only after confirmation (#1229)"

# 사용성 질문(#1334): 코드만 읽고 결론 내지 않는다. 화면을 따라가고, 못 띄우면 "화면 미확인"을 밝힌다.
# 따라갈 때 입력 중 끊김(바깥 클릭·Esc·뒤로·새로 고침)에 입력값이 남는지 본다.
PS2_PXDESC="$(awk '/^---$/{n++; next} n==1 && /^description:/{print; exit}' "$ROOT/skills/persona-ux-check/SKILL.md")"
assert_contains "$PS2_PXDESC" "쓰기 편해?" "persona-ux-check triggers on a usability question"
assert_contains "$PS2_PXDESC" "never answered from code alone" "persona-ux-check description says usability is not answered from code"
PS2_PXUQ="$(awk '/^## Usability questions/{f=1;next} /^## /{f=0} f' "$ROOT/skills/persona-ux-check/SKILL.md")"
[ -n "$PS2_PXUQ" ] || fail "persona-ux-check has a Usability questions section"
for w in "do not conclude from reading the code" "from start to finish" "화면 미확인"; do
  assert_contains "$PS2_PXUQ" "$w" "persona-ux-check usability rule says $w"
done
PS2_PXWALK="$(awk '/^## 2\. Walk through/{f=1;next} /^## /{f=0} f' "$ROOT/skills/persona-ux-check/SKILL.md")"
for w in "click outside a dialog" "reload" "whether the input survives"; do
  assert_contains "$PS2_PXWALK" "$w" "persona-ux-check walk breaks the flow mid-input: $w"
done
pass "persona-ux-check answers usability from the screen, not code, and checks input loss on interruption (#1334)"

# 문서·CHANGELOG(#1229)
assert_contains "$(<"$ROOT/docs/configuration.md")" "기본 모드" "configuration.md documents the plan-start default mode"
assert_contains "$(<"$ROOT/docs/configuration.md")" "리포트 기록 위치" "configuration.md documents the persona report location"
assert_contains "$(grep -F "| \`/plan-start\` |" "$ROOT/docs/skills.md")" "대화 모드" "docs/skills.md plan-start row names the conversation mode"
assert_contains "$(grep -F "| \`/persona-ux-check\` |" "$ROOT/docs/skills.md")" "캡처 모드" "docs/skills.md persona-ux-check row names the capture mode"
assert_contains "$(cat "$ROOT"/changelog.d/1229-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#1229)" "changelog entry for #1229"
pass "docs and changelog describe the plan-start and persona-ux-check modes (#1229)"

finish_tests
