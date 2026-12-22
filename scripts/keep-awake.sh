#!/usr/bin/env bash
# macOS opt-in: 러너가 도는 동안, 또는 무인 자동화(issue-auto·harvest-auto 등)가 켜져 있고 정기 실행(backfill LaunchAgent)이
# 등록돼 있는 동안 노트북 덮개를 닫아도 잠들지 않게 `pmset -a disablesleep 1`을 걸고, 둘 다 아니면 되돌린다.
# 자동화의 새 러너는 정기 tick이 띄우므로, 러너가 0이라고 잠들면 덮개를 열 때까지 자동화가 멈춘다.
# caffeinate는 덮개 닫기 잠자기를 막지 못해 root 권한이 필요한 pmset disablesleep을 쓴다. 권한은 사용자가 고를 때만
# 이 두 명령만 허용하는 sudoers 조각(visudo 검증·0440 root:wheel)으로 준다. 조각이 곧 opt-in 표식이다 — 없으면 아무것도 하지 않는다.
# LaunchAgent가 60초마다·로그인 때 tick을 불러 살아 있는 러너 수와 자동화 설정으로 상태를 다시 맞춘다(러너 템플릿은 건드리지 않는다).
# 배터리 하한·과열이면 어느 유지 사유든 되돌린다.
# ai-harness가 켠 1만 소유 기록(owner.json)으로 표시해 끈다 — 다른 도구가 켠 1은 건드리지 않는다.
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: keep-awake.sh status | install | remove | tick
  status   설치 여부·현재 SleepDisabled·소유 기록·살아 있는 러너 수·자동화 유지 여부(scheduled)를 JSON 한 줄로 낸다 (파일을 만들지 않음)
  install  sudoers 조각(pmset -a disablesleep 0|1만 허용)을 visudo 검증 뒤 설치하고 LaunchAgent를 등록한다 (sudo 비밀번호 필요)
  remove   켜 둔 disablesleep을 되돌리고 LaunchAgent와 ai-harness가 설치한 sudoers 조각을 지운다
  tick     러너가 있거나 무인 자동화가 켜져 있고 backfill LaunchAgent가 있으면 disablesleep 1을 유지하고, 아니면 되돌린다
           (배터리 하한·과열이면 되돌림. LaunchAgent가 60초마다·로그인 때 부른다)
EOF
  exit 2
}

# 비-macOS는 lib.sh를 읽기 전에 끝낸다 — lib.sh도 데이터 폴더를 만들므로 이 기능이 파일을 하나도 남기지 않게 한다.
PLATFORM="${HM_SETUP_PLATFORM:-$(uname -s)}"
cmd="${1:-}"
case "$cmd" in
  status | install | remove | tick) ;;
  *) usage ;;
esac
if [[ "$PLATFORM" != Darwin ]]; then
  printf 'keep-awake: macOS 전용 기능 — 이 플랫폼(%s)은 지원하지 않습니다\n' "$PLATFORM"
  exit 0
fi

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

KA_MARK="# ai-harness:managed keep-awake"
SUDOERS="${HM_KEEP_AWAKE_SUDOERS:-/etc/sudoers.d/ai-harness-keep-awake}"
LABEL="com.ai-harness.keep-awake"
AGENTS_DIR="${HM_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
PLIST="$AGENTS_DIR/$LABEL.plist"
BIN_DIR="$HM_DATA_DIR/bin"
SHIM="$BIN_DIR/run-keep-awake.sh"
AGENT_LOG="$HM_DATA_DIR/logs/launchd-keep-awake.log"
KA_DIR="$HM_DATA_DIR/keep-awake"
OWNER="$KA_DIR/owner.json"
LOG="$KA_DIR/log"
RUNS_DIR="${HM_FEATURE_RUNS_DIR:-$HOME/.ai-harness/runs}"
PMSET=/usr/bin/pmset

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log_line() { mkdir -p "$KA_DIR"; printf '%s %s\n' "$(now)" "$*" >>"$LOG"; }
result() { jq -cn --arg action "$1" --arg detail "${2:-}" \
  '{name:"keep-awake", action:$action} + (if $detail == "" then {} else {detail:$detail} end)'; }

rule_body() { # 사용자 → 조각 본문(표식 + 허용 규칙 한 줄)
  printf '%s\n%s ALL=(root) NOPASSWD: %s -a disablesleep 0, %s -a disablesleep 1\n' "$KA_MARK" "$1" "$PMSET" "$PMSET"
}

# 조각은 0440 root:wheel이라 보통 사용자가 읽지 못한다. 읽을 수 없으면 interactive(install·remove, 사용자 터미널)일 때만
# sudo로 읽고, 아니면(tick·status) 이 이름의 파일을 ai-harness 것으로 본다 — 실제 허용 여부는 sudo -n 결과가 가른다.
sudoers_read() { # interactive(0|1)
  if [[ -r "$SUDOERS" ]]; then cat "$SUDOERS"; return; fi
  [[ "$1" == 1 ]] || return 1
  sudo cat "$SUDOERS"
}
sudoers_state() { # interactive(0|1) [user] → absent|foreign|managed|current
  local body
  if [[ ! -e "$SUDOERS" && ! -L "$SUDOERS" ]]; then echo absent; return; fi
  if [[ -L "$SUDOERS" || ! -f "$SUDOERS" ]]; then echo foreign; return; fi
  if ! body="$(sudoers_read "$1" 2>/dev/null)"; then echo managed; return; fi
  if [[ "$(head -n 1 <<<"$body")" != "$KA_MARK" ]]; then echo foreign; return; fi
  if [[ -n "${2:-}" && "$body" == "$(rule_body "$2")" ]]; then echo current; else echo managed; fi
}

sleep_disabled() { # → 0|1 (pmset -g의 SleepDisabled, 없으면 0)
  local v
  v="$(pmset -g 2>/dev/null | awk '$1 == "SleepDisabled" {print $2; exit}')"
  [[ "$v" == 1 ]] && echo 1 || echo 0
}
boot_id() { printf '%s\n' "${HM_KEEP_AWAKE_BOOT:-$(sysctl -n kern.boottime 2>/dev/null || true)}"; }

# 러너 workflow-driver.sh의 runner_alive와 같은 판정: running 상태이고 pid가 살아 있으며 시작 시각이 기록과 같다.
count_runners() {
  local f line pid lstart n=0
  for f in "$RUNS_DIR"/*/*/state.json; do
    [[ -f "$f" ]] || continue
    line="$(jq -r 'select(.status == "running") | "\(.process.pid // "")\t\(.process.lstart // "")"' "$f" 2>/dev/null || true)"
    [[ -n "$line" ]] || continue
    IFS=$'\t' read -r pid lstart <<<"$line"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    kill -0 "$pid" 2>/dev/null || continue
    [[ "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$pid" 2>/dev/null)" == "$lstart" ]] || continue
    n=$((n + 1))
  done
  echo "$n"
}

# 무인 자동화가 켜져 있고 정기 실행(backfill LaunchAgent)이 등록돼 있으면 참.
# 플래그 목록은 backfill-due.sh의 LLM 단계 판정식과 같게 유지한다 — 한쪽을 바꾸면 다른 쪽도 바꾼다.
scheduled_active() {
  [[ "${HM_DIGEST:-0}" == "1" || "${HM_HARVEST_AUTO:-0}" == "1" || "${HM_SYNC_AUTO:-0}" == "1" || "${HM_AUTOFIX_AUTO:-0}" == "1" || "${HM_ISSUE_AUTO:-0}" == "1" || "${HM_RELEASE_AUTO:-0}" == "1" ]] || return 1
  [[ -f "$AGENTS_DIR/com.ai-harness.backfill.plist" ]]
}

set_sleep() { # 0|1 → sudo -n 성공이면 0. 실패하면 sudo-denied를 남긴다.
  if sudo -n "$PMSET" -a disablesleep "$1" >/dev/null 2>&1; then return 0; fi
  log_line "sudo-denied disablesleep $1"
  return 1
}

release() { # 사유 상세 — 소유 기록이 있을 때만 되돌린다. 되돌리지 못하면 기록을 남겨 다음 tick이 다시 시도한다.
  [[ -f "$OWNER" ]] || return 0
  if [[ "$(sleep_disabled)" == 1 ]]; then set_sleep 0 || return 0; fi
  rm -f "$OWNER"
  log_line "release reason=$1${2:+ $2}"
}

hold_reason() { # → battery|thermal 사유와 상세(탭 구분), 없으면 빈 출력
  local min="${HM_KEEP_AWAKE_MIN_BATTERY:-20}" pct therm
  [[ "$min" =~ ^[0-9]+$ ]] || min=20
  pct="$(pmset -g batt 2>/dev/null | grep -Eo '[0-9]+%' | head -n 1 | tr -d % || true)"
  if [[ -n "$pct" ]] && ((10#$pct < 10#$min)); then printf 'battery\tbattery=%s%% min=%s%%\n' "$pct" "$min"; return; fi
  therm="$(pmset -g therm 2>/dev/null | grep -i 'thermal warning level' | grep -v 'No thermal warning level has been recorded' | head -n 1 || true)"
  if [[ -n "$therm" ]]; then printf 'thermal\t%s\n' "$(tr -s ' ' <<<"$therm")"; fi
}

command_tick() {
  local st runners value reason="" detail="" r boot
  st="$(sudoers_state 0)"
  [[ "$st" == absent || "$st" == foreign ]] && return 0
  runners="$(count_runners)"
  if ((runners > 0)) || scheduled_active; then
    r="$(hold_reason)"
    if [[ -n "$r" ]]; then
      IFS=$'\t' read -r reason detail <<<"$r"
      release "$reason" "$detail"
      return 0
    fi
    # 재부팅 전 기록이 남아 있으면 정리한 뒤 이 부팅 기준으로 다시 건다.
    if [[ -f "$OWNER" ]]; then
      boot="$(jq -r '.boot // ""' "$OWNER" 2>/dev/null || true)"
      [[ "$boot" == "$(boot_id)" ]] || release orphan
    fi
    value="$(sleep_disabled)"
    [[ "$value" == 0 ]] || return 0 # 이미 1: 우리가 켰으면 유지, 남이 켰으면 기록하지 않는다
    # 기록을 먼저 쓴다 — 켠 직후 죽어도 다음 tick이 기록을 보고 정리한다.
    mkdir -p "$KA_DIR"
    jq -cn --arg set_at "$(now)" --arg boot "$(boot_id)" '{set_at:$set_at, boot:$boot}' >"$OWNER"
    set_sleep 1 || rm -f "$OWNER"
    return 0
  fi
  [[ -f "$OWNER" ]] || return 0
  boot="$(jq -r '.boot // ""' "$OWNER" 2>/dev/null || true)"
  if [[ "$boot" == "$(boot_id)" ]]; then release idle; else release orphan; fi
}

command_status() {
  local st installed=false agent=false sd=null owned=false last="" scheduled=false
  st="$(sudoers_state 0)"
  [[ "$st" == absent || "$st" == foreign ]] || installed=true
  [[ -f "$PLIST" ]] && agent=true
  [[ -f "$OWNER" ]] && owned=true
  scheduled_active && scheduled=true
  [[ "$installed" == true ]] && sd="$(sleep_disabled)"
  [[ -f "$LOG" ]] && last="$(grep -Eo 'reason=[a-z-]+' "$LOG" | tail -n 1 | cut -d= -f2 || true)"
  jq -cn --arg platform "$PLATFORM" --argjson installed "$installed" --argjson agent "$agent" --argjson sd "$sd" \
    --argjson owned "$owned" --argjson runners "$(count_runners)" --argjson scheduled "$scheduled" --arg last "$last" \
    '{name:"keep-awake", platform:$platform, installed:$installed, agent:$agent,
      sleep_disabled:(if $sd == null then null else ($sd == 1) end), owned:$owned, runners:$runners, scheduled:$scheduled,
      last_reason:(if $last == "" then null else $last end)}'
}

xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }

# scripts/schedule.sh write_shim과 같은 shim: 실행 시점에 가장 새 플러그인 설치본의 keep-awake.sh를 찾는다.
write_shim() {
  mkdir -p "$BIN_DIR" "${AGENT_LOG%/*}"
  hm_plugin_root_record "$ROOT" >"$BIN_DIR/plugin-root"
  cat >"$SHIM" <<'SHIM'
#!/bin/bash
# ai-harness launchd shim — scripts/keep-awake.sh가 생성. 직접 고치지 말 것.
set -u
data_dir="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}"
plugins_home="${HM_PLUGIN_SEARCH_HOME:-$HOME}"
latest="$(for dir in "$plugins_home"/.claude/plugins/cache/ai-harness/ai-harness/*/ \
                    "$plugins_home"/.codex/plugins/cache/ai-harness/ai-harness/*/; do
  [[ -x "${dir}scripts/keep-awake.sh" ]] || continue
  version="${dir%/}"; version="${version##*/}"
  printf '%s\t%s\n' "$version" "${dir%/}"
done | sort -t$'\t' -k1,1V | tail -n 1)"
root_file="$data_dir/bin/plugin-root"
recorded="$(cat "$root_file" 2>/dev/null || true)"
root="${latest#*$'\t'}"
if [[ -z "$root" ]]; then
  root="$recorded"
elif [[ "$root" != "$recorded" ]]; then
  # 플러그인 업데이트 뒤 fallback이 옛 버전에 남지 않게 최신 설치본으로 다시 쓴다(#1211). 개발 체크아웃 등 살아 있는 캐시 밖 기록은 둔다.
  refresh=0
  case "$recorded" in
    "" | */plugins/cache/ai-harness/ai-harness/*) refresh=1 ;;
    *) [[ -e "$recorded" ]] || refresh=1 ;;
  esac
  if (( refresh )); then
    { printf '%s\n' "$root" >"$root_file.tmp.$$" && mv -f "$root_file.tmp.$$" "$root_file"; } 2>/dev/null || rm -f "$root_file.tmp.$$" 2>/dev/null || true
  fi
fi
[[ -x "$root/scripts/keep-awake.sh" ]] || { echo "$(date -u +%FT%TZ) ai-harness 설치본을 찾지 못함"; exit 0; }
log="$data_dir/logs/launchd-keep-awake.log"
if [[ -f "$log" ]] && (( $(wc -l <"$log") > 500 )); then
  tail -n 200 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
fi
exec "$root/scripts/keep-awake.sh" tick
SHIM
  chmod 755 "$SHIM"
}

write_plist() {
  local data_env=""
  mkdir -p "$AGENTS_DIR"
  if [[ -n "${HARNESS_METRICS_DIR:-}" ]]; then
    data_env="    <key>HARNESS_METRICS_DIR</key><string>$(xml_escape "$HARNESS_METRICS_DIR")</string>"
  fi
  cat >"$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$(xml_escape "$SHIM")</string></array>
  <key>StartInterval</key><integer>60</integer>
  <!-- 로그인 때 한 번 돌아 재부팅·감시 중단으로 남은 disablesleep 1을 정리한다. -->
  <key>RunAtLoad</key><true/>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$(xml_escape "$PATH")</string>
    <key>HOME</key><string>$(xml_escape "$HOME")</string>
    <key>LANG</key><string>en_US.UTF-8</string>
$data_env
  </dict>
  <key>StandardOutPath</key><string>$(xml_escape "$AGENT_LOG")</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$AGENT_LOG")</string>
</dict>
</plist>
PLIST
  if command -v plutil >/dev/null 2>&1; then plutil -lint "$PLIST" >/dev/null; fi
}

use_launchctl() { [[ "${HM_KEEP_AWAKE_NO_LAUNCHCTL:-0}" != 1 ]]; }
load_agent() {
  use_launchctl || return 0
  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
}

TMP_FILE=""
command_install() {
  local user st action
  user="$(id -un)"
  if [[ ! "$user" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]]; then
    printf 'keep-awake: sudoers에 쓸 수 없는 사용자 이름입니다: %s\n' "$user" >&2
    exit 1
  fi
  st="$(sudoers_state 1 "$user")"
  case "$st" in
    foreign) result skipped foreign; return 0 ;;
    current) action=unchanged ;;
    absent) action=installed ;;
    *) action=updated ;;
  esac
  if [[ "$action" != unchanged ]]; then
    TMP_FILE="$(mktemp "${TMPDIR:-/tmp}/ai-harness-keep-awake.XXXXXX")"
    trap 'rm -f "$TMP_FILE"' EXIT
    rule_body "$user" >"$TMP_FILE"
    if ! visudo -cf "$TMP_FILE" >&2; then
      printf 'keep-awake: visudo 검증 실패 — 설치하지 않습니다\n' >&2
      exit 1
    fi
    sudo install -m 0440 -o root -g wheel "$TMP_FILE" "$SUDOERS" || { printf 'keep-awake: sudoers 설치 실패\n' >&2; exit 1; }
    rm -f "$TMP_FILE"
  fi
  write_shim
  write_plist
  load_agent
  result "$action"
}

command_remove() {
  local st action=removed
  if [[ -f "$OWNER" && "$(sleep_disabled)" == 1 ]]; then set_sleep 0 || true; fi
  if use_launchctl; then launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true; fi
  rm -f "$PLIST" "$SHIM"
  st="$(sudoers_state 1)"
  case "$st" in
    foreign) action="skipped" ;;
    absent) action=absent ;;
    *) sudo rm -f "$SUDOERS" ;;
  esac
  rm -f "$OWNER"
  if [[ "$action" == skipped ]]; then result skipped foreign; else result "$action"; fi
}

case "$cmd" in
  status) command_status ;;
  install) command_install ;;
  remove) command_remove ;;
  tick) command_tick ;;
esac
