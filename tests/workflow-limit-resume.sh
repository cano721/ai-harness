#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — claude 노드 사용량 한도(#781): 한도 판정(rate_limit_event·result 문구)과 일반 API 오류 구분,
# 1단계 리셋 뒤 같은 노드 자동 재개(대기 중 status·ps·stop·stale→resume, 끄기·상한), 2단계 다음 계정 폴더 재시도(기본 꺼짐).
# 가짜 claude(tests/fixtures/driver/claude)의 FAKE_CLAUDE_LIMIT 시나리오와 가짜 orca(계정 목록·select 기록)를 쓴다.
# 실행: bash tests/run.sh workflow-limit-resume
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

LR_T="$TEST_TMP/limit"
LR_ORCA_LOG="$LR_T/orca-calls.log"
LR_MODEL="$LR_T/accounts-model.json"
mkdir -p "$LR_T/bin"
: >"$LR_ORCA_LOG"
# 가짜 orca: 계정 모델($LR_MODEL: {active, accounts:[{id, email, home, needsSignIn?, usage(null이면 rate_limited)}]})을
# `orca account list --json` 구조로 낸다. 모든 호출을 기록한다 — 러너는 select를 부르면 안 된다.
cat >"$LR_T/bin/orca" <<EOF
#!/usr/bin/env bash
log="$LR_ORCA_LOG"; model="$LR_MODEL"
EOF
cat >>"$LR_T/bin/orca" <<'EOF'
echo "$*" >>"$log"
case "$1 $2" in
  "account list")
    jq '. as $m | def rl($u): if $u == null then {status: "rate_limited"} else {status: "ok", session: {usedPercent: $u}} end;
      {ok: true, result: {
        claude: {accounts: [$m.accounts[] | del(.usage)], activeAccountId: $m.active},
        rateLimits: {
          claude: (rl([$m.accounts[] | select(.id == $m.active)][0].usage) + {usageMetadata: {readingAccount: {accountId: $m.active}}}),
          inactiveClaudeAccounts: [$m.accounts[] | select(.id != $m.active) | {accountId: .id, rateLimits: rl(.usage)}]}}}' "$model" ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
chmod +x "$LR_T/bin/orca"
export ORCA_CLI_COMMAND="$LR_T/bin/orca" HM_PLUGIN_ROOT="$ROOT"
LR_INH="$DRIVER_TMP/claude"
LR_B="$LR_T/profiles/p2/home" LR_C="$LR_T/profiles/p3/home"
mkdir -p "$LR_INH" "$LR_B" "$LR_C"
lr_accounts() { # 사용량 a(물려받은 폴더) b c — 숫자 또는 null, [b의 needsSignIn]
  jq -n --arg a "$LR_INH" --arg b "$LR_B" --arg c "$LR_C" --argjson ua "$1" --argjson ub "$2" --argjson uc "$3" --argjson sb "${4:-false}" '
    {active: "00000001-0000-4000-8000-000000000001", accounts: [
      {id: "00000001-0000-4000-8000-000000000001", email: "a@example.com", home: $a, usage: $ua},
      {id: "00000002-0000-4000-8000-000000000001", email: "b@example.com", home: $b, needsSignIn: $sb, usage: $ub},
      {id: "00000003-0000-4000-8000-000000000001", email: "c@example.com", home: $c, usage: $uc}]}' >"$LR_MODEL"
}
lr_settings() { # 계정 이름... → account-switch.json(primary = 첫째, secondaries = 나머지)
  jq -n --arg p "$1" '{enabled: true, primary: $p, secondaries: $ARGS.positional, switch_at: 80, secondary_max: 90,
    return_below: 30, min_hold_minutes: 0, defer_when_busy: false, resume: false}' --args "${@:2}" >"$DRIVER_TMP/data/account-switch.json"
}
# 시나리오: 저장소를 새로 만들고 호출 기록·카운터·계정 설정을 비운다.
lr_new() { # name
  new_driver_repo "$1"
  export FAKE_CLAUDE_ARGS_LOG="$DRIVER_TMP/$1.args" FAKE_CLAUDE_COUNTER="$DRIVER_TMP/$1.count"
  : >"$FAKE_CLAUDE_ARGS_LOG"
  rm -f "$FAKE_CLAUDE_COUNTER" "$DRIVER_TMP/data/account-switch.json"
  : >"$LR_ORCA_LOG"
}
lr_calls() { jq -r --arg n "${1:-discover}" 'select(.node == $n) | .node' "$FAKE_CLAUDE_ARGS_LOG" | grep -c . || true; }
lr_dirs() { jq -r --arg n "${1:-discover}" 'select(.node == $n) | .config_dir' "$FAKE_CLAUDE_ARGS_LOG" | paste -sd ';' -; }
lr_wait_limit() { # → .limit_wait가 상태에 생길 때까지(최대 20초)
  for _ in $(seq 1 100); do
    [[ "$(run_state '.limit_wait.node // ""' 2>/dev/null || true)" == discover ]] && return 0
    sleep 0.2
  done
  fail "the runner did not record .limit_wait within 20s ($(run_state '.status + " " + (.message // "")' 2>/dev/null || true))"
}
lr_clock() { # epoch → 러너 limit_clock과 같은 형식: 오늘이면 HH:MM, 아니면 MM-DD HH:MM(리셋이 자정을 넘는 시각에도 맞는다)
  local d t
  d="$(date -r "$1" '+%m-%d' 2>/dev/null || date -d "@$1" '+%m-%d')"
  t="$(date -r "$1" '+%H:%M' 2>/dev/null || date -d "@$1" '+%H:%M')"
  if [[ "$d" == "$(date '+%m-%d')" ]]; then printf '%s' "$t"; else printf '%s %s' "$d" "$t"; fi
}
export HM_RUNNER_LIMIT_POLL_SECONDS=1

# AC1: rejected rate_limit_event(resetsAt)와 한도 문구로 끝난 노드는 running 그대로 리셋까지 기다린 뒤 같은 노드를 처음부터 다시 돈다.
lr_new lim_wait
LR_T0="$(date +%s)"
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=4 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 \
  driver start --runtime claude --request "add feature" &
LR_BG=$!
lr_wait_limit
assert_eq "running" "$(run_state .status)" "a run waiting for the usage limit stays running"
LR_RESET="$(run_state .limit_wait.resets_at)"
[[ "$LR_RESET" -ge $((LR_T0 + 4)) && "$LR_RESET" -le $((LR_T0 + 10)) ]] || fail "resets_at comes from the event's resetsAt ($LR_RESET, start $LR_T0)"
assert_eq "$LR_RESET:seven_day:usage_limit:1" "$(run_state '"\(.limit_wait.resume_at):\(.limit_wait.limit_type):\(.limit_wait.reason):\(.limit_wait.attempt)"')" "resume_at is the reset plus the margin, with type, reason, and attempt"
assert_contains "$(run_state .message)" "usage limit" "the message says usage limit"
assert_contains "$(run_state .message)" "resuming discover at $(lr_clock "$LR_RESET")" "the message says when the node resumes"
driver ps
assert_contains "$DRIVER_OUT" "usage limit · resumes $(lr_clock "$LR_RESET")" "ps shows the usage limit wait"
driver ps --line
assert_contains "$DRIVER_OUT" "usage limit · resumes" "the status line shows the usage limit wait"
driver status
assert_contains "$DRIVER_OUT" "usage limit (seven_day); resuming discover" "status prints the limit message"
wait "$LR_BG" || true
assert_eq "approval:waiting_approval" "$(run_state '.node + ":" + .status')" "after the reset the run continues to approval"
assert_eq "2" "$(lr_calls)" "the limited node's session runs again once"
assert_eq "null" "$(run_state .limit_wait)" "the wait record is gone after the resume"
assert_eq "1" "$(run_state .limit_waits.discover)" "the node's wait count stays as a record"
[[ "$(date +%s)" -ge "$LR_RESET" ]] || fail "the runner waited until the reset"
assert_contains "$(<"$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")/progress.log")" "discover · waiting: usage limit" "progress.log shows the wait"
pass "AC1 a usage limit waits for the reset, then runs the same node again"

# AC2: rate_limit_event 없이 result 문구(종료 0)만 와도 한도다. 옛 형식 |epoch를 리셋으로, 없으면 대체 대기를 쓴다.
lr_new lim_text
FAKE_CLAUDE_LIMIT=text HM_RUNNER_LIMIT_FALLBACK_MINUTES=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 driver start --runtime claude --request "add feature"
assert_eq "10:approval" "$DRIVER_RC:$(run_state .node)" "a result-only limit (exit 0) is waited out and the run continues ($DRIVER_OUT)"
assert_eq "2" "$(lr_calls)" "the node runs again after the fallback wait"
assert_contains "$DRIVER_OUT" "usage limit (session)" "the limit type comes from the result text"
lr_new lim_epoch
LR_NOW="$(date +%s)"
FAKE_CLAUDE_LIMIT=text_epoch FAKE_CLAUDE_RESET_IN=7200 HM_RUNNER_LIMIT_RESUME=0 driver start --runtime claude --request "add feature"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "with resume off the old-format limit is incomplete"
case "$(run_state .message)" in
  *"resets $(lr_clock $((LR_NOW + 7200)))"* | *"resets $(lr_clock $((LR_NOW + 7260)))"*) ;;
  *) fail "the old |epoch format sets the reset time ($(run_state .message))" ;;
esac
lr_new lim_fallback
LR_NOW="$(date +%s)"
FAKE_CLAUDE_LIMIT=text HM_RUNNER_LIMIT_RESUME=0 HM_RUNNER_LIMIT_FALLBACK_MINUTES=120 driver start --runtime claude --request "add feature"
case "$(run_state .message)" in
  *"resets $(lr_clock $((LR_NOW + 7200)))"* | *"resets $(lr_clock $((LR_NOW + 7260)))"*) ;;
  *) fail "without a reset time the fallback minutes set it ($(run_state .message))" ;;
esac
pass "AC2 a limit in the result text alone is a limit; old |epoch, then the fallback wait"

# AC3: overloaded(529)·5xx·일반 API 오류는 한도가 아니다 — 지금처럼 incomplete, 대기·재호출·계정 조회 없음(계정 재시도를 켜도).
lr_accounts null 40 10
for LR_KIND in overloaded 5xx api; do
  lr_new "lim_$LR_KIND"
  lr_settings a@example.com b@example.com c@example.com
  FAKE_CLAUDE_LIMIT="$LR_KIND" HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 driver start --runtime claude --request "add feature"
  assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "$LR_KIND ends incomplete"
  assert_contains "$(run_state .message)" "discover session failed" "$LR_KIND keeps the session-failed message"
  assert_eq "null:1" "$(run_state .limit_wait):$(lr_calls)" "$LR_KIND neither waits nor runs the session again"
  assert_eq "" "$(cat "$LR_ORCA_LOG")" "$LR_KIND does not look up accounts"
done
pass "AC3 overloaded, 5xx, and other API errors are not usage limits"

# AC4: HM_RUNNER_LIMIT_RESUME=0이면 기다리지 않고 incomplete, 메시지에 리셋 시각.
lr_new lim_off
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=600 HM_RUNNER_LIMIT_RESUME=0 driver start --runtime claude --request "add feature"
assert_eq "30:incomplete:1" "$DRIVER_RC:$(run_state .status):$(lr_calls)" "resume off ends incomplete without another call"
assert_contains "$(run_state .message)" "usage limit (seven_day) · resets " "the message has the reset time"
pass "AC4 HM_RUNNER_LIMIT_RESUME=0 does not wait"

# AC5: 리셋이 최대 대기 시간보다 멀면, 또는 같은 노드가 재대기 상한을 넘으면 incomplete.
lr_new lim_far
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=7200 HM_RUNNER_LIMIT_MAX_WAIT_HOURS=1 driver start --runtime claude --request "add feature"
assert_eq "30:incomplete:1" "$DRIVER_RC:$(run_state .status):$(lr_calls)" "a reset beyond the maximum wait ends incomplete"
assert_contains "$(run_state .message)" "more than 1h away" "the message names the cap"
assert_contains "$(run_state .message)" "resets " "the message has the reset time"
lr_new lim_retries
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_CALLS=0 FAKE_CLAUDE_RESET_IN=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 HM_RUNNER_LIMIT_MAX_RETRIES=2 \
  driver start --runtime claude --request "add feature"
assert_eq "30:incomplete:3" "$DRIVER_RC:$(run_state .status):$(lr_calls)" "the node waits twice, then ends incomplete"
assert_contains "$(run_state .message)" "again after 2 waits" "the message names the retry cap"
assert_contains "$(run_state .message)" "resets " "the message has the reset time"
pass "AC5 the maximum wait and the per-node retry cap end the run incomplete"

# AC6: 대기 중 stop은 몇 초 안에 stopped로 끝내고 러너를 끈다. resume은 같은 노드부터 다시 돈다.
lr_new lim_stop
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=120 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 driver start --runtime claude --request "add feature" &
LR_BG=$!
lr_wait_limit
LR_PID="$(run_state .process.pid)"
LR_T0="$SECONDS"
driver stop --reason test
assert_eq "0:stopped" "$DRIVER_RC:$(run_state .status)" "stop during the wait records stopped ($DRIVER_OUT)"
((SECONDS - LR_T0 <= 8)) || fail "stop during the wait returns within a few seconds ($((SECONDS - LR_T0))s)"
! kill -0 "$LR_PID" 2>/dev/null || fail "the waiting runner is gone after stop"
wait "$LR_BG" || true
driver resume
assert_eq "10:approval" "$DRIVER_RC:$(run_state .node)" "resume after stop runs the node again ($DRIVER_OUT)"
assert_eq "2:null" "$(lr_calls):$(run_state .limit_wait)" "the same node ran again and the wait record is gone"
pass "AC6 stop ends a waiting run; resume runs the node again"

# AC7: 대기 중 러너를 KILL하면 stale로 보이고, resume이 같은 노드를 다시 돈다.
lr_new lim_stale
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=120 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 driver start --runtime claude --request "add feature" &
LR_BG=$!
lr_wait_limit
LR_PID="$(run_state .process.pid)"
kill -KILL "$LR_PID" 2>/dev/null || true
wait "$LR_BG" || true
driver status
assert_contains "$DRIVER_OUT" "stale: runner process $LR_PID is gone" "a runner killed during the wait shows as stale"
driver resume
assert_eq "10:approval" "$DRIVER_RC:$(run_state .node)" "resume of the stale run runs the node again ($DRIVER_OUT)"
assert_eq "2:null" "$(lr_calls):$(run_state .limit_wait)" "the same node ran again and the leftover wait record is gone"
pass "AC7 a runner killed during the wait is stale and resumes at the same node"

# AC8: 계정 재시도는 기본 꺼짐 — 계정 설정이 있어도 세션 환경은 물려받은 CLAUDE_CONFIG_DIR 그대로이고 계정 조회·select가 없다.
lr_new lim_noacct
lr_accounts null 40 10
lr_settings a@example.com b@example.com c@example.com
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 driver start --runtime claude --request "add feature"
assert_eq "10:2" "$DRIVER_RC:$(lr_calls)" "the default waits and runs the node again"
assert_eq "$LR_INH;$LR_INH" "$(lr_dirs)" "both sessions keep the inherited CLAUDE_CONFIG_DIR"
assert_eq "" "$(cat "$LR_ORCA_LOG")" "no account lookup and no account select by default"
pass "AC8 account retry is off by default"

# AC9: 켜면 물려받은 계정이 한도일 때 다음 계정 폴더(usage 40)로 그 노드만 곧바로 다시 돈다. select는 부르지 않는다.
lr_new lim_acct
lr_accounts null 40 10
lr_settings a@example.com b@example.com c@example.com
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_HOMES="$LR_INH" FAKE_CLAUDE_RESET_IN=3600 HM_RUNNER_LIMIT_MAX_WAIT_HOURS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 \
  driver start --runtime claude --request "add feature"
assert_eq "10:approval" "$DRIVER_RC:$(run_state .node)" "the retry on the next account continues without a wait ($DRIVER_OUT)"
assert_eq "$LR_INH;$LR_B" "$(lr_dirs)" "the second session of the node runs with the next account folder"
assert_eq "$LR_B" "$(run_state '.limit_accounts.discover | join(";")')" "the tried account folder is recorded for the node"
assert_eq "$LR_INH" "$(lr_dirs brief)" "the next node starts with the inherited CLAUDE_CONFIG_DIR"
assert_eq "0" "$(grep -c 'account select' "$LR_ORCA_LOG" || true)" "the runner never selects a host account"
assert_contains "$DRIVER_OUT" "account retry" "the progress shows the account retry"
pass "AC9 account retry runs the node again with the next account folder only"

# AC10: 모든 계정이 한도·재로그인 필요·사용량 모름이면 계정 재시도는 계정 수 이하로 끝나고 1단계 대기로 간다.
lr_new lim_allacct
lr_accounts null 40 10
lr_settings a@example.com b@example.com c@example.com
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_CALLS=0 FAKE_CLAUDE_LIMIT_HOMES="$LR_INH:$LR_B:$LR_C" FAKE_CLAUDE_RESET_IN=3600 HM_RUNNER_LIMIT_MAX_WAIT_HOURS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 \
  driver start --runtime claude --request "add feature"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "after every account the run falls back to the reset wait (capped here)"
assert_eq "$LR_INH;$LR_B;$LR_C" "$(lr_dirs)" "each account folder is tried once, no more than the account count"
assert_contains "$(run_state .message)" "more than 0h away" "the fallback is the stage-1 wait"
lr_new lim_signin
lr_accounts null 40 null true
lr_settings a@example.com b@example.com c@example.com
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_CALLS=0 FAKE_CLAUDE_RESET_IN=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 HM_RUNNER_LIMIT_MAX_RETRIES=1 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 \
  driver start --runtime claude --request "add feature"
assert_eq "$LR_INH;$LR_INH" "$(lr_dirs)" "accounts that need sign-in or have no known usage are not tried"
assert_eq "1" "$(run_state .limit_waits.discover)" "the run waited once (stage 1)"
lr_new lim_oneacct
lr_accounts null 40 10
lr_settings b@example.com
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 driver start --runtime claude --request "add feature"
assert_eq "10:$LR_INH;$LR_INH" "$DRIVER_RC:$(lr_dirs)" "with fewer than two accounts the runner just waits"
lr_new lim_nocfg
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_RESET_IN=0 HM_RUNNER_LIMIT_MARGIN_SECONDS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 driver start --runtime claude --request "add feature"
assert_eq "10:$LR_INH;$LR_INH" "$DRIVER_RC:$(lr_dirs)" "without account-switch.json the runner just waits"
assert_eq "0" "$(grep -c 'account select' "$LR_ORCA_LOG" || true)" "no account select at all"
pass "AC10 account retries stop at the account count and fall back to the wait"

# AC14: codex 노드의 실패는 한도 처리 없이 지금처럼 incomplete다(문서에 적는다).
assert_contains "$(<"$ROOT/docs/workflows.md")" "codex 노드는 사용량 한도" "docs/workflows.md says codex nodes are not covered"
assert_contains "$(<"$ROOT/docs/configuration.md")" "HM_RUNNER_LIMIT_RESUME" "docs/configuration.md lists the limit settings"
pass "AC14 docs state the limit handling covers claude nodes only"

# AC15: 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/tests/workflow-limit-resume.sh" "$ROOT/tests/fixtures/driver/claude" \
  "$ROOT/templates/workflow-driver/workflow-driver.sh" "$ROOT/docs/workflows.md" "$ROOT/docs/configuration.md" >/dev/null || fail "identifier scan passes"
pass "AC15 identifier scan"

# AC16(#1054): 묶음 고정 규칙 저장소에서는 노드 세션이 pin shim으로 떠 물려받은 묶음 밖 CLAUDE_CONFIG_DIR 대신 묶음 계정을 받고,
# 한도 계정 재시도는 구성원 폴더만 고른다 — 묶음 밖 계정(d, 사용량 1)이 더 한가해도 고르지 않는다.
lr_new lim_pin
LR_R="$(cd "$LR_T" && pwd -P)/pin"
LR_PD="$LR_R/d" LR_PB="$LR_R/b" LR_PC="$LR_R/c"
mkdir -p "$LR_PD" "$LR_PB" "$LR_PC"
jq -n --arg a "$LR_INH" --arg d "$LR_PD" --arg b "$LR_PB" --arg c "$LR_PC" '
  {active: "00000001-0000-4000-8000-000000000001", accounts: [
    {id: "00000001-0000-4000-8000-000000000001", email: "a@example.com", home: $a, usage: 5},
    {id: "00000004-0000-4000-8000-000000000001", email: "d@example.com", home: $d, usage: 1},
    {id: "00000002-0000-4000-8000-000000000001", email: "b@example.com", home: $b, usage: 40},
    {id: "00000003-0000-4000-8000-000000000001", email: "c@example.com", home: $c, usage: 10}]}' >"$LR_MODEL"
lr_settings a@example.com d@example.com b@example.com c@example.com
jq -n --arg p "$DRIVER_REPO" '{enabled: true, rules: [{path: $p, accounts: ["b@example.com", "c@example.com"]}]}' >"$DRIVER_TMP/data/account-pin.json"
lr_pin() { env HARNESS_METRICS_DIR="$DRIVER_TMP/data" HM_ACCOUNT_PIN_RC="$LR_T/pin-rc" HM_ACCOUNT_PIN_SHELL=/usr/bin/true bash "$ROOT/scripts/account-pin.sh" "$1" >/dev/null 2>&1; }
lr_pin install || fail "the pin shim installs"
assert_eq "$DRIVER_REPO	$LR_PB" "$(<"$DRIVER_TMP/data/account-pin/homes.tsv")" "the group rule resolves to the primary member"
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_HOMES="$LR_PB" FAKE_CLAUDE_RESET_IN=3600 HM_RUNNER_LIMIT_MAX_WAIT_HOURS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 \
  driver start --runtime claude --request "add feature"
assert_eq "10:approval" "$DRIVER_RC:$(run_state .node)" "the pinned run continues after the member retry ($DRIVER_OUT)"
assert_eq "$LR_PB;$LR_PC" "$(lr_dirs)" "the node runs with the group account, then retries only on a member"
assert_eq "$LR_PB" "$(lr_dirs brief)" "the next node gets the group account instead of the inherited folder"
lr_pin uninstall
pass "AC16 group pins choose the node account and limit the account retry to members"

# AC17(#1236): 단일 고정 규칙(묶음 아님) 저장소는 groups.tsv가 비어도 한도 계정 재시도 후보가 고정 계정뿐이다 —
# 자동 전환 목록의 고정 밖 계정(g, 사용량 1)이 더 한가해도 그 계정으로 돌지 않는다.
lr_new lim_pin_single
LR_R="$(cd "$LR_T" && pwd -P)/pin-single"
LR_SG="$LR_R/g" LR_SC="$LR_R/c"
mkdir -p "$LR_SG" "$LR_SC"
jq -n --arg a "$LR_INH" --arg g "$LR_SG" --arg c "$LR_SC" '
  {active: "00000001-0000-4000-8000-000000000001", accounts: [
    {id: "00000001-0000-4000-8000-000000000001", email: "a@example.com", home: $a, usage: 5},
    {id: "00000007-0000-4000-8000-000000000001", email: "g@example.com", home: $g, usage: 1},
    {id: "00000003-0000-4000-8000-000000000001", email: "c@example.com", home: $c, usage: 10}]}' >"$LR_MODEL"
lr_settings a@example.com g@example.com c@example.com
jq -n --arg p "$DRIVER_REPO" '{enabled: true, rules: [{path: $p, account: "c@example.com"}]}' >"$DRIVER_TMP/data/account-pin.json"
lr_pin install || fail "the pin shim installs"
assert_eq "$DRIVER_REPO	$LR_SC" "$(<"$DRIVER_TMP/data/account-pin/homes.tsv")" "the single rule resolves to its account"
assert_not_file "$DRIVER_TMP/data/account-pin/groups.tsv"
FAKE_CLAUDE_LIMIT=event FAKE_CLAUDE_LIMIT_HOMES="$LR_INH" FAKE_CLAUDE_RESET_IN=3600 HM_RUNNER_LIMIT_MAX_WAIT_HOURS=0 HM_RUNNER_LIMIT_ACCOUNT_RETRY=1 \
  driver start --runtime claude --request "add feature"
assert_eq "0" "$(lr_dirs | tr ';' '\n' | grep -cxF "$LR_SG" || true)" "the account retry never runs on an account outside the single pin ($(lr_dirs))"
lr_pin uninstall
pass "AC17 a single pin limits the account retry to the pinned account"

finish_tests
