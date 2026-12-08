#!/usr/bin/env bash
# 조율 세션의 Claude Code 상태 표시줄 앞에 러너 요약(workflow-driver.sh ps --line)을 붙인다(#810). 기본은 꺼짐이다.
#   on      지금 statusLine.command를 보관하고 고정 경로 shim으로 바꾼다. 이미 켜져 있으면 shim만 다시 쓴다.
#           refreshInterval이 없으면 30초를 넣는다 — 상태 표시줄은 대화 이벤트 때만 다시 그려져 러너를 기다리는 동안 멈춰 보인다.
#   off     자기 shim이면 보관한 명령으로 되돌린다. handsfree shim이나 계정 사용량 기록기(account-local, #780) 아래에
#           끼어 있으면 그 래퍼의 원본에서만 빠진다.
#           정체를 모르는 래퍼 위에서는 settings를 건드리지 않고 shim을 요약 없는 통과 모드로 둔다.
#   status  켜짐·꺼짐·통과 모드를 한 줄로 낸다.
#   render  shim이 부르는 진입점: "요약 | 원래 출력"(하나가 비면 남은 하나만).
#   refresh shim이 있을 때만 지금 설치 경로로 다시 쓴다(session-start가 부른다 — 플러그인 업데이트로 경로가 바뀐다).
# settings.json에 플러그인 설치 경로 대신 고정 경로 shim을 넣는 이유는 handsfree와 같다: 업데이트해도 settings를 고칠 필요가 없다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/runner-statusline.sh"
DATA="${HM_DATA_DIR:-${HARNESS_METRICS_DIR:-$HOME/.ai-harness}}"
DIR="$DATA/runner-statusline"
SHIM="$DIR/bin/statusline"
ORIG="$DIR/statusline.orig"
DISABLED="$DIR/disabled"
REFRESH_ADDED="$DIR/refresh-added"
MARK="runner-statusline/bin/statusline"
HF_ORIG="$DATA/handsfree/statusline.orig"
HF_MARKS=("handsfree/bin/statusline" "handsfree/scripts/statusline")
AL_MARK="account-local/bin/statusline"
AL_ORIG="$DATA/account-local/statusline.orig"
SETTINGS="${HARNESS_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}"
REFRESH_SECONDS=30

usage() {
  cat >&2 <<'EOF'
usage: runner-statusline.sh <on|off|status|render|refresh>
  on       상태 표시줄 앞에 러너 요약을 붙인다(원래 명령은 보관)
  off      원래 상태 표시줄로 되돌린다
  status   켜짐·꺼짐·통과 모드를 보인다
EOF
  exit 2
}

sq() { # 문자열 → sh 작은따옴표 인용
  local q="'" b="\\"
  printf "'%s'" "${1//$q/$q$b$q$q}"
}

write_shim() {
  mkdir -p "$DIR/bin"
  # 설치본 래퍼가 없으면(플러그인 업데이트 직후) 보관한 원래 명령을 직접 실행해 원래 줄을 지킨다.
  {
    printf '#!/bin/sh\n# ai-harness runner-statusline shim (#810)\n'
    printf 'if [ -f %s ]; then exec bash %s render; fi\n' "$(sq "$SELF")" "$(sq "$SELF")"
    # shellcheck disable=SC2016  # $(cat ...)는 여기서가 아니라 shim이 실행될 때 펼친다
    printf 'if [ -s %s ]; then exec sh -c "$(cat %s)" 2>/dev/null; fi\n' "$(sq "$ORIG")" "$(sq "$ORIG")"
    printf 'cat >/dev/null\n'
  } >"$SHIM.tmp"
  chmod 755 "$SHIM.tmp"
  mv "$SHIM.tmp" "$SHIM"
}

is_hf() { # command → handsfree shim이면 0
  local m
  for m in "${HF_MARKS[@]}"; do [[ "$1" != *"$m"* ]] || return 0; done
  return 1
}

hf_orig_is_mine() { [[ -f "$HF_ORIG" && "$(<"$HF_ORIG")" == "$SHIM" ]]; }

al_holds_me() { [[ "$1" == *"$AL_MARK"* && -f "$AL_ORIG" && "$(<"$AL_ORIG")" == "$SHIM" ]]; } # 계정 사용량 기록기 아래에 있으면 0

read_settings() { # → settings JSON(파일이 없으면 {}). JSON 객체가 아니면 실패
  if [[ ! -e "$SETTINGS" ]]; then printf '{}'; return 0; fi
  jq -e 'if type == "object" then . else error("not an object") end' "$SETTINGS" 2>/dev/null \
    || { printf 'settings is not a JSON object, left unchanged: %s\n' "$SETTINGS" >&2; return 1; }
}

write_settings() { # json → tmp에 쓰고 mv
  mkdir -p "$(dirname "$SETTINGS")"
  printf '%s\n' "$1" >"$SETTINGS.runner-statusline.tmp"
  mv "$SETTINGS.runner-statusline.tmp" "$SETTINGS"
}

cmd_on() {
  local json current
  json="$(read_settings)"
  current="$(jq -r '.statusLine.command // ""' <<<"$json")"
  rm -f "$DISABLED"
  if [[ "$current" == *"$MARK"* ]] || { is_hf "$current" && hf_orig_is_mine; } || al_holds_me "$current"; then
    write_shim
    printf '러너 요약 상태 표시줄 이미 켜짐\n'
    return 0
  fi
  mkdir -p "$DIR"
  printf '%s' "$current" >"$ORIG"
  write_shim
  if [[ "$(jq -r '.statusLine.refreshInterval // "" | tostring' <<<"$json")" == "" ]]; then
    : >"$REFRESH_ADDED"
    json="$(jq --arg c "$SHIM" --argjson r "$REFRESH_SECONDS" '.statusLine = ((.statusLine // {}) + {type:"command", command:$c, refreshInterval:$r})' <<<"$json")"
  else
    rm -f "$REFRESH_ADDED"
    json="$(jq --arg c "$SHIM" '.statusLine = ((.statusLine // {}) + {type:"command", command:$c})' <<<"$json")"
  fi
  write_settings "$json"
  printf '러너 요약 상태 표시줄 켬 (끄기: bash %s off)\n' "$SELF"
}

drop_refresh() { # json → 자기가 넣은 refreshInterval(값이 그대로일 때)만 뺀다
  if [[ -f "$REFRESH_ADDED" ]]; then
    jq --argjson r "$REFRESH_SECONDS" 'if .statusLine.refreshInterval == $r then del(.statusLine.refreshInterval) else . end' <<<"$1"
  else
    printf '%s' "$1"
  fi
}

forget() { rm -f "$ORIG" "$SHIM" "$DISABLED" "$REFRESH_ADDED"; }

cmd_off() {
  local json current orig=""
  if [[ ! -f "$ORIG" && ! -f "$SHIM" ]]; then
    printf '러너 요약 상태 표시줄 이미 꺼짐\n'
    return 0
  fi
  json="$(read_settings)"
  current="$(jq -r '.statusLine.command // ""' <<<"$json")"
  [[ ! -f "$ORIG" ]] || orig="$(<"$ORIG")"
  if [[ "$current" == *"$MARK"* ]]; then
    json="$(drop_refresh "$json")"
    if [[ -n "$orig" ]]; then
      json="$(jq --arg c "$orig" '.statusLine.command = $c' <<<"$json")"
    else
      json="$(jq 'del(.statusLine)' <<<"$json")"
    fi
    write_settings "$json"
  elif is_hf "$current" && hf_orig_is_mine; then
    # handsfree가 자기 shim을 원본으로 보관하고 있다: 그 원본을 자기 원본으로 바꿔 사슬에서 빠진다.
    printf '%s' "$orig" >"$HF_ORIG.runner-statusline.tmp"
    mv "$HF_ORIG.runner-statusline.tmp" "$HF_ORIG"
    write_settings "$(drop_refresh "$json")"
  elif al_holds_me "$current"; then
    # 계정 사용량 기록기가 자기 shim을 원본으로 보관하고 있다: 같은 방식으로 그 원본에서만 빠진다.
    printf '%s' "$orig" >"$AL_ORIG.runner-statusline.tmp"
    mv "$AL_ORIG.runner-statusline.tmp" "$AL_ORIG"
    write_settings "$(drop_refresh "$json")"
  else
    : >"$DISABLED"
    printf '상태 표시줄이 다른 래퍼(%s)를 가리켜 settings는 그대로 두고 러너 요약만 껐습니다(통과 모드). 그 래퍼를 먼저 해제한 뒤 다시 off 하세요\n' "$current"
    return 0
  fi
  forget
  printf '러너 요약 상태 표시줄 끔 — 원래 상태 표시줄로 돌아감\n'
}

cmd_status() {
  if [[ -f "$DISABLED" ]]; then printf '러너 요약 상태 표시줄: 통과 모드(요약 없이 원래 줄만)\n'
  elif [[ -f "$ORIG" || -f "$SHIM" ]]; then printf '러너 요약 상태 표시줄: 켜짐\n'
  else printf '러너 요약 상태 표시줄: 꺼짐\n'; fi
}

cmd_render() {
  local input base="" summary="" cmd=""
  input="$(cat)"
  [[ ! -f "$ORIG" ]] || cmd="$(<"$ORIG")"
  if [[ -n "$cmd" && "$cmd" != *"$MARK"* ]]; then
    base="$(printf '%s' "$input" | sh -c "$cmd" 2>/dev/null || true)"
  fi
  if [[ ! -f "$DISABLED" ]]; then
    summary="$(bash "$ROOT/templates/workflow-driver/workflow-driver.sh" ps --line 2>/dev/null || true)"
  fi
  if [[ -n "$summary" && -n "$base" ]]; then printf '%s | %s\n' "$summary" "$base"
  else printf '%s%s\n' "$summary" "$base"; fi
}

case "${1:-}" in
  on) cmd_on ;;
  off) cmd_off ;;
  status) cmd_status ;;
  render) cmd_render ;;
  refresh) [[ ! -f "$SHIM" ]] || write_shim ;;
  *) usage ;;
esac
