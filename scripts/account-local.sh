#!/usr/bin/env bash
# Orca 없이 쓰는 자체 계정 제공자(#780)의 설치·제거. 계정 등록·해제는 board/account_local.py(보드 하네스 설정 > 개인)가 한다.
#   install    PATH shim($DATA/account-local/bin/claude)을 쓰고, 셸 rc에 표식 블록을 덧붙여 그 폴더를 PATH 앞에 두고,
#              Claude Code settings의 statusLine을 사용량 기록기(고정 경로 bin/statusline)로 감싼다(원래 명령은 statusline.orig).
#   uninstall  rc 블록만 정확히 지우고, statusLine을 원래 값으로 되돌리고(원래 없었으면 키를 지움), shim을 지운다.
#              runner-statusline·handsfree 래퍼 아래에 끼어 있으면 그 래퍼의 원본에서만 빠진다. 사용자가 바꿨거나 모르는 값이면
#              settings를 덮지 않고 알린다(기록기는 기록 없는 통과 모드로 남긴다).
#   status     shim·rc 블록·기록기 설치 여부와 경고.
#   refresh    설치된 shim(claude·statusline)만 지금 설치 경로로 다시 쓴다(session-start가 부른다 — 플러그인 업데이트로 경로가 바뀐다).
#   record     기록기 진입점: stdin(상태 표시줄 JSON)을 임시 파일로 받아 rate_limits(five_hour·seven_day의 used_percentage·resets_at)만
#              CLAUDE_CONFIG_DIR가 등록된 계정 폴더일 때 usage/<id>.json(600)에 기록하고, 같은 파일을 원래 명령의 stdin으로 넘긴다.
#              원래 명령의 출력은 캡처하지 않고 그대로 흘린다(바이트 동일). 원래 명령이 없으면 아무것도 출력하지 않는다.
# shim 규칙: CLAUDE_CONFIG_DIR가 이미 있거나 ORCA_TERMINAL_HANDLE가 있으면(Orca 터미널), 또는 현재 계정 파일·폴더가 없으면 손대지 않고
# 실제 claude를 exec한다. 그 밖에는 CLAUDE_CONFIG_DIR=<현재 계정 폴더>와 그 값을 HM_ACCOUNT_LOCAL_INJECTED로 넣고 exec한다.
# 폴더별 계정 고정(#913, account-pin.sh)의 shim이 있으면 맨 앞에서 그 shim으로 넘긴다 — PATH 순서와 상관없이 고정 판정이 먼저 돈다.
# 실제 claude는 PATH에서 shim 폴더·shim 자신·고정 shim 폴더를 건너뛰어 찾는다.
# 테스트 이음매: HM_ACCOUNT_LOCAL_RC(rc 파일), HM_ACCOUNT_LOCAL_SHELL(설치 뒤 `type claude`를 확인할 셸, 기본 $SHELL),
# HARNESS_CLAUDE_SETTINGS(기본 ~/.claude/settings.json), HARNESS_METRICS_DIR(데이터 폴더).
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/account-local.sh"
DATA="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}"
AL="$DATA/account-local"
BIN="$AL/bin"
CLAUDE_SHIM="$BIN/claude"
SHIM="$BIN/statusline"
ORIG="$AL/statusline.orig"
DISABLED="$AL/statusline.disabled"
SETTINGS_CREATED="$AL/settings.created"
RC_STATE="$AL/rc.state"
MARK="account-local/bin/statusline"
SHIM_TAG="ai-harness account-local claude shim"
RC_BEGIN="# >>> ai-harness account-local >>>"
RC_END="# <<< ai-harness account-local <<<"
# 다른 상태 표시줄 래퍼(#810 runner-statusline, handsfree)의 원본 파일 — 사슬에서 서로 원본을 덮지 않게 본다.
WRAP_DATA="${HM_DATA_DIR:-$DATA}"
R_MARK="runner-statusline/bin/statusline"
R_ORIG="$WRAP_DATA/runner-statusline/statusline.orig"
HF_MARKS=("handsfree/bin/statusline" "handsfree/scripts/statusline")
HF_ORIG="$WRAP_DATA/handsfree/statusline.orig"
SETTINGS="${HARNESS_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}"

usage() {
  cat >&2 <<'EOF'
usage: account-local.sh <install|uninstall|status|refresh>
  install    claude 실행 연결(PATH shim)과 상태 표시줄 사용량 기록기를 설치한다
  uninstall  설치 전 상태로 되돌린다(계정 폴더는 지우지 않는다)
  status     설치 상태를 보인다
  refresh    설치된 shim을 지금 플러그인 경로로 다시 쓴다
EOF
  exit 2
}

sq() { # 문자열 → sh 작은따옴표 인용
  local q="'" b="\\"
  printf "'%s'" "${1//$q/$q$b$q$q}"
}

rc_file() {
  if [[ -n "${HM_ACCOUNT_LOCAL_RC:-}" ]]; then printf '%s' "$HM_ACCOUNT_LOCAL_RC"; return; fi
  case "${SHELL##*/}" in
    zsh) printf '%s/.zshrc' "${ZDOTDIR:-$HOME}" ;;
    bash) printf '%s/.bashrc' "$HOME" ;;
    *) printf '%s/.profile' "$HOME" ;;
  esac
}

# shellcheck disable=SC2016  # $PATH는 rc를 읽는 셸이 펼친다
rc_block() { printf '%s\nexport PATH=%s":$PATH"\n%s\n' "$RC_BEGIN" "$(sq "$BIN")" "$RC_END"; }

# ---- PATH shim ----
write_claude_shim() {
  local tmp
  mkdir -p "$BIN"
  # 프로세스마다 다른 임시 파일 — 세션 여러 개가 동시에 refresh해도 서로의 임시 파일을 옮겨 가지 않는다(#1240)
  tmp="$(mktemp "$BIN/.claude.XXXXXX")" || return 1
  if ! {
    printf '#!/bin/sh\n# %s (#780) — 지우기: bash %s uninstall\n' "$SHIM_TAG" "$(sq "$SELF")"
    printf 'AL=%s\nPIN=%s\n' "$(sq "$AL")" "$(sq "$DATA/account-pin/bin/claude")"
    cat <<'SH'
if [ -f "$PIN" ] && [ -x "$PIN" ]; then exec "$PIN" "$@"; fi
self_dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)
bin_dir=$(cd "$AL/bin" 2>/dev/null && pwd -P)
pin_dir=$(cd "$(dirname "$PIN")" 2>/dev/null && pwd -P)
real=""
oldifs=$IFS; IFS=:; set -f
for d in $PATH; do
  [ -n "$d" ] || d=.
  pd=$(cd "$d" 2>/dev/null && pwd -P) || continue
  [ "$pd" = "$self_dir" ] && continue
  [ "$pd" = "$bin_dir" ] && continue
  [ -n "$pin_dir" ] && [ "$pd" = "$pin_dir" ] && continue
  c="$pd/claude"
  [ -f "$c" ] && [ -x "$c" ] || continue
  if [ -L "$c" ]; then
    t=$(readlink "$c")
    case "$t" in /*) ;; *) t="$pd/$t" ;; esac
    td=$(cd "$(dirname "$t")" 2>/dev/null && pwd -P)
    [ "$td" = "$self_dir" ] && continue
    [ "$td" = "$bin_dir" ] && continue
    [ -n "$pin_dir" ] && [ "$td" = "$pin_dir" ] && continue
  fi
  real=$c; break
done
IFS=$oldifs; set +f
if [ -z "$real" ]; then
  echo "claude: 실제 claude 실행 파일을 PATH에서 찾지 못했습니다 (ai-harness account-local shim)" >&2
  exit 127
fi
if [ -z "${CLAUDE_CONFIG_DIR:-}" ] && [ -z "${ORCA_TERMINAL_HANDLE:-}" ] && [ -f "$AL/current.json" ]; then
  id=$(sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([a-z0-9._-]*\)".*/\1/p' "$AL/current.json" | head -n 1)
  if [ -n "$id" ] && [ -d "$AL/homes/$id" ]; then
    CLAUDE_CONFIG_DIR="$AL/homes/$id"
    HM_ACCOUNT_LOCAL_INJECTED=$CLAUDE_CONFIG_DIR
    export CLAUDE_CONFIG_DIR HM_ACCOUNT_LOCAL_INJECTED
  fi
fi
exec "$real" "$@"
SH
  } >"$tmp" || ! chmod 755 "$tmp" || ! mv -f "$tmp" "$CLAUDE_SHIM"; then
    rm -f "$tmp"
    return 1
  fi
}

# ---- rc 블록 ----
rc_has_block() { [[ -f "$1" ]] && grep -qxF "$RC_BEGIN" "$1"; }

rc_install() {
  local rc sep=0 created=0
  rc="$(rc_file)"
  if rc_has_block "$rc"; then
    printf 'PATH 설정 이미 있음: %s\n' "$rc"
    return 0
  fi
  if [[ ! -e "$rc" ]]; then
    created=1
    mkdir -p "$(dirname "$rc")"
  elif [[ -s "$rc" && "$(tail -c 1 "$rc" | od -An -c | tr -d ' ')" != '\n' ]]; then
    sep=1
  fi
  local nl=""
  [[ "$sep" == 0 ]] || nl=$'\n'
  # 단순 명령으로 쓴다 — bash 3.2는 { … } >>rc 리다이렉션이 실패해도(읽기 전용 rc·링크) 0을 돌려준다
  if ! printf '%s%s\n' "$nl" "$(rc_block)" 2>/dev/null >>"$rc"; then
    printf '오류: 셸 설정 파일에 PATH 설정을 쓰지 못했습니다(쓰기 권한 확인): %s\n' "$rc" >&2
    return 1
  fi
  printf '%s\n%s\n%s\n' "$rc" "$sep" "$created" >"$RC_STATE"
  printf 'PATH 설정 추가: %s (새 터미널부터 적용)\n' "$rc"
}

rc_uninstall() {
  local rc sep=0 created=0
  rc="$(rc_file)"
  if [[ -f "$RC_STATE" ]]; then
    rc="$(sed -n 1p "$RC_STATE")"
    sep="$(sed -n 2p "$RC_STATE")"
    created="$(sed -n 3p "$RC_STATE")"
  fi
  if rc_has_block "$rc"; then
    python3 -I - "$rc" "$sep" "$created" "$(rc_block)" <<'PY'
import os, re, sys
path, sep, created, block = sys.argv[1], sys.argv[2] == "1", sys.argv[3] == "1", (sys.argv[4] + "\n").encode()
with open(path, "rb") as f:
    data = f.read()
exact = (b"\n" if sep else b"") + block
if data.endswith(exact):
    data = data[: len(data) - len(exact)]
else:
    data = re.sub(rb"(?m)^# >>> ai-harness account-local >>>\n(?:.*\n)*?# <<< ai-harness account-local <<<\n?", b"", data, count=1)
if created and not data:
    os.unlink(path)
else:
    with open(path, "r+b") as f:  # 제자리에 쓴다 — rc가 dotfiles 저장소로 가는 링크여도 링크를 지키고 권한도 그대로다
        f.write(data)
        f.truncate()
PY
    printf 'PATH 설정 지움: %s\n' "$rc"
  fi
  rm -f "$RC_STATE"
}

# ---- 상태 표시줄 기록기 ----
write_statusline_shim() {
  local tmp
  mkdir -p "$BIN"
  tmp="$(mktemp "$BIN/.statusline.XXXXXX")" || return 1
  if ! {
    printf '#!/bin/sh\n# ai-harness account-local statusline recorder (#780)\n'
    printf 'if [ -f %s ]; then exec bash %s record; fi\n' "$(sq "$SELF")" "$(sq "$SELF")"
    # 설치본이 없으면(플러그인 업데이트 직후) 보관한 원래 명령을 바로 실행해 원래 줄을 지킨다.
    # shellcheck disable=SC2016  # $(cat ...)는 여기서가 아니라 shim이 실행될 때 펼친다
    printf 'if [ -s %s ]; then exec sh -c "$(cat %s)"; fi\n' "$(sq "$ORIG")" "$(sq "$ORIG")"
    printf 'cat >/dev/null\n'
  } >"$tmp" || ! chmod 755 "$tmp" || ! mv -f "$tmp" "$SHIM"; then
    rm -f "$tmp"
    return 1
  fi
}

is_hf() {
  local m
  for m in "${HF_MARKS[@]}"; do [[ "$1" != *"$m"* ]] || return 0; done
  return 1
}
holds_me() { [[ -f "$1" && "$(<"$1")" == "$SHIM" ]]; } # 래퍼 원본 파일이 우리 shim을 가리키면 0

read_settings() {
  if [[ ! -e "$SETTINGS" ]]; then printf '{}'; return 0; fi
  jq -e 'if type == "object" then . else error("not an object") end' "$SETTINGS" 2>/dev/null \
    || { printf 'settings가 JSON 객체가 아니어서 건드리지 않았습니다: %s\n' "$SETTINGS" >&2; return 1; }
}

write_settings() {
  mkdir -p "$(dirname "$SETTINGS")"
  printf '%s\n' "$1" >"$SETTINGS.account-local.tmp"
  mv "$SETTINGS.account-local.tmp" "$SETTINGS"
}

replace_file() { # path content — 원자적으로 바꾼다
  printf '%s' "$2" >"$1.account-local.tmp"
  mv "$1.account-local.tmp" "$1"
}

statusline_install() {
  local json current
  json="$(read_settings)" || return 1
  current="$(jq -r '.statusLine.command // ""' <<<"$json")"
  rm -f "$DISABLED"
  if [[ "$current" == *"$MARK"* ]] || { [[ "$current" == *"$R_MARK"* ]] && holds_me "$R_ORIG"; } || { is_hf "$current" && holds_me "$HF_ORIG"; }; then
    write_statusline_shim
    printf '상태 표시줄 기록기 이미 설치됨\n'
    return 0
  fi
  [[ -e "$SETTINGS" ]] || : >"$SETTINGS_CREATED"
  printf '%s' "$current" >"$ORIG"
  write_statusline_shim
  if [[ -n "$current" ]]; then
    json="$(jq --arg c "$SHIM" '.statusLine.command = $c' <<<"$json")"
  else
    json="$(jq --arg c "$SHIM" '.statusLine = ((.statusLine // {}) + {type:"command", command:$c})' <<<"$json")"
  fi
  write_settings "$json"
  printf '상태 표시줄 기록기 설치: %s\n' "$SETTINGS"
}

statusline_uninstall() {
  local json current orig=""
  if [[ ! -f "$ORIG" && ! -f "$SHIM" ]]; then return 0; fi
  json="$(read_settings)" || return 1
  current="$(jq -r '.statusLine.command // ""' <<<"$json")"
  [[ ! -f "$ORIG" ]] || orig="$(<"$ORIG")"
  if [[ "$current" == *"$MARK"* ]]; then
    if [[ -n "$orig" ]]; then
      json="$(jq --arg c "$orig" '.statusLine.command = $c' <<<"$json")"
    else
      json="$(jq 'del(.statusLine)' <<<"$json")"
    fi
    if [[ -f "$SETTINGS_CREATED" && "$(jq -c . <<<"$json")" == "{}" ]]; then rm -f "$SETTINGS"; else write_settings "$json"; fi
  elif [[ "$current" == *"$R_MARK"* ]] && holds_me "$R_ORIG"; then
    replace_file "$R_ORIG" "$orig"   # runner 요약 아래에서만 빠진다
  elif is_hf "$current" && holds_me "$HF_ORIG"; then
    replace_file "$HF_ORIG" "$orig"  # handsfree 아래에서만 빠진다
  else
    : >"$DISABLED"
    printf '경고: 상태 표시줄이 다른 값(%s)으로 바뀌어 settings는 그대로 두었습니다. 기록기는 기록 없이 원래 명령만 넘기는 통과 모드로 남깁니다. 그 값을 정리한 뒤 다시 uninstall 하세요\n' "${current:-없음}" >&2
    return 0
  fi
  rm -f "$ORIG" "$SHIM" "$DISABLED" "$SETTINGS_CREATED"
  printf '상태 표시줄 기록기 제거 — 원래 상태 표시줄로 돌아감\n'
}

record_usage() { # 상태 표시줄 JSON 파일 → CLAUDE_CONFIG_DIR가 등록된 계정 폴더면 그 계정의 rate_limits만 기록
  local home id f
  [[ ! -f "$DISABLED" && -n "${CLAUDE_CONFIG_DIR:-}" ]] || return 0
  home="$(cd "$CLAUDE_CONFIG_DIR" 2>/dev/null && pwd -P)" || return 0
  id="${home##*/}"
  [[ "$home" == "$(cd "$AL/homes" 2>/dev/null && pwd -P)/$id" ]] || return 0
  jq -e --arg id "$id" '(.accounts // [])[]? | select(.id == $id)' "$AL/accounts.json" >/dev/null 2>&1 || return 0
  f="$AL/usage/$id.json"
  mkdir -p "$AL/usage" || return 0
  if jq -c --argjson at "$(date +%s)" '
      (.rate_limits // {}) as $r
      | [("five_hour", "seven_day") as $w | select(($r[$w] | type) == "object")
         | {key: $w, value: ($r[$w] | {used_percentage, resets_at})}] as $wins
      | if ($wins | length) > 0 then {at: $at} + ($wins | from_entries) else empty end' "$1" >"$f.tmp" && [[ -s "$f.tmp" ]]; then
    mv "$f.tmp" "$f"
  else
    rm -f "$f.tmp"
  fi
}

cmd_record() {
  local tmp cmd="" rc=0
  [[ ! -f "$ORIG" ]] || cmd="$(<"$ORIG")"
  [[ "$cmd" != *"$MARK"* ]] || cmd=""
  if ! tmp="$(mktemp "${TMPDIR:-/tmp}/ai-harness-statusline.XXXXXX" 2>/dev/null)"; then
    if [[ -n "$cmd" ]]; then exec sh -c "$cmd"; fi
    cat >/dev/null
    return 0
  fi
  cat >"$tmp"
  record_usage "$tmp" 2>/dev/null || true
  if [[ -n "$cmd" ]]; then
    sh -c "$cmd" <"$tmp" || rc=$?
  fi
  rm -f "$tmp"
  return "$rc"
}

claude_check() { # 설치 뒤 새 셸의 claude가 우리 shim인지 — 아니면 경고만(사용자 shim·함수·alias는 건드리지 않는다)
  local sh="${HM_ACCOUNT_LOCAL_SHELL:-${SHELL:-}}" out
  [[ -n "$sh" ]] || return 0
  out="$("$sh" -ic 'type claude' </dev/null 2>/dev/null || true)"
  case "$out" in
    *"$CLAUDE_SHIM"*) return 0 ;;
  esac
  printf '경고: 새 셸에서 claude가 이 연결이 아닌 다른 것으로 풀립니다(%s). 다른 claude shim·셸 함수·alias가 앞서 있으면 계정 선택이 반영되지 않습니다. 그 설정은 건드리지 않았습니다\n' \
    "$(printf '%s' "${out:-찾지 못함}" | head -n 1)" >&2
}

cmd_install() {
  if ! command -v jq >/dev/null 2>&1; then echo "jq가 필요합니다" >&2; exit 1; fi
  mkdir -p "$AL"
  write_claude_shim
  printf 'claude 실행 연결 설치: %s\n' "$CLAUDE_SHIM"
  if ! rc_install; then
    rm -f "$CLAUDE_SHIM"
    rmdir "$BIN" 2>/dev/null || true
    printf '설치를 되돌렸습니다: claude 실행 연결을 지웠습니다\n' >&2
    exit 1
  fi
  statusline_install || true
  claude_check
  printf '다음: 보드 하네스 설정 > 개인에서 계정을 등록하거나 python3 %s register <이름>\n' "$(sq "$ROOT/scripts/board/account_local.py")"
}

cmd_uninstall() {
  rc_uninstall
  statusline_uninstall || true
  rm -f "$CLAUDE_SHIM"
  printf 'claude 실행 연결 제거. 계정 폴더는 그대로 둡니다: %s\n' "$AL/homes"
}

cmd_status() {
  local rc
  rc="$(rc_file)"
  [[ ! -f "$RC_STATE" ]] || rc="$(sed -n 1p "$RC_STATE")"
  if [[ -f "$CLAUDE_SHIM" ]]; then printf 'claude 실행 연결: 설치됨 (%s)\n' "$CLAUDE_SHIM"; else printf 'claude 실행 연결: 없음\n'; fi
  if rc_has_block "$rc"; then printf 'PATH 설정: 있음 (%s)\n' "$rc"; else printf 'PATH 설정: 없음 (%s)\n' "$rc"; fi
  if [[ -f "$DISABLED" ]]; then printf '상태 표시줄 기록기: 통과 모드(기록 안 함)\n'
  elif [[ -f "$SHIM" ]]; then printf '상태 표시줄 기록기: 설치됨\n'
  else printf '상태 표시줄 기록기: 없음\n'; fi
  [[ ! -f "$CLAUDE_SHIM" ]] || claude_check
}

case "${1:-}" in
  install) cmd_install ;;
  uninstall) cmd_uninstall ;;
  status) cmd_status ;;
  refresh)
    [[ ! -f "$SHIM" ]] || write_statusline_shim
    [[ ! -f "$CLAUDE_SHIM" ]] || write_claude_shim
    ;;
  record) cmd_record ;;
  *) usage ;;
esac
