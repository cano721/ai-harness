#!/usr/bin/env bash
# 회귀 테스트 — 전환 뒤 쉬던 세션의 '다른 계정 세션' 확인 창 감시(#934): scripts/board/account_owner_watch.py와
# 그 감지(account_host_orca.dialog_handles·OrcaSessions.dialog_refs), 실행기(account_switch.py)의 감시 띄우기,
# 다음 전환까지 유지·재개가 넘긴 대상·실패 화면 기록·창 끄기 키가 켜졌을 때 감시 생략(#1046).
# 가짜 orca를 ORCA_CLI_COMMAND로 주고 terminal list·read·send를 한 로그($OW_KEYLOG)에 기록한다.
# 실행: bash tests/run.sh board-account-owner
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

OW_T="$TEST_TMP/board-account-owner"
OW_DATA="$OW_T/data"
OW_BIN="$OW_T/bin"
OW_SCREENS="$OW_T/screens"
OW_KEYLOG="$OW_T/orca.log"
OW_LIST="$OW_T/terminal-list.json"
OW_HOLD="$OW_T/list-hold"
OW_ACCOUNTS="$OW_T/accounts.json"
OW_SESS="$OW_T/sessions.json"
OW_AGENTS_OUT="$OW_T/claude-agents.json"
OW_SPAWN="$OW_T/spawn.log"
OW_STATE="$OW_DATA/account-switch/state.json"
OW_HIST="$OW_DATA/account-switch/history.jsonl"
OW_CFG="$OW_DATA/account-switch.json"
OW_CLAUDE_SETTINGS="$OW_T/claude-settings.json"
mkdir -p "$OW_BIN" "$OW_DATA" "$OW_SCREENS"

# 가짜 orca. $OW_KEYLOG 한 줄씩:
#  - terminal list → `list`, 응답은 $OW_LIST(없으면 터미널 없음). $OW_HOLD 파일이 있으면 기록 직후 `$OW_HOLD.started`를 만들고
#    그 파일이 지워질 때까지 응답을 붙잡는다(감시가 tick 중인 상태를 만든다, T2).
#  - terminal read → `read <핸들>`, 응답은 $screens/<핸들>.json(없으면 빈 프롬프트 화면).
#  - terminal send → `<핸들> kind=<text|down|up|cr|other> enter=<0|1> dialog=<0|1> cursor=<exit|copy|continue|goback|none>`(전송 시점 화면 기준).
#    send를 받으면 $screens/<핸들>.on-<kind>.json이 있으면 그 파일로 화면을 바꾸고 지운다(한 번만).
#  - account list → $OW_ACCOUNTS, account select → `select <id>`와 활성 계정 이동.
cat >"$OW_BIN/orca" <<EOF
#!/usr/bin/env bash
keylog="$OW_KEYLOG"; screens="$OW_SCREENS"; list="$OW_LIST"; accounts="$OW_ACCOUNTS"; hold="$OW_HOLD"
EOF
cat >>"$OW_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "account list") cat "$accounts" ;;
  "account select")
    id="$(arg --account "$@")"
    echo "select $id" >>"$keylog"
    jq --arg id "$id" '.result.claude.activeAccountId = $id' "$accounts" >"$accounts.tmp" && mv "$accounts.tmp" "$accounts"
    echo '{"ok":true,"result":{}}' ;;
  "terminal list")
    echo "list" >>"$keylog"
    if [[ -f "$hold" ]]; then : >"$hold.started"; while [[ -f "$hold" ]]; do sleep 0.1; done; fi
    if [[ -f "$list" ]]; then cat "$list"; else echo '{"ok":true,"result":{"terminals":[]}}'; fi ;;
  "terminal read")
    h="$(arg --terminal "$@")"
    echo "read $h" >>"$keylog"
    if [[ -f "$screens/$h.json" ]]; then cat "$screens/$h.json"
    else jq -cn '{ok:true,result:{terminal:{status:"running",tail:["  done.","❯ "]}}}'; fi ;;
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
      *) k=text ;;
    esac
    echo "$h kind=$k enter=$en dialog=$dlg cursor=$cur" >>"$keylog"
    if [[ -f "$screens/$h.on-$k.json" ]]; then mv "$screens/$h.on-$k.json" "$scr"
      [[ -f "$screens/$h.on-$k.next.json" ]] && mv "$screens/$h.on-$k.next.json" "$screens/$h.on-$k.json"; fi
    echo '{"ok":true,"result":{}}' ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
# 가짜 claude: `claude agents --json`은 $OW_AGENTS_OUT을 낸다.
cat >"$OW_BIN/claude" <<EOF
#!/usr/bin/env bash
[[ "\$1" == agents ]] && { cat "$OW_AGENTS_OUT"; exit 0; }
exit 1
EOF
chmod +x "$OW_BIN/orca" "$OW_BIN/claude"

OW_A_HOME="$OW_T/profiles/claude-profiles/p1/home"
OW_B_HOME="$OW_T/profiles/claude-profiles/p2/home"
OW_X_HOME="$OW_T/profiles/claude-profiles/p8/home"
OW_U_HOME="$OW_T/profiles/claude-profiles/p9/home"
OW_PIN_DIR="$OW_T/pinned-repo"
mkdir -p "$OW_A_HOME" "$OW_B_HOME" "$OW_X_HOME" "$OW_U_HOME" "$OW_PIN_DIR"
OW_PIN_DIR="$(cd "$OW_PIN_DIR" && pwd -P)"
OW_ORG_A="00000000-0000-4000-8000-0000000000aa"
OW_ORG_B="00000000-0000-4000-8000-0000000000bb"
OW_DLG_MSG="This session belongs to another account"
OW_WHY_ORG="다른 조직 계정의 대화라 복사 확인 창을 그대로 둠"
OW_WHY_FAIL="복사 확인 창을 처리하지 못함"

ow_handle() { printf 'term_00000000-0000-4000-8000-0000000000%s' "$1"; }
# 계정 목록(실제 `orca account list --json` 구조): a(기본, 활성)·b(보조)·x(관리 대상 아님). $1·$2 = a·b 사용량
ow_accounts() {
  jq -n --argjson ua "${1:-10}" --argjson ub "${2:-10}" --arg ah "$OW_A_HOME" --arg bh "$OW_B_HOME" --arg xh "$OW_X_HOME" '
    def id($n): "0000000\($n)-0000-4000-8000-000000000001";
    {ok: true, result: {
      claude: {activeAccountId: id(1), accounts: [
        {id: id(1), email: "a@example.com", home: $ah}, {id: id(2), email: "b@example.com", home: $bh},
        {id: id(8), email: "x@example.com", home: $xh}]},
      rateLimits: {
        claude: {status: "ok", session: {usedPercent: $ua}, usageMetadata: {readingAccount: {accountId: id(1)}}},
        inactiveClaudeAccounts: [{accountId: id(2), rateLimits: {status: "ok", session: {usedPercent: $ub}}},
                                 {accountId: id(8), rateLimits: {status: "error"}}]}}}' >"$OW_ACCOUNTS"
}
# 설정: $1=resume
ow_settings() {
  jq -n --argjson resume "$1" '{enabled:true, primary:"a@example.com", secondaries:["b@example.com"], switch_at:80, secondary_max:90,
    return_below:30, min_hold_minutes:0, defer_when_busy:false, resume:$resume}' >"$OW_CFG"
}
# 전환 상태: $1=from_org $2=to_org(빈 문자열이면 null) [$3=재개 대상 핸들 JSON 배열] [$4=전환 뒤 지난 초]
ow_state() {
  mkdir -p "$(dirname "$OW_STATE")"
  jq -n --arg fo "$1" --arg to "$2" --argjson tg "${3:-[]}" --argjson at "$(( $(date +%s) - ${4:-10} ))" \
    '{switch_id:"sw1", last_switch_at:$at,
      resume:{switch_id:"sw1", targets:$tg, sent:[], skipped:{},
              from_org:(if $fo == "" then null else $fo end), to_org:(if $to == "" then null else $to end)}}' >"$OW_STATE"
}
# 세션 항목: $1=핸들 끝 두 자리 [$2=jq 덧붙일 객체]
ow_session() {
  local extra='{}'
  [ -z "${2:-}" ] || extra="$2"
  jq -cn --arg h "$(ow_handle "$1")" --argjson extra "$extra" \
    '{section:"work", kind:"agent", live:true, status:"idle", state:"done", host_ref:$h, config_dir:null} + $extra'
}
# 터미널 목록: 인자마다 `<끝 두 자리>:<dialog|plain|dialog-list|menu|second|none>` — none은 preview 없음, second는 두 번째(복사 확인) 창
ow_list() {
  local spec n kind
  for spec in "$@"; do
    n="${spec%%:*}"; kind="${spec#*:}"
    jq -cn --arg h "$(ow_handle "$n")" --arg k "$kind" --arg m "$OW_DLG_MSG" '
      {handle:$h, agentIdentity:"claude"}
      + (if $k == "dialog" then {preview: ("…\n" + $m + "\n\n❯ 1. Exit Claude Code\n  2. Copy to b@example.com and continue")}
         elif $k == "dialog-list" then {preview: [$m, "", "❯ 1. Exit Claude Code"]}
         elif $k == "menu" then {preview: "❯ 1. Exit Claude Code\n  2. Copy to b@example.com and continue"}
         elif $k == "second" then {preview: "…\nCopy this session to b@example.com (Example Org)?\n\n  Continue\n❯ Go Back"}
         elif $k == "plain" then {preview: "  done.\n❯ "} else {} end)'
  done | jq -s '{ok:true, result:{terminals:.}}' >"$OW_LIST"
}
# 화면: $1=핸들 끝 두 자리 $2=파일 접미사(""·.on-down·.on-cr) $3=exit|copy|nocursor|goback|continue|prompt
ow_scr() {
  local f
  f="$OW_SCREENS/$(ow_handle "$1")$2.json"
  case "$3" in
    exit) jq -cn --arg m "$OW_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","❯ 1. Exit Claude Code","  2. Copy to b@example.com and continue"]}}}' >"$f" ;;
    copy) jq -cn --arg m "$OW_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","  1. Exit Claude Code","❯ 2. Copy to b@example.com and continue"]}}}' >"$f" ;;
    nocursor) jq -cn --arg m "$OW_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","  1. Exit Claude Code","  2. Copy to b@example.com and continue"]}}}' >"$f" ;;
    goback) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["Copy this session to b@example.com (Example Org)?","  Continue","❯ Go Back"]}}}' >"$f" ;;
    continue) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["Copy this session to b@example.com (Example Org)?","❯ Continue","  Go Back"]}}}' >"$f" ;;
    *) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["  done.","❯ "]}}}' >"$f" ;;
  esac
}
ow_env() {
  env PATH="$OW_BIN:$PATH" ORCA_CLI_COMMAND="$OW_BIN/orca" HARNESS_METRICS_DIR="$OW_DATA" HM_ACCOUNT_SWITCH_SESSIONS_FILE="$OW_SESS" \
    HARNESS_CLAUDE_SETTINGS="$OW_CLAUDE_SETTINGS" HARNESS_CLAUDE_JSON="$OW_T/claude.json" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$OW_SPAWN" HM_ACCOUNT_OWNER_WATCH_SETTLE=0 \
    HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$OW_T/bg-move-spawn.log" "$@"
}
# 감시를 OW_TICKS(기본 3)주기, 간격 OW_INTERVAL(기본 0)로 돌린다.
ow_watch() {
  ow_env HM_ACCOUNT_OWNER_WATCH_INTERVAL="${OW_INTERVAL:-0}" HM_ACCOUNT_OWNER_WATCH_MAX_TICKS="${OW_TICKS:-3}" \
    python3 "$ROOT/scripts/board/account_owner_watch.py" --switch-id "${OW_SID:-sw1}"
}
ow_reset() {
  rm -rf "$OW_DATA/account-switch" "$OW_CFG" "$OW_DATA/account-pin.json" "$OW_SCREENS" "$OW_LIST" "$OW_SPAWN"
  rm -f "$OW_CLAUDE_SETTINGS" "$OW_A_HOME/settings.json" "$OW_B_HOME/settings.json" "$OW_X_HOME/settings.json"
  mkdir -p "$OW_SCREENS"
  : >"$OW_KEYLOG"; echo '[]' >"$OW_SESS"; echo '[]' >"$OW_AGENTS_OUT"
  ow_accounts; ow_settings true
}
ow_count() { grep -c "$1" "$OW_KEYLOG" || true; }
ow_kind() { grep -c " kind=$1 " "$OW_KEYLOG" || true; }
ow_sends() { grep -c ' kind=' "$OW_KEYLOG" || true; }
# 창이 보이는 화면에서 보낸 --enter·문구, 또는 커서가 Copy 줄이 아닌 화면에서 보낸 \r의 수
ow_violations() { grep 'dialog=1' "$OW_KEYLOG" | grep -cE 'enter=1|kind=text|kind=cr .*cursor=(exit|none|goback)' || true; }
ow_hist() { [ -f "$OW_HIST" ] || { echo 0; return; }; jq -s --arg k "$1" '[.[] | select(.kind == $k)] | length' "$OW_HIST"; }
ow_hist_for() { [ -f "$OW_HIST" ] || return 0; jq -r --arg k "$1" --arg t "$2" 'select(.kind == $k and (.terminal | endswith($t))) | .reason // .continued' "$OW_HIST"; }
OW_VIOLATIONS=0
# '다른 계정 세션' 확인 창 끄기 키(#1046)를 Claude 설정과 계정 목록의 폴더(a·b·x) settings.json 모두에 켠다. [$1=켜지 않을 파일]
ow_dialog_on() {
  local f
  for f in "$OW_CLAUDE_SETTINGS" "$OW_A_HOME/settings.json" "$OW_B_HOME/settings.json" "$OW_X_HOME/settings.json"; do
    [ "$f" = "${1:-}" ] && continue
    echo '{"env":{"CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG":"1"}}' >"$f"
  done
}

# O1·O4: 같은 조직 — 쉬던 세션의 확인 창에서 Copy 줄로 한 번 옮기고 확인한 뒤 Enter 한 번. 문구는 다시 보내지 않고,
# 다음 주기에 같은 세션을 다시 처리하지 않는다. 주기마다 목록은 정확히 한 번, 문구가 없는 터미널은 읽지 않는다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
{ ow_session aa; ow_session bb; } | jq -s . >"$OW_SESS"
ow_list aa:dialog bb:plain
ow_scr aa "" exit; ow_scr aa .on-down copy; ow_scr aa .on-cr prompt
echo '[{"pid":4200,"status":"busy","sessionId":"x"}]' >"$OW_AGENTS_OUT"
OW_H_AA="$(ow_handle aa)"
jq '.[0].pid = 4200' "$OW_SESS" >"$OW_SESS.tmp" && mv "$OW_SESS.tmp" "$OW_SESS"
OW_TICKS=3 ow_watch || fail "O1 watch exits 0"
assert_eq "1" "$(ow_kind down)" "O1 the cursor moves to the Copy line once"
assert_eq "1" "$(ow_kind cr)" "O1 one confirm key"
assert_eq "0" "$(grep -c 'enter=1' "$OW_KEYLOG" || true)" "O1 no text is sent with Enter"
assert_eq "0" "$(ow_kind text)" "O1 the resume text is not resent"
assert_eq "0" "$(ow_violations)" "O1 nothing but the confirm on the Copy line goes over the dialog"
assert_eq "1" "$(ow_hist owner_copy)" "O1 one owner_copy in history"
assert_eq "$OW_H_AA" "$(jq -r 'select(.kind == "owner_copy") | .terminal' "$OW_HIST")" "O1 owner_copy names the terminal"
assert_eq "true" "$(ow_hist_for owner_copy aa)" "O1 the session continued"
assert_eq "ok" "$(jq -r --arg h "$OW_H_AA" '.handled[$h]' "$OW_DATA/account-switch/owner-watch.json")" "O1 the watch record marks the session handled"
assert_eq "600" "$(stat -c %a "$OW_DATA/account-switch/owner-watch.json" 2>/dev/null || stat -f %Lp "$OW_DATA/account-switch/owner-watch.json")" "O1 the watch record is private"
assert_eq "3" "$(ow_count '^list$')" "O4 one terminal list per tick"
assert_eq "0" "$(ow_count "^read $(ow_handle bb)")" "O4 a terminal without the dialog text is never read"
[ "$(ow_count "^read $OW_H_AA")" -gt 0 ] || fail "O4 the terminal with the dialog text is read"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O1 same organization picks copy and continue once, O4 one list per tick"

# O10: 수락 뒤 세션이 바빠지지 않으면 continued:false로 남긴다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
ow_scr aa "" exit; ow_scr aa .on-down copy; ow_scr aa .on-cr prompt
OW_TICKS=2 ow_watch || fail "O10 watch exits 0"
assert_eq "1" "$(ow_hist owner_copy)" "O10 one owner_copy"
assert_eq "false" "$(ow_hist_for owner_copy aa)" "O10 continued is false when the session does not get busy"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O10 owner_copy records a session that did not continue"

# O2: 커서를 읽지 못하는 창에는 Enter를 보내지 않는다. 다시 시도는 상한까지만, 이력은 한 번.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
ow_scr aa "" nocursor
OW_TICKS=6 ow_watch || fail "O2 watch exits 0"
assert_eq "0" "$(ow_kind cr)" "O2 no Enter when the cursor is not confirmed"
assert_eq "0" "$(ow_violations)" "O2 no violation"
assert_eq "1" "$(ow_hist owner_copy_skip)" "O2 one skip line for the failure"
assert_eq "$OW_WHY_FAIL" "$(ow_hist_for owner_copy_skip aa)" "O2 the failure reason"
assert_eq "4" "$(jq -r --arg h "$OW_H_AA" '.attempts[$h]' "$OW_DATA/account-switch/owner-watch.json")" "O2 retries stop after three more tries"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O2 an unreadable cursor never gets Enter"

# O3: 조직이 다르거나 모르면 키 0개, 여러 주기 뒤에도 사유 한 줄.
for OW_CASE in "다른 조직:$OW_ORG_A:$OW_ORG_B" "조직 모름:$OW_ORG_A:" "둘 다 모름::"; do
  IFS=: read -r OW_NAME OW_FO OW_TO <<<"$OW_CASE"
  ow_reset
  ow_state "$OW_FO" "$OW_TO"
  ow_session aa | jq -s . >"$OW_SESS"
  ow_list aa:dialog
  ow_scr aa "" exit
  OW_TICKS=4 ow_watch || fail "O3 watch exits 0"
  assert_eq "0" "$(ow_sends)" "O3 $OW_NAME: no key"
  assert_eq "1" "$(ow_hist owner_copy_skip)" "O3 $OW_NAME: one skip line"
  assert_eq "$OW_WHY_ORG" "$(ow_hist_for owner_copy_skip aa)" "O3 $OW_NAME: the organization reason"
done
pass "O3 other or unknown organization sends no key and notes once"

# O7: 폴더 고정 계정 세션·관리 대상이 아닌 계정 폴더 세션·세션 목록에 없는 터미널·재개 대상은 창이 있어도 키 0개.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A" "[\"$(ow_handle ee)\"]"
jq -n --arg p "$OW_PIN_DIR" '{enabled:true, rules:[{path:$p, account:"b@example.com"}]}' >"$OW_DATA/account-pin.json"
{ ow_session aa "$(jq -cn --arg c "$OW_PIN_DIR" --arg h "$OW_B_HOME" '{cwd:$c, config_dir:$h}')"
  ow_session bb "$(jq -cn --arg h "$OW_U_HOME" '{config_dir:$h}')"
  ow_session cc "$(jq -cn --arg h "$OW_X_HOME" '{config_dir:$h}')"
  ow_session ee; } | jq -s . >"$OW_SESS"
ow_list aa:dialog bb:dialog cc:dialog dd:dialog ee:dialog
for OW_N in aa bb cc dd ee; do ow_scr "$OW_N" "" exit; ow_scr "$OW_N" .on-down copy; done
OW_TICKS=3 ow_watch || fail "O7 watch exits 0"
assert_eq "0" "$(ow_sends)" "O7 no key to sessions out of scope"
assert_eq "폴더에 고정된 계정 세션" "$(ow_hist_for owner_copy_skip aa)" "O7 the pinned folder session is noted"
assert_eq "다른 계정으로 고정된 세션" "$(ow_hist_for owner_copy_skip bb)" "O7 an unmanaged profile session is noted"
assert_eq "다른 계정으로 고정된 세션" "$(ow_hist_for owner_copy_skip cc)" "O7 another account home is noted"
assert_eq "" "$(ow_hist_for owner_copy_skip dd)" "O7 an unknown terminal leaves no history"
assert_eq "" "$(ow_hist_for owner_copy_skip ee)" "O7 a resume target is left to the runner"
assert_eq "3" "$(ow_hist owner_copy_skip)" "O7 one line per session and reason"
pass "O7 sessions out of scope are left alone"

# O5·W1(#1046): 감시는 시간 창으로 끝나지 않는다 — 감시 기준 시각이 2시간 전이어도 같은 switch_id면 주기마다 목록을 부른다.
# 옛 switch_id면 목록을 부르지 않고 끝나고, 도는 중 재개를 끄거나 switch_id가 바뀌면 다음 주기에 끝난다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A" "[]" 7200
jq '.watch_since = .last_switch_at' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE"
OW_TICKS=3 ow_watch || fail "W1 watch exits 0 two hours after the switch"
assert_eq "3" "$(ow_count '^list$')" "W1 one list per tick two hours after the switch"
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
OW_TICKS=3 OW_SID=other ow_watch || fail "O5 watch exits 0 for an old switch id"
assert_eq "0" "$(ow_count '^list$')" "O5 no list for an old switch id"
# $1=멈추게 할 동작(resume|switch)
ow_watch_stops() {
  ow_reset
  ow_state "$OW_ORG_A" "$OW_ORG_A"
  OW_TICKS=100000 OW_INTERVAL=0.1 ow_watch &
  local pid=$!
  for _ in $(seq 1 100); do [ "$(ow_count '^list$')" -gt 1 ] && break; sleep 0.1; done
  [ "$(ow_count '^list$')" -gt 1 ] || { kill "$pid" 2>/dev/null; fail "O5 $1: the watch ticks"; }
  case "$1" in
    resume) ow_settings false ;;
    dialog) ow_dialog_on ;;
    *) jq '.switch_id = "sw2"' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE" ;;
  esac
  for _ in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then kill "$pid"; fail "O5 $1: the watch stops"; fi
  wait "$pid" || fail "O5 $1: the watch exits 0"
}
ow_watch_stops resume
ow_watch_stops switch
pass "O5 the watch outlives the old window and ends when resume is off and on the next switch"

# W5(#1046): 감시 도중 '다른 계정 세션' 확인 창 끄기 키가 모든 대상 settings.json에 켜지면 다음 주기에 끝난다.
ow_watch_stops dialog
pass "W5 the watch ends once the account dialog is turned off"

# O6: 감시 하나가 잠금을 쥔 동안 두 번째 감시는 목록을 부르지 않고 곧 끝난다(interval+5초 기다림).
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
mkdir -p "$OW_DATA/account-switch"
python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "w"); fcntl.flock(f, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(30)' \
  "$OW_DATA/account-switch/owner-watch.lock" "$OW_T/lock-held" &
OW_HOLDER=$!
for _ in $(seq 1 50); do [ -f "$OW_T/lock-held" ] && break; sleep 0.1; done
[ -f "$OW_T/lock-held" ] || fail "O6 the lock holder starts"
OW_TICKS=3 ow_watch || fail "O6 second watch exits 0"
kill "$OW_HOLDER" 2>/dev/null; wait "$OW_HOLDER" 2>/dev/null || true
assert_eq "0" "$(ow_count '^list$')" "O6 the second watch does not list"
pass "O6 only one watch runs at a time"

# O8: 실행기는 재개가 켜진 자동 전환 뒤에 감시를 띄운다(전환한 switch_id 한 줄). 전환이 없던 실행은 띄우지 않는다.
ow_run() { ow_env python3 "$ROOT/scripts/board/account_switch.py"; }
# 사람이 직접 a→b가 아니라 b→a로 바꾼 상태: 지난 실행의 활성 계정(b)과 지금(a)이 다르다. [$1=이전 switch_id] [$2=jq로 덧붙일 식]
ow_manual_state() {
  mkdir -p "$(dirname "$OW_STATE")"
  jq -n --arg sid "${1:-}" '{active_seen:"00000002-0000-4000-8000-000000000001"} + (if $sid == "" then {} else {switch_id:$sid} end)' \
    | jq "${2:-.}" >"$OW_STATE"
}
# 계정 a·b의 organizationUuid: $1·$2
ow_orgs() {
  jq --arg oa "$1" --arg ob "$2" '.result.claude.accounts |= map(if .email == "a@example.com" then .organizationUuid = $oa
    elif .email == "b@example.com" then .organizationUuid = $ob else . end)' "$OW_ACCOUNTS" >"$OW_ACCOUNTS.tmp" && mv "$OW_ACCOUNTS.tmp" "$OW_ACCOUNTS"
}
ow_spawns() { if [ -f "$OW_SPAWN" ]; then grep -c . "$OW_SPAWN" || true; else echo 0; fi; }
ow_reset
ow_accounts 95 10
ow_run || fail "O8 runner exits 0"
assert_eq "1" "$(ow_count '^select ')" "O8 the runner switched"
assert_eq "$(jq -r '.switch_id' "$OW_STATE")" "$(cat "$OW_SPAWN")" "O8 the watch is spawned for the new switch id"
ow_reset
ow_settings false
ow_accounts 95 10
ow_run || fail "O8 runner exits 0 with resume off"
assert_eq "1" "$(ow_count '^select ')" "O8 the runner switched with resume off"
assert_eq "" "$(cat "$OW_SPAWN" 2>/dev/null)" "O8 no watch when resume is off"
ow_reset
ow_manual_state
ow_run || fail "O8 runner exits 0 after a manual switch"
assert_eq "manual" "$(jq -r '.kind' "$OW_HIST")" "O8 the manual switch is noted"
assert_eq "0" "$(ow_count '^select ')" "O8 no switch by the runner"
ow_reset
mkdir -p "$(dirname "$OW_STATE")"
echo '{"active_seen":"00000001-0000-4000-8000-000000000001"}' >"$OW_STATE"
ow_run || fail "O8 runner exits 0 without any switch"
assert_eq "0" "$(ow_spawns)" "O8 no watch for a run without a switch"
pass "O8 the runner spawns the watch after its own switch with resume on, not on a run without a switch"

# O12: 사람이 직접 바꾼 전환도 resume이 켜져 있으면 감시를 띄운다(#947) — 새 switch_id·빈 targets의 resume·watch_since를 남기고,
# 실행기 자신의 전환 시각(last_switch_at)과 select는 건드리지 않는다.
ow_reset
ow_manual_state old1
ow_run || fail "O12 runner exits 0 after a manual switch"
OW_NEW_SID="$(jq -r '.switch_id // ""' "$OW_STATE")"
assert_eq "1" "$(ow_spawns)" "O12 one watch after a manual switch"
[ "$OW_NEW_SID" != "old1" ] && [ -n "$OW_NEW_SID" ] || fail "O12 a new switch id is made (actual=$OW_NEW_SID)"
assert_eq "$OW_NEW_SID" "$(cat "$OW_SPAWN")" "O12 the watch is spawned for the new switch id"
assert_eq "$OW_NEW_SID" "$(jq -r '.resume.switch_id' "$OW_STATE")" "O12 resume carries the new switch id"
assert_eq "[]" "$(jq -c '.resume.targets' "$OW_STATE")" "O12 no resume targets"
assert_eq "false" "$(jq 'has("last_switch_at")' "$OW_STATE")" "O12 last_switch_at stays absent"
assert_eq "number" "$(jq -r '.watch_since | type' "$OW_STATE")" "O12 watch_since is a number"
assert_eq "0" "$(ow_count '^select ')" "O12 no switch by the runner"
ow_reset
ow_manual_state old1 '.last_switch_at = 1234'
ow_run || fail "O12 runner exits 0 with an old last_switch_at"
assert_eq "1234" "$(jq '.last_switch_at' "$OW_STATE")" "O12 last_switch_at is left as it was"
assert_eq "1" "$(ow_spawns)" "O12 one watch with an old last_switch_at"
pass "O12 a manual switch with resume on spawns the watch with a new switch id and watch_since"

# O13: resume이 꺼져 있으면 수동 전환에도 감시·resume·새 switch_id를 만들지 않는다.
ow_reset
ow_settings false
ow_manual_state old1
ow_run || fail "O13 runner exits 0 with resume off"
assert_eq "manual" "$(jq -r '.kind' "$OW_HIST")" "O13 the manual switch is still noted"
assert_eq "0" "$(ow_spawns)" "O13 no watch with resume off"
assert_eq "old1" "$(jq -r '.switch_id' "$OW_STATE")" "O13 no new switch id"
assert_eq "false" "$(jq 'has("resume")' "$OW_STATE")" "O13 no resume record"
pass "O13 a manual switch with resume off spawns no watch"

# O14: 첫 실행(active_seen 없음)은 수동 전환이 아니므로 감시를 띄우지 않는다.
ow_reset
ow_run || fail "O14 runner exits 0 on the first run"
assert_eq "0" "$(ow_spawns)" "O14 no watch on the first run"
assert_eq "false" "$(jq 'has("resume")' "$OW_STATE")" "O14 no resume record on the first run"
pass "O14 the first run spawns no watch"

# O15: 수동 전환의 from_org·to_org는 이전·새 계정의 조직이다. 같은 조직이면 둘이 같고 비어 있지 않다.
ow_reset
ow_orgs "$OW_ORG_A" "$OW_ORG_B"
ow_manual_state old1
ow_run || fail "O15 runner exits 0 for other organizations"
assert_eq "1" "$(ow_spawns)" "O15 the watch is spawned for another organization too"
assert_eq "$OW_ORG_B" "$(jq -r '.resume.from_org' "$OW_STATE")" "O15 from_org is the previous account organization"
assert_eq "$OW_ORG_A" "$(jq -r '.resume.to_org' "$OW_STATE")" "O15 to_org is the new account organization"
ow_reset
ow_orgs "$OW_ORG_A" "$OW_ORG_A"
ow_manual_state old1
ow_run || fail "O15 runner exits 0 for the same organization"
assert_eq "$OW_ORG_A" "$(jq -r '.resume.from_org' "$OW_STATE")" "O15 from_org is set for the same organization"
assert_eq "$(jq -r '.resume.from_org' "$OW_STATE")" "$(jq -r '.resume.to_org' "$OW_STATE")" "O15 from_org equals to_org"
pass "O15 a manual switch records the organizations of both accounts"

# O16: 다른 조직으로의 수동 전환 — 감시는 뜨지만 키를 하나도 보내지 않고 조직 사유만 한 줄 남긴다.
ow_reset
ow_orgs "$OW_ORG_A" "$OW_ORG_B"
ow_manual_state old1
ow_run || fail "O16 runner exits 0"
OW_NEW_SID="$(cat "$OW_SPAWN" 2>/dev/null || true)"
[ -n "$OW_NEW_SID" ] || fail "O16 the watch is spawned for the manual switch"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
ow_scr aa "" exit
OW_SID="$OW_NEW_SID" OW_TICKS=3 ow_watch || fail "O16 watch exits 0"
[ "$(ow_count '^list$')" -gt 0 ] || fail "O16 the watch lists terminals (it ended at once)"
assert_eq "0" "$(ow_sends)" "O16 no key for another organization"
assert_eq "1" "$(ow_hist owner_copy_skip)" "O16 one skip line"
assert_eq "$OW_WHY_ORG" "$(ow_hist_for owner_copy_skip aa)" "O16 the organization reason"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O16 the watch after a manual switch to another organization sends no key"

# O17(#1046): 감시를 이어 갈지는 시간과 무관하다 — 오래된 watch_since·last_switch_at이어도, 둘 다 없어도 같은 switch_id면 이어 가고,
# switch_id가 다르거나 자동 전환·재개가 꺼지면 끝난다.
OW_G17="$(ow_env python3 - "$ROOT/scripts/board" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import account_owner_watch as w
on = {"enabled": True, "resume": True}
def alive(cfg=on, sid="s", **st): return w._alive(cfg, {"switch_id": "s", **st}, sid)
print("old_since=%s" % alive(last_switch_at=1, watch_since=1))
print("none=%s" % alive())
print("other_id=%s" % alive(sid="t"))
print("resume_off=%s" % alive(cfg={"enabled": True, "resume": False}))
print("disabled=%s" % alive(cfg={"enabled": False, "resume": True}))
PY
)"
assert_eq "old_since=True none=True" "$(grep -E '^(old_since|none)=' <<<"$OW_G17" | tr '\n' ' ' | sed 's/ $//')" "O17 old or missing switch times keep the watch alive"
assert_eq "other_id=False resume_off=False disabled=False" "$(grep -E '^(other_id|resume_off|disabled)=' <<<"$OW_G17" | tr '\n' ' ' | sed 's/ $//')" "O17 a new switch id or a disabled setting ends the watch"
pass "O17 the watch does not end on time"

# O18: 실행기의 자동 전환도 watch_since를 now로 채운다.
ow_reset
ow_accounts 95 10
ow_run || fail "O18 runner exits 0"
assert_eq "number" "$(jq -r '.watch_since | type' "$OW_STATE")" "O18 watch_since is a number after the runner's switch"
assert_eq "$(jq '.last_switch_at' "$OW_STATE")" "$(jq '.watch_since' "$OW_STATE")" "O18 watch_since is the switch time"
pass "O18 the runner's own switch sets watch_since"

# O19: 같은 실행에서 수동 전환을 감지한 뒤 실행기가 곧바로 자동 전환하면 감시는 한 번만 뜨고 그 id는 실행기 전환의 것이다.
ow_reset
ow_accounts 95 10
ow_manual_state old1
ow_run || fail "O19 runner exits 0"
assert_eq "1" "$(ow_count '^select ')" "O19 the runner switched after the manual one"
assert_eq "1" "$(ow_spawns)" "O19 the watch is spawned once"
assert_eq "$(jq -r 'select(.kind == "switch") | .switch_id' "$OW_HIST")" "$(cat "$OW_SPAWN")" "O19 the watch id is the runner's switch id"
assert_eq "$(jq -r '.switch_id' "$OW_STATE")" "$(cat "$OW_SPAWN")" "O19 the state keeps that switch id"
pass "O19 a manual switch followed by an auto switch spawns one watch"

# O9: 순수 함수 — dialog_handles, 기본 SessionController.dialog_refs, OrcaSessions.dialog_refs의 목록 호출.
OW_G="$(ow_env python3 - "$ROOT/scripts/board" "$(ow_handle aa)" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1])
import account_host, account_host_orca as o
h = sys.argv[2]
M = o.DIALOG_TEXT
def lst(*terms): return {"ok": True, "result": {"terminals": list(terms)}}
cases = [
    ("str", lst({"handle": h, "preview": "x\n" + M + "\n❯ 1. Exit"})),
    ("list", lst({"handle": h, "preview": [M, "", "❯ 1. Exit"]})),
    ("menu", lst({"handle": h, "preview": "❯ 1. Exit Claude Code\n  2. Copy to b@example.com and continue"})),
    ("nopreview", lst({"handle": h})),
    ("notext", lst({"handle": h, "preview": "  done.\n❯ "})),
    ("badhandle", lst({"handle": "term_1", "preview": M})),
    ("broken", {"ok": False}),
    ("noterms", {"ok": True, "result": {}}),
    ("none", None),
]
for name, res in cases:
    print(f"{name}={json.dumps(o.dialog_handles(res))}")
print(f"base={json.dumps(account_host.SessionController().dialog_refs())}")
print(f"unreadable={json.dumps(o.OrcaSessions('/nonexistent/orca').dialog_refs())}")
PY
)"
assert_eq "str=[\"$OW_H_AA\"] list=[\"$OW_H_AA\"] menu=[\"$OW_H_AA\"]" "$(grep -E '^(str|list|menu)=' <<<"$OW_G" | tr '\n' ' ' | sed 's/ $//')" "O9 preview as a string, a list or a menu yields the handle"
assert_eq "nopreview=[] notext=[] badhandle=[]" "$(grep -E '^(nopreview|notext|badhandle)=' <<<"$OW_G" | tr '\n' ' ' | sed 's/ $//')" "O9 no preview, no text or a bad handle yields nothing"
assert_eq "broken=null noterms=null none=null" "$(grep -E '^(broken|noterms|none)=' <<<"$OW_G" | tr '\n' ' ' | sed 's/ $//')" "O9 a broken answer yields None"
assert_eq "base=[] unreadable=null" "$(grep -E '^(base|unreadable)=' <<<"$OW_G" | tr '\n' ' ' | sed 's/ $//')" "O9 the default controller has no dialogs, an unreadable list is None"
pass "O9 dialog handles from the terminal list"

# O20(#980): 같은 조직 — 첫 창에서 Copy를 고르면 Claude Code가 두 번째 창(`Copy this session to …?`, 커서 Go Back)을 띄운다.
# 커서를 Continue로 올리고 확인한 뒤에야 성공이다(Go Back에 Enter를 보내면 세션이 그대로 멈춘다).
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
OW_H_AA="$(ow_handle aa)"
ow_scr aa "" exit; ow_scr aa .on-down copy; ow_scr aa .on-cr goback; ow_scr aa .on-cr.next prompt; ow_scr aa .on-up continue
OW_TICKS=3 ow_watch || fail "O20 watch exits 0"
assert_eq "1" "$(ow_kind down)" "O20 the cursor moves to the Copy line once"
assert_eq "1" "$(ow_kind up)" "O20 the cursor moves up to Continue once"
assert_eq "2" "$(ow_kind cr)" "O20 one confirm on Copy and one on Continue"
assert_eq "0" "$(ow_violations)" "O20 no Enter over Exit or Go Back"
assert_eq "1" "$(ow_hist owner_copy)" "O20 one owner_copy in history"
assert_eq "0" "$(ow_hist owner_copy_skip)" "O20 no skip in history"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O20 the second copy dialog is moved to Continue before it is confirmed"

# O21(#980): 감시 시작 때 이미 두 번째 창이 떠 있어도(목록 preview에 두 번째 창 문구만 있음) 후보로 잡고 Continue로 넘긴다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:second
ow_scr aa "" goback; ow_scr aa .on-up continue; ow_scr aa .on-cr prompt
OW_TICKS=3 ow_watch || fail "O21 watch exits 0"
assert_eq "1" "$(ow_kind up)" "O21 the cursor moves up to Continue once"
assert_eq "1" "$(ow_kind cr)" "O21 one confirm on Continue"
assert_eq "0" "$(ow_kind down)" "O21 no first-dialog key"
assert_eq "0" "$(ow_violations)" "O21 no Enter over Go Back"
assert_eq "1" "$(ow_hist owner_copy)" "O21 owner_copy is recorded"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O21 a terminal that already shows the second dialog is picked up and continued"

# O22(#980): 두 번째 창이 남으면(Continue로 올렸는데 확인 뒤에도 창이 있음) 성공으로 기록하지 않고 처리 실패 사유를 남긴다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
ow_scr aa "" exit; ow_scr aa .on-down copy; ow_scr aa .on-cr goback
OW_TICKS=3 ow_watch || fail "O22 watch exits 0"
assert_eq "0" "$(ow_hist owner_copy)" "O22 no owner_copy ok while the second dialog stays"
assert_eq "1" "$(ow_hist owner_copy_skip)" "O22 one skip line"
assert_eq "$OW_WHY_FAIL" "$(ow_hist_for owner_copy_skip aa)" "O22 the failure reason, not the organization one"
assert_eq "0" "$(ow_violations)" "O22 no Enter over Go Back"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "O22 a second dialog that stays is a failure, not a success"

# O23(#980): 다른 조직이면 두 번째 창에도 키 0개, 조직 사유만 한 줄.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_B"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:second
ow_scr aa "" goback
OW_TICKS=3 ow_watch || fail "O23 watch exits 0"
assert_eq "0" "$(ow_sends)" "O23 no key for another organization"
assert_eq "$OW_WHY_ORG" "$(ow_hist_for owner_copy_skip aa)" "O23 the organization reason"
assert_eq "0" "$(ow_hist owner_copy)" "O23 no owner_copy"
pass "O23 the second dialog of another organization gets no key"

# O24(#980): 순수 함수 — dialog_handles가 두 번째 창 preview(`Copy this session to`+`Go Back`)를 후보로 잡는다.
OW_G24="$(ow_env python3 - "$ROOT/scripts/board" "$(ow_handle aa)" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1])
import account_host_orca as o
h = sys.argv[2]
def lst(*terms): return {"ok": True, "result": {"terminals": list(terms)}}
S = "Copy this session to b@example.com (Example Org)?\n  Continue\n❯ Go Back"
print("second=%s" % json.dumps(o.dialog_handles(lst({"handle": h, "preview": S}))))
print("second_list=%s" % json.dumps(o.dialog_handles(lst({"handle": h, "preview": S.split("\n")}))))
print("copy_only=%s" % json.dumps(o.dialog_handles(lst({"handle": h, "preview": "Copy this session to b@example.com (Example Org)?"}))))
PY
)"
assert_eq "second=[\"$OW_H_AA\"] second_list=[\"$OW_H_AA\"]" "$(grep -E '^(second|second_list)=' <<<"$OW_G24" | tr '\n' ' ' | sed 's/ $//')" "O24 the second dialog preview yields the handle"
assert_eq "copy_only=[]" "$(grep '^copy_only=' <<<"$OW_G24")" "O24 the question line alone is not a dialog"
pass "O24 dialog handles include the second dialog"

# W2(#1046): 재개가 건너뛴 대상은 감시가 처리한다. 재개가 아직 맡은 대상(전환 뒤 RESUME_WINDOW 안·targets·미전송·사유가
# '세션을 찾지 못함'이 아님)만 건드리지 않는다. $1=전환 뒤 지난 초 $2=skipped 사유(빈 문자열이면 없음)
ow_w2() {
  ow_reset
  ow_state "$OW_ORG_A" "$OW_ORG_A" "[\"$(ow_handle aa)\"]" "$1"
  if [ -n "$2" ]; then
    jq --arg h "$(ow_handle aa)" --arg why "$2" '.resume.skipped[$h] = $why' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE"
  fi
  ow_session aa | jq -s . >"$OW_SESS"
  ow_list aa:dialog
  ow_scr aa "" exit; ow_scr aa .on-down copy; ow_scr aa .on-cr prompt
  OW_TICKS=2 ow_watch || fail "W2 watch exits 0"
}
ow_w2 10 "세션을 찾지 못함"
assert_eq "1" "$(ow_hist owner_copy)" "W2 a target the resume could not find is handled by the watch"
assert_eq "1" "$(ow_kind cr)" "W2 one confirm key for the target the resume could not find"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
ow_w2 10 "입력 줄을 읽지 못함"
assert_eq "0" "$(ow_sends)" "W2 a target the resume still owns gets no key"
assert_eq "0" "$(ow_hist owner_copy)" "W2 no owner_copy for a target the resume still owns"
ow_w2 10 ""
assert_eq "0" "$(ow_sends)" "W2 an unsent target inside the resume window gets no key"
ow_w2 7200 ""
assert_eq "1" "$(ow_hist owner_copy)" "W2 an unsent target after the resume window is handled by the watch"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "W2 targets the resume skipped or left after its window are handled by the watch"

# W3(#1046): 복사 확인 창 처리에 실패하면 첫 실패와 마지막 시도 때 화면 끝부분(ANSI 없이 마지막 20줄, 2000자 이하)을
# owner-watch.json(600)의 failures[터미널]에 남긴다. history.jsonl(보드 표시)에는 화면을 싣지 않는다.
ow_reset
ow_state "$OW_ORG_A" "$OW_ORG_A"
ow_session aa | jq -s . >"$OW_SESS"
ow_list aa:dialog
OW_PAD="$(printf '%0150d' 0)"
jq -cn --arg m "$OW_DLG_MSG" --arg pad "$OW_PAD" '{ok:true,result:{terminal:{status:"running",
  tail:([range(30) | "line \(.) \u001b[31mred\u001b[0m \($pad)"] + [$m, "", "  1. Exit Claude Code", "  2. Copy to b@example.com and continue"])}}}' \
  >"$OW_SCREENS/$(ow_handle aa).json"
OW_TICKS=1 ow_watch || fail "W3 watch exits 0"
OW_REC="$OW_DATA/account-switch/owner-watch.json"
OW_H_AA="$(ow_handle aa)"
assert_eq "true" "$(jq --arg h "$OW_H_AA" '.failures[$h].first.tail | endswith("2. Copy to b@example.com and continue")' "$OW_REC")" "W3 the first failure keeps the screen end"
assert_eq "true" "$(jq --arg h "$OW_H_AA" '.failures[$h].first.tail | (length <= 2000) and ((split("\n") | length) <= 20)' "$OW_REC")" "W3 the screen end is capped at 20 lines and 2000 characters"
assert_eq "false" "$(jq --arg h "$OW_H_AA" '.failures[$h].first.tail | test("\u001b")' "$OW_REC")" "W3 the screen end has no ANSI escape"
assert_eq "string" "$(jq -r --arg h "$OW_H_AA" '.failures[$h].first.at | type' "$OW_REC")" "W3 the first failure has a time"
assert_eq "false" "$(jq --arg h "$OW_H_AA" '.failures[$h] | has("last")' "$OW_REC")" "W3 no last entry before the last try"
OW_TICKS=6 ow_watch || fail "W3 watch exits 0 on retries"
assert_eq "true" "$(jq --arg h "$OW_H_AA" '.failures[$h].last.tail | endswith("and continue")' "$OW_REC")" "W3 the last try keeps the screen end"
assert_eq "600" "$(stat -c %a "$OW_REC" 2>/dev/null || stat -f %Lp "$OW_REC")" "W3 the watch record stays private"
assert_eq "0" "$(jq -s '[.[] | select(has("tail") or has("failures"))] | length' "$OW_HIST")" "W3 history carries no screen"
assert_eq "0" "$(grep -c 'line 29' "$OW_HIST" || true)" "W3 history has no screen text"
OW_VIOLATIONS=$(( OW_VIOLATIONS + $(ow_violations) ))
pass "W3 a failed dialog keeps the screen end in the private watch record only"

# W4(#1046): 대상 settings.json 모두에 창 끄기 키가 켜져 있으면 실행기는 자동 전환·직접 전환 뒤 감시를 띄우지 않는다
# (state·resume 기록은 그대로). 일부만 켜져 있으면(partial) 지금처럼 띄운다.
ow_reset
ow_dialog_on
ow_accounts 95 10
ow_run || fail "W4 runner exits 0 on an auto switch"
assert_eq "1" "$(ow_count '^select ')" "W4 the runner switched"
assert_eq "0" "$(ow_spawns)" "W4 no watch after an auto switch with the dialog off"
assert_eq "$(jq -r 'select(.kind == "switch") | .switch_id' "$OW_HIST")" "$(jq -r '.resume.switch_id' "$OW_STATE")" "W4 the resume record is still written"
ow_reset
ow_dialog_on
ow_manual_state old1
ow_run || fail "W4 runner exits 0 on a manual switch"
assert_eq "0" "$(ow_spawns)" "W4 no watch after a manual switch with the dialog off"
[ "$(jq -r '.switch_id' "$OW_STATE")" != "old1" ] || fail "W4 a manual switch still gets a new switch id"
ow_reset
ow_dialog_on "$OW_X_HOME/settings.json"
ow_accounts 95 10
ow_run || fail "W4 runner exits 0 with the dialog off on some folders"
assert_eq "1" "$(ow_spawns)" "W4 the watch is spawned when only some folders turn the dialog off"
pass "W4 the runner spawns no watch when the account dialog is off everywhere"

# O2(전체): 모든 케이스에서 창 위 위반 0건.
assert_eq "0" "$OW_VIOLATIONS" "O2 no violation across cases"
pass "O2 no Enter over Exit in any case"

# T2(#1239): 옛 감시가 tick 중(terminal list 응답이 붙잡힘)일 때 switch_id가 바뀌어 새 감시가 뜨면, 새 감시는 interval+5초를 넘겨서도
# 옛 감시의 잠금을 기다렸다가 이어받는다 — 응답을 풀면 옛 감시는 끝나고 새 감시가 목록을 부르며 정확히 하나만 남는다.
# 대기 중에 새 감시의 switch_id가 무효가 되면 그 감시도 끝난다. 같은 switch_id의 중복 감시가 곧 끝나는 O6은 그대로다.
# $1=switch_id $2=pid 파일: 감시를 띄우고(간격 0.2초 → 잠금 대기 5.2초) pid 파일에 exec 뒤의 실제 파이썬 pid를 남긴다.
ow_watch_bg() {
  # shellcheck disable=SC2016  # $$·$1은 안쪽 bash가 펼친다(pid 파일에 exec 뒤 pid를 남긴다)
  ow_env HM_ACCOUNT_OWNER_WATCH_INTERVAL=0.2 HM_ACCOUNT_OWNER_WATCH_MAX_TICKS=100000 \
    bash -c 'echo $$ >"$1"; shift; exec "$@"' _ "$2" python3 "$ROOT/scripts/board/account_owner_watch.py" --switch-id "$1" >/dev/null 2>&1 &
}
ow_pid_alive() { local p; p="$(cat "$1" 2>/dev/null || true)"; [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
ow_pid_state() { if ow_pid_alive "$1"; then echo alive; else echo exited; fi; }
# $1=pid 파일 $2=최대 0.1초 단위 횟수: 끝날 때까지 기다린다
ow_wait_exit() { local _; for _ in $(seq 1 "$2"); do ow_pid_alive "$1" || return 0; sleep 0.1; done; }
ow_t2_stop() {
  local f p
  rm -f "$OW_HOLD"
  for f in "$OW_T/t2-old.pid" "$OW_T/t2-new.pid"; do
    p="$(cat "$f" 2>/dev/null || true)"
    if [ -n "$p" ]; then kill "$p" 2>/dev/null || true; fi
  done
}
# 옛 감시를 tick 중으로 만든 뒤 state의 switch_id를 sw2로 바꾸고 새 감시(sw2)를 띄운다
ow_t2_setup() {
  ow_reset
  rm -f "$OW_HOLD" "$OW_HOLD.started" "$OW_T"/t2-*.pid
  ow_state "$OW_ORG_A" "$OW_ORG_A"
  : >"$OW_HOLD"
  ow_watch_bg sw1 "$OW_T/t2-old.pid"
  for _ in $(seq 1 100); do [ -f "$OW_HOLD.started" ] && break; sleep 0.1; done
  [ -f "$OW_HOLD.started" ] || { ow_t2_stop; fail "T2 the old watch is inside a tick (expected=held terminal list actual=none)"; }
  jq '.switch_id = "sw2" | .resume.switch_id = "sw2"' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE"
  ow_watch_bg sw2 "$OW_T/t2-new.pid"
  for _ in $(seq 1 100); do [ -s "$OW_T/t2-new.pid" ] && break; sleep 0.1; done
}
ow_t2_setup
# "interval+5초(5.2초)를 넘겨도 살아 있음"을 보는 대기라 줄일 수 없다 — 5.2초에 잠금을 포기하면 끝나므로 1.3초 여유를 두고 6.5초 본다.
sleep 6.5
assert_eq "alive" "$(ow_pid_state "$OW_T/t2-new.pid")" "T2 the new watch outlives interval+5 seconds while the old watch is in its tick"
assert_eq "alive" "$(ow_pid_state "$OW_T/t2-old.pid")" "T2 the old watch is still in its tick"
assert_eq "1" "$(ow_count '^list$')" "T2 only the old watch has listed so far"
rm -f "$OW_HOLD"
ow_wait_exit "$OW_T/t2-old.pid" 100
assert_eq "exited" "$(ow_pid_state "$OW_T/t2-old.pid")" "T2 the old watch ends once its tick is done (its switch id is no longer current)"
for _ in $(seq 1 100); do [ "$(ow_count '^list$')" -ge 2 ] && break; sleep 0.1; done
OW_T2_LISTS="$(ow_count '^list$')"
[ "$OW_T2_LISTS" -ge 2 ] || { ow_t2_stop; fail "T2 the new watch lists after taking over (expected=at least 2 actual=$OW_T2_LISTS)"; }
assert_eq "alive" "$(ow_pid_state "$OW_T/t2-new.pid")" "T2 exactly one watch is left and it is the new one"
assert_eq "sw2" "$(jq -r '.switch_id' "$OW_DATA/account-switch/owner-watch.json")" "T2 the watch record belongs to the new switch id"
jq '.switch_id = "sw3" | .resume.switch_id = "sw3"' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE"
ow_wait_exit "$OW_T/t2-new.pid" 100
assert_eq "exited" "$(ow_pid_state "$OW_T/t2-new.pid")" "T2 the new watch ends on the next tick once its switch id is no longer current"
ow_t2_stop

# 새 감시가 잠금을 기다리는 동안 자기 switch_id가 무효가 되면 옛 감시가 아직 tick 중이어도 끝난다(영원히 기다리지 않는다).
ow_t2_setup
# 새 감시가 이미 잠금을 기다리는 중인지 보려는 최소 대기(파이썬 기동 몫).
sleep 1
jq '.switch_id = "sw3" | .resume.switch_id = "sw3"' "$OW_STATE" >"$OW_STATE.tmp" && mv "$OW_STATE.tmp" "$OW_STATE"
ow_wait_exit "$OW_T/t2-new.pid" 30
assert_eq "exited" "$(ow_pid_state "$OW_T/t2-new.pid")" "T2 a waiting watch ends when its switch id is no longer current"
assert_eq "alive" "$(ow_pid_state "$OW_T/t2-old.pid")" "T2 the old watch is still holding its tick then"
ow_t2_stop
pass "T2 a new watch waits out a long tick of the old watch and exactly one watch is left"

# T4(#1239): 직접 전환(active_seen이 지금 활성 계정과 다름)을 감지한 실행이 busy 세션 때문에 전환을 미뤄도(defer, 최소 유지 시간 0)
# 그 실행에서 확인 창 감시와 위임 세션 옮기기가 하나씩 뜬다 — 새 switch_id·watch_since·빈 targets의 resume을 저장하고 감시 id가 그 switch_id다.
# 다음 실행(같은 defer)은 같은 전환을 다시 처리하지 않는다.
ow_lines() { if [ -f "$1" ]; then grep -c . "$1" || true; else echo 0; fi; }
ow_t4_run() {
  ow_env HOME="$OW_T/home" CLAUDE_CONFIG_DIR="$OW_T/home/.claude" HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 python3 "$ROOT/scripts/board/account_switch.py"
}
OW_BG_SPAWN="$OW_T/bg-move-spawn.log"
ow_reset
rm -f "$OW_BG_SPAWN"
mkdir -p "$OW_T/home/.claude"
ow_accounts 95 10
jq '.defer_when_busy = true' "$OW_CFG" >"$OW_CFG.tmp" && mv "$OW_CFG.tmp" "$OW_CFG"
echo '[{"pid":4200,"status":"busy","sessionId":"x"}]' >"$OW_AGENTS_OUT"
ow_manual_state old1
ow_t4_run || fail "T4 runner exits 0"
assert_eq "0" "$(ow_count '^select ')" "T4 the busy session defers the switch (no select)"
assert_eq "1" "$(ow_hist manual)" "T4 the manual switch is noted"
assert_eq "1" "$(ow_hist defer)" "T4 the deferral is noted"
assert_eq "1" "$(ow_spawns)" "T4 one watch is spawned in the run that detected the manual switch"
assert_eq "1" "$(ow_lines "$OW_BG_SPAWN")" "T4 one bg move is spawned in that run"
OW_NEW_SID="$(jq -r '.switch_id // ""' "$OW_STATE")"
[ -n "$OW_NEW_SID" ] && [ "$OW_NEW_SID" != "old1" ] || fail "T4 a new switch id is made (expected=not old1 actual=$OW_NEW_SID)"
assert_eq "$OW_NEW_SID" "$(cat "$OW_SPAWN")" "T4 the watch id is the saved switch id"
assert_eq "$OW_NEW_SID" "$(jq -r '.switch_id' "$OW_BG_SPAWN")" "T4 the bg move id is the saved switch id"
assert_eq "$OW_A_HOME" "$(jq -r '.home' "$OW_BG_SPAWN")" "T4 the bg move targets the current account folder"
assert_eq "$OW_NEW_SID" "$(jq -r '.resume.switch_id' "$OW_STATE")" "T4 resume carries the new switch id"
assert_eq "[]" "$(jq -c '.resume.targets' "$OW_STATE")" "T4 no resume targets"
assert_eq "number" "$(jq -r '.watch_since | type' "$OW_STATE")" "T4 watch_since is a number"
assert_eq "false" "$(jq 'has("last_switch_at")' "$OW_STATE")" "T4 last_switch_at stays absent (the runner did not switch)"
ow_t4_run || fail "T4 runner exits 0 on the next run"
assert_eq "1" "$(ow_spawns)" "T4 the next run does not spawn the watch again"
assert_eq "1" "$(ow_lines "$OW_BG_SPAWN")" "T4 the next run does not spawn the bg move again"
assert_eq "1" "$(ow_hist manual)" "T4 the manual switch is noted once"
assert_eq "0" "$(ow_count '^select ')" "T4 still no select"
pass "T4 a deferred run still spawns the watch and the bg move for a manual switch it detected"

# O11: 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/scripts/board/account_owner_watch.py" "$ROOT/scripts/board/account_switch.py" \
  "$ROOT/scripts/board/account_host.py" "$ROOT/scripts/board/account_host_orca.py" "$ROOT/docs/configuration.md" \
  "$ROOT/changelog.d/934-idle-owner-dialog.md" "$ROOT/changelog.d/947-manual-switch-owner-watch.md" "$ROOT/tests/board-account-owner.sh" \
  "$ROOT/scripts/board/account_dialog.py" "$ROOT/changelog.d/1046-account-dialog.md" >/dev/null || fail "O11 identifier scan passes"
pass "O11 identifier scan"

finish_tests
