#!/usr/bin/env bash
# 회귀 테스트 — 코드 변경 요청을 워크플로로 이끄는 UserPromptSubmit 안내(#1364)
# 실행: bash tests/run.sh workflow-hint
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# 테스트 실행 셸의 개인 설정이 기본 동작 검사를 바꾸지 않게 한다.
unset HM_WORKFLOW_HINT AI_HARNESS_HEADLESS HM_INTERNAL_SESSION CLAUDE_PROJECT_DIR
WH="$TEST_TMP/hint ws"
mkdir -p "$WH/acme/src" "$WH/plan" "$WH/plain" "$TEST_TMP/hint-empty/plain"
for WH_M in acme plan; do
  mkdir -p "$WH/$WH_M/.ai-harness"
  printf '{"project_id":"%s"}\n' "$WH_M" >"$WH/$WH_M/.ai-harness/harness.json"
done
mkdir -p "$WH/acme/.claude/commands"
touch "$WH/acme/.claude/commands/implement-feature.md" "$WH/acme/.claude/commands/fix-bug.md"

hint_raw() { # $1=cwd $2=prompt → hook stdout
  jq -cn --arg c "$1" --arg p "$2" '{hook_event_name:"UserPromptSubmit", cwd:$c, prompt:$p}' | "$ROOT/scripts/workflow-hint.sh"
}
hint() { hint_raw "$1" "$2" | jq -r '.hookSpecificOutput.additionalContext // empty'; }

assert_contains "$(jq -r '.hooks.UserPromptSubmit[].hooks[].command' "$ROOT/hooks/hooks.json")" "scripts/workflow-hint.sh" "UserPromptSubmit runs the workflow hint"
assert_eq "3" "$(jq -r '.hooks.UserPromptSubmit[].hooks[].timeout' "$ROOT/hooks/hooks.json")" "the hint stays inside a short budget"

# 하네스 저장소: 있는 진입점만 적고, 제외할 경우도 함께 적는다.
WH_OUT="$(hint "$WH/acme/src" "그럼 그거 고쳐줘")"
assert_eq "UserPromptSubmit" "$(hint_raw "$WH/acme" "고쳐줘" | jq -r '.hookSpecificOutput.hookEventName')" "the hint names its hook event"
assert_contains "$WH_OUT" "implement-feature" "a member session hears about the feature workflow"
assert_contains "$WH_OUT" "fix-bug" "a member session hears about the bug workflow"
assert_contains "$WH_OUT" "Skill 도구로 먼저 부른다" "the hint asks for the Skill call, not a document read"
assert_contains "$WH_OUT" "질문·조사" "questions stay out of the workflow"
assert_contains "$WH_OUT" "이어 간다" "a running workflow is not started again"
rm "$WH/acme/.claude/commands/fix-bug.md"
[[ "$(hint "$WH/acme" "고쳐줘")" != *fix-bug* ]] || fail "a missing entrypoint is not advertised"
touch "$WH/acme/.claude/commands/fix-bug.md"
assert_eq "" "$(hint_raw "$WH/plan" "정책 고쳐줘")" "a repository without entrypoints gets no hint"

# 시작 폴더가 저장소 밖이면(Bash cd·/cd) 명령이 없을 때 옮기는 길도 알린다. (#1372)
WH_OUT="$(CLAUDE_PROJECT_DIR="$WH" hint "$WH/acme/src" "고쳐줘")"
assert_contains "$WH_OUT" "fix-bug" "a session that moved in still hears about the workflow"
assert_contains "$WH_OUT" "Skill 목록에 없으면" "a session that moved in checks that the command exists"
assert_contains "$WH_OUT" "\`/cd $WH/acme\`" "a session that moved in is told how to load the commands"
for WH_START in "$WH/acme" "$WH/acme/" "$WH/acme/src"; do
  [[ "$(CLAUDE_PROJECT_DIR="$WH_START" hint "$WH/acme/src" "고쳐줘")" != *"Skill 목록에 없으면"* ]] || fail "a session started inside the repository gets the plain hint ($WH_START)"
done
assert_contains "$(CLAUDE_PROJECT_DIR="$WH/acm" hint "$WH/acme" "고쳐줘")" "Skill 목록에 없으면" "a sibling with the same prefix is outside"

# 상위 폴더: 진입점이 있는 저장소만 이름으로 알리고 옮기게 한다.
WH_OUT="$(hint "$WH" "acme 버그 고쳐줘")"
assert_contains "$WH_OUT" "(acme)" "a parent-folder session names only members with entrypoints"
assert_contains "$WH_OUT" "/cd <저장소>" "a parent-folder session is told how to move"
assert_contains "$WH_OUT" "AGENTS.md에 인계 절차가 있으면" "the workspace handoff procedure wins"
for WH_I in 1 2 3 4 5 6; do
  mkdir -p "$WH/m$WH_I/.ai-harness" "$WH/m$WH_I/.claude/commands"
  printf '{}\n' >"$WH/m$WH_I/.ai-harness/harness.json"
  touch "$WH/m$WH_I/.claude/commands/fix-bug.md"
done
assert_contains "$(hint "$WH" "고쳐줘")" "외 2개" "a long member list is cut"
assert_eq "" "$(hint_raw "$WH/plain" "고쳐줘")" "a folder without a harness gets no hint"
assert_eq "" "$(hint_raw "$TEST_TMP/hint-empty" "고쳐줘")" "a parent folder without members gets no hint"

# 붙이지 않는 입력과 세션, 끄기, 오류.
assert_eq "" "$(hint_raw "$WH/acme" "/fix-bug 고쳐줘")" "a slash command gets no hint"
assert_eq "" "$(hint_raw "$WH/acme" "<task-notification>done</task-notification>")" "a tool-made prompt gets no hint"
assert_eq "" "$(hint_raw "$WH/acme" "  ")" "an empty prompt gets no hint"
assert_eq "" "$(HM_INTERNAL_SESSION=1 hint_raw "$WH/acme" "고쳐줘")" "an internal session gets no hint"
assert_eq "" "$(AI_HARNESS_HEADLESS=1 hint_raw "$WH/acme" "고쳐줘")" "a headless runner session gets no hint"
assert_eq "" "$(HM_WORKFLOW_HINT=0 hint_raw "$WH/acme" "고쳐줘")" "HM_WORKFLOW_HINT=0 turns the hint off"
# 설정 파일로도 꺼지고, 설정 파일 값이 환경변수보다 우선한다(docs/guards-and-data.md "워크플로 안내").
WH_DATA="$TEST_TMP/hint-data"
mkdir -p "$WH_DATA"
echo 'HM_WORKFLOW_HINT=0' >"$WH_DATA/config"
assert_eq "" "$(HARNESS_METRICS_DIR="$WH_DATA" hint_raw "$WH/acme" "고쳐줘")" "the config file turns the hint off"
echo 'HM_WORKFLOW_HINT=1' >"$WH_DATA/config"
assert_contains "$(HM_WORKFLOW_HINT=0 HARNESS_METRICS_DIR="$WH_DATA" hint "$WH/acme" "고쳐줘")" "fix-bug" "the config file wins over the environment"
assert_eq "0" "$(printf 'not json' | "$ROOT/scripts/workflow-hint.sh" >/dev/null 2>&1; echo $?)" "broken input never blocks the prompt"

pass "code-change requests are steered to repository workflows without blocking input"

finish_tests
