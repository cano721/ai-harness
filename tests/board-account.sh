#!/usr/bin/env bash
# 회귀 테스트 — Claude 계정 자동 전환(#738): 실행기 scripts/board/account_switch.py의 규칙·미루기·재개,
# 호스트 경계(account_host·account_host_orca의 Orca 사용량 해석), `claude agents --json`으로 보는 바쁜 세션,
# 보드 하네스 설정 > 개인 API(GET·POST /settings/account-switch, GET /settings의 account_switch)와 늘 보이는 개인 탭, detect·setup 안내,
# schedule.sh install-account-switch, '다른 계정 세션' 확인 창 끄기(dialog on|off|status·보드·setup, #1046), 식별자 검사.
# 가짜 orca를 PATH 앞에 두고 호출을 기록한다.
# 실행: bash tests/run.sh board-account
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AS_T="$TEST_TMP/board-account"
AS_DATA="$AS_T/data"
AS_BIN="$AS_T/bin"
AS_LOG="$AS_T/orca-calls.log"
AS_MODEL="$AS_T/accounts-model.json"
AS_SCREENS="$AS_T/screens"
AS_SESS="$AS_T/sessions.json"
AS_KEYLOG="$AS_T/orca-sends.log"
AS_AGENTS_OUT="$AS_T/claude-agents.json"
AS_AGENTS_RC="$AS_T/claude-agents.rc"
AS_CLAUDE_ENV="$AS_T/claude-env.log"
AS_STATE="$AS_DATA/account-switch/state.json"
AS_HIST="$AS_DATA/account-switch/history.jsonl"
AS_CFG="$AS_DATA/account-switch.json"
mkdir -p "$AS_BIN" "$AS_DATA" "$AS_SCREENS" "$AS_T/agents"
: >"$AS_LOG"
: >"$AS_KEYLOG"
echo '[]' >"$AS_SESS"

# 가짜 orca: 계정 모델($AS_MODEL: {active, reading, accounts:[{id, email, label?, home, needsSignIn?,
#   rate:{status, session?, weekly?, sessionResetsAt?, weeklyResetsAt?, updatedAt?, extra?}}]})을
# (sessionResetsAt·weeklyResetsAt은 창의 resetsAt, updatedAt은 rateLimits 객체의 updatedAt, extra는 rateLimits에 그대로 더할 창·객체 — #819)
# 실제 `orca account list --json` 구조(result.claude.accounts·activeAccountId, rateLimits.claude(+readingAccount)·inactiveClaudeAccounts)로 낸다.
# rateLimits.claude의 값은 활성 계정 것이고 주인 표시는 reading이다. select는 기록하고 활성 계정을 옮긴다(사용량 위치도 함께 옮겨진다).
# terminal send는 기록, read는 화면 fixture. send는 두 곳에 남긴다(#919).
#  - $AS_LOG: 문구 전송만 `terminal send <핸들> <문구>`로(키 입력 \x1b[B·\x1b[A·\r은 여기 없음).
#  - $AS_KEYLOG: 모든 전송을 `<핸들> kind=<text|down|up|cr|other> enter=<0|1> dialog=<0|1> cursor=<exit|copy|continue|goback|none>`로 —
#    dialog·cursor는 전송 시점의 화면(계정 확인 창이 떠 있는지, ❯ 줄이 `and continue` 줄인지)이다.
# 화면 반응: send를 받으면 $screens/<핸들>.on-<kind>.json이 있으면 그 파일로 현재 화면(<핸들>.json)을 교체하고 지운다(한 번만).
cat >"$AS_BIN/orca" <<EOF
#!/usr/bin/env bash
log="$AS_LOG"; keylog="$AS_KEYLOG"; model="$AS_MODEL"; screens="$AS_SCREENS"
EOF
cat >>"$AS_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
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
      *) k=text; echo "terminal send $h $t" >>"$log" ;;
    esac
    echo "$h kind=$k enter=$en dialog=$dlg cursor=$cur" >>"$keylog"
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
# 가짜 claude: `claude agents --json`은 $AS_AGENTS_OUT을 내고 $AS_AGENTS_RC로 끝나며, 받은 CLAUDE_CONFIG_DIR을 기록한다.
cat >"$AS_BIN/claude" <<EOF
#!/usr/bin/env bash
out="$AS_AGENTS_OUT"; rc="$AS_AGENTS_RC"; envlog="$AS_CLAUDE_ENV"
EOF
cat >>"$AS_BIN/claude" <<'EOF'
if [[ "$1" == agents ]]; then
  echo "${CLAUDE_CONFIG_DIR:-<default>}" >>"$envlog"
  cat "$out"
  exit "$(cat "$rc")"
fi
exit 1
EOF
chmod +x "$AS_BIN/orca" "$AS_BIN/claude"

AS_PRI_HOME="$AS_T/profiles/claude-profiles/p1/home"
AS_B_HOME="$AS_T/profiles/claude-profiles/p2/home"
AS_C_HOME="$AS_T/profiles/claude-profiles/p3/home"
AS_OTHER_HOME="$AS_T/profiles/claude-profiles/p9/home"
mkdir -p "$AS_PRI_HOME" "$AS_B_HOME" "$AS_C_HOME" "$AS_OTHER_HOME"
# 계정 모델: $1=활성 계정 키(a|b|c) $2..$4 = a·b·c 사용량 $5=ID 접미사(재등록 흉내).
# 사용량: "S/W"(session·weekly), "S"(session만), ""(status ok인데 값 없음), "rl"(status rate_limited). x는 늘 status error.
as_accounts() {
  local sfx="${5:-1}"
  jq -n --arg act "$1" --arg ua "$2" --arg ub "$3" --arg uc "$4" --arg s "$sfx" \
    --arg ph "$AS_PRI_HOME" --arg bh "$AS_B_HOME" --arg ch "$AS_C_HOME" --arg oh "$AS_OTHER_HOME" '
    def id($n): "0000000\($n)-0000-4000-8000-00000000000\($s)";
    def r($v): if $v == "rl" then {status: "rate_limited"} elif $v == "" then {status: "ok"}
      else ($v | split("/")) as $p | {status: "ok", session: ($p[0] | tonumber)}
        + (if ($p | length) > 1 then {weekly: ($p[1] | tonumber)} else {} end) end;
    {active: (if $act == "a" then id(1) elif $act == "b" then id(2) else id(3) end), reading: null,
     accounts: [
       {id: id(1), email: "a@example.com", home: $ph, rate: r($ua)},
       {id: id(2), email: "b@example.com", home: $bh, rate: r($ub)},
       {id: id(3), email: "c@example.com", label: "acme-work", home: $ch, rate: r($uc)},
       {id: id(9), email: "x@example.com", home: $oh, rate: {status: "error"}}]}' >"$AS_MODEL"
}
as_model() { jq "$@" "$AS_MODEL" >"$AS_MODEL.tmp" && mv "$AS_MODEL.tmp" "$AS_MODEL"; }
# 설정: $1=enabled $2=min_hold_minutes [$3=defer] [$4=resume]
as_settings() {
  jq -n --argjson on "$1" --argjson hold "$2" --argjson defer "${3:-false}" --argjson resume "${4:-false}" \
    '{enabled:$on, primary:"a@example.com", secondaries:["b@example.com","acme-work"], switch_at:80, secondary_max:90,
      return_below:30, min_hold_minutes:$hold, defer_when_busy:$defer, resume:$resume}' >"$AS_CFG"
}
as_run() {
  env PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="${AS_ORCA:-$AS_BIN/orca}" HARNESS_METRICS_DIR="$AS_DATA" \
    HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AS_SESS" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$AS_T/owner-watch-spawn.log" HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$AS_T/bg-move-spawn.log" \
    HARNESS_CLAUDE_SETTINGS="$AS_T/settings.json" HARNESS_CLAUDE_JSON="$AS_T/claude.json" python3 "$ROOT/scripts/board/account_switch.py" "$@"
}
# $1=claude agents 출력 [$2=종료 코드]
as_agents() { printf '%s\n' "$1" >"$AS_AGENTS_OUT"; echo "${2:-0}" >"$AS_AGENTS_RC"; }
as_reset() {
  rm -rf "$AS_DATA/account-switch" "$AS_CFG"; : >"$AS_LOG"; : >"$AS_KEYLOG"; echo '[]' >"$AS_SESS"; : >"$AS_CLAUDE_ENV"; as_agents '[]'
}
as_selects() { grep -c '^account select' "$AS_LOG" || true; }
as_sends() { grep -c '^terminal send' "$AS_LOG" || true; }
# 세션 항목(보드 status 모양, 호스트 참조 host_ref): $1=핸들 끝 두 자리 [$2=jq 덧붙일 객체]
as_session() {
  local extra='{}'
  [ -z "${2:-}" ] || extra="$2"
  jq -cn --arg h "term_00000000-0000-4000-8000-0000000000$1" --argjson extra "$extra" \
    '{section:"work", kind:"agent", live:true, status:"idle", state:"done", host_ref:$h, config_dir:null} + $extra'
}
as_handle() { printf 'term_00000000-0000-4000-8000-0000000000%s' "$1"; }

# A1: 설정 파일이 없으면 기본 계정 사용량이 99%여도 select를 부르지 않는다.
as_reset
as_accounts a 99 10 10
as_run || fail "runner exits 0 without settings"
assert_eq "0" "$(as_selects)" "no settings means no account select"
pass "A1 no settings, no switch"

# A2: 꺼져 있으면 select 0번.
as_reset
as_accounts a 99 10 10
as_settings false 0
as_run || fail "runner exits 0 when disabled"
assert_eq "0" "$(as_selects)" "disabled settings mean no account select"
pass "A2 disabled, no switch"

# A3(실행기): 지원 호스트가 없으면(Orca CLI 없음) 조용히 exit 0, 계정 선택도 없다.
as_reset
as_accounts a 99 10 10
as_settings true 0
AS_ERR="$(AS_ORCA=/nonexistent/orca as_run 2>&1 >/dev/null)" || fail "runner exits 0 without Orca"
assert_eq "" "$AS_ERR" "runner is silent without Orca"
assert_eq "0" "$(as_selects)" "no Orca, no select"
pass "A3 runner is silent without Orca"

# A4: 이메일로 저장한 설정은 그대로, 계정을 다시 등록해 ID만 바뀌어도 새 ID로 select한다.
as_reset
as_accounts a 60/95 10/20 10 7
as_settings true 0
as_run || fail "runner exits 0 on switch"
assert_eq "account select 00000002-0000-4000-8000-000000000007" "$(grep '^account select' "$AS_LOG")" "select uses the account's current id"
assert_contains "$(<"$AS_HIST")" '"kind": "switch"' "the switch is in history"
case "$(<"$AS_HIST")" in *"b@example.com"*) fail "history masks the email" ;; esac
assert_contains "$(<"$AS_HIST")" 'b***@example.com' "history keeps a masked email"
pass "A4 accounts are matched by email, not id"

# A5: 전환 때 턴이 돌던 세션 2개만 재개 대상이다(claude agents에는 busy가 없어 보드 세션 상태로 고른다). select한 실행에서는 보내지 않고(Orca가 세션을 다시 띄우는 중일 수 있음),
# 그 뒤 실행기를 3번 더 돌려도 대상 세션마다 send는 정확히 1번. 원래 쉬던 세션(03)·전환 뒤 새로 연 세션(04)에는 보내지 않는다.
as_reset
as_accounts a 95/50 10 10
as_settings true 0 false true
AS_BUSY='{"status":"busy","state":"running"}'
{ as_session 01 "$AS_BUSY"; as_session 02 "$AS_BUSY"; as_session 03; } | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "one switch"
assert_eq "0" "$(as_sends)" "no resume in the run that switched"
assert_eq "$(as_handle 01) $(as_handle 02)" "$(jq -r '.resume.targets | join(" ")' "$AS_STATE")" "targets are the sessions busy at the switch"
{ as_session 01; as_session 02; as_session 03; as_session 04; } | jq -s . >"$AS_SESS"
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "1" "$(as_selects)" "still one switch"
assert_eq "2" "$(as_sends)" "each cut session gets one resume"
assert_contains "$(<"$AS_LOG")" "terminal send $(as_handle 01) 이어서 진행해 주세요" "the resume text goes to the session terminal"
assert_contains "$(<"$AS_LOG")" "terminal send $(as_handle 02) 이어서 진행해 주세요" "the second cut session is resumed"
case "$(<"$AS_LOG")" in *"$(as_handle 03)"*|*"$(as_handle 04)"*) fail "sessions idle before the switch or opened after it get no resume" ;; esac
assert_eq "2" "$(jq '.resume.sent | length' "$AS_STATE")" "sent sessions are keyed by switch id"
pass "A5 resume only sessions cut by the switch, at most once each"

# A6: 보조 계정 사용 중, 기본 계정 사용량이 복귀 임계값 위아래로 오르내림 — 최소 유지 시간 안에는 0번, 지나면 많아야 1번.
as_reset
as_settings true 60
as_accounts b 50 10 10
mkdir -p "$AS_DATA/account-switch"
jq -n --argjson now "$(date +%s)" '{last_switch_at:$now, switch_id:"s0"}' >"$AS_STATE"
for u in 10 50 10 50 10; do
  jq --argjson u "$u" '.accounts[0].rate = {status: "ok", session: 5, weekly: $u}' "$AS_MODEL" >"$AS_MODEL.tmp" && mv "$AS_MODEL.tmp" "$AS_MODEL"
  as_run || fail "runner run"
done
assert_eq "0" "$(as_selects)" "no return within the minimum hold"
jq --argjson t "$(( $(date +%s) - 7200 ))" '.last_switch_at = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
for u in 10 50 10 50 10; do
  jq --argjson u "$u" '.accounts[0].rate = {status: "ok", session: 5, weekly: $u}' "$AS_MODEL" >"$AS_MODEL.tmp" && mv "$AS_MODEL.tmp" "$AS_MODEL"
  as_run || fail "runner run"
done
assert_eq "1" "$(as_selects)" "at most one return after the hold"
assert_eq "account select 00000001-0000-4000-8000-000000000001" "$(grep '^account select' "$AS_LOG")" "the return goes to the primary"
pass "A6 hysteresis and minimum hold stop flapping"

# A7: 전환 때 턴이 돌던 세션 중 다른 계정 고정·busy·선택 대화상자·입력 중인 세션은 건너뛰고 이유를 남긴다. 정상 세션에만 send.
# 전환 전에 쉬던 세션(16)은 대상이 아니라 건너뜀 이력에도 남지 않는다.
as_reset
as_accounts a 95 10 10
as_settings true 0 false true
jq -cn --arg h "$(as_handle 14)" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["output","❯ half typed"]}}}' >"$AS_SCREENS/$(as_handle 14).json"
for n in 11 12 13 14 15; do as_session "$n" "$AS_BUSY"; done | { cat; as_session 16; } | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "0" "$(as_sends)" "no resume in the run that switched"
{
  as_session 11 "$(jq -cn --arg d "$AS_OTHER_HOME" '{config_dir:$d}')"
  as_session 12 '{"status":"busy","state":"running"}'
  as_session 13 '{"status":"waiting","state":"needs_human"}'
  as_session 14
  as_session 15 "$(jq -cn --arg d "$AS_PRI_HOME" '{config_dir:$d}')"
  as_session 16
} | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "1" "$(as_sends)" "only the clean session gets a resume"
assert_contains "$(<"$AS_LOG")" "terminal send $(as_handle 15)" "the clean session is resumed"
AS_SKIPS="$(jq -r 'select(.kind == "resume_skip") | "\(.terminal[-2:])=\(.reason)"' "$AS_HIST" | sort | tr '\n' ' ')"
assert_eq "11=다른 계정으로 고정된 세션 12=작업 중인 세션 13=선택 대화상자·답을 기다리는 세션 14=입력창에 쓰던 글이 있는 세션 " "$AS_SKIPS" "skipped sessions keep their reason"
pass "A7 resume skips pinned, busy, dialog and typing sessions"

# A7b(#818): 다시 뜨는 중이라 화면에 프롬프트 줄이 없는 세션에는 보내지 않고(입력 줄을 읽지 못함), 프롬프트가 보이면 그때 보낸다.
# 대상인데 세션 목록에 없는 세션(핸들이 바뀌었거나 사라짐)은 '세션을 찾지 못함'을 전환마다 한 번만 남긴다.
as_reset
as_accounts a 95 10 10
as_settings true 0 false true
{ as_session 31 "$AS_BUSY"; as_session 32 "$AS_BUSY"; } | jq -s . >"$AS_SESS"
as_run || fail "runner run"
jq -cn --arg h "$(as_handle 31)" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["Starting Claude Code..."]}}}' >"$AS_SCREENS/$(as_handle 31).json"
as_session 31 | jq -s . >"$AS_SESS"
as_run || fail "runner run"
as_run || fail "runner run"
assert_eq "0" "$(as_sends)" "no resume while the prompt line is not on screen"
AS_SKIPS="$(jq -r 'select(.kind == "resume_skip") | "\(.terminal[-2:])=\(.reason)"' "$AS_HIST" | sort | tr '\n' ' ')"
assert_eq "31=입력 줄을 읽지 못함 32=세션을 찾지 못함 " "$AS_SKIPS" "unreadable and missing targets are recorded once"
rm -f "$AS_SCREENS/$(as_handle 31).json"
as_run || fail "runner run"
assert_eq "1" "$(as_sends)" "the resume goes once the prompt is back"
assert_contains "$(<"$AS_LOG")" "terminal send $(as_handle 31)" "the restarted session is resumed"
pass "A7b resume waits for the prompt line and records missing targets"

# #919 계정 확인 창(`This session belongs to another account`): 전환 뒤 재개를 보내면 Claude Code가 이 창을 띄운다.
# 메뉴 기본은 `Exit Claude Code`라 Enter를 그냥 보내면 세션이 끝난다. 같은 조직이면 `Copy to … and continue`를 골라 이어 가고,
# 다른 조직·조직을 모르면 키를 하나도 보내지 않는다. 가짜 orca는 send마다 화면을 <핸들>.on-<kind>.json으로 바꾼다.
AS_ORG_A="00000000-0000-4000-8000-0000000000aa"
AS_ORG_B="00000000-0000-4000-8000-0000000000bb"
AS_DLG_MSG="This session belongs to another account"
# $1=파일 $2=exit(커서가 Exit) | copy(커서가 Copy) | goback·continue(두 번째 창, 커서가 Go Back·Continue) | prompt(빈 프롬프트)
as_scr() {
  case "$2" in
    exit) jq -cn --arg m "$AS_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","❯ 1. Exit Claude Code","  2. Copy to b@example.com and continue"]}}}' >"$1" ;;
    copy) jq -cn --arg m "$AS_DLG_MSG" '{ok:true,result:{terminal:{status:"running",tail:[$m,"","  1. Exit Claude Code","❯ 2. Copy to b@example.com and continue"]}}}' >"$1" ;;
    goback) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["Copy this session to b@example.com (Example Org)?","  Continue","❯ Go Back"]}}}' >"$1" ;;
    continue) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["Copy this session to b@example.com (Example Org)?","❯ Continue","  Go Back"]}}}' >"$1" ;;
    *) jq -cn '{ok:true,result:{terminal:{status:"running",tail:["  done.","❯ "]}}}' >"$1" ;;
  esac
}
# $1=a 계정 조직 $2=b 계정 조직(빈 문자열이면 organizationUuid 없음)
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_orgs() {
  as_model --arg a "$1" --arg b "$2" '(if $a != "" then .accounts[0].organizationUuid = $a else . end) | (if $b != "" then .accounts[1].organizationUuid = $b else . end)'
}
# 세션 $1이 전환 때 일하던 상태에서 전환(a→b)하고, 전환 뒤 쉬는 세션으로 바꿔 둔다. $2·$3=조직
as_dlg_switch() {
  as_reset
  as_accounts a 95 10 10
  as_settings true 0 false true
  as_orgs "$2" "$3"
  as_session "$1" "$AS_BUSY" | jq -s . >"$AS_SESS"
  as_run || fail "runner run"
  as_session "$1" | jq -s . >"$AS_SESS"
}
as_kind_count() { grep -c " kind=$1 " "$AS_KEYLOG" || true; }
# 창이 보이는 화면에서 보낸 --enter·문구, 또는 커서가 Copy 줄이 아닌 화면에서 보낸 \r의 수
as_dialog_violations() { grep 'dialog=1' "$AS_KEYLOG" | grep -cE 'enter=1|kind=text|kind=cr .*cursor=(exit|none|goback)' || true; }
as_hist_count() { jq -s --arg k "$1" '[.[] | select(.kind == $k)] | length' "$AS_HIST"; }
as_skip_why() { jq -r --arg t "$1" 'select(.kind == "resume_skip" and (.terminal | endswith($t))) | .reason' "$AS_HIST"; }
AS_WHY_ORG="다른 조직 계정의 대화라 복사 확인 창을 그대로 둠"
AS_WHY_FAIL="복사 확인 창을 처리하지 못함"

# A7c: 같은 조직 — 재개 문구를 보낸 뒤 확인 창이 뜨면 Copy 줄로 옮기고 확인한 다음 문구를 한 번 더 보낸다. 창이 있는 화면에는 Enter·문구를 보내지 않는다.
as_dlg_switch 41 "$AS_ORG_A" "$AS_ORG_A"
AS_H41="$(as_handle 41)"
as_scr "$AS_SCREENS/$AS_H41.on-text.json" exit
as_scr "$AS_SCREENS/$AS_H41.on-down.json" copy
as_scr "$AS_SCREENS/$AS_H41.on-cr.json" prompt
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "1" "$(as_kind_count down)" "A7c the cursor moves to the Copy line once"
assert_eq "1" "$(as_kind_count cr)" "A7c one confirm key is sent"
assert_eq "0" "$(as_dialog_violations)" "A7c nothing but the confirm on the Copy line is sent over the dialog"
assert_eq "2" "$(as_sends)" "A7c the resume text goes before the dialog and again after it"
assert_eq "$AS_H41" "$(jq -r '.resume.sent[]' "$AS_STATE")" "A7c the session is sent"
assert_eq "1" "$(as_hist_count resume)" "A7c one resume in history"
assert_eq "0" "$(as_hist_count resume_skip)" "A7c no skip in history"
pass "A7c same organization accepts the copy dialog and resends"

# A7d: 같은 조직, 보내기 전부터 창이 떠 있음 — 창에는 문구를 보내지 않고 선택한 뒤 문구를 한 번 보낸다.
as_dlg_switch 42 "$AS_ORG_A" "$AS_ORG_A"
AS_H42="$(as_handle 42)"
as_scr "$AS_SCREENS/$AS_H42.json" exit
as_scr "$AS_SCREENS/$AS_H42.on-down.json" copy
as_scr "$AS_SCREENS/$AS_H42.on-cr.json" prompt
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "" "$(as_skip_why 42)" "A7d the dialog is not read as typed text"
assert_eq "1" "$(as_kind_count down)" "A7d the cursor moves to the Copy line once"
assert_eq "1" "$(as_kind_count cr)" "A7d one confirm key is sent"
assert_eq "0" "$(as_dialog_violations)" "A7d nothing but the confirm on the Copy line is sent over the dialog"
assert_eq "1" "$(as_sends)" "A7d the resume text goes once after the dialog is gone"
assert_eq "$AS_H42" "$(jq -r '.resume.sent[]' "$AS_STATE")" "A7d the session is sent"
pass "A7d same organization with a dialog already up"

# A7e: 다른 조직이거나 조직을 모르면 창을 그대로 두고 키를 하나도 보내지 않는다. 사유는 세션당 한 번.
for AS_CASE in "다른 조직:$AS_ORG_A:$AS_ORG_B:43" "조직 모름:$AS_ORG_A::44" "둘 다 모름:::45"; do
  IFS=: read -r AS_NAME AS_OA AS_OB AS_N <<<"$AS_CASE"
  as_dlg_switch "$AS_N" "$AS_OA" "$AS_OB"
  as_scr "$AS_SCREENS/$(as_handle "$AS_N").json" exit
  for _ in 1 2 3; do as_run || fail "runner run"; done
  assert_eq "0" "$(wc -l <"$AS_KEYLOG" | tr -d ' ')" "A7e $AS_NAME: no key and no text is sent"
  assert_eq "0" "$(as_sends)" "A7e $AS_NAME: no resume text"
  assert_eq "$AS_WHY_ORG" "$(as_skip_why "$AS_N")" "A7e $AS_NAME: one skip with the organization reason"
  assert_eq "0" "$(jq '.resume.sent | length' "$AS_STATE")" "A7e $AS_NAME: not marked sent"
done
pass "A7e other or unknown organization leaves the dialog alone"

# A7f: 선택했는데도 창이 남으면 sent가 아니고 사유를 한 번 남긴다. 다음 실행에서 창이 사라지면 문구를 보내고,
# 전환 1시간이 지났으면 아무것도 보내지 않는다.
as_dlg_switch 46 "$AS_ORG_A" "$AS_ORG_A"
AS_H46="$(as_handle 46)"
as_scr "$AS_SCREENS/$AS_H46.json" exit
as_scr "$AS_SCREENS/$AS_H46.on-down.json" copy
as_run || fail "runner run"
assert_eq "0" "$(as_dialog_violations)" "A7f nothing but the confirm on the Copy line is sent over the dialog"
assert_eq "0" "$(as_sends)" "A7f no resume text while the dialog stays"
assert_eq "0" "$(jq '.resume.sent | length' "$AS_STATE")" "A7f not marked sent"
as_run || fail "runner run"
as_run || fail "runner run"
assert_eq "0" "$(as_dialog_violations)" "A7f retries do not send over the dialog"
assert_eq "$AS_WHY_FAIL" "$(as_skip_why 46)" "A7f one skip with the failure reason"
AS_SENDS_BEFORE="$(wc -l <"$AS_KEYLOG" | tr -d ' ')"
jq --argjson t "$(( $(date +%s) - 7200 ))" '.last_switch_at = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
as_scr "$AS_SCREENS/$AS_H46.json" prompt
as_run || fail "runner run"
assert_eq "$AS_SENDS_BEFORE" "$(wc -l <"$AS_KEYLOG" | tr -d ' ')" "A7f nothing is sent after the resume window"
assert_eq "0" "$(as_sends)" "A7f no resume text after the resume window"
jq --argjson t "$(date +%s)" '.last_switch_at = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
as_run || fail "runner run"
assert_eq "1" "$(as_sends)" "A7f the resume text goes once the dialog is gone"
assert_eq "$AS_H46" "$(jq -r '.resume.sent[]' "$AS_STATE")" "A7f the session is sent"
assert_eq "0" "$(as_dialog_violations)" "A7f no key over a dialog at any point"
pass "A7f a dialog that stays is retried within the window"

# A7g: 순수 함수·호스트 경계 — parse_list의 org, account_dialog(tail), 창 화면에서 draft는 None, 세션 account_dialog 판정.
as_scr "$AS_SCREENS/$(as_handle 51).json" exit
as_scr "$AS_SCREENS/$(as_handle 52).json" prompt
AS_G="$(env PATH="$AS_BIN:$PATH" python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_host_orca as o
def t(name, fn):
    try:
        print("%s=%s" % (name, fn()))
    except Exception as e:
        print("%s=ERR:%s" % (name, type(e).__name__))
def acc(**kw):
    return dict({"id": "i", "email": "a@example.com"}, **kw)
res = {"ok": True, "result": {"claude": {"accounts": [
    acc(id="1", organizationUuid="00000000-0000-4000-8000-0000000000aa"), acc(id="2", organizationUuid=""),
    acc(id="3"), acc(id="4", organizationUuid=None), acc(id="5", organizationUuid=7)]}}}
t("org", lambda: ",".join(str(a["org"]) for a in o.parse_list(res)["accounts"]))
M = "This session belongs to another account"
exit_ = [M, "", "❯ 1. Exit Claude Code", "  2. Copy to b@example.com and continue"]
copy_ = [M, "", "  1. Exit Claude Code", "❯ 2. Copy to b@example.com and continue"]
t("dlg_exit", lambda: bool(o.account_dialog(exit_)))
t("dlg_copy", lambda: bool(o.account_dialog(copy_)))
t("dlg_prompt", lambda: o.account_dialog(["  done.", "❯ "]))
t("dlg_no_menu", lambda: o.account_dialog([M, "", "❯ 1. Exit Claude Code"]))
t("dlg_no_msg", lambda: o.account_dialog(["❯ 1. Exit Claude Code", "  2. Copy to b@example.com and continue"]))
exe = sys.argv[2]
s = o.OrcaSessions(exe)
t("draft_dialog", lambda: s.draft(sys.argv[3]))
t("draft_prompt", lambda: repr(s.draft(sys.argv[4])))
t("sess_dialog", lambda: s.account_dialog(sys.argv[3]))
t("sess_prompt", lambda: s.account_dialog(sys.argv[4]))
t("sess_unreadable", lambda: o.OrcaSessions("/nonexistent/orca").account_dialog(sys.argv[3]))
' "$ROOT/scripts/board" "$AS_BIN/orca" "$(as_handle 51)" "$(as_handle 52)" 2>&1)"
assert_eq "org=00000000-0000-4000-8000-0000000000aa,None,None,None,None" "$(grep '^org=' <<<"$AS_G")" "A7g parse_list carries a non-empty organizationUuid, else None"
assert_eq "dlg_exit=True dlg_copy=True dlg_prompt=None dlg_no_menu=None dlg_no_msg=None" "$(grep '^dlg_' <<<"$AS_G" | tr '\n' ' ' | sed 's/ $//')" "A7g account_dialog tells the dialog from other screens"
assert_eq "draft_dialog=None draft_prompt='' sess_dialog=True sess_prompt=False sess_unreadable=None" "$(grep -E '^(draft|sess)_' <<<"$AS_G" | tr '\n' ' ' | sed 's/ $//')" "A7g draft ignores the dialog and the session check answers True/False/None"
pass "A7g organization parsing and dialog detection"

# A7h(#980): 첫 창에서 Copy를 고르면 두 번째 창(`Copy this session to …?`, 커서 Go Back)이 뜬다. Continue로 올려 확인한 뒤에야
# 문구를 다시 보낸다 — 창이 남은 채 sent로 기록하지 않는다.
as_dlg_switch 53 "$AS_ORG_A" "$AS_ORG_A"
AS_H53="$(as_handle 53)"
as_scr "$AS_SCREENS/$AS_H53.on-text.json" exit
as_scr "$AS_SCREENS/$AS_H53.on-down.json" copy
as_scr "$AS_SCREENS/$AS_H53.on-cr.json" goback
as_scr "$AS_SCREENS/$AS_H53.on-cr.next.json" prompt
as_scr "$AS_SCREENS/$AS_H53.on-up.json" continue
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "1" "$(as_kind_count down)" "A7h the cursor moves to the Copy line once"
assert_eq "1" "$(as_kind_count up)" "A7h the cursor moves up to Continue once"
assert_eq "2" "$(as_kind_count cr)" "A7h one confirm on Copy and one on Continue"
assert_eq "0" "$(as_dialog_violations)" "A7h no Enter over Exit or Go Back"
assert_eq "2" "$(as_sends)" "A7h the resume text goes before the dialogs and again after them"
assert_eq "$AS_H53" "$(jq -r '.resume.sent[]' "$AS_STATE")" "A7h the session is sent"
assert_eq "0" "$(as_hist_count resume_skip)" "A7h no skip in history"
pass "A7h the second copy dialog is moved to Continue and confirmed"

# A7i(#980): 보내기 전부터 두 번째 창이 떠 있으면 문구를 창에 보내지 않고 Continue를 고른 뒤 문구를 한 번 보낸다.
as_dlg_switch 54 "$AS_ORG_A" "$AS_ORG_A"
AS_H54="$(as_handle 54)"
as_scr "$AS_SCREENS/$AS_H54.json" goback
as_scr "$AS_SCREENS/$AS_H54.on-up.json" continue
as_scr "$AS_SCREENS/$AS_H54.on-cr.json" prompt
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "" "$(as_skip_why 54)" "A7i the second dialog is not read as typed text"
assert_eq "1" "$(as_kind_count up)" "A7i the cursor moves up to Continue once"
assert_eq "1" "$(as_kind_count cr)" "A7i one confirm on Continue"
assert_eq "0" "$(as_dialog_violations)" "A7i nothing is sent over the second dialog but the confirm on Continue"
assert_eq "1" "$(as_sends)" "A7i the resume text goes once after the dialog is gone"
assert_eq "$AS_H54" "$(jq -r '.resume.sent[]' "$AS_STATE")" "A7i the session is sent"
pass "A7i a second dialog that is already up"

# A7j(#980): 두 번째 창이 남으면 sent가 아니고 복사 확인 창 처리 실패 사유를 한 번 남긴다.
as_dlg_switch 55 "$AS_ORG_A" "$AS_ORG_A"
AS_H55="$(as_handle 55)"
as_scr "$AS_SCREENS/$AS_H55.on-text.json" exit
as_scr "$AS_SCREENS/$AS_H55.on-down.json" copy
as_scr "$AS_SCREENS/$AS_H55.on-cr.json" goback
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "0" "$(jq '.resume.sent | length' "$AS_STATE")" "A7j not marked sent while the second dialog stays"
assert_eq "1" "$(as_sends)" "A7j no resume text after the dialog"
assert_eq "$AS_WHY_FAIL" "$(as_skip_why 55)" "A7j one skip with the failure reason"
assert_eq "1" "$(as_hist_count resume_skip)" "A7j the reason is noted once"
assert_eq "0" "$(as_dialog_violations)" "A7j no Enter over Go Back"
pass "A7j a second dialog that stays is a failure, not a send"

# A7k(#980): 순수 함수·호스트 경계 — account_dialog(두 번째 창).kind, 두 번째 창에서 prompt_text·draft는 None,
# accept_account_copy는 창이 남으면 False, 첫 창만 보이는 옛 Claude Code 동작(첫 창 선택 뒤 창이 사라짐)은 True.
as_scr "$AS_SCREENS/$(as_handle 61).json" goback
as_scr "$AS_SCREENS/$(as_handle 61).on-up.json" continue
as_scr "$AS_SCREENS/$(as_handle 62).json" exit
as_scr "$AS_SCREENS/$(as_handle 62).on-down.json" copy
as_scr "$AS_SCREENS/$(as_handle 62).on-cr.json" goback
as_scr "$AS_SCREENS/$(as_handle 63).json" exit
as_scr "$AS_SCREENS/$(as_handle 63).on-down.json" copy
as_scr "$AS_SCREENS/$(as_handle 63).on-cr.json" prompt
AS_G2="$(env PATH="$AS_BIN:$PATH" python3 -I -c '
import json, sys
sys.path.insert(0, sys.argv[1])
import account_host_orca as o
o.SETTLE_TOTAL = 0.5
o.SETTLE_STEP = 0.1
def t(name, fn):
    try:
        print("%s=%s" % (name, fn()))
    except Exception as e:
        print("%s=ERR:%s" % (name, type(e).__name__))
Q = "Copy this session to b@example.com (Example Org)?"
second = [Q, "  Continue", "❯ Go Back"]
t("dlg_kind", lambda: (o.account_dialog(second) or {}).get("kind"))
t("dlg_second", lambda: json.dumps(o.account_dialog(second), sort_keys=True))
t("prompt", lambda: o.prompt_text({"tail": second}))
s = o.OrcaSessions(sys.argv[2])
t("draft", lambda: s.draft(sys.argv[3]))
t("accept_second_stays", lambda: s.accept_account_copy(sys.argv[4]))
t("accept_old", lambda: s.accept_account_copy(sys.argv[5]))
' "$ROOT/scripts/board" "$AS_BIN/orca" "$(as_handle 61)" "$(as_handle 62)" "$(as_handle 63)" 2>&1)"
assert_eq "dlg_kind=copy" "$(grep '^dlg_kind=' <<<"$AS_G2")" "A7k the second dialog is kind copy"
assert_eq "prompt=None" "$(grep '^prompt=' <<<"$AS_G2")" "A7k the cursor on Go Back is not a prompt"
assert_eq "draft=None" "$(grep '^draft=' <<<"$AS_G2")" "A7k draft ignores the second dialog"
assert_eq "accept_second_stays=False" "$(grep '^accept_second_stays=' <<<"$AS_G2")" "A7k accept fails while the second dialog stays"
assert_eq "accept_old=True" "$(grep '^accept_old=' <<<"$AS_G2")" "A7k accept succeeds when only the first dialog existed"
pass "A7k second dialog detection and accept result"

# A8: `claude agents --json`에 busy 세션이 있고 미루기가 켜져 있으면(보드 세션 파일은 비어 있어도) 30분 안에는 select 0번,
# 미루기 시작을 30분 전으로 돌리면 1번.
as_reset
as_accounts a 95 10 10
as_settings true 0 true false
as_agents '[{"status":"busy","kind":"interactive","pid":4242,"sessionId":"00000000-0000-4000-8000-0000000000aa"}]'
as_run || fail "runner run"
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "busy claude agents defer the switch"
[ "$(jq -r '.defer_since | type' "$AS_STATE")" = number ] || fail "defer start is recorded"
jq --argjson t "$(( $(date +%s) - 1801 ))" '.defer_since = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "the switch goes ahead after 30 minutes"
pass "A8 claude agents busy defers up to 30 minutes"

# A8b: `claude agents`가 실패(exit 1)하면 보드 세션 상태로 되돌아간다 — close_level busy 세션이 있으면 미룬다.
as_reset
as_accounts a 95 10 10
as_settings true 0 true false
as_agents 'not json' 1
as_session 22 '{"status":"busy","state":"running"}' | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "without claude agents the board session state defers"
assert_contains "$(<"$AS_HIST")" '"kind": "defer"' "the deferral is in history"
pass "A8b falls back to board session state when claude agents fails"

# A8c: `claude agents`가 성공했고 busy가 없으면 보드 세션 파일에 busy가 있어도 그 결과를 믿고 미루지 않는다.
as_reset
as_accounts a 95 10 10
as_settings true 0 true false
as_agents '[{"status":"idle","pid":4343}]'
as_session 23 '{"status":"busy","state":"running"}' | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "idle claude agents do not defer"
pass "A8c idle claude agents switch without deferring"

# A8d: 관리 대상 계정(기본·보조) 폴더마다 한 번씩, 기본 환경으로 한 번 claude agents를 부른다. 관리 밖 계정 폴더는 부르지 않는다.
as_reset
as_accounts a 95 10 10
as_settings true 0 true false
as_run || fail "runner run"
for h in "$AS_PRI_HOME" "$AS_B_HOME" "$AS_C_HOME"; do
  assert_eq "1" "$(grep -cxF "$h" "$AS_CLAUDE_ENV" || true)" "claude agents runs once for a managed account folder"
done
assert_eq "0" "$(grep -cxF "$AS_OTHER_HOME" "$AS_CLAUDE_ENV" || true)" "an unmanaged account folder is not queried"
assert_eq "4" "$(wc -l <"$AS_CLAUDE_ENV" | tr -d ' ')" "the inherited environment is queried once more"
pass "A8d claude agents per managed account folder"

# B1: 기본 계정 session 85·weekly 40(큰 값 85 ≥ 전환 임계값 80), 보조 b는 status ok·10 → b로 정확히 1번 select.
as_reset
as_accounts a 85/40 10 10
as_settings true 0
as_run || fail "runner run"
assert_eq "account select 00000002-0000-4000-8000-000000000001" "$(grep '^account select' "$AS_LOG")" "the larger of session and weekly crosses the threshold"
pass "B1 switch on the larger of session and weekly usage"

# B2: Orca 제공자가 사용량을 해석한다 — 활성 계정 사용량은 readingAccount 주인에게, 비면 activeAccountId에 붙는다.
# 비활성 계정은 status ok일 때 숫자(session만 있으면 그 값), rate_limited·error는 알 수 없음(None).
as_reset
as_accounts a 85/40 10 rl
as_model '.reading = "00000009-0000-4000-8000-000000000001"'
AS_B2="$(env PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="$AS_BIN/orca" python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_host
host = account_host.detect()
assert host and host.name == "orca", host
def show():
    l = host.provider.list()
    return " ".join("%s=%s" % (a["email"][0], a["usage"]) for a in l["accounts"])
print(show())
' "$ROOT/scripts/board")"
assert_eq "a=None b=10 c=None x=85" "$AS_B2" "the active usage belongs to the reading account"
as_model '.reading = null'
AS_B2="$(env PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="$AS_BIN/orca" python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_host
l = account_host.detect().provider.list()
print(" ".join("%s=%s" % (a["email"][0], a["usage"]) for a in l["accounts"]), l["active"][:8])
' "$ROOT/scripts/board")"
assert_eq "a=85 b=10 c=None x=None 00000001" "$AS_B2" "without a reading account the active account owns the usage"
pass "B2 Orca usage parsing"

# #819 전환 규칙 빈틈. 시각은 fixture의 ISO 시각과 state.json 시각을 과거·미래로 옮겨 만든다(sleep 없음).
# shellcheck disable=SC2016  # as_model·as_state·as_state_set·as_cfg_set은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
{
as_iso() { jq -rn --argjson o "$1" 'now + $o | floor | todate'; }
AS_ID_A="00000001-0000-4000-8000-000000000001"
AS_ID_C="00000003-0000-4000-8000-000000000001"
as_state() { mkdir -p "$AS_DATA/account-switch"; jq -n "$@" >"$AS_STATE"; }
as_state_set() { jq "$@" "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"; }

# R1(규칙 1): 보조 b 사용 중 기본 a 사용량을 모르면(status error) 리셋 시각을 본다 — 응답의 창 resetsAt, 없으면 state의 primary_resets_at.
as_reset
as_accounts b 50 10 10
as_settings true 0
as_model --arg r "$(as_iso -600)" '.accounts[0].rate = {status: "error", session: 100, sessionResetsAt: $r}'
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "a past reset time returns to the primary"
assert_contains "$(jq -r 'select(.kind == "switch") | .reason' "$AS_HIST")" "리셋 시각" "the history says the reset time passed"
pass "R1a unknown primary usage with a past reset time returns"

as_reset
as_accounts b 50 10 10
as_settings true 0
as_model --arg r "$(as_iso 3600)" '.accounts[0].rate = {status: "error", session: 100, sessionResetsAt: $r}'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "a future reset time keeps the secondary"
pass "R1b unknown primary usage with a future reset time stays"

as_reset
as_accounts b 50 10 10
as_settings true 0
as_model '.accounts[0].rate = {status: "error"}'
as_state --argjson r "$(( $(date +%s) - 600 ))" '{primary_resets_at: $r}'
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "the remembered reset time returns to the primary"
assert_eq "null" "$(jq -r '.primary_resets_at' "$AS_STATE")" "the used reset time is cleared"
pass "R1c remembered reset time returns"

as_reset
as_accounts b 50 10 10
as_settings true 0
as_model '.accounts[0].rate = {status: "error"}'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "no reset time anywhere keeps the secondary"
pass "R1d no reset time, no return"

# 기본 계정 사용량을 알 때 리셋 시각을 state에 남긴다(R1c의 출처).
as_reset
as_accounts b 50 10 10
as_settings true 0
as_model --arg r "$(as_iso 7200)" '.accounts[0].rate.sessionResetsAt = $r'
as_run || fail "runner run"
[ "$(jq -r '.primary_resets_at | type' "$AS_STATE")" = number ] || fail "a known primary usage remembers its reset time"
pass "R1e primary reset time is remembered"

# R2(규칙 2): 쓰던 보조 계정이 보조 사용 임계값 이상이면 다른 보조 계정 먼저, 없으면 전환 임계값 미만인 기본 계정으로.
as_reset
as_accounts b 50 95 95
as_settings true 0
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "full secondaries return to a primary below switch_at"
assert_contains "$(jq -r 'select(.kind == "switch") | .reason' "$AS_HIST")" "보조 계정이 모두 소진" "the history names rule 2"
pass "R2a all secondaries full returns to the primary"

as_reset
as_accounts b 85 95 95
as_settings true 0
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "a primary at switch_at is not a destination"
pass "R2b no destination when the primary is also high"

as_reset
as_accounts b 50 95 10
as_settings true 0
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "another secondary comes before the primary"
pass "R2c another secondary first"

# R3(규칙 3): 사람이 직접 바꾼 계정도 최소 유지 시간 동안 덮어쓰지 않는다. 실행기가 고른 전환은 수동으로 보지 않는다.
as_reset
as_accounts a 95 10 10
as_settings true 60
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "the runner switches a to b"
as_state_set --argjson t "$(( $(date +%s) - 7200 ))" '.last_switch_at = $t'
as_model --arg c "$AS_ID_C" '.active = $c | .accounts[0].rate = {status: "ok", session: 10}'
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "a manual pick is held for the minimum hold"
assert_eq "manual" "$(jq -r 'select(.kind == "manual") | .kind' "$AS_HIST")" "the manual pick is in history"
assert_eq "acme-work" "$(jq -r 'select(.kind == "manual") | .to' "$AS_HIST")" "the manual pick names the account"
assert_eq "0" "$(as_sends)" "a manual pick sends no resume"
pass "R3a manual pick is held"

as_state_set --argjson t "$(( $(date +%s) - 7200 ))" '.manual_switch_at = $t'
as_run || fail "runner run"
assert_eq "2" "$(as_selects)" "after the hold the primary comes back"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG" | tail -n 1)" "the return goes to the primary"
assert_eq "1" "$(jq -s '[.[] | select(.kind == "manual")] | length' "$AS_HIST")" "the runner's own select is not a manual pick"
pass "R3b manual hold expires"

as_reset
as_accounts b 10 50 10
as_settings true 60
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "the first run is not a manual pick"
pass "R3c first run is not a manual pick"

# R4(규칙 4): usedPercent가 숫자인 창(모델별 주간 한도 fableWeekly 등)은 주간 최댓값(weekly)에 넣고, usedPercent 없는 객체는 무시한다(#1047).
# 5시간 여유가 있어도 모델별 주간 창이 안전선(기본 90)을 넘으면 쓰던 보조 계정에서 옮긴다.
as_reset
as_accounts b 50 10/10 10/10
as_settings true 0
as_model '.accounts[1].rate.extra = {fableWeekly: {usedPercent: 95}}'
as_run || fail "runner run"
assert_eq "account select 00000003-0000-4000-8000-000000000001" "$(grep '^account select' "$AS_LOG")" "a model weekly window over the weekly safety line moves the current account"
AS_R4="$(python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_host_orca as o
u = o.usage_of({"status": "ok", "session": {"usedPercent": 10}, "weekly": {"usedPercent": 10},
                "fableWeekly": {"usedPercent": 85, "resetsAt": 1700000000000}, "usageMetadata": {"resetsAt": 1}}, 0, None)
v = o.usage_of({"status": "ok", "session": {"usedPercent": 10}, "usageMetadata": {"readingAccount": {}}}, 0, None)
print(u["usage"], int(u["resets_at"]), u["stale"], v["usage"], v["resets_at"],
      u.get("session"), u.get("weekly"), int(u.get("weekly_resets_at") or 0), v.get("session"), v.get("weekly"))
' "$ROOT/scripts/board")"
assert_eq "85 1700000000 False 10 None 10 85 1700000000 10 None" "$AS_R4" "usage_of puts model windows into weekly and ignores objects without usedPercent"
pass "R4 model windows count toward weekly, other objects are ignored"

# R5(규칙 5): updatedAt이 사용량 유효 시간보다 오래되면 모름(→ 규칙 1). 키가 없으면 30분.
as_reset
as_accounts b 5 10 10
as_settings true 0
as_cfg_set() { jq "$@" "$AS_CFG" >"$AS_CFG.tmp" && mv "$AS_CFG.tmp" "$AS_CFG"; }
as_cfg_set '.stale_after_minutes = 30 | .return_below = 1'
as_model --arg u "$(as_iso -7200)" --arg r "$(as_iso -600)" '.accounts[0].rate += {updatedAt: $u, sessionResetsAt: $r}'
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "stale usage is unknown and the past reset returns"
pass "R5a stale primary usage follows rule 1"

as_reset
as_accounts b 50 10 10
as_settings true 0
as_cfg_set '.stale_after_minutes = 30'
as_model --arg u "$(as_iso -60)" --arg r "$(as_iso -600)" '.accounts[0].rate += {updatedAt: $u, sessionResetsAt: $r}'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "fresh usage is trusted"
pass "R5b fresh usage is trusted"

as_reset
as_accounts b 5 10 10
as_settings true 0
as_model --arg u "$(as_iso -2400)" '.accounts[0].rate.updatedAt = $u'
as_run || fail "runner runs without stale_after_minutes"
assert_eq "0" "$(as_selects)" "40-minute-old usage is stale by the 30-minute default"
as_model --arg u "$(as_iso -1200)" '.accounts[0].rate.updatedAt = $u'
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "20-minute-old usage is fresh by the default"
pass "R5c missing stale_after_minutes defaults to 30 minutes"

as_reset
as_accounts a 95 10 10
as_settings true 0
as_model --arg u "$(as_iso -7200)" '.accounts[1].rate.updatedAt = $u'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "a stale secondary is not a destination"
pass "R5g stale secondaries are skipped"
}

# #905 사용량을 모르는 보조 계정: 알고 여유 있는 계정이 없을 때만 로그인된 사용량 모름 보조 계정으로 옮기고,
# 옮길 곳이 없으면 이력에 skip을 한 번만 남긴다. 계정 순서는 a(기본)·b·c(보조).
# shellcheck disable=SC2016  # as_model·as_state는 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
{
AS_ID_B="00000002-0000-4000-8000-000000000001"
as_unknown_bc() { as_model --arg u "$(as_iso -7200)" '.accounts[1].rate = {status: "error"} | .accounts[2].rate.updatedAt = $u'; }
as_skips() { if [ -f "$AS_HIST" ]; then jq -s '[.[] | select(.kind == "skip" and (.reason // "") != "")] | length' "$AS_HIST"; else echo 0; fi; }

# R7a: 기본 계정이 전환 임계값 이상이고 보조 계정이 모두 사용량 모름(로그인됨)이면 첫 보조 계정으로 옮기고 사유에 남긴다.
as_reset
as_accounts a 95 10 10
as_settings true 0
as_unknown_bc
as_run || fail "runner run"
assert_eq "account select $AS_ID_B" "$(grep '^account select' "$AS_LOG")" "all-unknown secondaries fall back to the first"
assert_contains "$(jq -r 'select(.kind == "switch") | .reason' "$AS_HIST" 2>/dev/null)" "사용량을 모르는" "the history says the usage was unknown"
pass "R7a unknown secondaries are a last-resort destination"

# R7b: 사용량을 알고 여유 있는 보조 계정이 사용량 모름 계정보다 먼저다.
as_reset
as_accounts a 95 10 10
as_settings true 0
as_model '.accounts[1].rate = {status: "error"}'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "a known secondary comes before an unknown one"
pass "R7b known secondary first"

# R7c: 다시 로그인해야 하는 사용량 모름 계정은 건너뛰고 다음 사용량 모름 계정으로.
as_reset
as_accounts a 95 10 10
as_settings true 0
as_unknown_bc
as_model '.accounts[1].needsSignIn = true'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "a sign-in account is skipped"
pass "R7c needsSignIn is never a fallback"

# R7d: 로그인 필요 계정과 사용량을 알고 임계값 이상인 계정만 남으면 옮기지 않는다.
as_reset
as_accounts a 95 10 95
as_settings true 0
as_model '.accounts[1].needsSignIn = true'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "no destination among sign-in and full accounts"
pass "R7d sign-in and full accounts are not destinations"

# R7e: 보조 계정 소진 시 전환 임계값 미만으로 알려진 기본 계정이 사용량 모름 보조 계정보다 먼저다.
as_reset
as_accounts b 50 95 10
as_settings true 0
as_model --arg u "$(as_iso -7200)" '.accounts[2].rate.updatedAt = $u'
as_run || fail "runner run"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "the primary comes before an unknown secondary"
pass "R7e primary return before unknown secondary"

# R7f: 기본 계정도 전환 임계값 이상이면 사용량 모름 보조 계정으로 옮긴다(쓰던 계정 자신은 빼고).
as_reset
as_accounts b 95 95 10
as_settings true 0
as_model --arg u "$(as_iso -7200)" '.accounts[2].rate.updatedAt = $u'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "an exhausted secondary falls back to an unknown one"
assert_contains "$(jq -r 'select(.kind == "switch") | .reason' "$AS_HIST" 2>/dev/null)" "사용량을 모르는" "the history says the usage was unknown"
pass "R7f exhausted secondary falls back to unknown secondary"

# R7g: 옮길 곳이 없으면 사유가 담긴 skip을 한 번만 남기고, 조건이 풀린 뒤 다시 막히면 또 남긴다.
as_reset
as_accounts a 95 10 95
as_settings true 0
as_model '.accounts[1].needsSignIn = true'
as_run || fail "runner run"
assert_eq "1" "$(as_skips)" "the first blocked run records a skip"
as_run || fail "runner run"
assert_eq "1" "$(as_skips)" "the same blocked state is not recorded again"
as_model '.accounts[0].rate.session = 50'
as_run || fail "runner run"
as_model '.accounts[0].rate.session = 95'
as_run || fail "runner run"
assert_eq "2" "$(as_skips)" "a new blocked state after release is recorded again"
assert_eq "0" "$(as_selects)" "nothing is selected while blocked"
pass "R7g no-destination skip is recorded once per state"

# R7h: 최소 유지 시간 안이면 사용량 모름 대체 전환도 skip 기록도 하지 않는다.
as_reset
as_accounts a 95 10 10
as_settings true 60
as_unknown_bc
as_state --argjson t "$(date +%s)" --arg a "$AS_ID_A" '{last_switch_at: $t, active_seen: $a}'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "the minimum hold blocks the fallback"
assert_eq "0" "$(as_skips)" "the minimum hold records no skip"
pass "R7h minimum hold still applies"
}

# 보드: 가짜 orca가 있는 격리 보드.
AS_PORT="$(free_port)"
as_board() {
  env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= BOARD_JIRA_URL= \
    PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="${AS_ORCA:-$AS_BIN/orca}" HARNESS_METRICS_DIR="$AS_DATA" \
    HARNESS_CLAUDE_PROJECTS_DIR="$AS_T/projects" HARNESS_CLAUDE_SETTINGS="$AS_T/settings.json" HARNESS_CLAUDE_JSON="$AS_T/claude.json" BOARD_CLAUDE_PROFILE_GLOBS= \
    HM_LAUNCH_AGENTS_DIR="$AS_T/agents" HM_SCHEDULE_NO_LAUNCHCTL=1 \
    BOARD_PORT="${AS_BOARD_PORT:-$AS_PORT}" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 bash "$ROOT/scripts/board/board.sh" "$@"
}
as_reset
as_accounts a 42 10 rl
as_model '.accounts[1].needsSignIn = true'
AS_URL="$(as_board open | jq -r '.url')"
AS_TOKEN="${AS_URL#*t=}"
AS_BASE="http://127.0.0.1:$AS_PORT"
track_test_process "$(jq -r '.pid' "$AS_DATA/board/server.json")"
as_post() { # 설정 객체(JSON) → "본문\n상태 코드"
  curl -s -w '\n%{http_code}' -X POST -H "Origin: $AS_BASE" \
    -d "$(jq -cn --arg t "$AS_TOKEN" --argjson s "$1" '{t:$t, settings:$s}')" "$AS_BASE/settings/account-switch"
}

# A13·표시: 계정별 사용량(비활성 계정도 숫자, status가 ok가 아닌 계정만 null), 현재 계정, 재로그인 경고 플래그, 지원 호스트.
AS_GET="$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN")"
assert_eq "true|orca|relaunch,resume,select,usage" "$(jq -r '.account_switch | "\(.supported)|\(.host)|\(.capabilities | join(","))"' <<<"$AS_GET")" "the view reports the supported host"
assert_eq "a@example.com=42=true=false b@example.com=10=false=true c@example.com=null=false=false x@example.com=null=false=false" \
  "$(jq -r '[.accounts[] | "\(.name)=\(.usage // "null")=\(.active)=\(.needs_sign_in)"] | join(" ")' <<<"$AS_GET")" \
  "accounts carry usage, the active flag and the sign-in warning"
assert_eq "0" "$(jq '.history | length' <<<"$AS_GET")" "no history yet"
assert_eq "true|orca" "$(curl -s "$AS_BASE/settings?t=$AS_TOKEN" | jq -r '.account_switch | "\(.supported)|\(.host)"')" "GET /settings reports the supported host"
pass "A13 account view with usage and sign-in warning"

# A9: 복귀 임계값이 전환 임계값 이상이면 400, 파일 변경 없음.
AS_BAD='{"enabled":true,"primary":"a@example.com","secondaries":["b@example.com"],"switch_at":80,"secondary_max":90,"return_below":80,"min_hold_minutes":30,"defer_when_busy":false,"resume":false}'
AS_RES="$(as_post "$AS_BAD")"
assert_eq "400" "$(tail -n 1 <<<"$AS_RES")" "a return threshold at or above the switch threshold is refused"
assert_eq "return_below" "$(sed '$d' <<<"$AS_RES" | jq -r '.field')" "the error names the field"
assert_contains "$(sed '$d' <<<"$AS_RES" | jq -r '.message')" "작아야 합니다" "the error is a formal sentence"
assert_not_file "$AS_CFG"
AS_RES="$(as_post '{"enabled":false,"primary":"a@example.com","secondaries":["a@example.com"]}')"
assert_eq "400" "$(tail -n 1 <<<"$AS_RES")" "primary and secondary may not overlap"
AS_RES="$(as_post '{"enabled":false,"switch_at":101}')"
assert_eq "400" "$(tail -n 1 <<<"$AS_RES")" "thresholds stay within 0-100"
assert_not_file "$AS_CFG"
pass "A9 invalid settings are refused"

# A10·A11(보드): 정상 설정은 개인 데이터 폴더에만, ID 없이, 600으로 쓰고 켜면 LaunchAgent를 등록, 끄면 내린다.
AS_GOOD='{"enabled":true,"primary":"a@example.com","secondaries":["b@example.com","acme-work"],"switch_at":80,"secondary_max":90,"return_below":30,"min_hold_minutes":30,"defer_when_busy":true,"resume":true}'
AS_RES="$(as_post "$AS_GOOD")"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "valid settings are saved"
assert_file "$AS_CFG"
assert_eq "0" "$(jq '[.. | objects | keys[] | select(test("(^|_)id$"; "i"))] | length' "$AS_CFG")" "no account id is stored"
assert_eq "600" "$(filemode "$AS_CFG")" "settings file is private"
assert_eq "" "$(git -C "$ROOT" status --porcelain -- . ':!tests' ':!scripts' ':!docs' ':!skills' ':!changelog.d' ':!.ai-harness' | grep account-switch || true)" "the repository is not written"
AS_GET="$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN")"
assert_eq "true|b@example.com,acme-work" "$(jq -r '"\(.settings.enabled)|\(.settings.secondaries | join(","))"' <<<"$AS_GET")" "saved settings come back"
if [[ "$(uname -s)" == "Darwin" ]]; then
  assert_file "$AS_T/agents/com.ai-harness.account-switch.plist"
  as_post "$(jq -c '.enabled = false' <<<"$AS_GOOD")" >/dev/null
  assert_not_file "$AS_T/agents/com.ai-harness.account-switch.plist"
fi
pass "A10 settings go to the personal data folder only"

# R5d·R5e(#819): 사용량 유효 시간(stale_after_minutes)은 min_hold_minutes처럼 검사·저장한다. 켤 때 필수가 아니다.
as_post "$AS_GOOD" >/dev/null
AS_CFG_BEFORE="$(<"$AS_CFG")"
for v in 0 2000 '"abc"'; do
  AS_RES="$(as_post "$(jq -c --argjson v "$v" '.stale_after_minutes = $v' <<<"$AS_GOOD")")"
  assert_eq "400" "$(tail -n 1 <<<"$AS_RES")" "stale_after_minutes $v is refused"
  assert_eq "stale_after_minutes" "$(sed '$d' <<<"$AS_RES" | jq -r '.field')" "the error names stale_after_minutes"
  assert_eq "$AS_CFG_BEFORE" "$(<"$AS_CFG")" "a refused value leaves the file alone"
done
pass "R5d invalid stale_after_minutes is refused"
AS_RES="$(as_post "$(jq -c '.stale_after_minutes = 45' <<<"$AS_GOOD")")"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "stale_after_minutes 45 is saved"
assert_eq "45" "$(jq -r '.stale_after_minutes' "$AS_CFG")" "the saved value is 45"
AS_RES="$(as_post "$(jq -c '.stale_after_minutes = ""' <<<"$AS_GOOD")")"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "a blank stale_after_minutes is allowed when enabled"
assert_eq "null" "$(jq -r '.stale_after_minutes' "$AS_CFG")" "a blank value is saved as null"
pass "R5e stale_after_minutes is saved like min_hold_minutes"
assert_contains "$(sed -n '/const X_NUMS = \[/,/\]\];/p' "$ROOT/scripts/board/template.html")" "'stale_after_minutes'" "the personal tab has the stale field"
assert_contains "$(<"$ROOT/scripts/board/template.html")" "manual: '직접 전환'" "history names manual picks"
pass "R5f the personal tab shows stale_after_minutes"

# R6(규칙 6): 켬 → 끔으로 저장할 때 보조 계정에 있으면 기본 계정으로 되돌린다. 설정 저장은 늘 200.
# shellcheck disable=SC2016  # as_model·as_state·as_state_set·as_cfg_set은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
{
as_off() { as_post "$(jq -c '.enabled = false' <<<"$AS_GOOD")"; }
as_model '.accounts[1].needsSignIn = false'
as_post "$AS_GOOD" >/dev/null
as_model --arg b "00000002-0000-4000-8000-000000000001" '.active = $b'
: >"$AS_LOG"
AS_RES="$(as_off)"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "disabling is saved"
assert_eq "account select $AS_ID_A" "$(grep '^account select' "$AS_LOG")" "disabling on a secondary returns to the primary"
assert_eq "true" "$(sed '$d' <<<"$AS_RES" | jq -r '.revert.reverted')" "the response reports the revert"
assert_contains "$(sed '$d' <<<"$AS_RES" | jq -r '.message')" "기본 계정" "the message tells the revert"
assert_contains "$(jq -r 'select(.kind == "switch") | .reason' "$AS_HIST")" "자동 전환을 꺼" "the revert is in history"
pass "R6a disabling on a secondary returns to the primary"

as_post "$AS_GOOD" >/dev/null
: >"$AS_LOG"
assert_eq "200" "$(as_off | tail -n 1)" "disabling on the primary is saved"
assert_eq "0" "$(as_selects)" "disabling on the primary selects nothing"
pass "R6b disabling on the primary keeps it"

as_post "$AS_GOOD" >/dev/null
as_model --arg x "00000009-0000-4000-8000-000000000001" '.active = $x'
: >"$AS_LOG"
as_off >/dev/null
assert_eq "0" "$(as_selects)" "disabling on an unmanaged account selects nothing"
pass "R6c disabling on an unmanaged account keeps it"

as_post "$AS_GOOD" >/dev/null
as_model --arg b "00000002-0000-4000-8000-000000000001" '.active = $b | .accounts[0].needsSignIn = true'
: >"$AS_LOG"
AS_RES="$(as_off)"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "disabling is saved even when the primary needs sign-in"
assert_eq "0" "$(as_selects)" "a primary that needs sign-in is not selected"
assert_contains "$(sed '$d' <<<"$AS_RES" | jq -r '.message')" "그대로" "the message says the account stays"
pass "R6d primary needing sign-in keeps the account"

as_model '.accounts[0].needsSignIn = false'
: >"$AS_LOG"
as_off >/dev/null
assert_eq "0" "$(as_selects)" "disabling an already disabled setting selects nothing"
pass "R6e already disabled, no revert"
}

# A3(보드): 지원 호스트가 없으면 GET /settings가 account_switch.supported:false, 계정 화면은 500 없이 비어 있고,
# 올바른 설정을 POST해도 409 — 설정 파일을 쓰지 않고 정기 실행(plist)도 등록하지 않는다.
AS_PORT2="$(free_port)"
AS_DATA_SAVE="$AS_DATA"; AS_DATA="$AS_T/data-noorca"; mkdir -p "$AS_DATA"
rm -f "$AS_T/agents/"*.plist
AS_URL2="$(AS_ORCA=/nonexistent/orca AS_BOARD_PORT="$AS_PORT2" as_board open | jq -r '.url')"
AS_TOKEN2="${AS_URL2#*t=}"
AS_BASE2="http://127.0.0.1:$AS_PORT2"
track_test_process "$(jq -r '.pid' "$AS_DATA/board/server.json")"
AS_CODE="$(curl -s -o "$AS_T/s.json" -w '%{http_code}' "$AS_BASE2/settings?t=$AS_TOKEN2")"
assert_eq "200|false" "$AS_CODE|$(jq -r '.account_switch.supported' "$AS_T/s.json")" "GET /settings reports no supported host without an error"
AS_CODE="$(curl -s -o "$AS_T/a.json" -w '%{http_code}' "$AS_BASE2/settings/account-switch?t=$AS_TOKEN2")"
assert_eq "200|false|0" "$AS_CODE|$(jq -r '"\(.account_switch.supported)|\(.accounts | length)"' "$AS_T/a.json")" "the account view is empty without a supported host"
AS_CODE="$(curl -s -o "$AS_T/p.json" -w '%{http_code}' -X POST -H "Origin: $AS_BASE2" \
  -d "$(jq -cn --arg t "$AS_TOKEN2" --argjson s "$AS_GOOD" '{t:$t, settings:$s}')" "$AS_BASE2/settings/account-switch")"
assert_eq "409" "$AS_CODE" "saving is refused without a supported host"
assert_not_file "$AS_DATA/account-switch.json"
assert_eq "" "$(find "$AS_T/agents" -name '*.plist')" "no LaunchAgent is installed"
AS_DATA="$AS_DATA_SAVE"
pass "A3 board refuses account switching without a supported host"

# A3(화면): 개인 탭은 지원 여부와 무관하게 늘 탭 목록에 있고, 지원 호스트가 없을 때의 안내 문구가 템플릿에 있다.
if command -v node >/dev/null 2>&1; then
  AS_FNS="$(sed -n '/const STABS = \[/,/^  \];$/p;/function visibleStabs(/,/^  }$/p' "$ROOT/scripts/board/template.html")"
  assert_contains "$AS_FNS" "function visibleStabs(" "the template has visibleStabs"
  AS_OUT="$(AS_JS="$AS_FNS" node -e 'eval(process.env.AS_JS + `
    console.log([visibleStabs({ account_switch: { supported: false } }), visibleStabs({ account_switch: { supported: true } }), visibleStabs(null)].map((l) => l.map(([k]) => k).join(",")).join(" "));`)')"
  assert_eq "work,harness,autofix,skills,personal work,harness,autofix,skills,personal work,harness,autofix,skills,personal" "$AS_OUT" "the personal tab always shows"
fi
assert_contains "$(<"$ROOT/scripts/board/template.html")" "지원하는 세션 호스트가 없습니다. Orca를 쓰거나 아래에서 자체 계정 제공자를 설치·등록하면 켤 수 있습니다." "the template explains the unsupported state"
case "$(<"$ROOT/scripts/board/template.html")" in *orca_available*) fail "the template does not branch on orca_available" ;; esac
pass "A3 personal tab always shows with an unsupported notice"

# A11: install-account-switch는 켬이면 plist·shim을 만들고 끔이면 지운다(launchctl 없이).
as_schedule() {
  HARNESS_METRICS_DIR="$AS_T/sched" HM_LAUNCH_AGENTS_DIR="$AS_T/sched-agents" HM_SCHEDULE_NO_LAUNCHCTL=1 "$ROOT/scripts/schedule.sh" "$@"
}
mkdir -p "$AS_T/sched"
echo '{"enabled":true}' >"$AS_T/sched/account-switch.json"
AS_SPLIST="$AS_T/sched-agents/com.ai-harness.account-switch.plist"
if [[ "$(uname -s)" == "Darwin" ]]; then
  as_schedule install-account-switch >/dev/null
  assert_file "$AS_SPLIST"
  assert_file "$AS_T/sched/bin/run-account-switch.sh"
  assert_contains "$(<"$AS_SPLIST")" "<key>StartInterval</key><integer>300</integer>" "every five minutes"
  assert_contains "$(<"$AS_T/sched/bin/run-account-switch.sh")" "board/account_switch.py" "the shim runs the account switcher"
  assert_eq "true" "$(as_schedule status | jq -r '.account_switch.installed')" "status reports the account switch agent"
  echo '{"enabled":false}' >"$AS_T/sched/account-switch.json"
  as_schedule install-account-switch >/dev/null
  assert_not_file "$AS_SPLIST"
  assert_not_file "$AS_T/sched/bin/run-account-switch.sh"
  echo '{"enabled":true}' >"$AS_T/sched/account-switch.json"
  as_schedule install-account-switch >/dev/null
  as_schedule uninstall >/dev/null
  assert_not_file "$AS_SPLIST"
else
  AS_RC=0
  as_schedule install-account-switch >/dev/null 2>&1 || AS_RC=$?
  assert_eq "3" "$AS_RC" "install-account-switch is macOS-only"
fi
pass "A11 install-account-switch follows the enabled flag"

# D1: `account_switch.py detect`는 describe() JSON을 내고 exit 0 — 가짜 orca면 supported·orca·능력 셋, 없으면 supported:false.
AS_D1="$(as_run detect)" || fail "detect exits 0"
assert_eq "true|orca|relaunch,resume,select,usage" "$(jq -r '"\(.supported)|\(.host)|\(.capabilities | join(","))"' <<<"$AS_D1")" "detect reports the Orca host"
AS_D1="$(AS_ORCA=/nonexistent/orca as_run detect)" || fail "detect exits 0 without a host"
assert_eq "false" "$(jq -r '.supported' <<<"$AS_D1")" "detect reports no supported host"
pass "D1 detect reports the supported host"

# D2: setup은 detect의 supported가 true일 때만 한 줄 안내를 내고, 묻거나 켜지 않으며, false면 아무 말도 하지 않는다.
AS_SETUP="$(<"$ROOT/skills/setup/SKILL.md")"
assert_contains "$AS_SETUP" "### 8-6. Claude 계정 자동 전환 안내" "setup has the account switch step"
assert_contains "$AS_SETUP" "account_switch.py detect" "setup runs detect"
assert_contains "$AS_SETUP" "보드 하네스 설정에서 켤 수 있다" "setup has the one-line hint"
assert_contains "$AS_SETUP" "묻지 않고 켜지 않는다" "setup does not ask or enable"
assert_contains "$AS_SETUP" "아무 말도 하지 않는다" "setup stays silent when unsupported"
pass "D2 setup hints account switching only when supported"

# G1: 규칙·설정·이력(account_switch.py)과 화면·서버는 호스트 CLI를 직접 부르지 않는다 — Orca 호출은 account_host_orca.py 안에만.
AS_G1="$(grep -nE 'orca_path|orca_executable|_orca_|orca_available|_handles_of|"account", *"(list|select)"|"terminal", *"(send|read)"' "$ROOT/scripts/board/account_switch.py" || true)"
assert_eq "" "$AS_G1" "account_switch.py has no Orca calls"
assert_eq "" "$(grep -n 'orca_available' "$ROOT/scripts/board/template.html" "$ROOT/scripts/board/board-server.py" || true)" "no orca_available flag"
assert_eq "" "$(sed -n '/^def account_switch_save/,/^def /p' "$ROOT/scripts/board/board-server.py" | grep -ni 'orca' || true)" "account_switch_save sees only the host interface"
assert_contains "$(<"$ROOT/scripts/board/account_host_orca.py")" '"account", "list"' "the Orca implementation owns the account calls"
pass "G1 Orca calls stay behind the host interface"

# H1(#781): homes는 primary·secondaries 순서로 {name, home, needs_sign_in, usage}만 내고 select를 부르지 않는다.
# 설정이 없거나 호스트가 없으면 []와 exit 0. 러너의 한도 계정 재시도가 읽는다.
as_reset
as_accounts a rl 40 10/20
as_model '.accounts[1].needsSignIn = true'
as_settings true 0
AS_H1="$(as_run homes)" || fail "homes exits 0"
assert_eq "a@example.com|$AS_PRI_HOME|false|null;b@example.com|$AS_B_HOME|true|40;c@example.com|$AS_C_HOME|false|20" \
  "$(jq -r 'map("\(.name)|\(.home)|\(.needs_sign_in)|\(.usage)") | join(";")' <<<"$AS_H1")" "homes lists primary then secondaries with home, sign-in, and usage"
assert_eq "0" "$(as_selects)" "homes never selects an account"
assert_not_file "$AS_STATE" "homes writes no state"
rm -f "$AS_CFG"
assert_eq "[]" "$(as_run homes)" "homes without settings prints []"
as_settings true 0
assert_eq "[]" "$(AS_ORCA=/nonexistent/orca as_run homes)" "homes without a host prints []"
AS_RC=0
as_run nope >/dev/null 2>&1 || AS_RC=$?
assert_eq "2" "$AS_RC" "an unknown subcommand is a usage error"
assert_contains "$(as_run nope 2>&1 || true)" "detect|homes" "usage lists homes"
pass "H1 homes lists the configured account folders read-only"

# B1(#912): GET /settings/account-switch의 statusline은 상태 표시줄 shim 상태(꺼짐·켜짐·통과 모드)와 config의
# HM_STATUSLINE_ACCOUNT(0이면 계정 끔), 켜는 명령을 낸다. 읽기만 한다.
as_sl() { curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN" | jq -r '.statusline | "\(.installed)|\(.mode)|\(.account)|\(.config_key)"'; }
AS_SL_DIR="$AS_DATA/runner-statusline"
rm -rf "$AS_SL_DIR"; rm -f "$AS_DATA/config"
assert_eq "false|off|true|HM_STATUSLINE_ACCOUNT" "$(as_sl)" "without the shim the statusline is off"
assert_contains "$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN" | jq -r '.statusline.on_command')" "scripts/runner-statusline.sh on" "the view carries the on command"
mkdir -p "$AS_SL_DIR/bin"; : >"$AS_SL_DIR/bin/statusline"; printf 'echo base' >"$AS_SL_DIR/statusline.orig"
assert_eq "true|on|true|HM_STATUSLINE_ACCOUNT" "$(as_sl)" "with the shim the statusline is on"
: >"$AS_SL_DIR/disabled"
assert_eq "true|passthrough|true|HM_STATUSLINE_ACCOUNT" "$(as_sl)" "the disabled marker means pass-through"
rm -f "$AS_SL_DIR/disabled"
printf 'export HM_STATUSLINE_ACCOUNT="0"\n' >"$AS_DATA/config"
assert_eq "true|on|false|HM_STATUSLINE_ACCOUNT" "$(as_sl)" "config HM_STATUSLINE_ACCOUNT=0 turns the account off"
printf 'HM_STATUSLINE_ACCOUNT=1\n' >"$AS_DATA/config"
assert_eq "true|on|true|HM_STATUSLINE_ACCOUNT" "$(as_sl)" "config 1 keeps the account on"
rm -rf "$AS_SL_DIR"; rm -f "$AS_DATA/config"
pass "B1 the account view reports the statusline account state"

# #1047 계정 자동 전환 판정은 5시간(session) 사용량과 주간(session 아닌 창 최댓값) 사용량을 따로 본다.
# shellcheck disable=SC2016  # as_model·as_cfg_set은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
{
# W1: usage_of는 session 창(값·리셋)과 session 아닌 창들의 최댓값(값·리셋, 모델별 주간 포함)을 따로 돌려주고, 기존 usage·resets_at(전체 최댓값)은 그대로다.
# 값을 믿을 수 없으면(stale·status가 ok 아님) 새 값도 모두 None이다.
AS_W1="$(python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_host_orca as o
def e(v):
    return None if v is None else int(v)
def show(u):
    return [u.get(k) for k in ("usage", "session", "weekly")] + [e(u.get(k)) for k in ("resets_at", "session_resets_at", "weekly_resets_at")]
ok = o.usage_of({"status": "ok", "session": {"usedPercent": 20, "resetsAt": 1700000100},
                 "weekly": {"usedPercent": 40, "resetsAt": 1700000200},
                 "fableWeekly": {"usedPercent": 85, "resetsAt": 1700000300}}, 0, None)
only = o.usage_of({"status": "ok", "session": {"usedPercent": 20, "resetsAt": 1700000100}}, 0, None)
old = o.usage_of({"status": "ok", "updatedAt": 1000, "session": {"usedPercent": 20}, "weekly": {"usedPercent": 40}}, 10000, 60)
bad = o.usage_of({"status": "rate_limited", "session": {"usedPercent": 20}, "weekly": {"usedPercent": 40}}, 0, None)
for u in (ok, only, old, bad):
    print(show(u))
' "$ROOT/scripts/board")"
assert_eq "[85, 20, 85, 1700000300, 1700000100, 1700000300]
[20, 20, None, 1700000100, 1700000100, None]
[None, None, None, None, None, None]
[None, None, None, None, None, None]" "$AS_W1" "usage_of splits the session window from the weekly maximum and drops both when unreliable"
pass "W1 usage_of returns session and weekly separately"

# W2: 5시간 여유가 있어도 쓰던 보조 계정의 주간 사용량이 안전선(기본 90) 이상이면 다른 계정으로 옮긴다.
as_reset
as_accounts b 50 5/92 10/10
as_settings true 0
as_cfg_set '.secondary_max = 95'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "a current account over the weekly safety line moves although the 5-hour usage is low"
pass "W2 weekly over the line moves the current account"

# W3: 주간 사용량이 안전선 이상인 보조 계정은 5시간이 여유로워도 옮길 후보에서 뺀다.
as_reset
as_accounts a 96 10/92 10/10
as_settings true 0
as_cfg_set '.secondary_max = 95'
as_run || fail "runner run"
assert_eq "account select $AS_ID_C" "$(grep '^account select' "$AS_LOG")" "a secondary over the weekly safety line is not a destination"
pass "W3 weekly over the line excludes a candidate"

# W4: 쓰던 보조 계정이 소진됐어도 기본 계정 주간 사용량이 안전선 이상이면 5시간이 여유로워도 기본 계정으로 돌아가지 않는다.
as_reset
as_accounts b 10/50 95/10 95/10
as_settings true 0
as_cfg_set '.weekly_max = 40'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "the primary over the weekly safety line is not a return target"
pass "W4 exhausted secondaries do not return to a primary over the weekly line"

# W5: 보조 계정을 쓰는 중 기본 계정의 5시간이 복귀 임계값 미만이어도 주간이 안전선 이상이면 돌아가지 않는다.
as_reset
as_accounts b 10/65 10/10 10/10
as_settings true 0
as_cfg_set '.weekly_max = 60 | .return_below = 70'
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "the primary is not a return target over the weekly safety line"
pass "W5 primary over the weekly line is not a return target"

# W6: 5시간만 전환 임계값 이상이고 주간은 여유로우면 기존대로 전환한다(특성 고정).
as_reset
as_accounts a 85/40 10/10 10/10
as_settings true 0
as_run || fail "runner run"
assert_eq "account select $AS_ID_B" "$(grep '^account select' "$AS_LOG")" "5-hour usage at the switch line with a low weekly usage switches"
pass "W6 5-hour over the line with low weekly switches"

# W7: 실측 사례 — 기본 5시간 96, 보조 주간이 보조 사용 임계값(60)을 넘어도 5시간이 낮고 주간이 안전선 미만이면 옮길 곳이 된다.
as_reset
as_accounts a 96/70 10/61 5/62
as_settings true 0
as_cfg_set '.secondary_max = 60'
as_run || fail "runner run"
assert_eq "account select $AS_ID_B" "$(grep '^account select' "$AS_LOG")" "the first secondary with a low 5-hour usage and a weekly usage under the safety line is chosen"
assert_eq "0" "$(as_skips)" "no skip is recorded"
pass "W7 judgement follows 5-hour usage, not the weekly maximum"

# W8: 5시간 값이 없는 응답(session 창 없음)은 기존 usage로 판정한다(특성 고정).
as_reset
as_accounts a 10 10/10 10/10
as_settings true 0
as_model '.accounts[0].rate = {status: "ok", weekly: 85}'
as_run || fail "runner run"
assert_eq "account select $AS_ID_B" "$(grep '^account select' "$AS_LOG")" "without a session window the old usage decides"
pass "W8 no session window falls back to usage"

# W9: weekly_max 검증 — 0~100 밖·정수 아님은 field weekly_max로 거절한다.
AS_W9="$(python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_switch as S
base = {"enabled": False, "primary": "", "secondaries": [], "switch_at": 80, "secondary_max": 90, "return_below": 30, "min_hold_minutes": 0}
for v in (150, -1, "abc", 1.5):
    out, err = S.validate({**base, "weekly_max": v})
    print(repr(v), out is None, (err or {}).get("field"), "0부터 100 사이의 정수" in (err or {}).get("message", ""))
' "$ROOT/scripts/board")"
assert_eq "150 True weekly_max True
-1 True weekly_max True
'abc' True weekly_max True
1.5 True weekly_max True" "$AS_W9" "an out-of-range or non-integer weekly_max is refused"
pass "W9 weekly_max is validated"

# W10: weekly_max가 없거나 비어 있으면 None으로 저장하고(판정은 기본 90), 값이 있으면 그대로 저장하며, 자동 전환을 켤 때도 필수가 아니다.
AS_W10="$(python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1])
import account_switch as S
base = {"enabled": False, "primary": "", "secondaries": [], "switch_at": 80, "secondary_max": 90, "return_below": 30, "min_hold_minutes": 0}
on = {**base, "enabled": True, "primary": "a@example.com", "secondaries": ["b@example.com"]}
def kept(raw):
    out, err = S.validate(raw)
    return err, (out or {}).get("weekly_max", "MISSING")
print(kept(base))
print(kept({**base, "weekly_max": ""}))
print(kept({**base, "weekly_max": 80}))
print(kept(on))
print(getattr(S, "DEFAULT_WEEKLY_MAX", None), "weekly_max" in getattr(S, "PCT_KEYS", ()))
' "$ROOT/scripts/board")"
assert_eq "(None, None)
(None, None)
(None, 80)
(None, None)
90 True" "$AS_W10" "a missing or blank weekly_max is stored as None, a value is kept, and enabling does not require it"
pass "W10 weekly_max is optional"

# W11: 전환 이력에 판정한 5시간·주간 사용량(from_usage·to_usage)을 남긴다.
as_reset
as_accounts a 96/70 10/61 5/62
as_settings true 0
as_run || fail "runner run"
assert_eq '[{"five_hour":96,"weekly":70},{"five_hour":10,"weekly":61}]' \
  "$(jq -cS 'select(.kind == "switch") | [.from_usage, .to_usage]' "$AS_HIST")" "the switch entry records both accounts' 5-hour and weekly usage"
pass "W11 switch history records usage"

# W12: 옮길 곳이 없어 남기는 skip에 쓰던 계정 사용량(from_usage)과 후보 계정별 사용량(candidates, 이름은 가림)을 남긴다.
as_reset
as_accounts a 96/70 95/10 95/20
as_settings true 0
as_run || fail "runner run"
assert_eq "1" "$(as_skips)" "one skip is recorded"
assert_eq '{"five_hour":96,"weekly":70}' "$(jq -cS 'select(.kind == "skip") | .from_usage' "$AS_HIST")" "the skip records the current account usage"
assert_eq '{"five_hour":95,"weekly":10}|{"five_hour":95,"weekly":20}' \
  "$(jq -cS 'select(.kind == "skip") | .candidates | (map(select(.name == "b***@example.com")) | .[0] | {five_hour, weekly}), (map(select(.name == "acme-work")) | .[0] | {five_hour, weekly})' "$AS_HIST" | paste -sd'|' -)" "the skip lists the candidates with masked names"
case "$(<"$AS_HIST")" in *"b@example.com"*) fail "the history masks the candidate email" ;; esac
pass "W12 skip history records current and candidate usage"

# W13: 계정 선택이 실패해 남기는 skip에도 쓰던 계정 사용량(from_usage)과 후보(candidates)가 있다.
cat >"$AS_T/orca-fail" <<EOF
#!/usr/bin/env bash
if [[ "\$1 \$2" == "account select" ]]; then echo '{"ok":false}'; exit 1; fi
exec "$AS_BIN/orca" "\$@"
EOF
chmod +x "$AS_T/orca-fail"
as_reset
as_accounts a 96/70 10/10 10/10
as_settings true 0
AS_ORCA="$AS_T/orca-fail" as_run || fail "runner run"
assert_eq "계정 선택 실패" "$(jq -r 'select(.kind == "skip") | .reason' "$AS_HIST")" "the failed select is recorded as a skip"
assert_eq '{"five_hour":96,"weekly":70}' "$(jq -cS 'select(.kind == "skip") | .from_usage' "$AS_HIST")" "the failed-select skip records the current account usage"
assert_eq "true" "$(jq -r 'select(.kind == "skip") | (.candidates | length) > 0' "$AS_HIST")" "the failed-select skip lists candidates"
pass "W13 select-failure skip records usage"

# W14: 보조 계정을 쓰는 동안 기억하는 기본 계정 리셋 시각(primary_resets_at)은 주간 창이 아니라 5시간 창의 리셋이다.
as_reset
as_accounts b 50/60 10/10 10/10
as_settings true 0
as_model '.accounts[0].rate.sessionResetsAt = 1900000000 | .accounts[0].rate.weeklyResetsAt = 1900500000'
as_run || fail "runner run"
assert_eq "1900000000" "$(jq -r '.primary_resets_at' "$AS_STATE")" "the remembered primary reset time is the 5-hour window's"
pass "W14 primary_resets_at prefers the 5-hour reset"
}

# B2(#912): 개인 탭의 '상태 표시줄에 지금 계정 보이기' 행과 꺼짐 안내 문구.
AS_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$AS_TPL" "set-x-statusline" "the template has the statusline row id"
assert_contains "$AS_TPL" "상태 표시줄에 지금 계정 보이기" "the template names the statusline row"
assert_contains "$AS_TPL" "상태 표시줄 shim(runner-statusline.sh)이 꺼져 있어 보이지 않습니다" "the template explains the shim is off"
pass "B2 the personal tab has the statusline account row"

# ---- #1046 '다른 계정 세션' 확인 창 끄기(account_switch.py dialog on|off|status) ----
# 대상은 Claude 설정(HARNESS_CLAUDE_SETTINGS)과 계정 목록 폴더(a·b·c·x)의 settings.json이다. 키 하나만 넣고 빼며 다른 키·형식·권한을 지킨다.
AS_XS="$AS_T/settings.json"
AS_XKEY="CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG"
as_xfiles() { printf '%s\n' "$AS_XS" "$AS_PRI_HOME/settings.json" "$AS_B_HOME/settings.json" "$AS_C_HOME/settings.json" "$AS_OTHER_HOME/settings.json"; }
as_xclear() { local f; while IFS= read -r f; do rm -f "$f"; done <<<"$(as_xfiles)"; }
as_mode() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
# 대상 파일마다 경로·바이트 체크섬·권한(없으면 missing) — 쓰지 않았는지 비교한다.
as_xsnap() {
  local f
  while IFS= read -r f; do
    if [ -e "$f" ] || [ -L "$f" ]; then printf '%s %s %s\n' "$f" "$(cksum <"$f")" "$(as_mode "$f")"; else printf '%s missing\n' "$f"; fi
  done <<<"$(as_xfiles)"
}
as_xstate() { as_run dialog status | jq -r '.state'; }
# 2칸 들여쓰기·한글 값·섞인 키 순서(env가 가운데), 끝 줄바꿈 있음
as_xorig() {
  printf '{\n  "model": "opus",\n  "env": {\n    "ZED": "값",\n    "ALPHA": "1"\n  },\n  "permissions": {\n    "allow": []\n  },\n  "한글": "설명"\n}\n' >"$AS_XS"
  chmod 644 "$AS_XS"
}
# 4칸 들여쓰기, env 없음, 끝 줄바꿈 없음
as_xorig4() {
  printf '{\n    "theme": "dark",\n    "hooks": {\n        "Stop": []\n    }\n}' >"$AS_PRI_HOME/settings.json"
  chmod 640 "$AS_PRI_HOME/settings.json"
}
as_reset
as_accounts a 10 10 10

# #1046 A1: on은 각 파일에 키를 넣고 다른 키 값·순서·들여쓰기를 지킨다. off를 하면 원본과 바이트·권한이 같다.
as_xclear; as_xorig; as_xorig4
cp "$AS_XS" "$AS_T/xs.orig"; cp "$AS_PRI_HOME/settings.json" "$AS_T/xs4.orig"
as_run dialog on || fail "#1046 A1 dialog on exits 0"
assert_eq "1|1" "$(jq -r --arg k "$AS_XKEY" '.env[$k]' "$AS_XS")|$(jq -r --arg k "$AS_XKEY" '.env[$k]' "$AS_PRI_HOME/settings.json")" "#1046 A1 both files get the key"
assert_eq '["model","env","permissions","한글"]|["ZED","ALPHA","CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG"]|값' \
  "$(jq -c 'keys_unsorted' "$AS_XS")|$(jq -c '.env | keys_unsorted' "$AS_XS")|$(jq -r '.env.ZED' "$AS_XS")" "#1046 A1 other keys keep their values and order"
assert_eq "1" "$(grep -c '"ZED": "값"' "$AS_XS")" "#1046 A1 non-ASCII text stays as is"
assert_eq '    "theme": "dark",' "$(sed -n 2p "$AS_PRI_HOME/settings.json")" "#1046 A1 four-space indentation is kept"
as_run dialog off || fail "#1046 A1 dialog off exits 0"
cmp -s "$AS_XS" "$AS_T/xs.orig" || fail "#1046 A1 off restores the two-space file byte for byte"
cmp -s "$AS_PRI_HOME/settings.json" "$AS_T/xs4.orig" || fail "#1046 A1 off restores the four-space file byte for byte"
assert_eq "644|640" "$(as_mode "$AS_XS")|$(as_mode "$AS_PRI_HOME/settings.json")" "#1046 A1 file modes are kept"
pass "#1046 A1 dialog on and off keep other keys and the file format"

# #1046 A2: 대상 하나가 깨진 JSON(또는 env가 객체가 아님)이면 on은 아무 파일도 쓰지 않고 그 경로를 stderr에 알리며 실패한다. status도 exit 1.
for AS_BROKEN in '{"env": ' '{"env": []}' '[]'; do
  as_xclear; as_xorig
  printf '%s' "$AS_BROKEN" >"$AS_B_HOME/settings.json"
  AS_SNAP="$(as_xsnap)"
  AS_RC=0; as_run dialog on 2>"$AS_T/xerr" >/dev/null || AS_RC=$?
  [ "$AS_RC" -ne 0 ] || fail "#1046 A2 on fails for $AS_BROKEN"
  assert_contains "$(<"$AS_T/xerr")" "$AS_B_HOME/settings.json" "#1046 A2 stderr names the broken file"
  assert_eq "$AS_SNAP" "$(as_xsnap)" "#1046 A2 no file is written for $AS_BROKEN"
  AS_RC=0; as_run dialog status >"$AS_T/xstatus" 2>/dev/null || AS_RC=$?
  assert_eq "1" "$AS_RC" "#1046 A2 status exits 1 for $AS_BROKEN"
  assert_eq "true" "$(jq --arg f "$AS_B_HOME/settings.json" '[.files[] | select(.path == $f) | .error | type == "string"] == [true]' "$AS_T/xstatus")" "#1046 A2 status names the error"
done
pass "#1046 A2 a broken target blocks every write"

# #1046 A3: 값이 "0"이면 off가 그대로 둔다. "1"이 이미 있으면 on이 쓰지 않고 status는 on, 일부만 켜져 있으면 partial.
as_xclear
printf '{"env": {"%s": "0"}}\n' "$AS_XKEY" >"$AS_XS"; cp "$AS_XS" "$AS_T/xs0.orig"
as_run dialog off || fail "#1046 A3 off exits 0"
cmp -s "$AS_XS" "$AS_T/xs0.orig" || fail "#1046 A3 off leaves a value other than 1"
assert_eq "off" "$(as_xstate)" "#1046 A3 a value of 0 is off"
as_xclear
printf '{"env": {"%s": "1"}}\n' "$AS_XKEY" >"$AS_XS"; cp "$AS_XS" "$AS_T/xs1.orig"
assert_eq "partial" "$(as_xstate)" "#1046 A3 one target on is partial"
as_run dialog on || fail "#1046 A3 on exits 0"
cmp -s "$AS_XS" "$AS_T/xs1.orig" || fail "#1046 A3 a file already on is not rewritten"
assert_eq "on" "$(as_xstate)" "#1046 A3 every target on is on"
assert_eq "5" "$(as_run dialog status | jq '[.files[] | select(.on)] | length')" "#1046 A3 status lists every target"
rm -f "$AS_OTHER_HOME/settings.json"
assert_eq "partial" "$(as_xstate)" "#1046 A3 a missing folder file makes it partial"
pass "#1046 A3 status reads the key and off removes only the value 1"

# #1046 A4: 계정 폴더 settings.json이 원본으로 가는 심볼릭 링크면 링크를 남기고 원본에만 키를 한 번 넣는다.
as_xclear; as_xorig; cp "$AS_XS" "$AS_T/xs.orig"
ln -s "$AS_XS" "$AS_C_HOME/settings.json"
as_run dialog on || fail "#1046 A4 on exits 0"
[ -L "$AS_C_HOME/settings.json" ] || fail "#1046 A4 the symlink is kept"
assert_eq "1" "$(grep -c "$AS_XKEY" "$AS_XS")" "#1046 A4 the key is written once to the original"
assert_eq "4" "$(as_run dialog status | jq '.files | length')" "#1046 A4 the linked file is one target"
as_run dialog off || fail "#1046 A4 off exits 0"
cmp -s "$AS_XS" "$AS_T/xs.orig" || fail "#1046 A4 off restores the original"
[ -L "$AS_C_HOME/settings.json" ] || fail "#1046 A4 the symlink survives off"
pass "#1046 A4 symlinked settings are written once through the link"

# #1046 A5: 파일이 없으면 on은 600으로 만들고 off는 만들지 않는다. 잘못된 하위 명령은 exit 2.
as_xclear
as_run dialog on || fail "#1046 A5 on exits 0 without files"
while IFS= read -r AS_F; do
  assert_eq "600|1" "$(as_mode "$AS_F")|$(jq -r --arg k "$AS_XKEY" '.env[$k]' "$AS_F")" "#1046 A5 $AS_F is created private with the key"
done <<<"$(as_xfiles)"
as_xclear
as_run dialog off || fail "#1046 A5 off exits 0 without files"
assert_eq "$(as_xfiles | sed 's/$/ missing/')" "$(as_xsnap)" "#1046 A5 off creates no file"
for AS_ARGS in "dialog" "dialog nope" "dialog on extra"; do
  AS_RC=0
  # shellcheck disable=SC2086  # 인자 목록을 단어로 나눠 넘긴다
  as_run $AS_ARGS >/dev/null 2>&1 || AS_RC=$?
  assert_eq "2" "$AS_RC" "#1046 A5 '$AS_ARGS' is a usage error"
done
assert_contains "$(as_run nope 2>&1 || true)" "[detect|homes|dialog on|off|status|notice on|off|status]" "#1046 A5 usage lists dialog"
pass "#1046 A5 missing files and usage errors"

# #1046 A6: 보드 GET과 실행기는 대상 파일을 쓰지 않는다. POST …/dialog는 confirmed 없는 켜기를 400으로 거부하고,
# confirmed:true면 켜고 on:false면 끈다. 깨진 JSON이면 409와 경로. 지원 호스트가 없으면 GET의 dialog는 null, POST는 409.
as_xpost() { # 본문(JSON) → "본문\n상태 코드"
  curl -s -w '\n%{http_code}' -X POST -H "Origin: $AS_BASE" \
    -d "$(jq -c --arg t "$AS_TOKEN" '. + {t:$t}' <<<"$1")" "$AS_BASE/settings/account-switch/dialog"
}
as_xclear; as_xorig; cp "$AS_XS" "$AS_T/xs.orig"
AS_SNAP="$(as_xsnap)"
AS_GET="$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN")"
assert_eq "off|5|null" "$(jq -r '.dialog | "\(.state)|\(.files | length)|\(.error)"' <<<"$AS_GET")" "#1046 A6 GET reports the dialog state"
as_settings true 0
as_run || fail "#1046 A6 runner exits 0"
assert_eq "$AS_SNAP" "$(as_xsnap)" "#1046 A6 GET and the runner write no target"
AS_RES="$(as_xpost '{"on":true}')"
assert_eq "400" "$(tail -n 1 <<<"$AS_RES")" "#1046 A6 turning on without confirmed is refused"
assert_eq "$AS_SNAP" "$(as_xsnap)" "#1046 A6 a refused request writes nothing"
AS_RES="$(as_xpost '{"on":true,"confirmed":true}')"
assert_eq "200|true" "$(tail -n 1 <<<"$AS_RES")|$(sed '$d' <<<"$AS_RES" | jq -r '.ok')" "#1046 A6 a confirmed request turns it on"
assert_eq "on" "$(as_xstate)" "#1046 A6 every target is on"
assert_eq "on" "$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN" | jq -r '.dialog.state')" "#1046 A6 GET shows on"
AS_RES="$(as_xpost '{"on":false}')"
assert_eq "200" "$(tail -n 1 <<<"$AS_RES")" "#1046 A6 turning off needs no confirmation"
assert_eq "off" "$(as_xstate)" "#1046 A6 every target is off"
cmp -s "$AS_XS" "$AS_T/xs.orig" || fail "#1046 A6 off from the board restores the file"
echo '{' >"$AS_B_HOME/settings.json"
AS_SNAP="$(as_xsnap)"
AS_RES="$(as_xpost '{"on":true,"confirmed":true}')"
assert_eq "409" "$(tail -n 1 <<<"$AS_RES")" "#1046 A6 a broken target is a conflict"
assert_contains "$(sed '$d' <<<"$AS_RES" | jq -r '.message')" "$AS_B_HOME/settings.json" "#1046 A6 the conflict names the file"
assert_eq "$AS_SNAP" "$(as_xsnap)" "#1046 A6 the conflict writes nothing"
assert_contains "$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN" | jq -r '.dialog.error')" "$AS_B_HOME/settings.json" "#1046 A6 GET names the broken file"
rm -f "$AS_B_HOME/settings.json"
assert_eq "null" "$(curl -s "$AS_BASE2/settings/account-switch?t=$AS_TOKEN2" | jq -c '.dialog')" "#1046 A6 no supported host, no dialog view"
AS_CODE="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Origin: $AS_BASE2" \
  -d "$(jq -cn --arg t "$AS_TOKEN2" '{t:$t, on:true, confirmed:true}')" "$AS_BASE2/settings/account-switch/dialog")"
assert_eq "409" "$AS_CODE" "#1046 A6 no supported host refuses the dialog setting"
as_reset
pass "#1046 A6 the board writes the key only on a confirmed request"

# #1046 A7: GET의 dialog.orgs — 모든 계정 org가 같으면 same, 서로 다른 값이 둘 이상이면 mixed, 그 밖에는 unknown.
AS_ORG1="00000000-0000-4000-8000-0000000000aa"; AS_ORG2="00000000-0000-4000-8000-0000000000bb"
as_xorgs() { curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN" | jq -r '.dialog.orgs'; }
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $o는 jq가 펼친다
as_model --arg o "$AS_ORG1" '.accounts |= map(.organizationUuid = $o)'
assert_eq "same" "$(as_xorgs)" "#1046 A7 one organization is same"
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $o는 jq가 펼친다
as_model --arg o "$AS_ORG2" '.accounts[1].organizationUuid = $o'
assert_eq "mixed" "$(as_xorgs)" "#1046 A7 two organizations are mixed"
as_model '.accounts[1] |= del(.organizationUuid)'
assert_eq "unknown" "$(as_xorgs)" "#1046 A7 a missing organization is unknown"
as_model '.accounts |= map(del(.organizationUuid))'
assert_eq "unknown" "$(as_xorgs)" "#1046 A7 no organization is unknown"
as_xclear
pass "#1046 A7 the dialog view classifies the account organizations"

# #1046 A8: 개인 탭의 창 끄기 행 — 확인 대화(xddlg)·'권장' 칩·조직 혼합 경고가 있고, confirmed는 대화 확정 뒤에만 보낸다.
AS_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$AS_TPL" '<dialog class="b-dialog" id="xddlg"' "#1046 A8 the confirm dialog exists"
assert_contains "$AS_TPL" "다른 계정 세션 확인 창 끄기" "#1046 A8 the row names the setting"
assert_contains "$AS_TPL" "'권장'" "#1046 A8 the recommended chip"
assert_contains "$AS_TPL" "조직이 서로 다릅니다" "#1046 A8 the mixed organization warning"
assert_contains "$AS_TPL" "일부 계정만 켜짐" "#1046 A8 the partial state"
assert_eq "1" "$(grep -c 'confirmed: true' "$ROOT/scripts/board/template.html")" "#1046 A8 confirmed is sent from one place"
assert_contains "$(sed -n "/\$('xddlg').addEventListener('close'/,/^  });/p" "$ROOT/scripts/board/template.html")" "confirmed: true" "#1046 A8 confirmed is sent only after the dialog is confirmed"
case "$AS_TPL" in *"1시간 동안은 5초마다"*) fail "#1046 A8 the resume description no longer says one hour for the watch" ;; esac
assert_contains "$AS_TPL" "다음 전환까지" "#1046 A8 the resume description says the watch runs until the next switch"
pass "#1046 A8 the personal tab confirms before turning the dialog off"

# #1046 A9: setup 8-6은 동작·위험을 알리고 묻는다. dialog on·off를 적고, setup.sh·hooks는 dialog on을 부르지 않는다.
AS_SETUP86="$(sed -n '/^### 8-6\./,/^### 8-7\./p' "$ROOT/skills/setup/SKILL.md")"
assert_contains "$AS_SETUP86" "켤지 묻는다" "#1046 A9 setup asks before turning the dialog off"
assert_contains "$AS_SETUP86" "조직 관리자" "#1046 A9 setup names the risk"
assert_contains "$AS_SETUP86" "account_switch.py dialog on" "#1046 A9 setup has the on command"
assert_contains "$AS_SETUP86" "account_switch.py dialog off" "#1046 A9 setup has the off command"
assert_eq "" "$(grep -rn 'dialog on' "$ROOT/scripts/setup.sh" "$ROOT/hooks" || true)" "#1046 A9 setup.sh and hooks never turn it on"
pass "#1046 A9 setup asks before turning the account dialog off"

# #1046 A10: 문서에 변수 의미·위험·되돌리는 법.
AS_CONF="$(<"$ROOT/docs/configuration.md")"
assert_contains "$AS_CONF" "CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG" "#1046 A10 docs name the variable"
assert_contains "$AS_CONF" "조직 관리자" "#1046 A10 docs name the risk"
assert_contains "$AS_CONF" "dialog off" "#1046 A10 docs tell how to undo"
pass "#1046 A10 configuration docs explain the account dialog setting"

# ---- #1103 'auto mode를 기본으로?' 권유 창 막기(account_switch.py notice on|off|status, 실행기 자동 채우기) ----
# 대상은 HARNESS_CLAUDE_JSON과 계정 목록 폴더(a·b·c·x)의 .claude.json이다. 세 키를 true로 넣고 다른 키·형식·권한을 지킨다.
AS_NJ="$AS_T/claude.json"
AS_NKEYS='[.hasSeenAutoDefaultNotice, .autoDefaultNoticeOnAccount, .hasSeenAutoDefaultNudge]'
as_nfiles() { printf '%s\n' "$AS_NJ" "$AS_PRI_HOME/.claude.json" "$AS_B_HOME/.claude.json" "$AS_C_HOME/.claude.json" "$AS_OTHER_HOME/.claude.json"; }
as_nclear() { local f; while IFS= read -r f; do rm -f "$f"; done <<<"$(as_nfiles)"; }
as_nsnap() {
  local f
  while IFS= read -r f; do
    if [ -e "$f" ] || [ -L "$f" ]; then printf '%s %s %s\n' "$f" "$(cksum <"$f")" "$(as_mode "$f")"; else printf '%s missing\n' "$f"; fi
  done <<<"$(as_nfiles)"
}
as_nkeys() { jq -c "$AS_NKEYS" "$1"; }
as_nstate() { as_run notice status | jq -r '.state'; }
as_ino() { stat -c '%i' "$1" 2>/dev/null || stat -f '%i' "$1"; }
as_mtime() { stat -c '%Y.%i' "$1" 2>/dev/null || stat -f '%m.%i' "$1"; }
# N11: 실제 홈의 .claude.json — 블록 끝에서 바뀌지 않았는지 본다.
AS_REAL_CJ="$HOME/.claude.json"
as_realsnap() { if [ -e "$AS_REAL_CJ" ]; then cksum <"$AS_REAL_CJ"; else echo missing; fi; }
AS_REAL_SNAP="$(as_realsnap)"
as_reset
as_accounts a 10 10 10

# #1103 N1: notice on은 모든 대상에 세 키를 넣고 기존 키 값·순서·들여쓰기(2칸·탭·한 줄)·비ASCII·마지막 줄바꿈·권한을 지킨다. 없던 파일은 600.
as_nclear
printf '{\n  "oauthAccount": {\n    "emailAddress": "a@example.com"\n  },\n  "projects": {},\n  "한글": "값"\n}\n' >"$AS_NJ"; chmod 644 "$AS_NJ"
printf '{\n\t"projects": {},\n\t"oauthAccount": {\n\t\t"emailAddress": "b@example.com"\n\t}\n}' >"$AS_PRI_HOME/.claude.json"; chmod 640 "$AS_PRI_HOME/.claude.json"
printf '{"oauthAccount": {"emailAddress": "c@example.com"}, "projects": {}}\n' >"$AS_B_HOME/.claude.json"; chmod 644 "$AS_B_HOME/.claude.json"
AS_NOUT="$(as_run notice on)" || fail "#1103 N1 notice on exits 0"
assert_eq "5" "$(jq '.changed | length' <<<"$AS_NOUT")" "#1103 N1 every target is changed"
while IFS= read -r AS_F; do
  assert_eq "[true,true,true]" "$(as_nkeys "$AS_F")" "#1103 N1 $AS_F gets the three keys"
done <<<"$(as_nfiles)"
assert_eq '["oauthAccount","projects","한글","hasSeenAutoDefaultNotice","autoDefaultNoticeOnAccount","hasSeenAutoDefaultNudge"]|a@example.com' \
  "$(jq -c 'keys_unsorted' "$AS_NJ")|$(jq -r '.oauthAccount.emailAddress' "$AS_NJ")" "#1103 N1 other keys keep their values and order"
assert_eq "1|1" "$(grep -c '"한글": "값"' "$AS_NJ")|$(grep -c '^    "emailAddress"' "$AS_NJ")" "#1103 N1 non-ASCII text and two-space indentation stay"
assert_eq "$(printf '\t"projects": {},')" "$(sed -n 2p "$AS_PRI_HOME/.claude.json")" "#1103 N1 tab indentation is kept"
assert_eq "}" "$(tail -c 1 "$AS_PRI_HOME/.claude.json")" "#1103 N1 a file without a trailing newline stays without one"
assert_eq "1" "$(grep -c . "$AS_B_HOME/.claude.json")" "#1103 N1 a one-line file stays one line"
assert_eq '["oauthAccount","projects","hasSeenAutoDefaultNotice","autoDefaultNoticeOnAccount","hasSeenAutoDefaultNudge"]' \
  "$(jq -c 'keys_unsorted' "$AS_B_HOME/.claude.json")" "#1103 N1 the one-line file keeps its key order"
assert_eq "644|640|644|600|600" "$(as_mode "$AS_NJ")|$(as_mode "$AS_PRI_HOME/.claude.json")|$(as_mode "$AS_B_HOME/.claude.json")|$(as_mode "$AS_C_HOME/.claude.json")|$(as_mode "$AS_OTHER_HOME/.claude.json")" \
  "#1103 N1 file modes are kept and new files are private"
assert_eq "" "$(find "$AS_T" "$AS_PRI_HOME" "$AS_B_HOME" -maxdepth 1 -name '.tmp-*')" "#1103 N1 no temporary file is left"
[ -e "$AS_PRI_HOME/settings.json" ] && fail "#1103 N1 settings.json (permission mode) is not touched"
pass "#1103 N1 notice on fills every target and keeps the file format"

# #1103 N2: 대상 하나가 깨진 JSON이거나 최상위가 배열이면 on은 아무 파일도 쓰지 않고 경로를 stderr에 알린다.
for AS_BROKEN in '{' '[]'; do
  as_nclear
  printf '{"projects": {}}\n' >"$AS_NJ"
  printf '%s' "$AS_BROKEN" >"$AS_B_HOME/.claude.json"
  AS_SNAP="$(as_nsnap)"
  AS_RC=0; as_run notice on 2>"$AS_T/nerr" >/dev/null || AS_RC=$?
  assert_eq "1" "$AS_RC" "#1103 N2 on exits 1 for $AS_BROKEN"
  assert_contains "$(<"$AS_T/nerr")" "$AS_B_HOME/.claude.json" "#1103 N2 stderr names the broken file"
  assert_eq "$AS_SNAP" "$(as_nsnap)" "#1103 N2 no file is written for $AS_BROKEN"
done
pass "#1103 N2 a broken target blocks every write"

# #1103 N3: 이미 셋 다 true면 on은 아무것도 바꾸지 않는다(mtime·inode 그대로).
as_nclear
as_run notice on >/dev/null || fail "#1103 N3 first on"
AS_NM="$(as_mtime "$AS_NJ")"; sleep 1  # mtime이 초 단위라 1초 뒤에 다시 써야 차이가 보인다
assert_eq '{"changed":[]}' "$(as_run notice on | jq -c .)" "#1103 N3 on with every key set changes nothing"
assert_eq "$AS_NM" "$(as_mtime "$AS_NJ")" "#1103 N3 the file is not rewritten"
pass "#1103 N3 notice on skips files already set"

# #1103 N4: 같은 실제 파일을 가리키는 심볼릭 링크는 한 번만 다루고 링크로 남는다.
as_nclear
printf '{"projects": {}}\n' >"$AS_NJ"
ln -s "$AS_NJ" "$AS_C_HOME/.claude.json"
AS_NOUT="$(as_run notice on)" || fail "#1103 N4 on exits 0"
[ -L "$AS_C_HOME/.claude.json" ] || fail "#1103 N4 the symlink is kept"
assert_eq "4|[true,true,true]" "$(jq '.changed | length' <<<"$AS_NOUT")|$(as_nkeys "$AS_NJ")" "#1103 N4 the linked file is one target"
assert_eq "4" "$(as_run notice status | jq '.files | length')" "#1103 N4 status lists the linked file once"
pass "#1103 N4 symlinked .claude.json is written once through the link"

# #1103 N5: off는 두 notice 키(값 true)만 지우고 hasSeenAutoDefaultNudge와 다른 키는 남긴다. status는 on/partial/off, 깨진 파일이면 exit 1.
as_nclear
printf '{"projects": {}, "hasSeenAutoDefaultNotice": false}\n' >"$AS_NJ"
assert_eq "off" "$(as_nstate)" "#1103 N5 nothing set is off"
as_run notice on >/dev/null || fail "#1103 N5 on"
assert_eq "on" "$(as_nstate)" "#1103 N5 every target set is on"
as_run notice off >/dev/null || fail "#1103 N5 off exits 0"
assert_eq '{"projects":{},"hasSeenAutoDefaultNudge":true}' "$(jq -c . "$AS_NJ")" "#1103 N5 off keeps the nudge key and other keys"
assert_eq "off" "$(as_nstate)" "#1103 N5 after off the state is off"
printf '{"hasSeenAutoDefaultNotice": "yes"}\n' >"$AS_NJ"; cp "$AS_NJ" "$AS_T/nj.orig"
as_run notice off >/dev/null || fail "#1103 N5 off with a non-true value"
cmp -s "$AS_NJ" "$AS_T/nj.orig" || fail "#1103 N5 off leaves a value other than true"
as_run notice on >/dev/null; rm -f "$AS_OTHER_HOME/.claude.json"
assert_eq "partial" "$(as_nstate)" "#1103 N5 a missing folder file is partial"
echo '{' >"$AS_B_HOME/.claude.json"
AS_RC=0; as_run notice status >"$AS_T/nstatus" || AS_RC=$?
assert_eq "1" "$AS_RC" "#1103 N5 status exits 1 with a broken file"
assert_eq "true" "$(jq --arg f "$AS_B_HOME/.claude.json" '[.files[] | select(.path == $f) | .error | type == "string"] == [true]' "$AS_T/nstatus")" "#1103 N5 status names the error"
pass "#1103 N5 notice off and status"

# #1103 N6: 자동 전환이 켜진 실행기는 전환 여부와 상관없이 목록의 모든 계정 폴더와 HARNESS_CLAUDE_JSON을 채우고, 새 계정 폴더도 다음 실행에 채운다.
# HM_ACCOUNT_SWITCH_AUTO_NOTICE=0(환경변수 또는 config)이면 쓰지 않는다. 깨진 대상이 있으면 아무것도 쓰지 않고 전환은 평소대로 한다.
as_nclear; as_reset; as_accounts a 10 10 10; as_settings true 0
as_run || fail "#1103 N6 runner exits 0 without a switch"
assert_eq "0" "$(as_selects)" "#1103 N6 no switch happens at 10%"
while IFS= read -r AS_F; do
  assert_eq "[true,true,true]" "$(as_nkeys "$AS_F")" "#1103 N6 runner fills $AS_F"
done <<<"$(as_nfiles)"
AS_NEW_HOME="$AS_T/profiles/claude-profiles/p7/home"; mkdir -p "$AS_NEW_HOME"
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $h는 jq가 펼친다
as_model --arg h "$AS_NEW_HOME" '.accounts += [{id: "00000007-0000-4000-8000-000000000001", email: "n@example.com", home: $h, rate: {status: "error"}}]'
as_run || fail "#1103 N6 runner exits 0 with a new account"
assert_eq "[true,true,true]|600" "$(as_nkeys "$AS_NEW_HOME/.claude.json")|$(as_mode "$AS_NEW_HOME/.claude.json")" "#1103 N6 a new account folder is filled on the next run"
as_nclear; rm -f "$AS_NEW_HOME/.claude.json"; as_reset; as_accounts a 95 10 10; as_settings true 0
as_run || fail "#1103 N6 runner exits 0 with a switch"
assert_eq "1" "$(as_selects)" "#1103 N6 the switch happens"
assert_eq "[true,true,true]|[true,true,true]" "$(as_nkeys "$AS_B_HOME/.claude.json")|$(as_nkeys "$AS_NJ")" "#1103 N6 the switch target and the default file are filled"
as_nclear; as_reset; as_accounts a 10 10 10; as_settings true 0
HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 as_run || fail "#1103 N6 runner exits 0 with the env off"
assert_eq "$(as_nfiles | sed 's/$/ missing/')" "$(as_nsnap)" "#1103 N6 HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 in env writes nothing"
echo 'HM_ACCOUNT_SWITCH_AUTO_NOTICE=0' >"$AS_DATA/config"
as_run || fail "#1103 N6 runner exits 0 with the config off"
assert_eq "$(as_nfiles | sed 's/$/ missing/')" "$(as_nsnap)" "#1103 N6 HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 in config writes nothing"
rm -f "$AS_DATA/config"
as_reset; as_accounts a 95 10 10; as_settings true 0
echo '{' >"$AS_C_HOME/.claude.json"
AS_SNAP="$(as_nsnap)"
as_run 2>"$AS_T/nrunerr" || fail "#1103 N6 runner exits 0 with a broken target"
assert_eq "$AS_SNAP" "$(as_nsnap)" "#1103 N6 a broken target blocks every write from the runner"
assert_contains "$(<"$AS_T/nrunerr")" "$AS_C_HOME/.claude.json" "#1103 N6 the runner names the broken file on stderr"
assert_eq "1" "$(as_selects)" "#1103 N6 the switch still happens"
as_nclear; as_reset
pass "#1103 N6 the runner fills every account folder before choosing an account"

# #1103 N7: 쓰기는 임시 파일 + rename이다(inode가 바뀌고 .tmp-*가 남지 않음). replace 직전에 파일이 바뀌면 다시 읽어 그 사이 키를 지킨다.
printf '{"projects": {}}\n' >"$AS_NJ"
AS_INO="$(as_ino "$AS_NJ")"
HARNESS_CLAUDE_JSON="$AS_NJ" HARNESS_METRICS_DIR="$AS_DATA" ORCA_CLI_COMMAND=/nonexistent python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1])
import account_notice as N, account_dialog as D
orig, calls = D._write, []
def racy(f, data, before_replace=None):
    if not calls:
        calls.append(1)
        with open(f["real"], "w") as fh:
            fh.write("{\"projects\": {}, \"late\": 1}\n")
    return orig(f, data, before_replace)
D._write = racy
print(N.apply(True))' "$ROOT/scripts/board" >/dev/null || fail "#1103 N7 a racing write is retried"
assert_eq '[1,true,true,true]' "$(jq -c "[.late] + $AS_NKEYS" "$AS_NJ")" "#1103 N7 a key written before replace is kept"
[ "$AS_INO" != "$(as_ino "$AS_NJ")" ] || fail "#1103 N7 the file is replaced by rename"
assert_eq "" "$(find "$AS_T" -maxdepth 1 -name '.tmp-*')" "#1103 N7 no temporary file is left"
printf '{"projects": {}}\n' >"$AS_NJ"
AS_RC=0; HARNESS_CLAUDE_JSON="$AS_NJ" HARNESS_METRICS_DIR="$AS_DATA" ORCA_CLI_COMMAND=/nonexistent python3 -I -c 'import sys, os; sys.path.insert(0, sys.argv[1])
import account_notice as N, account_dialog as D
orig, n = D._write, [0]
def racy(f, data, before_replace=None):
    n[0] += 1
    with open(f["real"], "w") as fh:
        fh.write("{\"projects\": {}, \"n\": %d}\n" % n[0] + " " * n[0])
    return orig(f, data, before_replace)
D._write = racy
try:
    N.apply(True)
except N.NoticeError as e:
    print(e); sys.exit(3)' "$ROOT/scripts/board" >"$AS_T/nrace" 2>&1 || AS_RC=$?
assert_eq "3" "$AS_RC" "#1103 N7 a file that keeps changing is reported"
assert_contains "$(<"$AS_T/nrace")" "$AS_NJ" "#1103 N7 the error names the file"
assert_eq "null" "$(jq -c '.hasSeenAutoDefaultNotice' "$AS_NJ")" "#1103 N7 the changing file is not written"
assert_eq "" "$(find "$AS_T" -maxdepth 1 -name '.tmp-*')" "#1103 N7 no temporary file is left after giving up"
rm -f "$AS_NJ"
pass "#1103 N7 writes are atomic and merge a concurrent change"

# #1103 N9: 잘못된 하위 명령은 exit 2이고 usage에 notice가 나온다.
for AS_ARGS in "notice" "notice foo" "notice on extra"; do
  AS_RC=0
  # shellcheck disable=SC2086  # 인자 목록을 단어로 나눠 넘긴다
  as_run $AS_ARGS >/dev/null 2>&1 || AS_RC=$?
  assert_eq "2" "$AS_RC" "#1103 N9 '$AS_ARGS' is a usage error"
done
assert_contains "$(as_run notice foo 2>&1 || true)" "notice on|off|status" "#1103 N9 usage lists notice"
pass "#1103 N9 notice usage errors"

# #1103 N10: 문서에 세 키·끄는 키·되돌리는 법, changelog 조각.
for AS_DOC in "$ROOT/docs/configuration.md" "$ROOT/docs/privacy.md"; do
  AS_TXT="$(<"$AS_DOC")"
  for AS_W in hasSeenAutoDefaultNotice autoDefaultNoticeOnAccount hasSeenAutoDefaultNudge HM_ACCOUNT_SWITCH_AUTO_NOTICE "notice off"; do
    assert_contains "$AS_TXT" "$AS_W" "#1103 N10 ${AS_DOC##*/} mentions $AS_W"
  done
done
assert_contains "$(cat "$ROOT"/changelog.d/1103-*.md "$ROOT/CHANGELOG.md" 2>/dev/null || true)" "#1103" "#1103 N10 changelog records the notice"
pass "#1103 N10 docs explain the notice keys"

# #1103 N11: 실행기를 부르는 래퍼가 HARNESS_CLAUDE_JSON으로 격리되고, 실제 홈 .claude.json은 바뀌지 않았다.
for AS_W in board-account.sh board-account-bgmove.sh board-account-owner.sh board-account-pin.sh board-account-local.sh; do
  assert_contains "$(<"$ROOT/tests/$AS_W")" 'HARNESS_CLAUDE_JSON="$' "#1103 N11 $AS_W isolates .claude.json"
done
assert_eq "$AS_REAL_SNAP" "$(as_realsnap)" "#1103 N11 the real ~/.claude.json is untouched"
pass "#1103 N11 tests never touch the real .claude.json"

# A12: 새로 만들거나 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/scripts/board/account_switch.py" "$ROOT/scripts/board/session_state.py" \
  "$ROOT/scripts/board/account_host.py" "$ROOT/scripts/board/account_host_orca.py" "$ROOT/docs/configuration.md" \
  "$ROOT/skills/setup/SKILL.md" "$ROOT/CHANGELOG.md" "$ROOT/changelog.d/819-account-switch-rules.md" "$ROOT/docs/privacy.md" \
  "$ROOT/tests/board-account.sh" "$ROOT/scripts/schedule.sh" "$ROOT/scripts/runner-statusline.sh" "$ROOT/tests/runner-statusline.sh" \
  "$ROOT/scripts/board/account_dialog.py" "$ROOT/changelog.d/1046-account-dialog.md" \
  "$ROOT/scripts/board/account_notice.py" "$ROOT/changelog.d/1103-auto-mode-notice.md" "$ROOT/scripts/board/account_local.py" >/dev/null || fail "identifier scan passes"
pass "A12 identifier scan"

# R1(#1237): Orca가 세션을 새 핸들로 다시 띄워도(sid는 같음) 전환 때 잡은 대상(sid)을 찾아 새 핸들로 재개를 보낸다.
# 이력 terminal은 새 핸들, from_terminal은 옛 핸들이고 '세션을 찾지 못함'은 남기지 않는다.
as_reset; rm -f "$AS_SCREENS"/*.json
as_accounts a 95/50 10 10
as_settings true 0 false true
as_session 61 '{"status":"busy","state":"running","sid":"sid-61"}' | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "sid-61" "$(jq -r --arg h "$(as_handle 61)" '.resume.target_sids[$h]' "$AS_STATE")" "#1237 R1 the switch records the sid of each target"
as_session 62 '{"sid":"sid-61"}' | jq -s . >"$AS_SESS"
for _ in 1 2 3; do as_run || fail "runner run"; done
assert_eq "1" "$(grep -c "^terminal send $(as_handle 62) " "$AS_LOG" || true)" "#1237 R1 the resume goes to the new handle once"
assert_eq "1" "$(as_sends)" "#1237 R1 nothing else is sent"
assert_eq "1" "$(jq -s '[.[] | select(.kind == "resume")] | length' "$AS_HIST")" "#1237 R1 one resume in history"
assert_eq "$(as_handle 62)" "$(jq -rs '[.[] | select(.kind == "resume")][0].terminal' "$AS_HIST")" "#1237 R1 history terminal is the new handle"
assert_eq "$(as_handle 61)" "$(jq -rs '[.[] | select(.kind == "resume")][0].from_terminal' "$AS_HIST")" "#1237 R1 history from_terminal is the old handle"
case "$(<"$AS_HIST")" in *"세션을 찾지 못함"*) fail "#1237 R1 a target found by sid is not recorded as missing" ;; esac
assert_eq "1" "$(jq '.resume.sent | length' "$AS_STATE")" "#1237 R1 sent has one entry"
pass "#1237 R1 resume follows a session whose handle changed (same sid)"

# R2(#1237): 헤드리스(`claude -p`) 러너 세션은 재개 대상에 넣지 않는다. 대조군 일반 세션은 그대로 대상이다.
as_reset; rm -f "$AS_SCREENS"/*.json
as_accounts a 95/50 10 10
as_settings true 0 false true
{ as_session 63 '{"status":"busy","state":"running","sid":"sid-63","headless":true}'; as_session 64 "$AS_BUSY"; } | jq -s . >"$AS_SESS"
as_run || fail "runner run"
assert_eq "no" "$(jq -r --arg h "$(as_handle 63)" 'if (.resume.targets | index($h)) == null then "no" else "yes" end' "$AS_STATE")" "#1237 R2 the headless session is not a target"
assert_eq "yes" "$(jq -r --arg h "$(as_handle 64)" 'if (.resume.targets | index($h)) == null then "no" else "yes" end' "$AS_STATE")" "#1237 R2 the interactive session is a target"
{ as_session 63 '{"status":"busy","state":"running","sid":"sid-63","headless":true}'; as_session 64; } | jq -s . >"$AS_SESS"
for _ in 1 2; do as_run || fail "runner run"; done
assert_eq "0" "$(grep -c "^terminal send $(as_handle 63) " "$AS_LOG" || true)" "#1237 R2 no resume to the headless session"
assert_eq "0" "$(jq -s --arg h "$(as_handle 63)" '[.[] | select(.kind == "resume_skip" and .terminal == $h)] | length' "$AS_HIST")" "#1237 R2 no skip record for the headless session"
assert_eq "1" "$(grep -c "^terminal send $(as_handle 64) " "$AS_LOG" || true)" "#1237 R2 the interactive session is resumed once"
pass "#1237 R2 headless sessions are excluded from resume targets"

# R3(#1237): 같은 sid가 새 핸들에서 진짜 작업 중이면 보내지 않고 '작업 중인 세션'만 남긴다(terminal은 새 핸들, from_terminal은 옛 핸들).
as_reset; rm -f "$AS_SCREENS"/*.json
as_accounts a 95/50 10 10
as_settings true 0 false true
as_session 65 '{"status":"busy","state":"running","sid":"sid-65"}' | jq -s . >"$AS_SESS"
as_run || fail "runner run"
as_session 66 '{"status":"busy","state":"running","sid":"sid-65"}' | jq -s . >"$AS_SESS"
for _ in 1 2; do as_run || fail "runner run"; done
assert_eq "0" "$(as_sends)" "#1237 R3 a busy session gets no resume"
assert_eq "1" "$(jq -s '[.[] | select(.kind == "resume_skip")] | length' "$AS_HIST")" "#1237 R3 exactly one skip record"
assert_eq "작업 중인 세션" "$(jq -rs '[.[] | select(.kind == "resume_skip")][0].reason' "$AS_HIST")" "#1237 R3 skip reason is busy"
assert_eq "$(as_handle 66)" "$(jq -rs '[.[] | select(.kind == "resume_skip")][0].terminal' "$AS_HIST")" "#1237 R3 skip terminal is the new handle"
assert_eq "$(as_handle 65)" "$(jq -rs '[.[] | select(.kind == "resume_skip")][0].from_terminal' "$AS_HIST")" "#1237 R3 skip from_terminal is the old handle"
case "$(<"$AS_HIST")" in *"세션을 찾지 못함"*) fail "#1237 R3 a target found by sid is not recorded as missing" ;; esac
pass "#1237 R3 a really busy session found by sid is skipped once as busy"

# R4(#1237): view()가 history.jsonl 전체를 세어 state.resume_summary를 낸다. 읽기만 하고 파일·state.json은 건드리지 않는다.
as_reset
mkdir -p "$AS_DATA/account-switch"
{
  jq -cn '{at:"2026-01-01T00:00:00Z", kind:"switch", switch_id:"s1"}'
  jq -cn '{at:"2026-01-01T00:01:00Z", kind:"resume", switch_id:"s1", terminal:"term_a"}'
  jq -cn '{at:"2026-01-01T00:01:00Z", kind:"resume_skip", switch_id:"s1", terminal:"term_b", reason:"작업 중인 세션"}'
  jq -cn '{at:"2026-01-01T00:02:00Z", kind:"resume_skip", switch_id:"s1", terminal:"term_c", reason:"작업 중인 세션"}'
  jq -cn '{at:"2026-01-01T00:02:00Z", kind:"resume_skip", switch_id:"s1", terminal:"term_d", reason:"세션을 찾지 못함"}'
} >"$AS_HIST"
as_mtime() { python3 -c 'import os,sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"; }
AS_H_BEFORE="$(<"$AS_HIST")"; AS_M_BEFORE="$(as_mtime "$AS_HIST")"
AS_HAD_STATE=0; [ -f "$AS_STATE" ] && AS_HAD_STATE=1
AS_SUM="$(HARNESS_METRICS_DIR="$AS_DATA" python3 -c 'import sys,json; sys.path.insert(0,sys.argv[1]); import account_switch; print(json.dumps(account_switch.view(host=None)["state"]["resume_summary"], ensure_ascii=False, sort_keys=True))' "$ROOT/scripts/board" 2>&1)" || fail "#1237 R4 view() has state.resume_summary: $AS_SUM"
assert_eq '{"sent": 1, "skipped": {"세션을 찾지 못함": 1, "작업 중인 세션": 2}}' "$AS_SUM" "#1237 R4 resume_summary counts the whole history"
assert_eq "$AS_H_BEFORE" "$(<"$AS_HIST")" "#1237 R4 view does not rewrite history"
assert_eq "$AS_M_BEFORE" "$(as_mtime "$AS_HIST")" "#1237 R4 view does not touch the history mtime"
AS_HAS_STATE=0; [ -f "$AS_STATE" ] && AS_HAS_STATE=1
assert_eq "$AS_HAD_STATE" "$AS_HAS_STATE" "#1237 R4 view does not create state.json"
pass "#1237 R4 view reports resume_summary without writing"

# R5(#1237): annotate가 claude 명령줄 인자의 -p/--print로 headless를 표시한다. 환경 토큰(NAME=…) 안의 --print는 무시한다.
mkdir -p "$AS_T/psbin"
cat >"$AS_T/psbin/ps" <<EOF2
#!/usr/bin/env bash
cat <<'OUT'
  701 claude -p --output-format stream-json ORCA_TERMINAL_HANDLE=$(as_handle 71) HOME=/x
  702 claude --resume x ORCA_TERMINAL_HANDLE=$(as_handle 72) HOME=/x
  703 claude --resume y HM_X=--print ORCA_TERMINAL_HANDLE=$(as_handle 73)
OUT
EOF2
chmod +x "$AS_T/psbin/ps"
AS_ANN="$(PATH="$AS_T/psbin:$PATH" python3 -c 'import sys,json; sys.path.insert(0,sys.argv[1]); import account_host_orca as O; items=[{"pid":701},{"pid":702},{"pid":703}]; O.OrcaSessions("/nonexistent").annotate(items); print(json.dumps(items))' "$ROOT/scripts/board")" || fail "#1237 R5 annotate runs"
assert_eq "$(as_handle 71) $(as_handle 72) $(as_handle 73)" "$(jq -r 'map(.host_ref) | join(" ")' <<<"$AS_ANN")" "#1237 R5 host_ref is the Orca handle of each process"
assert_eq "true false false" "$(jq -r 'map(.headless == true) | map(tostring) | join(" ")' <<<"$AS_ANN")" "#1237 R5 only the -p process is headless"
pass "#1237 R5 annotate marks headless claude -p sessions"

# ---- #1239: 계정 자동 전환의 판정·경쟁·기록 유실 회귀 (T1·T3·T5·T6·T7) ----
# $1=Python 본문(account_switch를 sw로 import한 뒤, 추가 인자는 sys.argv[2:]) — as_run과 같은 격리 환경으로 실행기 함수를 직접 부른다.
as_py() {
  local code="$1"
  shift
  env PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="$AS_BIN/orca" HARNESS_METRICS_DIR="$AS_DATA" \
    HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AS_SESS" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$AS_T/owner-watch-spawn.log" HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$AS_T/bg-move-spawn.log" \
    HARNESS_CLAUDE_SETTINGS="$AS_T/settings.json" HARNESS_CLAUDE_JSON="$AS_T/claude.json" \
    python3 -B -I -c "import sys, os, time
sys.path.insert(0, sys.argv[1])
import account_switch as sw
$code" "$ROOT/scripts/board" "$@"
}
# 실행기를 지금 시각 + $1초로 한 번 돈다(sleep 없이 시간 경과를 만든다).
as_run_at() { as_py 'sw.run(now=time.time() + float(sys.argv[2]))' "$1"; }
# 마지막 select가 고른 계정 번호(a=1·b=2·c=3), select가 없으면 빈 값.
as_sel() { grep '^account select' "$AS_LOG" | tail -n 1 | sed 's/^account select 0000000\(.\)-.*/\1/' || true; }
# 지금보다 $1초 전의 ISO 시각(음수면 앞날).
as_ago() { jq -rn --argjson s "$1" '(now - $s) | floor | todate'; }
# $1=계정 인덱스(0=a 1=b 2=c) $2=마지막 5시간 값 $3=리셋 ISO(빈 값이면 리셋 시각 없음) — status가 error인 응답이 마지막 값만 들고 있는 계정.
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_limited() {
  as_model --argjson i "$1" --argjson v "$2" --arg r "$3" \
    '.accounts[$i].rate = ({status: "error", session: $v} + (if $r == "" then {} else {sessionResetsAt: $r} end))'
}
as_t_reset() { as_reset; rm -rf "$AS_DATA/issue-auto" "$AS_DATA/harvest-auto" "$AS_DATA/autofix" "$AS_DATA/account-pin" "$AS_DATA/account-pin.json"; }
AS_ID_A="00000001-0000-4000-8000-000000000001"
AS_ID_B="00000002-0000-4000-8000-000000000001"
# issue-auto/state.json을 issue-auto.sh가 쓰는 모양으로 쓴다: $1=auth_wait home(빈 값이면 없음) $2=auth_tried home(빈 값이면 없음) $3=기록 시각(ISO)
as_ia_state() {
  mkdir -p "$AS_DATA/issue-auto"
  jq -n --arg wh "$1" --arg th "$2" --arg at "$3" \
    '(if $wh == "" then {} else {auth_wait: {since: $at, home: $wh, notified_session: null, checked_tick: null}} end)
     + {issues: (if $th == "" then {} else {"proj#1": {status: "queued", result: "failed", reason: "auth_expired", finished_at: $at, auth_tried: [$th], at: $at}} end)}' \
    >"$AS_DATA/issue-auto/state.json"
}
# 정기 실행 직후의 상태를 흉내낸다: 마지막 전환은 한 시간 전, 지난 실행의 활성 계정은 $1.
as_seed_state() {
  mkdir -p "$AS_DATA/account-switch"
  jq -n --argjson t "$(($(date +%s) - 3600))" --arg id "$1" '{last_switch_at: $t, active_seen: $id}' >"$AS_STATE"
}

# T1a(#1239): 후보 b에서 인증 실패가 관찰됐으면(issue-auto의 auth_wait 또는 auth_tried) 사용량이 여유 있어도 건너뛰고 c로 옮긴다.
# 대조군(기록 없음)은 지금도 b로 옮긴다(characterization).
as_t_reset
as_accounts a 95 10 10
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 1200)" '.accounts[1].rate.updatedAt = $u'
as_settings true 0
as_ia_state "$AS_B_HOME" "" "$(as_ago 600)"
as_run || fail "T1a runner run (auth_wait)"
assert_eq "3" "$(as_sel)" "#1239 T1a a candidate in issue-auto's auth_wait is skipped, the next candidate is chosen"
as_t_reset
as_accounts a 95 10 10
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 1200)" '.accounts[1].rate.updatedAt = $u'
as_settings true 0
as_ia_state "" "$AS_B_HOME" "$(as_ago 600)"
as_run || fail "T1a runner run (auth_tried)"
assert_eq "3" "$(as_sel)" "#1239 T1a a candidate in an issue's auth_tried is skipped, the next candidate is chosen"
as_t_reset
as_accounts a 95 10 10
as_settings true 0
as_run || fail "T1a runner run (control)"
assert_eq "2" "$(as_sel)" "#1239 T1a control: without an auth failure record the first usable candidate is chosen"
pass "#1239 T1a a candidate with an observed auth failure is skipped"

# T1b(#1239): 활성 보조 계정 b의 인증 실패가 관찰되면(auth_wait 또는 auth_tried) 사용량이 여유 있어도 c로 옮긴다. 대조군은 머문다(characterization).
as_t_reset
as_accounts b 90 10 10
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 1200)" '.accounts[1].rate.updatedAt = $u'
as_settings true 0
as_ia_state "$AS_B_HOME" "" "$(as_ago 600)"
as_run || fail "T1b runner run (auth_wait)"
assert_eq "3" "$(as_sel)" "#1239 T1b the active secondary in auth_wait is left for the next account"
as_t_reset
as_accounts b 90 10 10
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 1200)" '.accounts[1].rate.updatedAt = $u'
as_settings true 0
as_ia_state "" "$AS_B_HOME" "$(as_ago 600)"
as_run || fail "T1b runner run (auth_tried)"
assert_eq "3" "$(as_sel)" "#1239 T1b the active secondary in auth_tried is left for the next account"
as_t_reset
as_accounts b 90 10 10
as_settings true 0
as_run || fail "T1b runner run (control)"
assert_eq "" "$(as_sel)" "#1239 T1b control: without an auth failure record the active secondary stays"
pass "#1239 T1b an active secondary with an observed auth failure is left"

# T1c(#1239): 활성 보조 계정의 사용량을 15분 못 읽으면 다음 후보로 옮긴다. 15분 전에는 머문다(sleep 없이 run(now=...)).
as_t_reset
as_accounts b 90 rl 10
as_settings true 0
as_run_at 0 || fail "T1c run at 0"
assert_eq "" "$(as_sel)" "#1239 T1c unknown usage just observed keeps the account"
as_run_at 840 || fail "T1c run at 14 minutes"
assert_eq "" "$(as_sel)" "#1239 T1c unknown usage for 14 minutes keeps the account"
as_run_at 960 || fail "T1c run at 16 minutes"
assert_eq "3" "$(as_sel)" "#1239 T1c unknown usage for 16 minutes moves to the next candidate"
pass "#1239 T1c unknown usage for 15 minutes excludes the active secondary"

# T1d(#1239): 제외된 계정은 어느 단계에서도 고르지 않다가, 제외 시각보다 새로운 사용량을 읽으면 풀려 다시 후보가 된다.
as_t_reset
as_accounts b 90 rl 10
as_settings true 0
as_run_at 0 || fail "T1d run at 0"
as_run_at 960 || fail "T1d run at 16 minutes"
assert_eq "1" "$(as_selects)" "#1239 T1d b is excluded after 15 minutes of unknown usage"
as_model '.accounts[2].rate.session = 95'
as_run_at 1000 || fail "T1d run while excluded"
assert_eq "1" "$(as_selects)" "#1239 T1d an excluded account is not chosen even as the last resort"
as_model '.accounts[1].rate = {status: "ok", session: 10, updatedAt: ((now + 1050) | floor | todate)}'
as_run_at 1100 || fail "T1d run after a newer reading"
assert_eq "2" "$(as_sel)" "#1239 T1d a usage reading newer than the exclusion releases the account"
pass "#1239 T1d an exclusion is released by a newer usage reading"

# T1e(#1239): harvest-auto·autofix의 auth_expired 기록(계정 폴더 없음)은 전환 뒤의 기록이고 활성 계정 사용량을 모를 때만 근거다.
# 사용량을 알면 정상 계정을 빼지 않고, 전환 전의 기록도 근거가 아니다(둘 다 characterization).
for AS_KIND in harvest-auto autofix; do
  as_t_reset
  as_accounts b 90 rl 10
  as_settings true 0
  as_seed_state "$AS_ID_B"
  mkdir -p "$AS_DATA/$AS_KIND"
  jq -cn --arg at "$(as_ago 300)" '{at: $at, event: "finished", project: "x", outcome: "failed", reason: "auth_expired"}' >"$AS_DATA/$AS_KIND/runs.jsonl"
  as_run || fail "T1e runner run ($AS_KIND)"
  assert_eq "3" "$(as_sel)" "#1239 T1e $AS_KIND auth_expired after the last switch with unknown usage moves the active secondary"
done
as_t_reset
as_accounts b 90 10 10
as_settings true 0
as_seed_state "$AS_ID_B"
mkdir -p "$AS_DATA/harvest-auto"
jq -cn --arg at "$(as_ago 300)" '{at: $at, event: "finished", project: "x", outcome: "failed", reason: "auth_expired"}' >"$AS_DATA/harvest-auto/runs.jsonl"
as_run || fail "T1e runner run (known usage)"
assert_eq "" "$(as_sel)" "#1239 T1e a known-usage account is not excluded by a folderless auth_expired"
as_t_reset
as_accounts b 90 rl 10
as_settings true 0
as_seed_state "$AS_ID_B"
mkdir -p "$AS_DATA/harvest-auto"
jq -cn --arg at "$(as_ago 7200)" '{at: $at, event: "finished", project: "x", outcome: "failed", reason: "auth_expired"}' >"$AS_DATA/harvest-auto/runs.jsonl"
as_run || fail "T1e runner run (before the switch)"
assert_eq "" "$(as_sel)" "#1239 T1e an auth_expired before the last switch is no evidence"
as_t_reset
pass "#1239 T1e folderless auth_expired counts only after the switch and with unknown usage"

# T3(#1239): homes는 오래된 사용량(기본 30분 넘김)을 usage null로 낸다. --pin-path로 고른 계정도 같다. 읽기만 한다.
as_t_reset
as_accounts a 40 10 10
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 18000)" '.accounts[0].rate.updatedAt = $u'
# shellcheck disable=SC2016  # as_model은 jq 래퍼다 — 작은따옴표 안 $변수는 jq가 펼친다
as_model --arg u "$(as_ago 10)" '.accounts[1].rate.updatedAt = $u'
as_settings true 0
AS_T3="$(as_run homes)" || fail "T3 homes exits 0"
assert_eq "a@example.com|null;b@example.com|10;c@example.com|10" "$(jq -r 'map("\(.name)|\(.usage)") | join(";")' <<<"$AS_T3")" "#1239 T3 homes reports a 5-hour-old usage as null and a fresh one as is"
assert_eq "0" "$(as_selects)" "#1239 T3 homes never selects an account"
assert_not_file "$AS_STATE" "#1239 T3 homes writes no state"
mkdir -p "$AS_T/pinned/repo"
AS_T3_REPO="$(cd "$AS_T/pinned/repo" && pwd -P)"
jq -n --arg p "$AS_T3_REPO" '{enabled: true, rules: [{path: $p, account: "a@example.com"}]}' >"$AS_DATA/account-pin.json"
AS_T3P="$(as_run homes --pin-path "$AS_T3_REPO")" || fail "T3 homes --pin-path exits 0"
assert_eq "a@example.com|null|true" "$(jq -r 'map("\(.name)|\(.usage)|\(.chosen)") | join(";")' <<<"$AS_T3P")" "#1239 T3 a pinned account's stale usage is null too"
as_t_reset
pass "#1239 T3 homes and homes --pin-path report stale usage as null"

# T5(#1239): 8개 프로세스가 20번씩 record()해도 160줄이 모두 남는다. 실행기 잠금을 쥔 채 record()를 불러도 멈추지 않는다(후반은 지금도 통과, characterization).
as_t_reset
rm -f "$AS_T/t5.go"
for AS_I in 1 2 3 4 5 6 7 8; do
  as_py 'go = os.path.join(os.environ["HARNESS_METRICS_DIR"], "t5.go")
deadline = time.time() + 30
while not os.path.exists(go) and time.time() < deadline:
    time.sleep(0.001)
for k in range(20):
    sw.record({"kind": "t5", "i": int(sys.argv[2]), "k": k})' "$AS_I" &
done
: >"$AS_DATA/t5.go"
wait
rm -f "$AS_DATA/t5.go"
assert_eq "160" "$(jq -s '[.[] | select(.kind == "t5")] | length' "$AS_HIST")" "#1239 T5 eight writers x 20 records keep all 160 history lines"
assert_eq "160" "$(jq -s '[.[] | select(.kind == "t5") | "\(.i)-\(.k)"] | unique | length' "$AS_HIST")" "#1239 T5 every record is distinct"
AS_T5L="$(as_py 'import signal
lock = sw._lock(sw.data_dir())
if not lock:
    print("no-lock")
    sys.exit(3)
def stuck(*_):
    raise TimeoutError("blocked")
signal.signal(signal.SIGALRM, stuck)
signal.alarm(10)
try:
    sw.record({"kind": "t5-locked"})
    print("done")
except TimeoutError:
    print("blocked")' 2>&1)" || fail "T5 locked record script failed: $AS_T5L"
assert_eq "done" "$AS_T5L" "#1239 T5 record() does not wait on the runner lock it is called under"
assert_eq "1" "$(jq -s '[.[] | select(.kind == "t5-locked")] | length' "$AS_HIST")" "#1239 T5 the record written under the runner lock is kept"
pass "#1239 T5 record() keeps concurrent lines and works under the runner lock"

# T6(#1239): select 성공 뒤 이력 쓰기(record switch)에서 OSError가 나도 예외는 그대로 올라오고, last_switch_at·switch_id·재개 대상은 저장된다.
# 그래서 다음 실행이 자동 전환을 manual(사람이 직접 바꿈)로 기록하지 않는다.
as_t_reset
as_accounts a 95/50 10 10
as_settings true 0 false true
as_session 81 '{"status":"busy","state":"running","sid":"sid-81"}' | jq -s . >"$AS_SESS"
mkdir -p "$AS_DATA/account-switch"
jq -n --arg id "$AS_ID_A" '{active_seen: $id}' >"$AS_STATE"
AS_T6="$(as_py 'orig = sw.record
def boom(e, d=None):
    if e.get("kind") == "switch":
        raise OSError(28, "No space left on device")
    return orig(e, d)
sw.record = boom
try:
    sw.run()
    print("no-exception")
except OSError as e:
    print("raised", e.errno)' 2>&1)" || fail "T6 injected run failed: $AS_T6"
assert_eq "raised 28" "$AS_T6" "#1239 T6 the history write error propagates"
assert_eq "1" "$(as_selects)" "#1239 T6 the account was selected"
assert_eq "yes" "$(jq -r 'if (.last_switch_at | type) == "number" then "yes" else "no" end' "$AS_STATE" 2>/dev/null || echo no)" "#1239 T6 last_switch_at is saved"
assert_eq "yes" "$(jq -r 'if (.switch_id | type) == "string" and .switch_id != "" then "yes" else "no" end' "$AS_STATE" 2>/dev/null || echo no)" "#1239 T6 switch_id is saved"
assert_eq "yes" "$(jq -r --arg h "$(as_handle 81)" 'if ((.resume.targets // []) | index($h)) == null then "no" else "yes" end' "$AS_STATE" 2>/dev/null || echo no)" "#1239 T6 the resume target is saved"
as_run || fail "T6 next run"
assert_eq "0" "$(jq -s '[.[] | select(.kind == "manual")] | length' "$AS_HIST")" "#1239 T6 the next run does not record the automatic switch as manual"
pass "#1239 T6 a history write failure after select keeps the switch state"

# T7a(#1239): 활성 기본 계정이 status error여도 마지막 5시간 값이 switch_at 이상이고 리셋 전이면 한도 도달이라 전환한다.
# 리셋이 지났거나(과거), 값이 임계값 미만이거나, 리셋 시각이 없으면 지금처럼 모름이라 머문다(characterization).
as_t_reset
as_accounts a 10 10 10
as_limited 0 100 "$(as_ago -3600)"
as_settings true 0
as_run || fail "T7a runner run"
assert_eq "2" "$(as_sel)" "#1239 T7a an active primary at the limit with a future reset switches"
for AS_CASE in "100|$(as_ago 3600)|reset passed" "70|$(as_ago -3600)|below the threshold" "100||no reset time"; do
  as_t_reset
  as_accounts a 10 10 10
  as_limited 0 "${AS_CASE%%|*}" "$(cut -d'|' -f2 <<<"$AS_CASE")"
  as_settings true 0
  as_run || fail "T7a runner run ($AS_CASE)"
  assert_eq "" "$(as_sel)" "#1239 T7a active primary stays when it is unknown: $(cut -d'|' -f3 <<<"$AS_CASE")"
done
pass "#1239 T7a a limit-reached active primary switches, unknown ones stay"

# T7b(#1239): 활성 보조 계정도 같다. 음성 대조는 첫 실행에서 머문다.
as_t_reset
as_accounts b 90 10 10
as_limited 1 100 "$(as_ago -3600)"
as_settings true 0
as_run || fail "T7b runner run"
assert_eq "3" "$(as_sel)" "#1239 T7b an active secondary at the limit with a future reset is left"
for AS_CASE in "100|$(as_ago 3600)|reset passed" "70|$(as_ago -3600)|below the threshold" "100||no reset time"; do
  as_t_reset
  as_accounts b 90 10 10
  as_limited 1 "${AS_CASE%%|*}" "$(cut -d'|' -f2 <<<"$AS_CASE")"
  as_settings true 0
  as_run || fail "T7b runner run ($AS_CASE)"
  assert_eq "" "$(as_sel)" "#1239 T7b active secondary stays when it is unknown: $(cut -d'|' -f3 <<<"$AS_CASE")"
done
pass "#1239 T7b a limit-reached active secondary is left, unknown ones stay"

# T7c(#1239): 한도 도달 계정은 옮길 곳(사용량 모름 대체 계정)으로도 고르지 않는다. 음성 대조는 모름 보조 계정이라 지금처럼 고른다.
as_t_reset
as_accounts a 95 "" ""
as_limited 1 100 "$(as_ago -3600)"
as_settings true 0
as_run || fail "T7c runner run"
assert_eq "3" "$(as_sel)" "#1239 T7c a limit-reached candidate is skipped for the next unknown one"
for AS_CASE in "100|$(as_ago 3600)|reset passed" "70|$(as_ago -3600)|below the threshold" "100||no reset time"; do
  as_t_reset
  as_accounts a 95 "" ""
  as_limited 1 "${AS_CASE%%|*}" "$(cut -d'|' -f2 <<<"$AS_CASE")"
  as_settings true 0
  as_run || fail "T7c runner run ($AS_CASE)"
  assert_eq "2" "$(as_sel)" "#1239 T7c an unknown candidate is still a last resort: $(cut -d'|' -f3 <<<"$AS_CASE")"
done
as_t_reset
pass "#1239 T7c a limit-reached candidate is not chosen as an unknown fallback"

finish_tests
