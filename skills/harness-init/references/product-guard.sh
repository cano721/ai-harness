#!/usr/bin/env bash
set -euo pipefail
# 기획 저장소(kind:"product") 선택형 가드(#766). harness-init이 가드를 하나라도 켜면 .ai-harness/hooks/product-guard.sh로 복사하고,
# 켠 가드의 hook만 settings에 등록한다. 어느 가드를 쓸지는 런타임에 manifest product.guards로 정한다 — 목록에 없는 모드는 아무것도 하지 않는다.
#   template-check   (PostToolUse Edit|Write) 저장한 정책 문서(code_paths 밖이고 product.policy_glob에 맞는 파일)에 템플릿(product.template)의
#                    `#` 제목 중 빠진 것이 있으면 나열하고 exit 2로 피드백한다.
#   commit-issue-key (PreToolUse Bash) git commit -m/--message 메시지가 product.issue_key(ERE)에 맞지 않으면 막는다.
#   protected-push   (PreToolUse Bash) git push 대상 브랜치(refspec, 없으면 현재 브랜치)가 product.doc_protection.branches에 있고
#                    git config user.email이 owners에 없으면 막는다.
# 판정할 수 없으면(jq·git root·manifest 없음, 메시지 추출 불가, 대상 브랜치 불명) 막지 않는다(fail-open).
# 메시지 첫 줄은 대괄호 접두어로 시작한다. 에이전트 세션 hook이라 사람의 터미널 push는 막지 못한다 — 호스트 브랜치 보호를 쓴다.

mode="${1:-}"
case "$mode" in
  template-check) prefix='[Policy template check] ' ;;
  commit-issue-key) prefix='[Commit issue key guard] ' ;;
  protected-push) prefix='[Protected branch guard] ' ;;
  *) printf 'usage: %s <template-check|commit-issue-key|protected-push>\n' "$0" >&2; exit 0 ;;
esac

command -v jq >/dev/null 2>&1 || exit 0
input="$(cat)"
field() { jq -r "$1 // empty" <<<"$input" 2>/dev/null || true; }
cwd="$(field .cwd)"
[[ -n "$cwd" ]] || exit 0
root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || exit 0
root="$(cd "$root" && pwd -P)" || exit 0
manifest="$root/.ai-harness/harness.json"
[[ -f "$manifest" ]] || exit 0
jq -e --arg m "$mode" '.kind == "product" and ((.product.guards // []) | index($m) != null)' "$manifest" >/dev/null 2>&1 || exit 0
setting() { jq -r "$1 // empty" "$manifest" 2>/dev/null || true; }

block() {
  printf '%s%s\n' "$prefix" "$1" >&2
  exit 2
}

# code_paths·policy_glob 패턴 맞추기: bash 셸 글롭이라 *가 /도 넘고, 디렉터리 패턴은 그 아래 전부가 맞는다.
# `**/`는 디렉터리 0개도 맞아야 하므로(policies/**/*.md ↔ policies/a.md) 그 부분을 뺀 패턴도 본다.
path_matches() { # path pattern
  local path="$1" pat="$2" base flat
  while [[ "$pat" == ./* ]]; do pat="${pat#./}"; done
  base="${pat%/}"
  flat="${pat//\*\*\//}"
  # shellcheck disable=SC2053  # 오른쪽은 manifest 글롭이라 따옴표 없이 패턴으로 맞춘다
  [[ $path == $pat || $path == $flat || $path == $base/* ]]
}

# 마크다운 제목 줄(코드 블록 밖의 #으로 시작하는 줄)을 앞뒤 공백을 뗀 채 낸다.
headings() {
  awk '/^[[:space:]]*(```|~~~)/ { fence = !fence; next } !fence && /^#+[[:space:]]/ { sub(/[[:space:]]+$/, ""); print }' "$1"
}

# 명령에서 git 하위 명령(commit·push) 뒤의 인자 부분만 낸다. 명령 연결(; && || |) 앞까지만 본다.
git_args() { # command subcommand
  local cmd="$1" sub="$2" re
  re="(^|[;&|[:space:](])git([[:space:]]+-[cC][[:space:]]+[^[:space:]]+)*[[:space:]]+$sub([[:space:]]|$)"
  [[ "$cmd" =~ $re ]] || return 1
  cmd="${cmd#*"${BASH_REMATCH[0]}"}"
  cmd="${cmd%%[;&|]*}"
  printf '%s' "$cmd"
}

case "$mode" in
  template-check)
    case "$(field .tool_name)" in Edit | Write | MultiEdit) ;; *) exit 0 ;; esac
    file="$(field .tool_input.file_path)"
    [[ -n "$file" ]] || exit 0
    [[ "$file" == /* ]] || file="$cwd/$file"
    dir="$(cd "$(dirname "$file")" 2>/dev/null && pwd -P)" || exit 0
    file="$dir/$(basename "$file")"
    [[ "$file" == "$root/"* && -f "$file" ]] || exit 0
    rel="${file#"$root/"}"
    while IFS= read -r pattern; do
      [[ -z "$pattern" ]] || ! path_matches "$rel" "$pattern" || exit 0
    done <<<"$(setting '(.code_paths // [])[]')"
    glob="$(setting .product.policy_glob)"
    [[ -n "$glob" ]] && path_matches "$rel" "$glob" || exit 0
    template="$(setting .product.template)"
    [[ -n "$template" && "$template" != "$rel" ]] || exit 0
    [[ "$template" == /* ]] || template="$root/$template"
    [[ -f "$template" ]] || exit 0
    have="$(headings "$file")"
    missing=""
    while IFS= read -r heading; do
      [[ -n "$heading" ]] || continue
      grep -qxF -- "$heading" <<<"$have" || missing="$missing"$'\n'"  - $heading"
    done <<<"$(headings "$template")"
    [[ -z "$missing" ]] || block "$rel is missing headings from the policy template ${template#"$root/"}:$missing
Add the missing sections (keep the template's heading text), or explain in the document why a section does not apply."
    ;;
  commit-issue-key)
    command="$(field .tool_input.command)"
    args="$(git_args "$command" commit)" || exit 0
    key="$(setting .product.issue_key)"
    [[ -n "$key" ]] || exit 0
    message=""
    if [[ "$args" =~ (^|[[:space:]])(-m|--message)(=|[[:space:]]*)\"([^\"]*)\" ]]; then
      message="${BASH_REMATCH[4]}"
    elif [[ "$args" =~ (^|[[:space:]])(-m|--message)(=|[[:space:]]*)\'([^\']*)\' ]]; then
      message="${BASH_REMATCH[4]}"
    elif [[ "$args" =~ (^|[[:space:]])(-m|--message)(=|[[:space:]]+)([^[:space:]\"\']+) ]]; then
      message="${BASH_REMATCH[4]}"
    fi
    # -m이 없거나(편집기·-F) 명령 치환·변수로 만든 메시지는 판정하지 않는다.
    [[ -n "$message" && "$message" != *'$'* && "$message" != *'`'* ]] || exit 0
    [[ "$message" =~ $key ]] || block "commit message does not contain an issue key in the required format (product.issue_key in .ai-harness/harness.json): ${message%%$'\n'*}
Add the issue key to the commit message and commit again."
    ;;
  protected-push)
    command="$(field .tool_input.command)"
    args="$(git_args "$command" push)" || exit 0
    branches="$(setting '(.product.doc_protection.branches // [])[]')"
    owners="$(setting '(.product.doc_protection.owners // [])[]')"
    [[ -n "$branches" && -n "$owners" ]] || exit 0
    [[ "$args" != *'$'* && "$args" != *'`'* ]] || exit 0
    targets=""
    positional=0
    read -r -a words <<<"$args"
    for word in ${words[@]+"${words[@]}"}; do
      case "$word" in
        --all | --mirror) targets="$branches"$'\n'"$targets" ;;
        -*) ;;
        *)
          positional=$((positional + 1))
          ((positional >= 2)) || continue
          ref="${word#+}"
          ref="${ref##*:}"
          ref="${ref#refs/heads/}"
          [[ -n "$ref" ]] && targets="$targets"$'\n'"$ref"
          ;;
      esac
    done
    if ((positional < 2)) && [[ -z "$targets" ]]; then
      targets="$(git -C "$root" symbolic-ref --short -q HEAD 2>/dev/null)" || exit 0
    fi
    [[ -n "$targets" ]] || exit 0
    email="$(git -C "$root" config user.email 2>/dev/null || true)"
    [[ -n "$email" ]] || exit 0
    lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }
    grep -qxF -- "$(lower "$email")" <<<"$(lower "$owners")" && exit 0
    while IFS= read -r target; do
      [[ -n "$target" ]] || continue
      grep -qxF -- "$target" <<<"$branches" || continue
      block "$target is a protected document branch (product.doc_protection in .ai-harness/harness.json) and $email is not one of its owners.
Push to a work branch and open a pull request for a document owner to merge."
    done <<<"$targets"
    ;;
esac
exit 0
