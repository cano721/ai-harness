#!/usr/bin/env bash
# 회귀 테스트 — 사용량 한도 오류로 세션이 끝나면 다음 5분 정기 실행을 기다리지 않고 계정 전환을 바로 판단한다(#1239):
# Claude Code StopFailure hook(hooks/hooks.json, matcher rate_limit)이 부르는 scripts/account-limit-hook.sh와 그 아래
# scripts/board/account_switch.py의 한도 오류 경로(limit 하위 명령, state의 한도 도달 근거 limit_hits).
# hook 스크립트를 stdin JSON으로 불러 관찰 가능한 결과(orca 호출·이력·state·종료 코드·출력)로만 단언한다. 계정 폴더는 세션의
# CLAUDE_CONFIG_DIR로 전달된다. 케이스마다 데이터 폴더·가짜 orca 모델을 따로 둬서 뒤늦게 끝나는 분리 프로세스가 다음 케이스를 건드리지 않는다.
# 가짜 orca(계정 모델 $LM_CASE/model.json, 호출 기록 $LM_CASE/log)와 가짜 claude(`claude agents --json`은 $LM_CASE/agents.json)를 쓴다.
# 실행: bash tests/run.sh board-account-limit
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

LM_T="$TEST_TMP/board-account-limit"
LM_BIN="$LM_T/bin"
LM_HOOK="$ROOT/scripts/account-limit-hook.sh"
LM_LIMIT_MSG="You have hit your session limit"
mkdir -p "$LM_BIN"

# 가짜 orca: $LM_CASE/model.json({active, accounts:[{id,email,home,rate}]})을 실제 `orca account list --json` 구조로 낸다.
# 호출은 모두 $LM_CASE/log에 `<인자>` 한 줄로 남기고, select는 활성 계정을 옮긴다.
cat >"$LM_BIN/orca" <<'EOF'
#!/usr/bin/env bash
c="$LM_CASE"
echo "$*" >>"$c/log"
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "account list")
    jq '. as $m | {ok: true, result: {
        claude: {accounts: [$m.accounts[] | del(.rate)], activeAccountId: $m.active},
        rateLimits: {
          claude: (([$m.accounts[] | select(.id == $m.active)][0].rate) + {usageMetadata: {readingAccount: {accountId: $m.active}}}),
          inactiveClaudeAccounts: [$m.accounts[] | select(.id != $m.active) | {accountId: .id, rateLimits: .rate}]}}}' "$c/model.json" ;;
  "account select")
    id="$(arg --account "$@")"
    jq --arg id "$id" '.active = $id' "$c/model.json" >"$c/model.tmp.$$" && mv "$c/model.tmp.$$" "$c/model.json"
    echo '{"ok":true,"result":{}}' ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
cat >"$LM_BIN/claude" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == agents ]] && { cat "$LM_CASE/agents.json"; exit 0; }
exit 1
EOF
chmod +x "$LM_BIN/orca" "$LM_BIN/claude"

LM_N=0
LM_C=""
LM_CFGDIR=""
# 케이스 하나를 만든다. $1=활성 기본 계정 a의 캐시 사용량(%) $2=설정에 덧붙일 jq 식(기본 .) $3=a 사용량을 읽은 지 지난 초(기본 60)
# a(기본, 활성)·b(보조, 10%). 설정: 켬·switch_at 90·secondary_max 80·return_below 50·min_hold 0·미루기 끔·재개 끔.
# 결과: LM_C=케이스 폴더, LM_CFGDIR=세션의 계정 폴더(기본 a의 폴더).
lm_case() {
  local now
  LM_N=$((LM_N + 1))
  LM_C="$LM_T/c$LM_N"
  now="$(date +%s)"
  mkdir -p "$LM_C/data/account-switch" "$LM_C/home/.claude" "$LM_C/homes/a" "$LM_C/homes/b"
  jq -n --arg h "$LM_C/homes" --argjson ua "$1" --argjson now "$now" --argjson ago "${3:-60}" '
    {active: "a", accounts: [
      {id: "a", email: "a@example.com", home: "\($h)/a", needsSignIn: false,
       rate: {status: "ok", updatedAt: ($now - $ago), session: {usedPercent: $ua, resetsAt: ($now + 3600)}}},
      {id: "b", email: "b@example.com", home: "\($h)/b", needsSignIn: false,
       rate: {status: "ok", updatedAt: $now, session: {usedPercent: 10, resetsAt: ($now + 3600)}}}]}' >"$LM_C/model.json"
  jq -n '{enabled: true, primary: "a@example.com", secondaries: ["b@example.com"], switch_at: 90, secondary_max: 80, return_below: 50,
          min_hold_minutes: 0, defer_when_busy: false, resume: false}' | jq "${2:-.}" >"$LM_C/data/account-switch.json"
  echo '[]' >"$LM_C/agents.json"
  echo '[]' >"$LM_C/sessions.json"
  : >"$LM_C/log"
  LM_CFGDIR="$LM_C/homes/a"
}
# 케이스 환경(실제 홈·orca·Claude 설정에 닿지 않게 모두 격리, 실제 감시·옮기기는 띄우지 않는다)으로 명령을 돌린다.
lm_env() {
  env PATH="$LM_BIN:$PATH" LM_CASE="$LM_C" HOME="$LM_C/home" HARNESS_METRICS_DIR="$LM_C/data" ORCA_CLI_COMMAND="$LM_BIN/orca" \
    CLAUDE_CONFIG_DIR="$LM_CFGDIR" CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_CLAUDE_SETTINGS="$LM_C/claude-settings.json" \
    HARNESS_CLAUDE_JSON="$LM_C/claude.json" HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 HM_ACCOUNT_SWITCH_SESSIONS_FILE="$LM_C/sessions.json" \
    HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$LM_C/watch-spawn.log" HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$LM_C/bg-spawn.log" "$@"
}
# StopFailure hook이 받는 stdin JSON. $1=마지막 어시스턴트 메시지
lm_json() { jq -cn --arg m "$1" '{hook_event_name: "StopFailure", session_id: "s", error: "rate_limit", last_assistant_message: $m}'; }
# hook을 한 번 부른다(stdout·stderr는 파일로 받아 분리 프로세스가 파이프를 쥐고 있어도 기다리지 않는다). 결과: LM_RC, $LM_C/hook.out·hook.err
# hook 스크립트가 아직 없으면 아무것도 하지 않는다 — 없는 파일로 죽는 가짜 실패 대신 기대한 전환이 없다는 값 불일치로 실패하게 한다.
lm_hook() {
  LM_RC=0
  : >"$LM_C/hook.out"; : >"$LM_C/hook.err"
  [ -f "$LM_HOOK" ] || return 0
  lm_json "${1:-$LM_LIMIT_MSG}" | lm_env bash "$LM_HOOK" >"$LM_C/hook.out" 2>"$LM_C/hook.err" || LM_RC=$?
}
lm_selects() { grep -c '^account select' "$LM_C/log" || true; }
lm_lists() { grep -c '^account list' "$LM_C/log" || true; }
lm_calls() { grep -c . "$LM_C/log" || true; }
lm_active() { jq -r '.active' "$LM_C/model.json"; }
lm_hist() { if [ -f "$LM_C/data/account-switch/history.jsonl" ]; then jq -s --arg k "$1" '[.[] | select(.kind == $k)] | length' "$LM_C/data/account-switch/history.jsonl"; else echo 0; fi; }
# 조건 대기: $1=명령(문자열 대신 함수 이름) — 최대 10초
lm_wait() { local _; for _ in $(seq 1 100); do "$@" && return 0; sleep 0.1; done; return 1; }
# 전환이 이력까지 남았다 — orca 호출 기록은 활성 계정이 바뀌기 전에 생기므로 그것만 보고 단언하면 경쟁이 난다
lm_selected() { [ "$(lm_hist switch)" -ge 1 ]; }
# 실행기가 끝까지 돌았다는 표시 — 시드한 state에는 active_seen이 없고 실행기는 끝에서 저장한다
lm_ran() { [ -n "$(jq -r '.active_seen // empty' "$LM_C/data/account-switch/state.json" 2>/dev/null)" ]; }
# 케이스의 state를 미리 쓴다. $1=jq 식으로 만든 JSON 객체
lm_seed_state() { printf '%s' "$1" >"$LM_C/data/account-switch/state.json"; }
# ---- 앞단 끝 ----

# T8-1: hook 등록 — StopFailure·matcher rate_limit·timeout 3·command가 account-limit-hook.sh를 가리키고(다른 hook과 같은 CLAUDE_PLUGIN_ROOT 꼴),
# hooks.json의 최상위 키는 hooks 하나다(Claude·Codex 공용 파일 제약).
assert_eq '["hooks"]' "$(jq -c 'keys' "$ROOT/hooks/hooks.json")" "T8 hooks.json has a single top-level key"
assert_eq "rate_limit" "$(jq -r '.hooks.StopFailure[0].matcher // "none"' "$ROOT/hooks/hooks.json")" "T8 StopFailure is registered with the rate_limit matcher"
assert_eq "1" "$(jq '.hooks.StopFailure | length' "$ROOT/hooks/hooks.json" 2>/dev/null || echo 0)" "T8 one StopFailure entry"
assert_eq "3" "$(jq '.hooks.StopFailure[0].hooks[0].timeout' "$ROOT/hooks/hooks.json")" "T8 the StopFailure hook times out in 3 seconds"
assert_eq "command" "$(jq -r '.hooks.StopFailure[0].hooks[0].type' "$ROOT/hooks/hooks.json")" "T8 the StopFailure hook is a command"
# shellcheck disable=SC2016  # hooks.json의 글자 그대로다(${CLAUDE_PLUGIN_ROOT}는 Claude Code가 펼친다)
LM_HOOK_CMD='"${CLAUDE_PLUGIN_ROOT}/scripts/account-limit-hook.sh"'
assert_eq "$LM_HOOK_CMD" "$(jq -r '.hooks.StopFailure[0].hooks[0].command' "$ROOT/hooks/hooks.json")" "T8 the command points at scripts/account-limit-hook.sh"
[ -x "$LM_HOOK" ] || fail "T8 scripts/account-limit-hook.sh is executable (expected=executable actual=missing or not executable)"
pass "T8 hooks.json registers the StopFailure hook"

# T8-2: 자동 전환이 꺼져 있으면 hook은 아무것도 하지 않는다(orca 호출 0, exit 0, 출력 없음). 같은 설정에서 켜기만 하면 전환하는
# 짝(대조) 케이스로 hook이 실제로 돌았음을 먼저 확인해 공허한 통과를 막는다.
lm_case 80
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 control: the same setup with auto switch on switches right away"
lm_case 80 '.enabled = false'
lm_hook
# "일어나지 않음"을 보는 대기라 최소 시간이다 — 대조 케이스에서 전환이 1초 안에 끝났고, 분리 프로세스가 떠서 orca를 부르기까지 3초면 충분하다.
sleep 3
assert_eq "0" "$(lm_calls)" "T8 auto switch off: the hook never calls orca"
assert_eq "0" "$LM_RC" "T8 auto switch off: the hook exits 0"
assert_eq "" "$(cat "$LM_C/hook.out" "$LM_C/hook.err")" "T8 auto switch off: the hook prints nothing"
pass "T8 the hook does nothing when auto switch is off"

# T8-3: 캐시 사용량이 80%(switch_at 90 미만)여도 한도 문구가 있는 오류면 다음 정기 실행을 기다리지 않고 전환한다. hook은 exit 0이고 아무것도 출력하지 않는다.
lm_case 80
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 a limit error switches although the cached usage is 80%"
assert_eq "b" "$(lm_active)" "T8 the active account is now b"
assert_eq "0" "$LM_RC" "T8 the hook exits 0"
assert_eq "" "$(cat "$LM_C/hook.out" "$LM_C/hook.err")" "T8 the hook prints nothing"
assert_eq "1" "$(lm_hist switch)" "T8 one switch line in history"
pass "T8 a limit error switches without waiting for the next periodic run"

# T8-4: 여러 세션이 동시에 한도 오류를 맞아도(6개) 전환은 한 번이다 — 실행기 잠금을 기다렸다 잡은 뒤 다시 판단해 이미 옮긴 뒤면 아무것도 하지 않는다.
lm_case 80
if [ -f "$LM_HOOK" ]; then
  for _ in 1 2 3 4 5 6; do
    lm_json "$LM_LIMIT_MSG" | lm_env bash "$LM_HOOK" >/dev/null 2>&1 &
  done
  wait
fi
lm_wait lm_selected || true
# 나머지 다섯 프로세스가 잠금을 0.2초 간격으로 기다렸다 끝나는 것을 보는 최소 대기다 — 하나라도 더 select하면 여기서 보인다.
sleep 3
assert_eq "1" "$(lm_selects)" "T8 six simultaneous limit errors select exactly once"
assert_eq "1" "$(lm_hist switch)" "T8 exactly one switch line in history"
assert_eq "b" "$(lm_active)" "T8 the active account is b"
pass "T8 simultaneous limit errors switch once"

# T8-5: 세션이 활성이 아닌 계정 폴더(b)에서 한도 오류를 맞으면 활성 계정(a)을 옮길 이유가 없다 — select 0. 같은 설정에서 세션이 활성 계정 폴더면
# 전환하는 짝(대조)으로 hook이 돌았음을 확인한다.
lm_case 80
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 control: a limit error in the active account folder switches"
lm_case 80
LM_CFGDIR="$LM_C/homes/b"
lm_hook
# 음성 관찰 최소 대기(T8-2와 같은 근거).
sleep 3
assert_eq "0" "$(lm_selects)" "T8 a limit error from a session of a non-active account folder does not switch"
assert_eq "a" "$(lm_active)" "T8 the active account stays a"
assert_eq "0" "$LM_RC" "T8 the hook exits 0"
pass "T8 a session of a non-active account does not trigger a switch"

# T8-6: defer_when_busy가 켜져 있고 busy 세션이 있어도 한도 문구가 있는 오류면 미루지 않고 전환한다(한도에 닿은 계정의 턴은 진행할 수 없다).
lm_case 80 '.defer_when_busy = true'
echo '[{"pid":4200,"status":"busy","sessionId":"sx"}]' >"$LM_C/agents.json"
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 a limit error switches although a busy session exists"
assert_eq "0" "$(lm_hist defer)" "T8 the switch is not deferred"
assert_eq "b" "$(lm_active)" "T8 the active account is b"
pass "T8 a limit error is not deferred for busy sessions"

# T8-7: 한도 오류로 전환한 뒤의 정기 실행(account_switch.py)이, 오류보다 오래된 낮은 캐시 사용량(a 30% < return_below 50)을 보고 막힌 계정으로 되돌아가지 않는다.
lm_case 30
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 the limit error switched to b"
assert_eq "b" "$(lm_active)" "T8 b is active after the hook"
LM_LISTS_BEFORE="$(lm_lists)"
# hook이 띄운 실행이 아직 잠금을 쥐고 있으면 정기 실행은 목록을 읽지 않고 끝나므로, 목록을 읽을 때까지 다시 돌린다.
lm_periodic() {
  lm_env python3 "$ROOT/scripts/board/account_switch.py" || fail "T8 the periodic run exits 0"
  [ "$(lm_lists)" -gt "$LM_LISTS_BEFORE" ]
}
lm_wait lm_periodic || true
[ "$(lm_lists)" -gt "$LM_LISTS_BEFORE" ] || fail "T8 the periodic run reads the account list (expected=more than $LM_LISTS_BEFORE actual=$(lm_lists))"
assert_eq "1" "$(lm_selects)" "T8 the periodic run does not select again"
assert_eq "b" "$(lm_active)" "T8 the periodic run does not return to the blocked account on a stale low usage"
assert_eq "1" "$(lm_hist switch)" "T8 history still has the one switch"
pass "T8 the periodic run does not return to an account the limit error blocked"

# T8-8a: 한도 문구가 없는 429는 일시적일 수 있어 근거를 남기지 않고 평소 실행만 한다 — 캐시가 80%면 select 0. 실행기가 끝까지 돈 것(state의 active_seen)을
# 양성 증거로 확인한다. 같은 설정에서 문구만 있으면 전환하는 것은 T8-3이 보인다.
lm_case 80
lm_hook "API Error: 429 Too Many Requests"
lm_wait lm_ran || true
assert_eq "ran" "$(if lm_ran; then echo ran; else echo none; fi)" "T8 a 429 without a limit phrase still runs the periodic logic once"
assert_eq "0" "$(lm_selects)" "T8 a 429 without a limit phrase does not switch at 80%"
assert_eq "a" "$(lm_active)" "T8 the active account stays a"
assert_eq "0" "$(jq '(.limit_hits // {}) | length' "$LM_C/data/account-switch/state.json")" "T8 no limit evidence is kept without the phrase"
assert_eq "0" "$LM_RC" "T8 the hook exits 0"
assert_eq "" "$(cat "$LM_C/hook.out" "$LM_C/hook.err")" "T8 the hook prints nothing"
pass "T8 a 429 without a limit phrase only runs"

# T8-8b: 오류 원문은 데이터 폴더의 어느 파일에도 저장하지 않는다(전환은 일어나 파일이 생겼음을 함께 확인).
lm_case 80
LM_RAW="ZZRAW-4f1e9c-raw-error-text"
lm_hook "$LM_LIMIT_MSG · $LM_RAW user@example.com"
lm_wait lm_selected || true
lm_wait lm_ran || true
assert_eq "1" "$(lm_selects)" "T8 the limit error with extra text switches"
assert_eq "0" "$(grep -rl "$LM_RAW" "$LM_C/data" 2>/dev/null | grep -c . || true)" "T8 the raw error text is not stored in any data file"
assert_eq "0" "$(grep -rl 'user@example.com' "$LM_C/data" 2>/dev/null | grep -c . || true)" "T8 no part of the error text is stored in any data file"
pass "T8 the raw error text is not stored"

# T8-8c: 최소 유지 시간 안(20분 전 전환, min_hold 30분)이면 한도 문구가 있어도 전환하지 않는다. 같은 시드에서 min_hold 0이면 전환하는 짝(대조)으로
# hook이 돌았음을 확인한다. 실행기가 끝까지 돈 것(active_seen)이 음성 관찰의 끝이다.
LM_SEED_STATE="$(jq -cn --argjson t "$(( $(date +%s) - 1200 ))" '{last_switch_at: $t}')"
lm_case 80
lm_seed_state "$LM_SEED_STATE"
lm_hook
lm_wait lm_selected || true
assert_eq "1" "$(lm_selects)" "T8 control: without a minimum hold the limit error switches"
lm_case 80 '.min_hold_minutes = 30'
lm_seed_state "$LM_SEED_STATE"
lm_hook
lm_wait lm_ran || true
assert_eq "ran" "$(if lm_ran; then echo ran; else echo none; fi)" "T8 inside the minimum hold the hook still runs the periodic logic"
assert_eq "0" "$(lm_selects)" "T8 the minimum hold time is kept for a limit error"
assert_eq "a" "$(lm_active)" "T8 the active account stays a"
pass "T8 the minimum hold time is kept for a limit error"

# 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/tests/board-account-limit.sh" "$ROOT/hooks/hooks.json" >/dev/null || fail "T8 identifier scan passes"
pass "T8 identifier scan"

finish_tests
