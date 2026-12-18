#!/usr/bin/env bash
# 회귀 테스트 — 자동 전환 뒤 옛 계정 폴더로 도는 쉬는 claude 세션 다시 띄우기(#1274): 실행기 scripts/board/account_switch.py의
# relaunch(전환을 고른 실행이 아닌 다음 실행에서, 대상 판정·확인 창·건너뜀 사유·이력·전환당 상태 state.relaunch·토글
# HM_ACCOUNT_SWITCH_RELAUNCH), Orca 세션 제어기 scripts/board/account_host_orca.py의 launch_args(`ps eww`로 읽은 원래 실행 인자)와
# relaunch(`/exit` → 옛 프로세스 종료 대기 → `CLAUDE_CONFIG_DIR=<폴더> claude <인자> --resume <sid>`), 호스트 경계
# scripts/board/account_host.py(제어기가 없는 호스트는 "호스트 미지원" 한 번).
# 가짜 orca를 PATH 앞에 두고 모든 terminal 호출을 기록한다. 가짜 claude 프로세스는 `ps eww`가 환경변수까지 보여 주는 실제 프로세스다
# (macOS의 /bin/bash는 SIP 때문에 환경변수를 숨기므로 python 스크립트로 만든다). 가짜 orca는 `/exit`를 받으면 그 핸들의 프로세스를 끄고,
# `--resume`이 든 명령을 받으면 그 명령대로 새 프로세스를 띄워 세션 목록 파일의 pid·config_dir를 바꾼다.
# 실행: bash tests/run.sh board-account-relaunch
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AR_T="$(cd "$TEST_TMP" && pwd -P)/board-account-relaunch"  # 계정 폴더는 실경로로 비교하므로 /var → /private/var 차이를 없앤다
AR_DATA="$AR_T/data"
AR_BIN="$AR_T/bin"
AR_PB="$AR_T/procbin"
AR_SCREENS="$AR_T/screens"
AR_MAP="$AR_T/pidmap"
AR_WORK="$AR_T/work"
AR_PIN_DIR="$AR_T/pinned-work"
AR_PLUGIN="$AR_T/plugin"
AR_LOG="$AR_T/orca-calls.log"
AR_CALLS="$AR_T/orca-terminal-calls.log"
AR_SENDS="$AR_T/orca-sends.log"
AR_KEYLOG="$AR_T/orca-keys.log"
AR_ALIVE="$AR_T/old-alive.log"
AR_MODEL="$AR_T/accounts-model.json"
AR_SESS="$AR_T/sessions.json"
AR_STATE="$AR_DATA/account-switch/state.json"
AR_HIST="$AR_DATA/account-switch/history.jsonl"
AR_CFG="$AR_DATA/account-switch.json"
AR_A_HOME="$AR_T/profiles/claude-profiles/p1/home"
AR_B_HOME="$AR_T/profiles/claude-profiles/p2/home"
AR_C_HOME="$AR_T/profiles/claude-profiles/p3/home"
AR_X_HOME="$AR_T/profiles/claude-profiles/p9/home"
AR_PIDS=""
AR_TOGGLE=""
mkdir -p "$AR_BIN" "$AR_PB" "$AR_SCREENS" "$AR_MAP" "$AR_WORK" "$AR_PIN_DIR" "$AR_PLUGIN" "$AR_DATA" "$AR_T/home" \
  "$AR_A_HOME" "$AR_B_HOME" "$AR_C_HOME" "$AR_X_HOME"

# 가짜 claude 프로세스(procbin/claude): 인자·환경변수가 `ps eww`에 그대로 보이는 python 스크립트. 끝까지 쉬며 TERM으로 끝난다.
cat >"$AR_PB/claude" <<'EOF'
#!/usr/bin/env python3
import time
while True:
    time.sleep(1)
EOF
# PATH의 가짜 claude: `claude agents --json`은 빈 배열(실제 claude를 부르지 않는다).
cat >"$AR_BIN/claude" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == agents ]]; then echo '[]'; exit 0; fi
exit 1
EOF
# 가짜 orca가 `--resume` 명령을 받았을 때 부르는 보조: 명령을 shlex로 나눠 그대로 새 프로세스를 띄우고(CLAUDE_CONFIG_DIR 토큰·claude 뒤 인자),
# 그 시점에 옛 프로세스가 살아 있었는지 기록하고, 세션 목록 파일에서 그 핸들 항목의 pid·config_dir를 바꾼다. override-dir 파일이 있으면
# config_dir를 그 폴더로 쓴다(다른 계정으로 뜬 것을 흉내).
cat >"$AR_BIN/on-resume.py" <<'EOF'
import json, os, shlex, subprocess, sys
h, text = sys.argv[1], sys.argv[2]
toks = shlex.split(text)
cfg = next((t.split("=", 1)[1] for t in toks if t.startswith("CLAUDE_CONFIG_DIR=")), "")
args = toks[toks.index("claude") + 1:]
mapf = os.path.join(os.environ["AR_MAP"], h)
alive = 0
try:
    os.kill(int(open(mapf).read()), 0)
    alive = 1
except (OSError, ValueError):
    pass
with open(os.environ["AR_ALIVE_LOG"], "a") as f:
    f.write("%s alive=%d\n" % (h, alive))
p = subprocess.Popen(["env", "CLAUDE_CONFIG_DIR=" + cfg, "ORCA_TERMINAL_HANDLE=" + h, os.path.join(os.environ["AR_PB"], "claude")] + args,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
with open(mapf, "w") as f:
    f.write(str(p.pid))
over = ""
if os.path.exists(os.environ["AR_OVERRIDE"]):
    over = open(os.environ["AR_OVERRIDE"]).read().strip()
sess = json.load(open(os.environ["AR_SESS"]))
for it in sess:
    if it.get("host_ref") == h:
        it["pid"] = p.pid
        it["config_dir"] = over or cfg
with open(os.environ["AR_SESS"] + ".tmp", "w") as f:
    json.dump(sess, f)
os.replace(os.environ["AR_SESS"] + ".tmp", os.environ["AR_SESS"])
EOF
# 가짜 orca: board-account.sh의 계정 모델·확인 창 화면 반응을 따르고, 더해서
#  - 모든 `terminal` 호출을 $AR_CALLS에, 문구 전송을 `<핸들>\t<enter 0|1>\t<문구>`로 $AR_SENDS에, 모든 전송을 키 종류와 함께 $AR_KEYLOG에 남긴다.
#  - `/exit`: 핸들→pid 표($AR_MAP)의 프로세스를 0.4초 뒤 끈다($AR_T/stubborn 파일이 있으면 끄지 않는다).
#  - `--resume`이 든 문구: on-resume.py로 새 프로세스를 띄우고 세션 목록을 바꾼다.
cat >"$AR_BIN/orca" <<EOF
#!/usr/bin/env bash
log="$AR_LOG"; calls="$AR_CALLS"; sends="$AR_SENDS"; keylog="$AR_KEYLOG"; model="$AR_MODEL"; screens="$AR_SCREENS"
map="$AR_MAP"; stubborn="$AR_T/stubborn"; hook="$AR_BIN/on-resume.py"
export AR_SESS="$AR_SESS" AR_MAP="$AR_MAP" AR_PB="$AR_PB" AR_OVERRIDE="$AR_T/override-dir" AR_ALIVE_LOG="$AR_ALIVE"
EOF
cat >>"$AR_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
[[ "$1" != terminal ]] || echo "terminal $2 $(arg --terminal "$@")" >>"$calls"
case "$1 $2" in
  "account list")
    jq '. as $m
      | def win($p; $at): (if $p != null then {usedPercent: $p} else {} end) + (if $at != null then {resetsAt: $at} else {} end);
        def rl($r): {status: ($r.status // "error")}
          + (if $r.session != null or $r.sessionResetsAt != null then {session: win($r.session; $r.sessionResetsAt)} else {} end)
          + (if $r.weekly != null or $r.weeklyResetsAt != null then {weekly: win($r.weekly; $r.weeklyResetsAt)} else {} end)
          + (if $r.updatedAt != null then {updatedAt: $r.updatedAt} else {} end)
          + ($r.extra // {});
      {ok: true, result: {
        claude: {accounts: [$m.accounts[] | del(.rate)], activeAccountId: $m.active},
        rateLimits: {
          claude: (rl([$m.accounts[] | select(.id == $m.active)][0].rate // {})
                   + {provider: "claude", usageMetadata: {readingAccount: {accountId: $m.reading}}}),
          inactiveClaudeAccounts: [$m.accounts[] | select(.id != $m.active) | {accountId: .id, isFetching: false, rateLimits: rl(.rate)}]}}}' "$model" ;;
  "account select")
    id="$(arg --account "$@")"
    echo "account select $id" >>"$log"
    jq --arg id "$id" '.active = $id | .reading = null' "$model" >"$model.tmp" && mv "$model.tmp" "$model"
    echo '{"ok":true,"result":{}}' ;;
  "terminal send")
    h="$(arg --terminal "$@")"; t="$(arg --text "$@")"; en=0; dlg=0; cur=none; scr="$screens/$h.json"
    for a in "$@"; do [[ "$a" == --enter ]] && en=1; done
    if [[ -f "$scr" ]]; then
      jq -e '[.result.terminal.tail[]? | select(contains("This session belongs to another account") or contains("Copy this session to"))] | length > 0' "$scr" >/dev/null && dlg=1
      cur="$(jq -r '[.result.terminal.tail[]? | select(test("^\\s*❯"))] | (.[0] // "") | if . == "" then "none" elif endswith("and continue") then "copy" elif contains("Go Back") then "goback" elif (sub("^\\s*❯\\s*"; "") == "Continue") then "continue" else "exit" end' "$scr")"
    fi
    case "$t" in
      $'\r') k=cr ;;
      $'\x1b[B') k=down ;;
      $'\x1b[A') k=up ;;
      $'\x1b'*) k=other ;;
      *) k=text; printf '%s\t%s\t%s\n' "$h" "$en" "$t" >>"$sends" ;;
    esac
    echo "$h kind=$k enter=$en dialog=$dlg cursor=$cur" >>"$keylog"
    if [[ "$k" == text ]]; then
      case "$t" in
        /exit)
          if [[ ! -f "$stubborn" && -f "$map/$h" ]]; then
            old="$(cat "$map/$h")"
            { sleep 0.4; kill "$old" 2>/dev/null; } >/dev/null 2>&1 </dev/null &
          fi ;;
        *--resume*) python3 "$hook" "$h" "$t" >/dev/null 2>&1 || true ;;
      esac
    fi
    if [[ -f "$screens/$h.on-$k.json" ]]; then mv "$screens/$h.on-$k.json" "$scr"
      [[ -f "$screens/$h.on-$k.next.json" ]] && mv "$screens/$h.on-$k.next.json" "$screens/$h.on-$k.json"; fi
    echo '{"ok":true,"result":{}}' ;;
  "terminal read")
    h="$(arg --terminal "$@")"
    if [[ -f "$screens/$h.json" ]]; then cat "$screens/$h.json"
    else jq -cn --arg h "$h" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["  done.","❯ "]}}}'; fi ;;
  *) echo '{"ok":true,"result":{"runs":[],"workers":[],"terminals":[]}}' ;;
esac
EOF
chmod +x "$AR_PB/claude" "$AR_BIN/claude" "$AR_BIN/orca"

ar_handle() { printf 'term_00000000-0000-4000-8000-0000000000%s' "$1"; }
ar_sid() { printf '00000000-0000-4000-8000-0000000a00%s' "$1"; }     # 보드 항목의 session id
ar_oldsid() { printf '00000000-0000-4000-8000-0000000b00%s' "$1"; }  # 프로세스가 처음 받은 --resume 값(다시 띄울 때 버려져야 한다)
ar_pid() { cat "$AR_T/pid-$1"; }
ar_alive() { kill -0 "$(ar_pid "$1")" 2>/dev/null; }
ar_wait_gone() { local _; for _ in $(seq 1 50); do ar_alive "$1" || return 0; sleep 0.1; done; fail "fixture process $1 did not exit"; }
# 계정 모델: $1=활성 계정 키(a|b|c) $2..$4 = a·b·c 사용량("S") x는 늘 status error(관리 대상 아님).
ar_accounts() {
  jq -n --arg act "$1" --arg ua "$2" --arg ub "$3" --arg uc "$4" \
    --arg ph "$AR_A_HOME" --arg bh "$AR_B_HOME" --arg ch "$AR_C_HOME" --arg oh "$AR_X_HOME" '
    def id($n): "0000000\($n)-0000-4000-8000-000000000001";
    def r($v): {status: "ok", session: ($v | tonumber)};
    {active: (if $act == "a" then id(1) elif $act == "b" then id(2) else id(3) end), reading: null,
     accounts: [
       {id: id(1), email: "a@example.com", home: $ph, rate: r($ua)},
       {id: id(2), email: "b@example.com", home: $bh, rate: r($ub)},
       {id: id(3), email: "c@example.com", label: "acme-work", home: $ch, rate: r($uc)},
       {id: id(9), email: "x@example.com", home: $oh, rate: {status: "error"}}]}' >"$AR_MODEL"
}
# $1=a 계정 조직 $2=b 계정 조직
# shellcheck disable=SC2016  # jq 프로그램의 $변수는 jq가 펼친다
ar_orgs() {
  jq --arg a "$1" --arg b "$2" '.accounts[0].organizationUuid = $a | .accounts[1].organizationUuid = $b' "$AR_MODEL" >"$AR_MODEL.tmp" && mv "$AR_MODEL.tmp" "$AR_MODEL"
}
ar_settings() {
  jq -n '{enabled:true, primary:"a@example.com", secondaries:["b@example.com","acme-work"], switch_at:80, secondary_max:90,
    return_below:30, min_hold_minutes:0, defer_when_busy:false, resume:true}' >"$AR_CFG"
}
# 실행기 한 번. AR_TOGGLE이 있으면 HM_ACCOUNT_SWITCH_RELAUNCH로 넘긴다(없으면 환경에서 뺀다 — 기본 켬).
ar_run() {
  (
    unset HM_ACCOUNT_SWITCH_RELAUNCH
    [ -z "${AR_TOGGLE:-}" ] || export HM_ACCOUNT_SWITCH_RELAUNCH="$AR_TOGGLE"
    env -u CLAUDE_CONFIG_DIR -u ORCA_TERMINAL_HANDLE PATH="$AR_BIN:$PATH" ORCA_CLI_COMMAND="$AR_BIN/orca" HOME="$AR_T/home" HARNESS_METRICS_DIR="$AR_DATA" \
      HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AR_SESS" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$AR_T/owner-watch-spawn.log" \
      HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$AR_T/bg-move-spawn.log" HM_ACCOUNT_SWITCH_MOVE_BG=0 HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 \
      HM_ACCOUNT_SWITCH_RELAUNCH_WAIT=2 HARNESS_CLAUDE_SETTINGS="$AR_T/settings.json" HARNESS_CLAUDE_JSON="$AR_T/claude.json" \
      python3 "$ROOT/scripts/board/account_switch.py"
  )
}
ar_kill_all() {
  pkill -f "$AR_PB/claude" 2>/dev/null || true
}
ar_reset() {
  ar_kill_all
  rm -rf "$AR_DATA/account-switch" "$AR_CFG" "$AR_DATA/config" "$AR_DATA/account-pin.json" "$AR_DATA/account-pin" "$AR_MAP" "$AR_T"/pid-* \
    "$AR_T/stubborn" "$AR_T/override-dir" "$AR_SCREENS"
  mkdir -p "$AR_MAP" "$AR_SCREENS"
  : >"$AR_LOG"; : >"$AR_CALLS"; : >"$AR_SENDS"; : >"$AR_KEYLOG"; : >"$AR_ALIVE"
  echo '[]' >"$AR_SESS"
  AR_TOGGLE=""
}
# 가짜 claude 프로세스 하나: $1=핸들 끝 두 자리 $2=CLAUDE_CONFIG_DIR(빈 문자열이면 환경변수 없음). 원래 실행 인자는 고정이다.
# 이중 fork로 띄워 부모가 거두게 한다(좀비는 kill -0을 통과한다). ps eww에 경로·인자·환경변수가 보이는지 확인하고 아니면 바로 실패한다.
ar_spawn() {
  local h pidf pid out="" _
  h="$(ar_handle "$1")"; pidf="$AR_T/pid-$1"
  rm -f "$pidf"
  if [ -n "$2" ]; then
    ( env CLAUDE_CONFIG_DIR="$2" ORCA_TERMINAL_HANDLE="$h" "$AR_PB/claude" --permission-mode acceptEdits --effort high \
        --plugin-dir "$AR_PLUGIN" --resume "$(ar_oldsid "$1")" >/dev/null 2>&1 </dev/null & echo $! >"$pidf" )
  else
    ( env -u CLAUDE_CONFIG_DIR ORCA_TERMINAL_HANDLE="$h" "$AR_PB/claude" --permission-mode acceptEdits --effort high \
        --plugin-dir "$AR_PLUGIN" --resume "$(ar_oldsid "$1")" >/dev/null 2>&1 </dev/null & echo $! >"$pidf" )
  fi
  pid="$(cat "$pidf")"
  printf '%s' "$pid" >"$AR_MAP/$h"
  AR_PIDS="$AR_PIDS $pid"
  track_test_process "$pid" "$pid"
  for _ in $(seq 1 50); do
    out="$(ps eww -o pid=,command= -p "$pid" 2>/dev/null || true)"
    [[ "$out" == *"$AR_PB/claude"* && "$out" == *"ORCA_TERMINAL_HANDLE=$h"* ]] && break
    sleep 0.1
  done
  assert_contains "$out" "$AR_PB/claude --permission-mode acceptEdits --effort high --plugin-dir $AR_PLUGIN --resume $(ar_oldsid "$1")" \
    "fixture $1: ps eww shows the executable and original args"
  assert_contains "$out" "ORCA_TERMINAL_HANDLE=$h" "fixture $1: ps eww shows the terminal handle"
  if [ -n "$2" ]; then assert_contains "$out" "CLAUDE_CONFIG_DIR=$2" "fixture $1: ps eww shows CLAUDE_CONFIG_DIR"; fi
}
# 세션 항목(보드 status 모양): $1=번호 $2=config_dir(빈 문자열이면 null) [$3=덧붙일 JSON]. pid는 ar_spawn이 띄운 프로세스다.
ar_item() {
  local extra='{}'
  [ -z "${3:-}" ] || extra="$3"
  jq -cn --arg h "$(ar_handle "$1")" --arg sid "$(ar_sid "$1")" --arg cfg "$2" --arg cwd "$AR_WORK" --argjson pid "$(ar_pid "$1")" --argjson extra "$extra" \
    '{section:"work", kind:"agent", live:true, status:"idle", state:"done", host_ref:$h, sid:$sid, pid:$pid, cwd:$cwd,
      config_dir:(if $cfg == "" then null else $cfg end)} + $extra'
}
# 세션 파일의 항목 하나를 고친다: $1=번호 $2=jq 식(항목에 적용). 전환을 고른 실행의 재개 대상(그때 일하던 세션)이 되지 않게 상태는 전환 뒤에 바꾼다.
ar_patch() {
  jq --arg h "$(ar_handle "$1")" "map(if .host_ref == \$h then ($2) else . end)" "$AR_SESS" >"$AR_SESS.tmp" && mv "$AR_SESS.tmp" "$AR_SESS"
}
ar_selects() { grep -c '^account select' "$AR_LOG" || true; }
ar_hist_count() { jq -s --arg k "$1" --arg t "${2:-}" '[.[] | select(.kind == $k and ($t == "" or ((.terminal // "") | endswith($t))))] | length' "$AR_HIST"; }
ar_relaunch_hist() { jq -s --arg t "$1" '[.[] | select((.kind // "") | startswith("relaunch")) | select((.terminal // "") | endswith($t))] | length' "$AR_HIST"; }
ar_skip_why() { jq -r --arg t "$1" 'select(.kind == "relaunch_skip" and ((.terminal // "") | endswith($t))) | .reason' "$AR_HIST"; }
ar_text() { awk -F'\t' -v h="$(ar_handle "$1")" -v n="$2" '$1 == h { c++; if (c == n) print $3 }' "$AR_SENDS"; }
ar_enter() { awk -F'\t' -v h="$(ar_handle "$1")" -v n="$2" '$1 == h { c++; if (c == n) print $2 }' "$AR_SENDS"; }
ar_nsends() { awk -F'\t' -v h="$(ar_handle "$1")" '$1 == h { c++ } END { print c + 0 }' "$AR_SENDS"; }
ar_nkeys() { grep -c "^$(ar_handle "$1") " "$AR_KEYLOG" || true; }
ar_touched() { echo $(( $(ar_nsends "$1") + $(ar_nkeys "$1") )); }
ar_kind_count() { grep -c " kind=$1 " "$AR_KEYLOG" || true; }
ar_dialog_violations() { grep 'dialog=1' "$AR_KEYLOG" | grep -cE 'enter=1|kind=text|kind=cr .*cursor=(exit|none|goback)' || true; }
# 보낸 명령 문구를 shlex로 나눈 토큰을 |로 이은 것(따옴표 모양은 보지 않는다): $1=번호 $2=몇 번째 문구
ar_tokens() { python3 -c 'import shlex, sys; print("|".join(shlex.split(sys.argv[1])))' "$(ar_text "$1" "$2")"; }
# 원래 인자 + 보드 항목의 sid(옛 --resume 값은 버린다)로 기대하는 토큰: $1=번호 $2=CLAUDE_CONFIG_DIR 값
ar_expect_tokens() {
  printf 'CLAUDE_CONFIG_DIR=%s|claude|--permission-mode|acceptEdits|--effort|high|--plugin-dir|%s|--resume|%s' "$2" "$AR_PLUGIN" "$(ar_sid "$1")"
}
# 자동 전환 한 번(b → a)을 만들고 확인한다: 계정 선택·전환 이력이 남고 그 실행에서는 터미널에 아무것도 보내지 않는다.
# 세션은 미리 ar_spawn한 뒤 $AR_SESS에 써 둔다.
ar_switch() {
  ar_run || fail "switch run exits 0"
  assert_eq "1" "$(ar_selects)" "the auto switch selected an account once"
  assert_eq "1" "$(ar_hist_count switch)" "the auto switch is in history"
  assert_eq "0" "$(wc -l <"$AR_SENDS" | tr -d ' ')" "nothing is sent to terminals in the run that switched"
}
# 같은 시나리오 앞단: 활성 b, 기본 a 사용량이 복귀 임계값 미만이라 a로 옮긴다. 쓰는 쪽이 ar_spawn·세션 파일 뒤 ar_switch를 부른다.
ar_begin() {
  ar_reset
  ar_accounts b 10 50 10
  ar_settings
}

# R0: 가짜 프로세스 확인 — 환경변수까지 보이는 실제 프로세스를 이중 fork로 띄우고 TERM으로 끌 수 있다. 계정 모델·실행기가 전환(b → a)을 고른다.
ar_begin
ar_spawn 11 "$AR_B_HOME"
assert_contains "$(ps -o command= -p "$(ar_pid 11)")" "$AR_PB/claude" "the fixture is a real process running the claude script"
kill "$(ar_pid 11)"
ar_wait_gone 11
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
assert_eq "00000001-0000-4000-8000-000000000001" "$(grep '^account select' "$AR_LOG" | awk '{print $3}')" "the switch goes back to the primary account"
assert_eq "0" "$(wc -l <"$AR_CALLS" | tr -d ' ')" "the switching run reads no terminal screen for relaunch"
ar_alive 11 || fail "the fixture session survives the switching run"
pass "R0 fixture processes are visible to ps eww and the switch happens without sends"

# R1: 대상 조건 — 전환(b → a) 뒤 b·c 계정 폴더의 쉬는 세션만 다시 띄운다. 관리 대상이 아닌 계정(x)·이미 활성인 a·config_dir 없음·폴더 고정·
# 위임(bg)·헤드리스·작업 중·선택 대기·답 대기·입력 중인 세션에는 터미널로 아무것도 보내지 않는다(키도 문구도).
ar_begin
jq -cn --arg h "$(ar_handle 22)" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["output","❯ half typed"]}}}' >"$AR_SCREENS/$(ar_handle 22).json"
jq -n --arg p "$AR_PIN_DIR" '{enabled: true, rules: [{path: $p, account: "b@example.com"}]}' >"$AR_DATA/account-pin.json"
for AR_N in 11 13 14 15 16 17 18 19 20 21 22; do
  case "$AR_N" in 13) AR_H="$AR_X_HOME" ;; 14) AR_H="$AR_A_HOME" ;; 15) AR_H="" ;; *) AR_H="$AR_B_HOME" ;; esac
  ar_spawn "$AR_N" "$AR_H"
done
ar_spawn 12 "$AR_C_HOME"
{
  ar_item 11 "$AR_B_HOME"
  ar_item 12 "$AR_C_HOME"
  ar_item 13 "$AR_X_HOME"
  ar_item 14 "$AR_A_HOME"
  ar_item 15 ""
  ar_item 16 "$AR_B_HOME" "$(jq -cn --arg c "$AR_PIN_DIR" '{cwd:$c}')"
  ar_item 17 "$AR_B_HOME" '{"kind":"background"}'
  ar_item 18 "$AR_B_HOME" '{"headless":true}'
  ar_item 19 "$AR_B_HOME"
  ar_item 20 "$AR_B_HOME"
  ar_item 21 "$AR_B_HOME"
  ar_item 22 "$AR_B_HOME"
} | jq -s . >"$AR_SESS"
ar_switch
ar_patch 19 '.status = "busy" | .state = "running"'
ar_patch 20 '.status = "waiting" | .state = "needs_human"'
ar_patch 21 '.ask = "어느 쪽으로 할까요?"'
ar_run || fail "relaunch run exits 0"
for AR_N in 11 12; do
  assert_eq "/exit" "$(ar_text "$AR_N" 1)" "R1 $AR_N: the first thing sent to an idle session on an old account is /exit"
  assert_eq "1" "$(ar_enter "$AR_N" 1)" "R1 $AR_N: /exit is sent with Enter"
  assert_eq "CLAUDE_CONFIG_DIR=$AR_A_HOME" "$(ar_tokens "$AR_N" 2 | cut -d'|' -f1)" "R1 $AR_N: the relaunch uses the active account folder"
done
for AR_N in 13 14 15 16 17 18 19 20 21 22; do
  assert_eq "0" "$(ar_touched "$AR_N")" "R1 $AR_N: an excluded session gets no key and no text"
  ar_alive "$AR_N" || fail "R1 $AR_N: an excluded session's process is left running"
done
pass "R1 only idle managed-account sessions are relaunched"

# R2: 원래 인자와 sid — /exit(Enter) 다음 `CLAUDE_CONFIG_DIR=<활성 계정 폴더> claude <원래 인자> --resume <보드 sid>`를 보낸다(옛 --resume 값은 버림).
# 옛 프로세스가 사라진 뒤에 보내고, 이력에 relaunch(switch_id·terminal)가 남고, 새 세션 항목이 활성 계정 폴더면 성공이다.
ar_begin
ar_spawn 11 "$AR_B_HOME"
AR_OLD="$(ar_pid 11)"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_run || fail "relaunch run exits 0"
assert_eq "/exit" "$(ar_text 11 1)" "R2 the first send is /exit"
assert_eq "1" "$(ar_enter 11 1)" "R2 /exit is sent with Enter"
assert_eq "$(ar_expect_tokens 11 "$AR_A_HOME")" "$(ar_tokens 11 2)" "R2 the second send relaunches with the original args and the board sid"
assert_eq "1" "$(ar_enter 11 2)" "R2 the relaunch command is sent with Enter"
assert_eq "2" "$(ar_nsends 11)" "R2 exactly two sends"
assert_eq "$(ar_handle 11) alive=0" "$(cat "$AR_ALIVE")" "R2 the relaunch command waits until the old process is gone"
if kill -0 "$AR_OLD" 2>/dev/null; then fail "R2 the old process is gone"; fi
assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle 11)")" "R2 history has one relaunch for the session"
assert_eq "$(jq -r '.switch_id' "$AR_STATE")" "$(jq -rs '[.[] | select(.kind == "relaunch")][0].switch_id' "$AR_HIST")" "R2 the relaunch entry carries the switch id"
assert_eq "$(ar_handle 11)" "$(jq -rs '[.[] | select(.kind == "relaunch")][0].terminal' "$AR_HIST")" "R2 the relaunch entry carries the host ref"
assert_eq "0" "$(ar_hist_count relaunch_failed)" "R2 no failure"
assert_eq "$AR_A_HOME" "$(jq -r '.[0].config_dir' "$AR_SESS")" "R2 the relaunched session runs on the active account folder"
pass "R2 relaunch keeps the original args and sid, and records the result"

# R2b: 새 세션이 다른 계정 폴더로 떴으면 relaunch_failed(사유 포함)이고 relaunch는 남기지 않는다.
ar_begin
echo "$AR_C_HOME" >"$AR_T/override-dir"
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_run || fail "relaunch run exits 0"
assert_eq "/exit" "$(ar_text 11 1)" "R2b the session is relaunched"
assert_eq "1" "$(ar_hist_count relaunch_failed "$(ar_handle 11)")" "R2b a session that came back on another account is a failed relaunch"
assert_eq "0" "$(ar_hist_count relaunch)" "R2b no relaunch is recorded"
assert_eq "true" "$(jq -rs --arg s "$(jq -r '.switch_id' "$AR_STATE")" '[.[] | select(.kind == "relaunch_failed")][0] | ((.reason // "") != "") and .switch_id == $s' "$AR_HIST")" \
  "R2b the failure keeps a reason and the switch id"
pass "R2b a relaunch that lands on another account is a failure"

# R2c: 옛 프로세스가 /exit로 끝나지 않으면 명령을 보내지 않는다(--resume 문구 없음). 실패 또는 건너뜀이 이력에 남는다.
ar_begin
touch "$AR_T/stubborn"
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_run || fail "relaunch run exits 0"
assert_eq "/exit" "$(ar_text 11 1)" "R2c /exit is tried"
assert_eq "0" "$(grep -c -e '--resume' "$AR_SENDS" || true)" "R2c no relaunch command is sent while the old process lives"
assert_eq "0" "$(ar_hist_count relaunch)" "R2c no relaunch is recorded"
if [ "$(( $(ar_hist_count relaunch_failed) + $(ar_hist_count relaunch_skip) ))" -lt 1 ]; then fail "R2c a failure or skip is recorded"; fi
ar_alive 11 || fail "R2c the stubborn process is still running"
pass "R2c a session that does not exit is not relaunched"

# R3: 작업 중이라 건너뛴 세션은 쉬게 된 다음 실행에서 다시 띄운다(건너뜀은 다시 살핀다). 새 자동 전환은 대상·done 목록을 새 switch_id로 되돌리고,
# 그 전환 뒤 다음 실행에서 다시 대상이 된다(두 번째 명령에는 첫 --resume이 남지 않는다).
ar_begin
ar_spawn 11 "$AR_B_HOME"
ar_spawn 19 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; ar_item 19 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_patch 19 '.status = "busy" | .state = "running"'
ar_run || fail "relaunch run exits 0"
assert_eq "/exit" "$(ar_text 11 1)" "R3 the idle session is relaunched"
assert_eq "0" "$(ar_touched 19)" "R3 the busy session gets nothing"
assert_eq "작업 중인 세션" "$(ar_skip_why 19)" "R3 the busy session is skipped with its reason"
assert_eq "true" "$(jq -r --arg s "$(ar_sid 11)" --arg b "$(ar_sid 19)" '.relaunch.done | (index($s) != null) and (index($b) == null)' "$AR_STATE")" "R3 only the relaunched session is in done"
ar_patch 19 '.status = "idle" | .state = "done"'
ar_run || fail "second relaunch run exits 0"
assert_eq "/exit" "$(ar_text 19 1)" "R3 the session is relaunched once it is idle"
assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle 19)")" "R3 the skipped session is relaunched later"
assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle 11)")" "R3 the first session is not relaunched again"
AR_ID1="$(jq -r '.relaunch.switch_id' "$AR_STATE")"
AR_SENT1="$(wc -l <"$AR_SENDS" | tr -d ' ')"
ar_accounts a 95 10 10
ar_run || fail "second switch run exits 0"
assert_eq "2" "$(ar_selects)" "R3 the second auto switch selected an account"
AR_ID2="$(jq -r '.relaunch.switch_id' "$AR_STATE")"
if [ -z "$AR_ID2" ] || [ "$AR_ID2" = null ] || [ "$AR_ID2" = "$AR_ID1" ]; then fail "R3 a new auto switch starts a new relaunch switch id (old=$AR_ID1 new=$AR_ID2)"; fi
assert_eq "0" "$(jq '.relaunch.done | length' "$AR_STATE")" "R3 the done list is reset by the new switch"
assert_eq "$AR_SENT1" "$(wc -l <"$AR_SENDS" | tr -d ' ')" "R3 nothing is sent in the run that switched again"
ar_run || fail "relaunch run after the second switch exits 0"
assert_eq "2" "$(ar_hist_count relaunch "$(ar_handle 11)")" "R3 the session is relaunched again after the new switch"
assert_eq "2" "$(jq -rs --arg t "$(ar_handle 11)" '[.[] | select(.kind == "relaunch" and .terminal == $t) | .switch_id] | unique | length' "$AR_HIST")" "R3 the two relaunches belong to different switches"
assert_eq "$(ar_expect_tokens 11 "$AR_B_HOME")" "$(ar_tokens 11 4)" "R3 the second relaunch drops the earlier --resume and uses the new active folder"
pass "R3 skipped sessions are retried and a new switch resets the targets"

# R4: 이력 중복 — 같은 세션·같은 사유의 건너뜀은 전환당 한 번, 다시 띄운 세션의 relaunch도 한 번. 실행을 3번 해도 그대로고 터미널 전송도 늘지 않는다.
ar_begin
jq -cn --arg h "$(ar_handle 22)" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["output","❯ half typed"]}}}' >"$AR_SCREENS/$(ar_handle 22).json"
ar_spawn 11 "$AR_B_HOME"
ar_spawn 19 "$AR_B_HOME"
ar_spawn 22 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; ar_item 19 "$AR_B_HOME"; ar_item 22 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_patch 19 '.status = "busy" | .state = "running"'
for _ in 1 2 3; do ar_run || fail "relaunch run exits 0"; done
assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle 11)")" "R4 one relaunch for the relaunched session"
assert_eq "2" "$(ar_nsends 11)" "R4 the relaunched session got /exit and the command once"
assert_eq "1" "$(ar_hist_count relaunch_skip "$(ar_handle 19)")" "R4 one skip for the busy session"
assert_eq "작업 중인 세션" "$(ar_skip_why 19)" "R4 the busy skip has its reason"
assert_eq "1" "$(ar_hist_count relaunch_skip "$(ar_handle 22)")" "R4 one skip for the typing session"
assert_eq "입력창에 쓰던 글이 있는 세션" "$(ar_skip_why 22)" "R4 the typing skip has its reason"
assert_eq "0" "$(ar_touched 19)" "R4 the busy session still gets nothing"
assert_eq "0" "$(ar_touched 22)" "R4 the typing session still gets nothing"
pass "R4 relaunch history is written once per session and reason"

# R5: 토글 HM_ACCOUNT_SWITCH_RELAUNCH — <데이터 폴더>/config의 마지막 줄 > 환경변수 > 기본 켬(HM_ACCOUNT_SWITCH_MOVE_BG와 같은 규칙).
# 파일의 마지막 줄이 1이면 환경변수 0이어도 켜진다.
ar_begin
printf 'HM_ACCOUNT_SWITCH_RELAUNCH=0\nHM_ACCOUNT_SWITCH_RELAUNCH=1\n' >"$AR_DATA/config"
AR_TOGGLE=0
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_run || fail "relaunch run exits 0"
assert_eq "/exit" "$(ar_text 11 1)" "R5 the last config line (1) wins over the environment (0)"
assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle 11)")" "R5 the relaunch is recorded"
# 환경변수 0 — 아무것도 하지 않는다: orca terminal 호출도, relaunch 이력도 없다.
ar_begin
AR_TOGGLE=0
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
for _ in 1 2; do ar_run || fail "run exits 0"; done
assert_eq "0" "$(wc -l <"$AR_CALLS" | tr -d ' ')" "R5 environment 0: no orca terminal call"
assert_eq "0" "$(ar_relaunch_hist "")" "R5 environment 0: no relaunch history"
ar_alive 11 || fail "R5 environment 0: the session process is untouched"
# 파일의 마지막 줄이 0이면 환경변수 1이어도 꺼진다.
ar_begin
printf 'HM_ACCOUNT_SWITCH_RELAUNCH=0\n' >"$AR_DATA/config"
AR_TOGGLE=1
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
for _ in 1 2; do ar_run || fail "run exits 0"; done
assert_eq "0" "$(wc -l <"$AR_CALLS" | tr -d ' ')" "R5 config 0: no orca terminal call"
assert_eq "0" "$(ar_relaunch_hist "")" "R5 config 0: no relaunch history"
ar_alive 11 || fail "R5 config 0: the session process is untouched"
AR_TOGGLE=""
pass "R5 the toggle follows config > environment > default on"

# R6: 제어기가 없는 호스트(자체 계정 제공자) — 전환 뒤 실행을 몇 번 해도 relaunch_skip "호스트 미지원"은 한 번이고 relaunch·relaunch_failed는 없다.
AR_L="$AR_T/local"
AR_LDATA="$AR_L/data"
AR_LSESS="$AR_L/sessions.json"
AR_LHIST="$AR_LDATA/account-switch/history.jsonl"
mkdir -p "$AR_L/home" "$AR_LDATA"
ar_lenv() {
  env -u CLAUDE_CONFIG_DIR -u ORCA_TERMINAL_HANDLE -u HM_ACCOUNT_SWITCH_RELAUNCH PATH="$AR_BIN:$PATH" HOME="$AR_L/home" HARNESS_METRICS_DIR="$AR_LDATA" \
    ORCA_CLI_COMMAND=/nonexistent/orca HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 HM_ACCOUNT_SWITCH_MOVE_BG=0 HM_ACCOUNT_SWITCH_RELAUNCH_WAIT=2 \
    HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AR_LSESS" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$AR_L/owner-watch-spawn.log" \
    HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$AR_L/bg-move-spawn.log" HARNESS_CLAUDE_SETTINGS="$AR_L/settings.json" HARNESS_CLAUDE_JSON="$AR_L/claude.json" "$@"
}
ar_lenv python3 "$ROOT/scripts/board/account_local.py" register acme-main >/dev/null || fail "register acme-main"
ar_lenv python3 "$ROOT/scripts/board/account_local.py" register acme-sub >/dev/null || fail "register acme-sub"
AR_LBASE="$AR_LDATA/account-local"
printf '{}\n' >"$AR_LBASE/homes/acme-main/.credentials.json"
printf '{}\n' >"$AR_LBASE/homes/acme-sub/.credentials.json"
mkdir -p "$AR_LBASE/bin" "$AR_LBASE/usage"
printf '#!/bin/sh\n# ai-harness account-local claude shim\n' >"$AR_LBASE/bin/claude"
printf '{"id":"acme-sub"}\n' >"$AR_LBASE/current.json"
AR_LNOW="$(date +%s)"
jq -n --argjson at "$AR_LNOW" '{at: $at, five_hour: {used_percentage: 10, resets_at: ($at + 3600)}}' >"$AR_LBASE/usage/acme-main.json"
jq -n --argjson at "$AR_LNOW" '{at: $at, five_hour: {used_percentage: 50, resets_at: ($at + 3600)}}' >"$AR_LBASE/usage/acme-sub.json"
jq -n '{enabled: true, primary: "acme-main", secondaries: ["acme-sub"], switch_at: 80, secondary_max: 90, return_below: 30,
  min_hold_minutes: 0, defer_when_busy: false, resume: true}' >"$AR_LDATA/account-switch.json"
jq -cn --arg h "$(ar_handle 11)" --arg c "$AR_LBASE/homes/acme-sub" --arg w "$AR_WORK" \
  '[{section:"work", kind:"agent", live:true, status:"idle", state:"done", host_ref:$h, sid:"00000000-0000-4000-8000-0000000a0011", pid:1, cwd:$w, config_dir:$c}]' >"$AR_LSESS"
assert_eq "local|True|select,usage" "$(ar_lenv python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import account_host; h = account_host.detect(); print(h.name + "|" + str(h.controller is None) + "|" + ",".join(h.capabilities))' "$ROOT/scripts/board")" \
  "R6 the host is the local provider without session control"
ar_lenv python3 "$ROOT/scripts/board/account_switch.py" || fail "local switch run exits 0"
assert_eq "acme-main" "$(jq -r '.id' "$AR_LBASE/current.json")" "R6 the switcher selected the primary account"
for _ in 1 2 3; do ar_lenv python3 "$ROOT/scripts/board/account_switch.py" || fail "local run exits 0"; done
assert_eq "1" "$(jq -s '[.[] | select(.kind == "relaunch_skip" and .reason == "호스트 미지원")] | length' "$AR_LHIST")" "R6 one unsupported-host skip per switch however many runs"
assert_eq "0" "$(jq -s '[.[] | select(.kind == "relaunch" or .kind == "relaunch_failed")] | length' "$AR_LHIST")" "R6 no relaunch or failure is recorded"
pass "R6 a host without session control records one unsupported skip"

# R7: 관리 대상이 아닌 계정(x) 폴더의 세션은 그대로 둔다 — 프로세스가 살아 있고 터미널로 보낸 것이 없고 relaunch 이력도 없다.
# 같은 전환의 관리 대상 세션(11)은 다시 띄워서, 다음 실행이 실제로 돌았음을 확인한다.
ar_begin
ar_spawn 11 "$AR_B_HOME"
ar_spawn 13 "$AR_X_HOME"
{ ar_item 11 "$AR_B_HOME"; ar_item 13 "$AR_X_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
for _ in 1 2; do ar_run || fail "relaunch run exits 0"; done
assert_eq "/exit" "$(ar_text 11 1)" "R7 the managed session is relaunched in the same runs"
assert_eq "0" "$(ar_touched 13)" "R7 the unmanaged account session gets no key and no text"
assert_eq "0" "$(ar_relaunch_hist "$(ar_handle 13)")" "R7 the unmanaged account session leaves no relaunch history"
ar_alive 13 || fail "R7 the unmanaged account session process is still running"
assert_eq "$AR_X_HOME" "$(jq -r --arg h "$(ar_handle 13)" '.[] | select(.host_ref == $h) | .config_dir' "$AR_SESS")" "R7 the unmanaged session entry is unchanged"
pass "R7 unmanaged account sessions are left alone"

# R8: 확인 창 — 같은 조직이면 복사 후 계속만 고르고(재개 문구 '이어서 진행해 주세요'는 보내지 않음) 이어서 다시 띄운다.
# 창이 떠 있는 화면에는 Enter·문구를 보내지 않는다.
AR_ORG_A="00000000-0000-4000-8000-0000000000aa"
AR_ORG_B="00000000-0000-4000-8000-0000000000bb"
AR_DLG_MSG="This session belongs to another account"
# $1=파일 $2=exit(커서가 Exit) | copy(커서가 Copy) | prompt(빈 프롬프트)
ar_scr() {
  case "$2" in
    exit) jq -cn --arg m "$AR_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","❯ 1. Exit Claude Code","  2. Copy to b@example.com and continue"]}}}' >"$1" ;;
    copy) jq -cn --arg m "$AR_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","  1. Exit Claude Code","❯ 2. Copy to b@example.com and continue"]}}}' >"$1" ;;
    *) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["  done.","❯ "]}}}' >"$1" ;;
  esac
}
ar_begin
ar_orgs "$AR_ORG_A" "$AR_ORG_A"
AR_H11="$(ar_handle 11)"
ar_scr "$AR_SCREENS/$AR_H11.json" exit
ar_scr "$AR_SCREENS/$AR_H11.on-down.json" copy
ar_scr "$AR_SCREENS/$AR_H11.on-cr.json" prompt
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
ar_run || fail "relaunch run exits 0"
assert_eq "1" "$(ar_kind_count down)" "R8 same org: the cursor moves to the copy line once"
assert_eq "1" "$(ar_kind_count cr)" "R8 same org: one confirm key"
assert_eq "0" "$(ar_dialog_violations)" "R8 same org: nothing but the confirm on the copy line is sent over the dialog"
assert_eq "0" "$(grep -c '이어서 진행해 주세요' "$AR_SENDS" || true)" "R8 same org: no resume phrase is typed"
assert_eq "/exit" "$(ar_text 11 1)" "R8 same org: the relaunch goes on after the dialog is gone"
assert_eq "$(ar_expect_tokens 11 "$AR_A_HOME")" "$(ar_tokens 11 2)" "R8 same org: the relaunch command keeps the original args"
assert_eq "1" "$(ar_hist_count relaunch "$AR_H11")" "R8 same org: the relaunch is recorded"
# 다른 조직이면 키를 하나도 보내지 않고 창을 그대로 두며 사유를 한 번 남긴다.
ar_begin
ar_orgs "$AR_ORG_A" "$AR_ORG_B"
ar_scr "$AR_SCREENS/$AR_H11.json" exit
ar_spawn 11 "$AR_B_HOME"
{ ar_item 11 "$AR_B_HOME"; } | jq -s . >"$AR_SESS"
ar_switch
for _ in 1 2 3; do ar_run || fail "relaunch run exits 0"; done
assert_eq "다른 조직 계정의 대화라 복사 확인 창을 그대로 둠" "$(ar_skip_why 11)" "R8 other org: one skip with the organization reason"
assert_eq "0" "$(ar_nkeys 11)" "R8 other org: no key and no text is sent to the dialog"
assert_eq "0" "$(ar_nsends 11)" "R8 other org: no text is sent"
assert_eq "0" "$(ar_hist_count relaunch)" "R8 other org: not relaunched"
ar_alive 11 || fail "R8 other org: the session process is untouched"
pass "R8 the account dialog follows the resume rules"

# R9: 기대 폴더 — cwd가 켜진 고정 규칙에 걸리면 활성 계정(a)이 아니라 shim이 고르는 계정 폴더로 다시 띄우고, 새 세션이 그 폴더면 relaunch다.
# 단일 규칙(c)은 그 계정, 묶음 규칙 [c, b](활성 a는 구성원 아님, c 사용량이 전환 임계값 미만)는 primary c를 고른다. 두 세션 모두 b 폴더라
# 규칙 계정 세션이 아니다(pinned_reason 없음). 규칙의 계정을 찾을 수 없으면(missing) 아무것도 보내지 않고 사유를 한 번 남긴다.
AR_ONE_DIR="$AR_T/pin-one"
AR_GRP_DIR="$AR_T/pin-group"
AR_BAD_DIR="$AR_T/pin-missing"
mkdir -p "$AR_ONE_DIR" "$AR_GRP_DIR" "$AR_BAD_DIR"
ar_begin
jq -n --arg one "$AR_ONE_DIR" --arg grp "$AR_GRP_DIR" --arg bad "$AR_BAD_DIR" '{enabled: true, rules: [
  {path: $one, account: "c@example.com"},
  {path: $grp, accounts: ["c@example.com", "b@example.com"]},
  {path: $bad, account: "nobody@example.com"}]}' >"$AR_DATA/account-pin.json"
for AR_N in 11 12 13; do ar_spawn "$AR_N" "$AR_B_HOME"; done
{
  ar_item 11 "$AR_B_HOME" "$(jq -cn --arg c "$AR_ONE_DIR" '{cwd:$c}')"
  ar_item 12 "$AR_B_HOME" "$(jq -cn --arg c "$AR_GRP_DIR" '{cwd:$c}')"
  ar_item 13 "$AR_B_HOME" "$(jq -cn --arg c "$AR_BAD_DIR" '{cwd:$c}')"
} | jq -s . >"$AR_SESS"
ar_switch
for _ in 1 2; do ar_run || fail "relaunch run exits 0"; done
for AR_N in 11 12; do
  assert_eq "/exit" "$(ar_text "$AR_N" 1)" "R9 $AR_N: the session under a pin rule is relaunched"
  assert_eq "$(ar_expect_tokens "$AR_N" "$AR_C_HOME")" "$(ar_tokens "$AR_N" 2)" "R9 $AR_N: the relaunch uses the rule's account folder, not the active one"
  assert_eq "1" "$(ar_hist_count relaunch "$(ar_handle "$AR_N")")" "R9 $AR_N: landing on the rule's account folder is a relaunch"
  assert_eq "$AR_C_HOME" "$(jq -r --arg h "$(ar_handle "$AR_N")" '.[] | select(.host_ref == $h) | .config_dir' "$AR_SESS")" "R9 $AR_N: the new session runs on the rule's account folder"
done
assert_eq "0" "$(ar_hist_count relaunch_failed)" "R9 no relaunch failure"
assert_eq "0" "$(ar_touched 13)" "R9 13: a session under an unusable rule gets no key and no text"
assert_eq "1" "$(ar_hist_count relaunch_skip "$(ar_handle 13)")" "R9 13: one skip for the unusable rule"
assert_eq "폴더 고정 규칙의 계정을 쓸 수 없음" "$(ar_skip_why 13)" "R9 13: the skip names the unusable rule"
ar_alive 13 || fail "R9 13: the session process under an unusable rule is untouched"
pass "R9 sessions under pin rules are relaunched on the account the shim picks"

finish_tests
