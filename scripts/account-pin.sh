#!/usr/bin/env bash
# 폴더별 Claude 계정 고정(#913)의 설치·제거. 규칙 저장과 캐시는 board/account_pin.py(보드 하네스 설정 > 개인)가 한다.
#   install    PATH shim($DATA/account-pin/bin/claude)을 쓰고 셸 rc에 표식 블록을 덧붙여 그 폴더를 PATH 앞에 둔다.
#              규칙 설정을 켬(enabled=true)으로 두고 캐시(account-pin/homes.tsv)를 다시 쓴다.
#   uninstall  rc 블록만 정확히 지우고 shim·캐시(homes.tsv·groups.tsv·fallback.tsv·blocked.tsv·outside.json)를 지운다. 규칙 목록은 꺼짐(enabled=false)으로 남겨 다시 켤 때 쓴다.
#   status     shim·rc 블록 설치 여부와 경고.
#   refresh    설치된 shim만 지금 설치 경로로 다시 쓴다(session-start가 부른다).
# shim 규칙(실행마다 외부 CLI는 git만, 캐시에 규칙이 있을 때만 부른다. 나머지는 파일 읽기와 셸 내장 명령이다. 묶음 규칙도 캐시만 읽고 다시 풀지 않는다):
#   1. CLAUDE_CONFIG_DIR가 비어 있지 않고 ORCA_CLAUDE_INJECTED_CONFIG_DIR·HM_ACCOUNT_LOCAL_INJECTED(account-local shim이 넣은 값)와
#      모두 다르면 사용자가 직접 준 값이다 — 그대로 실행한다. 단, 걸린 규칙이 묶음 규칙(groups.tsv)이고 그 값이 구성원 폴더가 아니면
#      캐시의 계정 폴더로 바꾸고 stderr에 한 줄 남긴다(#1054). 묶음 규칙이 하나도 없으면 git을 부르지 않고 바로 실행한다.
#      ORCA_CLAUDE_INJECTED_CONFIG_DIR와 같은 값(Orca가 넣은 값)은 걸린 규칙이 묶음 규칙이고 그 폴더가 있고 쓸 수 있으며 구성원이면
#      그대로 실행한다(#1280 — 직접 전환 직후 낡은 캐시로 덮지 않게). 구성원이 아니면 캐시 계정 + 같은 안내 한 줄, 폴더가 없거나 쓸 수
#      없으면 안내 없이 캐시 계정이다. 구성원 비교는 아래 HM_ACCOUNT_PIN_CASEFOLD를 따른다.
#   2. 지금 폴더(pwd -P)와, git 저장소 안이면 원본 저장소 기준 경로(git-common-dir의 부모 + show-prefix)와, HM_ACCOUNT_PIN_PATH
#      (무인 clone이 넘기는 원본 저장소 경로)가 캐시(homes.tsv·blocked.tsv)의 규칙 폴더 p와 같거나 p/ 아래면 걸린다. 가장 긴 p가 이긴다.
#      비교는 HM_ACCOUNT_PIN_CASEFOLD(기본: 설치 때 macOS면 1)가 1이면 ASCII 대소문자를 접어서 한다(LC_ALL=C tr, 캐시에 규칙이 있을 때만).
#      이긴 규칙이 homes.tsv에 있고 그 계정 폴더가 있으면 CLAUDE_CONFIG_DIR로 넣는다. 그 규칙이 fallback.tsv에 있으면(묶음에서 사용량 기준으로
#      고를 계정이 없어 대체 계정) stderr에 경고한다. 이긴 규칙이 blocked.tsv에 있거나(계정을 찾지 못함·다시 로그인 필요) 계정 폴더가
#      사라졌으면 활성 계정으로 실행하지 않고 이유와 해결 방법을 stderr에 낸 뒤 1로 끝난다(#1236).
#   3. 안 걸리면 지금과 같다: 주입값은 그대로, account-local shim이 설치돼 있으면 그 current.json 규칙, 그 밖에는 손대지 않는다.
# 실제 claude는 PATH에서 pin·account-local shim 폴더(와 그 폴더를 가리키는 링크)를 건너뛰어 찾는다.
# 테스트 이음매: HM_ACCOUNT_PIN_RC(rc 파일), HM_ACCOUNT_PIN_SHELL(`type claude`를 확인할 셸, 기본 $SHELL), HARNESS_METRICS_DIR(데이터 폴더),
#   HM_ACCOUNT_PIN_CASEFOLD(1·0, shim 실행 때 경로 대소문자 접기).
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/account-pin.sh"
PY="$ROOT/scripts/board/account_pin.py"
DATA="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}"
AP="$DATA/account-pin"
AL="$DATA/account-local"
BIN="$AP/bin"
CLAUDE_SHIM="$BIN/claude"
RC_STATE="$AP/rc.state"
SHIM_TAG="ai-harness account-pin claude shim"
RC_BEGIN="# >>> ai-harness account-pin >>>"
RC_END="# <<< ai-harness account-pin <<<"

usage() {
  cat >&2 <<'EOF'
usage: account-pin.sh <install|uninstall|status|refresh>
  install    폴더별 계정 고정 shim과 PATH 설정을 설치하고 켠다
  uninstall  shim·PATH 설정·캐시를 지우고 끈다(규칙 목록은 남긴다)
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
  if [[ -n "${HM_ACCOUNT_PIN_RC:-}" ]]; then printf '%s' "$HM_ACCOUNT_PIN_RC"; return; fi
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
  local fold=0 tmp
  [[ "$(uname -s 2>/dev/null)" != Darwin ]] || fold=1
  mkdir -p "$BIN"
  # 프로세스마다 다른 임시 파일 — 세션 여러 개가 동시에 refresh해도 서로의 임시 파일을 옮겨 가지 않는다(#1240)
  tmp="$(mktemp "$BIN/.claude.XXXXXX")" || return 1
  if ! {
    printf '#!/bin/sh\n# %s (#913) — 지우기: bash %s uninstall\n' "$SHIM_TAG" "$(sq "$SELF")"
    printf 'AP=%s\nAL=%s\nFOLD=%s\n' "$(sq "$AP")" "$(sq "$AL")" "$fold"
    cat <<'SH'
case "$0" in */*) self_dir=${0%/*} ;; *) self_dir=. ;; esac
self_dir=$(cd "$self_dir" 2>/dev/null && pwd -P)
pin_dir=$(cd "$AP/bin" 2>/dev/null && pwd -P)
al_dir=$(cd "$AL/bin" 2>/dev/null && pwd -P)
skip() { [ -n "$1" ] && { [ "$1" = "$self_dir" ] || [ "$1" = "$pin_dir" ] || [ "$1" = "$al_dir" ]; }; }
real=""
oldifs=$IFS; IFS=:; set -f
for d in $PATH; do
  [ -n "$d" ] || d=.
  pd=$(cd "$d" 2>/dev/null && pwd -P) || continue
  skip "$pd" && continue
  c="$pd/claude"
  [ -f "$c" ] && [ -x "$c" ] || continue
  if [ -L "$c" ]; then
    t=$(readlink "$c")
    case "$t" in /*) ;; *) t="$pd/$t" ;; esac
    td=$(cd "${t%/*}" 2>/dev/null && pwd -P)
    skip "$td" && continue
  fi
  real=$c; break
done
IFS=$oldifs; set +f
if [ -z "$real" ]; then
  echo "claude: 실제 claude 실행 파일을 PATH에서 찾지 못했습니다 (ai-harness account-pin shim)" >&2
  exit 127
fi
cfg=${CLAUDE_CONFIG_DIR:-}
explicit=""; orca=""
[ -z "$cfg" ] || [ "$cfg" != "${ORCA_CLAUDE_INJECTED_CONFIG_DIR:-}" ] || orca=1
if [ -n "$cfg" ] && [ "$cfg" != "${ORCA_CLAUDE_INJECTED_CONFIG_DIR:-}" ] && [ "$cfg" != "${HM_ACCOUNT_LOCAL_INJECTED:-}" ]; then
  explicit=1
  [ -s "$AP/groups.tsv" ] || exec "$real" "$@"
fi
if [ -s "$AP/homes.tsv" ] || [ -s "$AP/blocked.tsv" ]; then
  c1=$(pwd -P)
  c2=""
  if command -v git >/dev/null 2>&1 && g=$(git rev-parse --git-common-dir --show-prefix 2>/dev/null); then
    nl='
'
    common=${g%%"$nl"*}
    prefix=""
    case "$g" in *"$nl"*) prefix=${g#*"$nl"} ;; esac
    top=$(cd "$common/.." 2>/dev/null && pwd -P) && c2="$top/$prefix" && c2=${c2%/}
  fi
  c3=""
  [ -z "${HM_ACCOUNT_PIN_PATH:-}" ] || c3=$(cd "$HM_ACCOUNT_PIN_PATH" 2>/dev/null && pwd -P) || c3=""
  fold=${HM_ACCOUNT_PIN_CASEFOLD:-$FOLD}
  if [ "$fold" = 1 ]; then
    trc=$(command -v tr 2>/dev/null) || trc=/usr/bin/tr
    [ -x "$trc" ] || fold=0
  fi
  if [ "$fold" = 1 ]; then
    c1=$(printf '%s' "$c1" | LC_ALL=C "$trc" 'A-Z' 'a-z')
    [ -z "$c2" ] || c2=$(printf '%s' "$c2" | LC_ALL=C "$trc" 'A-Z' 'a-z')
    [ -z "$c3" ] || c3=$(printf '%s' "$c3" | LC_ALL=C "$trc" 'A-Z' 'a-z')
  fi
  tab=$(printf '\t')
  best=""; bfile=""; bline=0
  scan_rules() { # 캐시 파일(표준 입력은 비교용 줄) → 가장 긴 매치를 best·bfile·bline에 남긴다
    n=0
    while IFS=$tab read -r p h; do
      n=$((n + 1))
      [ -n "$p" ] && [ -n "$h" ] || continue
      hit=""
      for c in "$c1" "$c2" "$c3"; do
        [ -n "$c" ] || continue
        case "$c" in "$p"|"$p"/*) hit=1 ;; esac
      done
      [ -n "$hit" ] && [ "${#p}" -gt "${#best}" ] || continue
      best=$p; bfile=$1; bline=$n
    done
  }
  for f in "$AP/homes.tsv" "$AP/blocked.tsv"; do
    [ -s "$f" ] || continue
    if [ "$fold" = 1 ]; then
      folded=$(LC_ALL=C "$trc" 'A-Z' 'a-z' <"$f")
      scan_rules "$f" <<EOF
$folded
EOF
    else
      scan_rules "$f" <"$f"
    fi
  done
  home=""; state=""
  if [ -n "$bfile" ]; then
    n=0
    while IFS=$tab read -r p h; do
      n=$((n + 1))
      [ "$n" = "$bline" ] || continue
      best=$p
      if [ "$bfile" = "$AP/blocked.tsv" ]; then state=$h; else home=$h; fi
      break
    done <"$bfile"
  fi
  if [ -n "$bfile" ] && [ -z "$explicit" ] && { [ -n "$state" ] || [ ! -d "$home" ]; }; then
    case "$state" in
      missing) why="계정을 찾지 못함" ;;
      needs_sign_in) why="다시 로그인 필요" ;;
      "") why="계정 폴더 없음: $home" ;;
      *) why=$state ;;
    esac
    echo "claude: 이 폴더는 폴더별 계정 고정 규칙($best)에 걸렸지만 고정 계정을 쓸 수 없습니다($why). 그 계정에 다시 로그인하거나 보드 하네스 설정 > 개인 > 폴더별 계정 고정에서 규칙을 고치십시오 (ai-harness account-pin)" >&2
    exit 1
  fi
  if [ -n "$home" ] && [ -d "$home" ]; then
    grouped=""; member=""; given=""
    if [ -n "$explicit" ] || { [ -n "$orca" ] && [ -d "$cfg" ] && [ -w "$cfg" ]; }; then
      given=$(cd "$cfg" 2>/dev/null && pwd -P) || given=""
      [ -z "$given" ] || [ "$fold" != 1 ] || given=$(printf '%s' "$given" | LC_ALL=C "$trc" 'A-Z' 'a-z')
    fi
    if [ -s "$AP/groups.tsv" ]; then
      while IFS=$tab read -r p h; do
        [ "$p" = "$best" ] || continue
        grouped=1
        [ -n "$given" ] || continue
        [ "$fold" != 1 ] || h=$(printf '%s' "$h" | LC_ALL=C "$trc" 'A-Z' 'a-z')
        [ "$h" != "$given" ] || member=1
      done <"$AP/groups.tsv"
    fi
    if [ -n "$explicit" ]; then
      [ -n "$grouped" ] && [ -z "$member" ] || exec "$real" "$@"
    elif [ -n "$member" ]; then
      exec "$real" "$@"
    fi
    if [ -n "$explicit" ] || { [ -n "$grouped" ] && [ -n "$given" ]; }; then
      echo "claude: CLAUDE_CONFIG_DIR($cfg)가 이 폴더의 계정 묶음 밖이라 묶음 계정($home)으로 실행합니다 (ai-harness account-pin)" >&2
    fi
    if [ -n "$grouped" ] && [ -s "$AP/fallback.tsv" ]; then
      while IFS= read -r p; do
        [ "$p" != "$best" ] || echo "claude: 계정 묶음에서 사용량 기준으로 고를 계정이 없어 ${home}로 실행합니다 (ai-harness account-pin)" >&2
      done <"$AP/fallback.tsv"
    fi
    CLAUDE_CONFIG_DIR=$home
    export CLAUDE_CONFIG_DIR
    exec "$real" "$@"
  fi
fi
[ -z "$explicit" ] || exec "$real" "$@"
if [ -z "$cfg" ] && [ -z "${ORCA_TERMINAL_HANDLE:-}" ] && [ -f "$AL/bin/claude" ] && [ -f "$AL/current.json" ]; then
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
    mkdir -p "$(dirname "$rc")" 2>/dev/null || true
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
    data = re.sub(rb"(?m)^# >>> ai-harness account-pin >>>\n(?:.*\n)*?# <<< ai-harness account-pin <<<\n?", b"", data, count=1)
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

claude_check() { # 새 셸의 claude가 이 shim으로 풀리는지 — 아니면 경고만(사용자 함수·alias·다른 shim은 건드리지 않는다)
  local sh="${HM_ACCOUNT_PIN_SHELL:-${SHELL:-}}" out
  [[ -n "$sh" ]] || return 0
  out="$("$sh" -ic 'type claude' </dev/null 2>/dev/null || true)"
  case "$out" in
    *"$CLAUDE_SHIM"*) return 0 ;;
  esac
  printf '경고: 새 셸에서 claude가 폴더별 계정 고정이 아닌 다른 것으로 풀립니다(%s). 셸 함수·alias·다른 claude shim이 앞서 있으면 고정이 반영되지 않습니다. 그 설정은 건드리지 않았습니다\n' \
    "$(printf '%s' "${out:-찾지 못함}" | head -n 1)" >&2
}

set_enabled() { # 규칙 설정의 enabled를 바꾸고 캐시를 다시 쓴다. 실패해도 설치·제거는 이어 간다
  python3 -I "$PY" "$1" >/dev/null 2>&1 || printf '경고: 규칙 설정을 %s(으)로 바꾸지 못했습니다\n' "$1" >&2
}

cmd_install() {
  mkdir -p "$AP"
  write_claude_shim
  printf 'claude 폴더별 계정 고정 설치: %s\n' "$CLAUDE_SHIM"
  if ! rc_install; then
    rm -f "$CLAUDE_SHIM"
    rmdir "$BIN" 2>/dev/null || true
    printf '설치를 되돌렸습니다: claude 실행 연결을 지웠습니다\n' >&2
    exit 1
  fi
  set_enabled enable
  claude_check
}

cmd_uninstall() {
  rc_uninstall
  rm -f "$CLAUDE_SHIM" "$AP/homes.tsv" "$AP/groups.tsv" "$AP/fallback.tsv" "$AP/blocked.tsv" "$AP/outside.json"
  rmdir "$BIN" 2>/dev/null || true
  [[ ! -f "$DATA/account-pin.json" ]] || set_enabled disable
  printf 'claude 폴더별 계정 고정 제거. 규칙 목록은 그대로 둡니다: %s\n' "$DATA/account-pin.json"
}

cmd_status() {
  local rc
  rc="$(rc_file)"
  [[ ! -f "$RC_STATE" ]] || rc="$(sed -n 1p "$RC_STATE")"
  if [[ -f "$CLAUDE_SHIM" ]]; then printf 'claude 폴더별 계정 고정: 설치됨 (%s)\n' "$CLAUDE_SHIM"; else printf 'claude 폴더별 계정 고정: 없음\n'; fi
  if rc_has_block "$rc"; then printf 'PATH 설정: 있음 (%s)\n' "$rc"; else printf 'PATH 설정: 없음 (%s)\n' "$rc"; fi
  [[ ! -f "$CLAUDE_SHIM" ]] || claude_check
}

case "${1:-}" in
  install) cmd_install ;;
  uninstall) cmd_uninstall ;;
  status) cmd_status ;;
  refresh) [[ ! -f "$CLAUDE_SHIM" ]] || write_claude_shim ;;
  *) usage ;;
esac
