#!/usr/bin/env bash
# 회귀 테스트 — Claude 계정 자동 전환(#738): 실행기 scripts/board/account_switch.py의 규칙·미루기·재개,
# 보드 하네스 설정 > 개인 API(GET·POST /settings/account-switch, GET /settings의 orca_available)와 탭 숨김,
# schedule.sh install-account-switch, 식별자 검사. 가짜 orca를 PATH 앞에 두고 호출을 기록한다.
# 실행: bash tests/run.sh board-account
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AS_T="$TEST_TMP/board-account"
AS_DATA="$AS_T/data"
AS_BIN="$AS_T/bin"
AS_LOG="$AS_T/orca-calls.log"
AS_ACCTS="$AS_T/accounts.json"
AS_SCREENS="$AS_T/screens"
AS_SESS="$AS_T/sessions.json"
AS_STATE="$AS_DATA/account-switch/state.json"
AS_HIST="$AS_DATA/account-switch/history.jsonl"
AS_CFG="$AS_DATA/account-switch.json"
mkdir -p "$AS_BIN" "$AS_DATA" "$AS_SCREENS" "$AS_T/agents"
: >"$AS_LOG"
echo '[]' >"$AS_SESS"

# 가짜 orca: account list는 $AS_ACCTS를 그대로, select는 기록하고 활성 계정을 바꾼다. terminal send는 기록, read는 화면 fixture.
cat >"$AS_BIN/orca" <<EOF
#!/usr/bin/env bash
log="$AS_LOG"; accts="$AS_ACCTS"; screens="$AS_SCREENS"
EOF
cat >>"$AS_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "account list") cat "$accts" ;;
  "account select")
    id="$(arg --account "$@")"
    echo "account select $id" >>"$log"
    jq --arg id "$id" '.result.activeAccountId = $id' "$accts" >"$accts.tmp" && mv "$accts.tmp" "$accts"
    echo '{"ok":true,"result":{}}' ;;
  "terminal send")
    echo "terminal send $(arg --terminal "$@") $(arg --text "$@")" >>"$log"
    echo '{"ok":true,"result":{}}' ;;
  "terminal read")
    h="$(arg --terminal "$@")"
    if [[ -f "$screens/$h.json" ]]; then cat "$screens/$h.json"
    else jq -cn --arg h "$h" '{ok:true,result:{terminal:{handle:$h,status:"running",tail:["  done.","❯ "]}}}'; fi ;;
  *) echo '{"ok":true,"result":{"runs":[],"workers":[],"terminals":[]}}' ;;
esac
EOF
cat >"$AS_BIN/claude" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == agents ]]; then echo "[]"; exit 0; fi
exit 1
EOF
chmod +x "$AS_BIN/orca" "$AS_BIN/claude"

AS_PRI_HOME="$AS_T/profiles/claude-profiles/p1/home"
AS_OTHER_HOME="$AS_T/profiles/claude-profiles/p9/home"
mkdir -p "$AS_PRI_HOME" "$AS_OTHER_HOME"
# 계정 목록: $1=활성 계정 키(a|b|c) $2..$4 = a·b·c 사용량(빈 값이면 필드 없음) $5=ID 접미사(재등록 흉내)
as_accounts() {
  local sfx="${5:-1}"
  jq -n --arg act "$1" --arg ua "$2" --arg ub "$3" --arg uc "$4" --arg s "$sfx" --arg ph "$AS_PRI_HOME" --arg oh "$AS_OTHER_HOME" '
    def id($n): "0000000\($n)-0000-4000-8000-00000000000\($s)";
    def u($v): if $v == "" then {} else {usagePercent: ($v | tonumber)} end;
    {ok: true, result: {
      accounts: [
        ({id: id(1), email: "a@example.com", home: $ph} + u($ua)),
        ({id: id(2), email: "b@example.com", home: "/nonexistent/p2/home"} + u($ub)),
        ({id: id(3), email: "c@example.com", label: "acme-work", home: "/nonexistent/p3/home"} + u($uc)),
        {id: id(9), email: "x@example.com", home: $oh}
      ],
      activeAccountId: (if $act == "a" then id(1) elif $act == "b" then id(2) else id(3) end)}}' >"$AS_ACCTS"
}
# 설정: $1=enabled $2=min_hold_minutes [$3=defer] [$4=resume]
as_settings() {
  jq -n --argjson on "$1" --argjson hold "$2" --argjson defer "${3:-false}" --argjson resume "${4:-false}" \
    '{enabled:$on, primary:"a@example.com", secondaries:["b@example.com","acme-work"], switch_at:80, secondary_max:90,
      return_below:30, min_hold_minutes:$hold, defer_when_busy:$defer, resume:$resume}' >"$AS_CFG"
}
as_run() {
  env PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="${AS_ORCA:-$AS_BIN/orca}" HARNESS_METRICS_DIR="$AS_DATA" \
    HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AS_SESS" python3 "$ROOT/scripts/board/account_switch.py"
}
as_reset() { rm -rf "$AS_DATA/account-switch" "$AS_CFG"; : >"$AS_LOG"; echo '[]' >"$AS_SESS"; }
as_selects() { grep -c '^account select' "$AS_LOG" || true; }
as_sends() { grep -c '^terminal send' "$AS_LOG" || true; }
# 세션 항목(보드 status 모양): $1=핸들 끝 두 자리 [$2=jq 덧붙일 객체]
as_session() {
  local extra='{}'
  [ -z "${2:-}" ] || extra="$2"
  jq -cn --arg h "term_00000000-0000-4000-8000-0000000000$1" --argjson extra "$extra" \
    '{section:"work", kind:"agent", live:true, status:"idle", state:"done", orca_handle:$h, config_dir:null} + $extra'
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

# A3(실행기): Orca CLI가 없으면 조용히 exit 0.
as_reset
as_accounts a 99 10 10
as_settings true 0
AS_ERR="$(AS_ORCA=/nonexistent/orca as_run 2>&1 >/dev/null)" || fail "runner exits 0 without Orca"
assert_eq "" "$AS_ERR" "runner is silent without Orca"
assert_eq "0" "$(as_selects)" "no Orca, no select"
pass "A3 runner is silent without Orca"

# A4: 이메일로 저장한 설정은 그대로, 계정을 다시 등록해 ID만 바뀌어도 새 ID로 select한다.
as_reset
as_accounts a 95 10 10 7
as_settings true 0
as_run || fail "runner exits 0 on switch"
assert_eq "account select 00000002-0000-4000-8000-000000000007" "$(grep '^account select' "$AS_LOG")" "select uses the account's current id"
assert_contains "$(<"$AS_HIST")" '"kind": "switch"' "the switch is in history"
case "$(<"$AS_HIST")" in *"b@example.com"*) fail "history masks the email" ;; esac
assert_contains "$(<"$AS_HIST")" 'b***@example.com' "history keeps a masked email"
pass "A4 accounts are matched by email, not id"

# A5: 전환 때 턴이 돌던 세션 2개만 재개 대상이다. select한 실행에서는 보내지 않고(Orca가 세션을 다시 띄우는 중일 수 있음),
# 그 뒤 실행기를 3번 더 돌려도 대상 세션마다 send는 정확히 1번. 원래 쉬던 세션(03)·전환 뒤 새로 연 세션(04)에는 보내지 않는다.
as_reset
as_accounts a 95 10 10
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
  jq --argjson u "$u" '.result.accounts[0].usagePercent = $u' "$AS_ACCTS" >"$AS_ACCTS.tmp" && mv "$AS_ACCTS.tmp" "$AS_ACCTS"
  as_run || fail "runner run"
done
assert_eq "0" "$(as_selects)" "no return within the minimum hold"
jq --argjson t "$(( $(date +%s) - 7200 ))" '.last_switch_at = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
for u in 10 50 10 50 10; do
  jq --argjson u "$u" '.result.accounts[0].usagePercent = $u' "$AS_ACCTS" >"$AS_ACCTS.tmp" && mv "$AS_ACCTS.tmp" "$AS_ACCTS"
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

# A8: busy 세션이 있고 미루기가 켜져 있으면 30분 안에는 select 0번, 미루기 시작을 30분 전으로 돌리면 1번.
as_reset
as_accounts a 95 10 10
as_settings true 0 true false
as_session 21 '{"status":"busy","state":"running"}' | jq -s . >"$AS_SESS"
as_run || fail "runner run"
as_run || fail "runner run"
assert_eq "0" "$(as_selects)" "busy sessions defer the switch"
[ "$(jq -r '.defer_since | type' "$AS_STATE")" = number ] || fail "defer start is recorded"
jq --argjson t "$(( $(date +%s) - 1801 ))" '.defer_since = $t' "$AS_STATE" >"$AS_STATE.tmp" && mv "$AS_STATE.tmp" "$AS_STATE"
as_run || fail "runner run"
assert_eq "1" "$(as_selects)" "the switch goes ahead after 30 minutes"
pass "A8 defer up to 30 minutes"

# 보드: 가짜 orca가 있는 격리 보드.
AS_PORT="$(free_port)"
as_board() {
  env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= BOARD_JIRA_URL= \
    PATH="$AS_BIN:$PATH" ORCA_CLI_COMMAND="${AS_ORCA:-$AS_BIN/orca}" HARNESS_METRICS_DIR="$AS_DATA" \
    HARNESS_CLAUDE_PROJECTS_DIR="$AS_T/projects" HARNESS_CLAUDE_SETTINGS="$AS_T/settings.json" BOARD_CLAUDE_PROFILE_GLOBS= \
    HM_LAUNCH_AGENTS_DIR="$AS_T/agents" HM_SCHEDULE_NO_LAUNCHCTL=1 \
    BOARD_PORT="${AS_BOARD_PORT:-$AS_PORT}" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 bash "$ROOT/scripts/board/board.sh" "$@"
}
as_reset
as_accounts a 42 10 ""
jq '.result.accounts[1].needsSignIn = true' "$AS_ACCTS" >"$AS_ACCTS.tmp" && mv "$AS_ACCTS.tmp" "$AS_ACCTS"
AS_URL="$(as_board open | jq -r '.url')"
AS_TOKEN="${AS_URL#*t=}"
AS_BASE="http://127.0.0.1:$AS_PORT"
track_test_process "$(jq -r '.pid' "$AS_DATA/board/server.json")"
as_post() { # 설정 객체(JSON) → "본문\n상태 코드"
  curl -s -w '\n%{http_code}' -X POST -H "Origin: $AS_BASE" \
    -d "$(jq -cn --arg t "$AS_TOKEN" --argjson s "$1" '{t:$t, settings:$s}')" "$AS_BASE/settings/account-switch"
}

# A13·표시: 계정별 사용량(알 수 없음 = null), 현재 계정, 재로그인 경고 플래그.
AS_GET="$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN")"
assert_eq "true" "$(jq -r '.orca_available' <<<"$AS_GET")" "the view reports Orca"
assert_eq "a@example.com=42=true=false b@example.com=10=false=true c@example.com=null=false=false x@example.com=null=false=false" \
  "$(jq -r '[.accounts[] | "\(.name)=\(.usage // "null")=\(.active)=\(.needs_sign_in)"] | join(" ")' <<<"$AS_GET")" \
  "accounts carry usage, the active flag and the sign-in warning"
assert_eq "0" "$(jq '.history | length' <<<"$AS_GET")" "no history yet"
assert_eq "true" "$(curl -s "$AS_BASE/settings?t=$AS_TOKEN" | jq -r '.orca_available')" "GET /settings reports Orca"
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
assert_eq "600" "$(stat -f %Lp "$AS_CFG" 2>/dev/null || stat -c %a "$AS_CFG")" "settings file is private"
assert_eq "" "$(git -C "$ROOT" status --porcelain -- . ':!tests' ':!scripts' ':!docs' ':!skills' ':!changelog.d' ':!.ai-harness' | grep account-switch || true)" "the repository is not written"
AS_GET="$(curl -s "$AS_BASE/settings/account-switch?t=$AS_TOKEN")"
assert_eq "true|b@example.com,acme-work" "$(jq -r '"\(.settings.enabled)|\(.settings.secondaries | join(","))"' <<<"$AS_GET")" "saved settings come back"
if [[ "$(uname -s)" == "Darwin" ]]; then
  assert_file "$AS_T/agents/com.ai-harness.account-switch.plist"
  as_post "$(jq -c '.enabled = false' <<<"$AS_GOOD")" >/dev/null
  assert_not_file "$AS_T/agents/com.ai-harness.account-switch.plist"
fi
pass "A10 settings go to the personal data folder only"

# A3(보드): Orca CLI가 없으면 GET /settings가 orca_available:false, 계정 화면도 500 없이 비어 있다.
AS_PORT2="$(free_port)"
AS_DATA_SAVE="$AS_DATA"; AS_DATA="$AS_T/data-noorca"; mkdir -p "$AS_DATA"
AS_URL2="$(AS_ORCA=/nonexistent/orca AS_BOARD_PORT="$AS_PORT2" as_board open | jq -r '.url')"
AS_TOKEN2="${AS_URL2#*t=}"
track_test_process "$(jq -r '.pid' "$AS_DATA/board/server.json")"
AS_CODE="$(curl -s -o "$AS_T/s.json" -w '%{http_code}' "http://127.0.0.1:$AS_PORT2/settings?t=$AS_TOKEN2")"
assert_eq "200|false" "$AS_CODE|$(jq -r '.orca_available' "$AS_T/s.json")" "GET /settings reports no Orca without an error"
AS_CODE="$(curl -s -o "$AS_T/a.json" -w '%{http_code}' "http://127.0.0.1:$AS_PORT2/settings/account-switch?t=$AS_TOKEN2")"
assert_eq "200|false|0" "$AS_CODE|$(jq -r '"\(.orca_available)|\(.accounts | length)"' "$AS_T/a.json")" "the account view is empty without Orca"
AS_DATA="$AS_DATA_SAVE"
pass "A3 board hides account switching without Orca"

# A3(화면): 개인 탭은 orca_available일 때만 탭 목록에 있다.
if command -v node >/dev/null 2>&1; then
  AS_FNS="$(sed -n '/const STABS = \[/,/^  \];$/p;/function visibleStabs(/,/^  }$/p' "$ROOT/scripts/board/template.html")"
  assert_contains "$AS_FNS" "function visibleStabs(" "the template has visibleStabs"
  AS_OUT="$(AS_JS="$AS_FNS" node -e 'eval(process.env.AS_JS + `
    console.log([visibleStabs({ orca_available: false }), visibleStabs({ orca_available: true }), visibleStabs(null)].map((l) => l.map(([k]) => k).join(",")).join(" "));`)')"
  assert_eq "work,harness,autofix,skills work,harness,autofix,skills,personal work,harness,autofix,skills" "$AS_OUT" "the personal tab shows only with Orca"
  pass "A3 personal tab is hidden without Orca"
fi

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

# A12: 새로 만들거나 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/scripts/board/account_switch.py" "$ROOT/scripts/board/session_state.py" \
  "$ROOT/tests/board-account.sh" "$ROOT/scripts/schedule.sh" >/dev/null || fail "identifier scan passes"
pass "A12 identifier scan"

finish_tests
