#!/usr/bin/env bash
# 기획 멤버(kind product)의 .claude/skills·.claude/commands를 workspace 루트 .claude/에 항목별 상대 심볼릭 링크로 잇는다(#1356).
# Claude Code는 시작 폴더의 .claude/만 읽어, workspace 루트에서 연 세션에는 기획 저장소의 팀 스킬·명령이 보이지 않는다.
#   plan  --root <workspace> [--member <경로>]...             : 연결 계획을 JSON으로 낸다. 아무것도 쓰지 않는다
#   apply --root <workspace> --member <경로> [--member ...]   : 고른 멤버만 잇는다. 같은 이름은 먼저 적은 멤버가 갖는다
# 출력: {members, items[{member,type,name,link,target,status,reason}], fallback[], rules[]}
#   status: new(plan)·created·failed(apply)·linked·skipped, reason: exists·name_conflict·parent_not_dir
# - 이미 있는 파일·폴더·끊긴 링크는 덮어쓰지 않는다.
# - .claude나 그 아래 폴더가 링크면 쓰지 않는다. 링크를 타고 멤버 저장소가 바뀐다.
# - 링크를 만들 수 없는 환경(Windows 권한 등)은 오류가 아니다. failed로 두고 fallback에 claude --add-dir 명령을 낸다.
# - rules는 멤버 작업 트리의 workspace-rules.md와 CLAUDE.md import·AGENTS.md 포인터의 현재 상태다. 두 파일은 고치지 않는다.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  printf 'usage: %s plan --root <workspace> [--member <path>]... | apply --root <workspace> --member <path> [--member <path>]...\n' "$0" >&2
  exit 2
}

reject() {
  printf 'workspace-link: %s\n' "$1" >&2
  exit 2
}

command_name="${1:-}"
case "$command_name" in plan|apply) shift ;; *) usage ;; esac

root=""
requested=()
while (($#)); do
  (($# >= 2)) && [[ -n "$2" ]] || usage
  case "$1" in
    --root) root="$2" ;;
    --member) requested+=("$2") ;;
    *) usage ;;
  esac
  shift 2
done
[[ -n "$root" ]] || usage
[[ "$command_name" == plan ]] || ((${#requested[@]})) || reject "apply needs at least one --member"
[[ -d "$root" ]] || reject "not a directory: $root"
root="$(cd "$root" && pwd)"
manifest="$root/.ai-harness/workspace.json"
if [[ ! -f "$manifest" ]] || ! jq -e 'type == "object" and .kind == "workspace"' "$manifest" >/dev/null 2>&1; then
  reject "not a workspace (no .ai-harness/workspace.json with kind workspace): $root"
fi

# 기획 멤버 판별은 기획 스킬과 같은 product-root에 맡기고, 절대 경로를 workspace.json의 상대 경로로 되돌린다.
product_roots="$(bash "$DIR/harness-manifest.sh" product-root --root "$root")" || reject "cannot resolve planning members: $root"
candidates=()
while IFS= read -r member; do
  [[ -n "$member" && "$member" != /* && -d "$root/$member" ]] || continue
  member_root="$(cd "$root/$member" && pwd)"
  if grep -qxF -- "$member_root" <<<"$product_roots"; then candidates+=("$member"); fi
done <<<"$(jq -r '.members[]? | select(type == "object" and .harness != false) | .path // empty | strings' "$manifest")"

contains() { # needle item...
  local needle="$1" entry
  shift
  for entry in "$@"; do [[ "$entry" != "$needle" ]] || return 0; done
  return 1
}

selected=()
if ((${#requested[@]})); then
  for member in "${requested[@]}"; do
    contains "$member" ${candidates[@]+"${candidates[@]}"} || reject "not a planning member of this workspace: $member"
    contains "$member" ${selected[@]+"${selected[@]}"} || selected+=("$member")
  done
else
  selected=(${candidates[@]+"${candidates[@]}"})
fi

# 상위 폴더가 링크거나 폴더가 아니면 그 아래에 쓰지 않는다. 아직 없는 것은 괜찮다.
parent_writable() { # type
  local parent
  for parent in "$root/.claude" "$root/.claude/$1"; do
    [[ ! -L "$parent" ]] || return 1
    [[ ! -e "$parent" || -d "$parent" ]] || return 1
  done
}

# 호출 전에 link_path가 비어 있음을 확인했으므로, 링크가 아닌 결과물은 방금 ln이 만든 복사본이다.
make_link() { # source target link_path
  local source="$1" target="$2" link_path="$3" parent
  for parent in "$root/.claude" "$(dirname "$link_path")"; do
    [[ -d "$parent" ]] && continue
    mkdir "$parent" 2>/dev/null || return 1
    made_dirs+=("$parent")
  done
  # Git Bash의 ln -s는 기본이 복사다. nativestrict는 링크를 못 만들면 실패한다.
  MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict" CYGWIN="${CYGWIN:+$CYGWIN }winsymlinks:nativestrict" \
    ln -s "$target" "$link_path" 2>/dev/null || true
  [[ -L "$link_path" && "$link_path" -ef "$source" ]] && return 0
  rm -rf -- "${link_path:?}"
  return 1
}

items=""
claimed=()
failed_members=()
made_dirs=()
add_item() { # member type source
  local member="$1" type="$2" source="$3" name link target link_path status="" reason=""
  name="${source##*/}"
  link=".claude/$type/$name"
  target="../../$member/.claude/$type/$name"
  link_path="$root/$link"
  if contains "$type/$name" ${claimed[@]+"${claimed[@]}"}; then
    status=skipped reason=name_conflict
  elif [[ "$link_path" -ef "$source" ]]; then
    status=linked
  elif [[ -e "$link_path" || -L "$link_path" ]]; then
    status=skipped reason=exists
  elif ! parent_writable "$type"; then
    status=skipped reason=parent_not_dir
  elif [[ "$command_name" == plan ]]; then
    status=new
  elif make_link "$source" "$target" "$link_path"; then
    status=created
  else
    status=failed
    contains "$member" ${failed_members[@]+"${failed_members[@]}"} || failed_members+=("$member")
  fi
  [[ "$status" == skipped ]] || claimed+=("$type/$name")
  items+="$(jq -cn --arg member "$member" --arg type "$type" --arg name "$name" --arg link "$link" --arg target "$target" \
    --arg status "$status" --arg reason "$reason" \
    '{member:$member, type:$type, name:$name, link:$link, target:$target, status:$status, reason:(if $reason == "" then null else $reason end)}')"$'\n'
}

# import는 줄 어디든 되지만 코드 표시(백틱·울타리) 안이면 Claude가 읽지 않는다. 포인터는 경로가 온전히 적혀 있으면 된다.
# 앞 글자를 봐서 team/plan/… 같은 다른 멤버의 경로를 plan/…으로 세지 않는다.
reference_state() { # file import|pointer path
  [[ -f "$1" ]] || { printf 'no_file'; return; }
  REF_MODE="$2" REF_PATH="$3" awk '
    BEGIN { mode = ENVIRON["REF_MODE"]; path = ENVIRON["REF_PATH"] }
    { sub(/\r$/, "") }
    mode == "import" && /^[ \t]*(```|~~~)/ { fenced = !fenced; next }
    mode == "import" && fenced { next }
    {
      line = $0
      if (mode == "import") gsub(/`[^`]*`/, "`", line)
      while ((at = index(line, path)) > 0) {
        before = substr(line, 1, at - 1)
        after = substr(line, at + length(path), 1)
        sub(/\.\/$/, "", before)
        if (mode == "import") {
          if (before ~ /(^|[ \t])@$/ && after ~ /^[ \t]?$/) found = 1
        } else if (before !~ /[A-Za-z0-9_.\/-]$/ && after !~ /[A-Za-z0-9_\/-]/) found = 1
        line = substr(line, at + length(path))
      }
    }
    END { printf "%s", (found ? "present" : "missing") }
  ' "$1"
}

rules=""
for member in ${selected[@]+"${selected[@]}"}; do
  for source in "$root/$member/.claude/skills"/*; do
    [[ ! -f "$source/SKILL.md" ]] || add_item "$member" skills "$source"
  done
  for source in "$root/$member/.claude/commands"/*; do
    if [[ -d "$source" || ( -f "$source" && "$source" == *.md ) ]]; then add_item "$member" commands "$source"; fi
  done
  rules_path="$member/.ai-harness/docs/workspace-rules.md"
  [[ -f "$root/$rules_path" ]] || continue
  rules+="$(jq -cn --arg member "$member" --arg path "$rules_path" \
    --arg claude "$(reference_state "$root/CLAUDE.md" import "$rules_path")" \
    --arg agents "$(reference_state "$root/AGENTS.md" pointer "$rules_path")" \
    '{member:$member, path:$path, import_line:("@" + $path), claude_md:$claude, agents_md:$agents}')"$'\n'
done

# 링크를 하나도 만들지 못한 새 폴더만 지운다. rmdir은 비어 있지 않으면 실패한다.
for ((i = ${#made_dirs[@]} - 1; i >= 0; i--)); do rmdir "${made_dirs[$i]}" 2>/dev/null || true; done

lines_json() { # 값... — 문자열 배열
  (($#)) || { printf '[]'; return; }
  printf '%s\n' "$@" | jq -R . | jq -cs .
}
# 항목은 stdin으로 넘긴다 — Windows용 jq는 <(...) 경로를 읽지 못하고 명령줄 길이도 짧다.
printf '%s%s' "$items" "$rules" | jq -s --argjson members "$(lines_json ${selected[@]+"${selected[@]}"})" \
  --argjson failed "$(lines_json ${failed_members[@]+"${failed_members[@]}"})" '
  {
    members: $members,
    items: map(select(has("link"))),
    fallback: [$failed[] | "claude --add-dir " + (if test("^[^\\s\"$`\\\\&;|<>()*?!#~\u0027]+$") then . else @sh end)],
    rules: map(select(has("import_line")))
  }'
