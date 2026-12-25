#!/usr/bin/env bash
# UserPromptSubmit(#1364): 명령을 모르는 사용자가 "고쳐줘"처럼 말로 요청해도 저장소 워크플로로 시작하게 모델에게 짧게 알린다.
# 질문을 주고받다가 이어진 수정 요청에서는 AGENTS.md를 읽은 모델도 워크플로를 부르지 않고 코드를 바로 보는 경우가 있다(실측).
# 하네스 저장소를 바로 아래에 둔 상위 폴더 세션에는 그 저장소의 명령이 보이지 않으므로, 저장소로 옮겨 시작하게 한다.
# 기본 켬, 끄기: HM_WORKFLOW_HINT=0. 판정 기준은 docs/guards-and-data.md "워크플로 안내". 입력을 막지 않는다 — 어떤 오류든 조용히 끝난다.
set -uo pipefail
trap 'exit 0' ERR

# 러너·무인 실행이 띄운 세션은 이미 정해진 노드를 돈다.
[[ "${AI_HARNESS_HEADLESS:-}" != 1 && "${HM_INTERNAL_SESSION:-}" != 1 ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
input="$(cat)" || exit 0

# 슬래시 명령은 사용자가 이미 진입점을 골랐고, <로 시작하는 입력은 작업 알림처럼 도구가 만든 것이다.
prompt_head="$(jq -r '.prompt // "" | tostring | sub("^\\s+"; "") | .[0:1]' <<<"$input" 2>/dev/null)" || exit 0
case "$prompt_head" in ""|/|"<") exit 0 ;; esac
cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)" || exit 0
[[ "$cwd" == /* ]] || exit 0

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh" 2>/dev/null || exit 0
[[ "${HM_WORKFLOW_HINT:-1}" != 0 ]] || exit 0

emit() { # $1=모델에게만 보이는 안내
  jq -cn --arg c "$1" '{hookSpecificOutput:{hookEventName:"UserPromptSubmit", additionalContext:$c}}' || true
  exit 0
}

root="${cwd%/}"
while [[ -n "$root" && ! -f "$root/.ai-harness/harness.json" ]]; do root="${root%/*}"; done

if [[ -n "$root" ]]; then
  # 실제로 있는 진입점만 적는다 — 기획 저장소처럼 진입점이 없으면 알릴 것도 없다.
  entries=""
  [[ ! -f "$root/.claude/commands/implement-feature.md" ]] || entries="기능 추가·동작 변경은 implement-feature"
  [[ ! -f "$root/.claude/commands/fix-bug.md" ]] || entries="${entries:+$entries, }잘못된 동작은 fix-bug"
  [[ -n "$entries" ]] || exit 0
  # 상위 폴더에서 연 세션은 Bash cd로 들어왔으면 이 저장소의 명령이 없고 /cd로 옮겼으면 있다. 둘 다 CLAUDE_PROJECT_DIR이
  # 시작 폴더라 여기서는 가를 수 없으므로(#1372), 자기 Skill 목록을 아는 모델이 고르게 한다.
  moved=""
  start="${CLAUDE_PROJECT_DIR:-}"
  start="${start%/}"
  if [[ -n "$start" && "$start" != "$root" && "$start" != "$root"/* ]]; then
    moved=" 이 세션은 다른 폴더에서 시작해 이 저장소의 명령이 없을 수 있다. 위 명령이 Skill 목록에 없으면 부르거나 여기서 바로 고치지 말고, 시작 폴더의 AGENTS.md에 인계 절차가 있으면 그대로 따르고, 없으면 사용자에게 \`/cd ${root}\`로 옮기거나 그 저장소에서 새 세션을 열어 같은 요청을 하라고 알린다."
  fi
  emit "[ai-harness] 이번 요청이 이 저장소의 코드를 바꾸는 일이면, 대화 중간에 나온 요청이라도 코드를 더 보기 전에 맞는 워크플로를 Skill 도구로 먼저 부른다: ${entries}. 워크플로 문서를 Read 하는 것으로 대신하지 않는다. 이미 그 워크플로를 진행 중이면 다시 부르지 않고 이어 간다. 질문·조사, 문구나 오타 한두 줄 수정에는 부르지 않는다.${moved}"
fi

members=""
count=0
for manifest in "${cwd%/}"/*/.ai-harness/harness.json; do
  [[ -f "$manifest" ]] || continue
  member="${manifest%/.ai-harness/harness.json}"
  [[ -f "$member/.claude/commands/implement-feature.md" || -f "$member/.claude/commands/fix-bug.md" ]] || continue
  count=$((count + 1))
  ((count > 5)) || members="${members:+$members, }${member##*/}"
done
((count > 0)) || exit 0
((count <= 5)) || members="$members 외 $((count - 5))개"
emit "[ai-harness] 이 세션은 여러 저장소를 담은 상위 폴더에서 열려 각 저장소(${members})의 워크플로 명령이 보이지 않는다. 이번 요청이 그중 한 저장소의 코드를 바꾸는 일이면 여기서 바로 고치지 않는다. 이 폴더의 AGENTS.md에 인계 절차가 있으면 그대로 따르고, 없으면 대상 저장소를 정해 사용자에게 \`/cd <저장소>\`로 옮기거나 그 저장소에서 새 세션을 열어 같은 요청을 하라고 알린다. 질문·조사와 문서 작업은 여기서 이어 간다."
