#!/usr/bin/env bash
# 회귀 테스트 — 계정 전환 때 다른 계정에 남은 `--bg` 위임 세션과 러너를 현재 계정으로 옮겨 이어 가기(#1055):
# scripts/board/account_bg_move.py(세션 모으기·런 잇기·대상 판정·stop → claude stop → claude --bg resume·이력·progress.log),
# 실행기(account_switch.py)의 옮기기 띄우기(HM_ACCOUNT_SWITCH_MOVE_BG), 보드 계정 전환 이력 라벨.
# 가짜 claude는 CLAUDE_CONFIG_DIR 폴더의 agents.json을 내고 받은 인자를 $BM_CLAUDE_LOG에, 가짜 러너는 $BM_DRIVER_LOG에 남긴다.
# 안전장치·재시도·기록(#1238): 폴더 고정·손으로 옮긴 세션·잠금·재시도·cwd 근거·죽은 런은 R1~R6 블록이 본다.
# 러너 생존은 실제 대역 프로세스(pid·lstart)로, 조상 판정은 실제 프로세스 트리로 만든다. 계정 목록은 가짜 orca가 낸다(실제 Orca는 부르지 않는다).
# 실행: bash tests/run.sh board-account-bgmove
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BM_T="$TEST_TMP/board-account-bgmove"
BM_DATA="$BM_T/data"
BM_BIN="$BM_T/bin"
BM_RUNS="$BM_T/runs"
BM_CLAUDE_LOG="$BM_T/claude.log"
BM_DRIVER_LOG="$BM_T/driver.log"
BM_HIST="$BM_DATA/account-switch/history.jsonl"
BM_STATE="$BM_DATA/account-switch/state.json"
BM_A="$BM_T/profiles/claude-profiles/p1/home"
BM_B="$BM_T/profiles/claude-profiles/p2/home"
BM_REPO="$BM_T/repo"
mkdir -p "$BM_BIN" "$BM_DATA" "$BM_A" "$BM_B" "$BM_REPO"
BM_A="$(cd "$BM_A" && pwd -P)"
BM_B="$(cd "$BM_B" && pwd -P)"
BM_REPO="$(cd "$BM_REPO" && pwd -P)"
BM_SID="00000000-0000-4000-8000-00000000a001"
BM_NEW_SHORT="5eed1234"

# 가짜 claude: 한 줄 `<CLAUDE_CONFIG_DIR>\t<cwd>\t<인자>`를 남긴다. agents는 그 폴더의 agents.json, stop은 그 폴더의 stop.fail이 있으면 실패,
# --bg는 `backgrounded · <short>`를 낸다.
cat >"$BM_BIN/claude" <<EOF
#!/usr/bin/env bash
log="$BM_CLAUDE_LOG"; new_short="$BM_NEW_SHORT"; bgfail="$BM_T/bg.fail"
EOF
cat >>"$BM_BIN/claude" <<'EOF'
printf '%s\t%s\t%s\n' "${CLAUDE_CONFIG_DIR:-}" "$PWD" "$*" >>"$log"
case "$1" in
  agents) if [[ -f "${CLAUDE_CONFIG_DIR:-/nonexistent}/agents.json" ]]; then cat "$CLAUDE_CONFIG_DIR/agents.json"; else echo '[]'; fi ;;
  stop) [[ -f "${CLAUDE_CONFIG_DIR:-/nonexistent}/stop.fail" ]] && { echo "no such session" >&2; exit 1; }; echo "stopped" ;;
  --bg)
    # BM_KILL_ON_BG=N이면 N번째 --bg 호출 안에서 부른 쪽(옮기기 프로세스)을 SIGKILL한다. bgfail 파일이 있으면 --bg가 실패한다.
    if [[ -n "${BM_KILL_ON_BG:-}" && "$(grep -c -- '	--bg ' "$log")" -ge "$BM_KILL_ON_BG" ]]; then kill -9 "$PPID"; fi
    [[ -f "$bgfail" ]] && { echo "cannot start" >&2; exit 1; }
    echo "backgrounded · $new_short" ;;
  *) exit 1 ;;
esac
EOF
# 가짜 러너: 한 줄 `<cwd>\t<인자>`를 남기고 stop이면 실제 러너처럼 그 런을 stopped로 바꾸고 .stopped={node, at, reason: <--reason 값>}을 쓰며 .process를 지운다.
cat >"$BM_BIN/driver.sh" <<EOF
#!/usr/bin/env bash
log="$BM_DRIVER_LOG"; runs="$BM_RUNS"
EOF
cat >>"$BM_BIN/driver.sh" <<'EOF'
printf '%s\t%s\n' "$PWD" "$*" >>"$log"
if [[ "$1" == stop ]]; then
  reason=""; prev=""
  for a in "$@"; do [[ "$prev" == --reason ]] && reason="$a"; prev="$a"; done
  for f in "$runs"/*/"$3"/state.json; do
    [[ -f "$f" ]] || continue
    jq --arg r "$reason" '.status = "stopped" | .stopped = {node: .node, at: "2026-12-17T00:00:00Z", reason: $r} | del(.process)' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  done
fi
EOF
chmod +x "$BM_BIN/claude" "$BM_BIN/driver.sh"

# 세션 항목: $1=sessionId $2=status [$3=kind(기본 background)] [$4=name] [$5=cwd] [$6=pid(숫자 또는 null, 기본 4321, failed면 null)]
bm_agent() {
  jq -cn --arg sid "$1" --arg st "$2" --arg k "${3:-background}" --arg n "${4:-acme-feature-ab12}" --arg cwd "${5:-$BM_REPO}" --arg pid "${6:-}" \
    '{sessionId:$sid, id:($sid[0:8]), kind:$k, status:$st, name:$n, cwd:$cwd,
      pid:(if $pid == "null" then null elif $pid != "" then ($pid | tonumber) elif $st == "failed" then null else 4321 end)}'
}
# 폴더의 agents.json: $1=폴더, 나머지=bm_agent 출력
bm_agents() { local home="$1"; shift; if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -s .; fi >"$home/agents.json"; }

# 대역 프로세스: 출력을 닫은 실제 프로세스. 시작 시각은 러너와 같은 환경(LC_ALL=C TZ=UTC)으로 읽는다. 끝날 때 모두 정리한다.
cat >"$BM_BIN/idle.sh" <<'EOF'
#!/usr/bin/env bash
while :; do sleep 1; done
EOF
# 세션 대역(부모)이 러너 대역(자식)을 띄우는 실제 프로세스 트리. 마지막 명령이 wait라 셸이 exec로 바뀌어 트리가 사라지지 않는다.
cat >"$BM_BIN/tree.sh" <<'EOF'
#!/usr/bin/env bash
bash "$(dirname "$0")/idle.sh" >/dev/null 2>&1 &
echo $! >"$1"
wait
EOF
BM_PIDS=""
bm_lstart() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'; }
bm_track() { disown "$1" 2>/dev/null || true; track_test_process "$1" "$1"; BM_PIDS="$BM_PIDS $1"; }
bm_kill_all() {
  local p
  for p in $BM_PIDS; do kill "$p" 2>/dev/null || true; done
  BM_PIDS=""
}
bm_wait_gone() { local _; for _ in $(seq 1 50); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; fail "fixture process $1 did not exit"; }
# 새 대역 프로세스 하나: BM_P_PID·BM_P_LSTART (현재 셸에서 불러야 한다)
bm_spawn_idle() {
  bash "$BM_BIN/idle.sh" >/dev/null 2>&1 &
  BM_P_PID=$!
  bm_track "$BM_P_PID"
  BM_P_LSTART="$(bm_lstart "$BM_P_PID")"
  [ -n "$BM_P_LSTART" ] || fail "fixture process has a start time"
}
# 세션 대역 S와 그 자식 러너 대역 C: BM_S_PID·BM_C_PID·BM_C_LSTART. 이어서 bm_run ... custom이 C를 러너로 쓴다.
bm_tree_new() {
  rm -f "$BM_T/tree.pid"
  bash "$BM_BIN/tree.sh" "$BM_T/tree.pid" >/dev/null 2>&1 &
  BM_S_PID=$!
  bm_track "$BM_S_PID"
  local _
  for _ in $(seq 1 50); do [ -s "$BM_T/tree.pid" ] && break; sleep 0.1; done
  BM_C_PID="$(cat "$BM_T/tree.pid")"
  [ -n "$BM_C_PID" ] || fail "fixture runner process started"
  bm_track "$BM_C_PID"
  [ "$(ps -o ppid= -p "$BM_C_PID" | tr -d ' ')" = "$BM_S_PID" ] || fail "fixture runner process is a child of the session process"
  BM_C_LSTART="$(bm_lstart "$BM_C_PID")"
  BM_RUN_PID="$BM_C_PID"; BM_RUN_LSTART="$BM_C_LSTART"
}
# 기본 러너 대역(테스트 셸의 자식, 모든 블록이 공유)과 이미 끝난 프로세스의 pid·시작 시각
bm_spawn_idle; BM_LIVE_PID="$BM_P_PID"; BM_LIVE_LSTART="$BM_P_LSTART"; BM_PIDS=""
bm_spawn_idle; BM_DEAD_PID="$BM_P_PID"; BM_DEAD_LSTART="$BM_P_LSTART"; BM_PIDS=""
kill "$BM_DEAD_PID" 2>/dev/null || true
bm_wait_gone "$BM_DEAD_PID"
BM_RUN_PID="$BM_LIVE_PID"; BM_RUN_LSTART="$BM_LIVE_LSTART"

# 런: $1=run id $2=status $3=node [$4=launched_by session id(빈 값이면 없음, human이면 {human:true})]
#   [$5=러너 프로세스(running일 때): live(기본, 공유 대역) | none(.process 없음) | dead(끝난 pid) | reused(살아 있는 pid지만 시작 시각이 다름) | custom($BM_RUN_PID·$BM_RUN_LSTART)]
#   [$6=repo(기본 $BM_REPO)]
bm_run() {
  local proc=null
  if [ "$2" = running ]; then
    case "${5:-live}" in
      live) proc="$(jq -cn --argjson p "$BM_LIVE_PID" --arg l "$BM_LIVE_LSTART" '{pid:$p, lstart:$l}')" ;;
      dead) proc="$(jq -cn --argjson p "$BM_DEAD_PID" --arg l "$BM_DEAD_LSTART" '{pid:$p, lstart:$l}')" ;;
      reused) proc="$(jq -cn --argjson p "$BM_LIVE_PID" '{pid:$p, lstart:"Mon Jan  1 00:00:00 2001"}')" ;;
      custom) proc="$(jq -cn --argjson p "$BM_RUN_PID" --arg l "$BM_RUN_LSTART" '{pid:$p, lstart:$l}')" ;;
      none) ;;
    esac
  fi
  mkdir -p "$BM_RUNS/repo-key/$1"
  jq -n --arg id "$1" --arg st "$2" --arg node "$3" --arg repo "${6:-$BM_REPO}" --arg lb "${4:-}" --argjson proc "$proc" \
    '{run_id:$id, workflow:"feature", repo:$repo, node:$node, status:$st,
      history:[{from:"brief", to:"approve"}, {from:"approve", to:"deliver"}]}
     + (if $lb == "" then {} elif $lb == "human" then {launched_by:{human:true}} else {launched_by:{runtime:"claude", session_id:$lb}} end)
     + (if $proc == null then {} else {process:$proc} end)' >"$BM_RUNS/repo-key/$1/state.json"
  printf 'started\n' >"$BM_RUNS/repo-key/$1/progress.log"
}

# 가짜 orca: 옮기기가 계정 목록(폴더 고정·재로그인 판정)을 읽는다. 실제 Orca는 절대 부르지 않는다.
BM_ORCA_ACCOUNTS="$BM_T/orca-accounts.json"
cat >"$BM_BIN/orca" <<EOF
#!/usr/bin/env bash
accounts="$BM_ORCA_ACCOUNTS"; failf="$BM_T/orca.fail"
EOF
cat >>"$BM_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "account list") if [[ -f "$failf" ]]; then echo '{"ok":false}'; exit 1; fi; cat "$accounts" ;;
  "account select")
    id="$(arg --account "$@")"
    jq --arg id "$id" '.result.claude.activeAccountId = $id' "$accounts" >"$accounts.tmp" && mv "$accounts.tmp" "$accounts"
    echo '{"ok":true,"result":{}}' ;;
  "terminal list") echo '{"ok":true,"result":{"terminals":[]}}' ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
chmod +x "$BM_BIN/orca"
# 계정 a(기본, 활성, A 폴더)·b(보조, B 폴더). $1 = a 사용량 [$2 = b가 다시 로그인 필요(기본 false)]
bm_orca_accounts() {
  jq -n --argjson ua "$1" --argjson nb "${2:-false}" --arg ah "$BM_A" --arg bh "$BM_B" '
    def id($n): "0000000\($n)-0000-4000-8000-000000000001";
    {ok: true, result: {
      claude: {activeAccountId: id(1), accounts: [{id: id(1), email: "a@example.com", home: $ah}, {id: id(2), email: "b@example.com", home: $bh, needsSignIn: $nb}]},
      rateLimits: {
        claude: {status: "ok", session: {usedPercent: $ua}, usageMetadata: {readingAccount: {accountId: id(1)}}},
        inactiveClaudeAccounts: [{accountId: id(2), rateLimits: {status: "ok", session: {usedPercent: 10}}}]}}}' >"$BM_ORCA_ACCOUNTS"
}

bm_reset() {
  bm_kill_all
  rm -rf "$BM_DATA/account-switch" "$BM_DATA/account-pin.json" "$BM_RUNS" "$BM_A/agents.json" "$BM_B/agents.json" "$BM_A/stop.fail" "$BM_T/bg.fail" "$BM_T/orca.fail"
  : >"$BM_CLAUDE_LOG"; : >"$BM_DRIVER_LOG"
  bm_orca_accounts 10
  BM_RUN_PID="$BM_LIVE_PID"; BM_RUN_LSTART="$BM_LIVE_LSTART"
}
# 옮기기를 직접 부른다: 현재 계정은 $BM_CUR(기본 B), 대상 폴더는 A·B, 러너는 $BM_DRIVER(기본 가짜 러너). 인자는 앞에 붙일 환경변수(VAR=값).
# $BM_LOCK_WAIT가 있으면 모듈 상수 STATE_LOCK_WAIT를 그 값으로 줄여 부른다(잠금 대기 기본 60초).
bm_move() {
  local cur="${BM_CUR:-$BM_B}" drv="${BM_DRIVER:-$BM_BIN/driver.sh}"
  if [ -n "${BM_LOCK_WAIT:-}" ]; then
    env PATH="$BM_BIN:$PATH" ORCA_CLI_COMMAND="$BM_BIN/orca" HARNESS_METRICS_DIR="$BM_DATA" HM_FEATURE_RUNS_DIR="$BM_RUNS" HM_ACCOUNT_BG_MOVE_DRIVER="$drv" "$@" \
      python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import account_bg_move as m; m.STATE_LOCK_WAIT = float(sys.argv[2]); sys.exit(m.main(sys.argv[3:]))' \
      "$ROOT/scripts/board" "$BM_LOCK_WAIT" --switch-id "${BM_SWITCH:-sw1}" --home "$cur" --from "$BM_A" --from "$BM_B"
    return
  fi
  env PATH="$BM_BIN:$PATH" ORCA_CLI_COMMAND="$BM_BIN/orca" HARNESS_METRICS_DIR="$BM_DATA" HM_FEATURE_RUNS_DIR="$BM_RUNS" HM_ACCOUNT_BG_MOVE_DRIVER="$drv" "$@" \
    python3 "$ROOT/scripts/board/account_bg_move.py" --switch-id "${BM_SWITCH:-sw1}" --home "$cur" --from "$BM_A" --from "$BM_B"
}
bm_lines() { if [ -s "$1" ]; then grep -c "${2:-.}" "$1" || true; else echo 0; fi; }
bm_hist() { [ -f "$BM_HIST" ] || { echo 0; return; }; jq -s --arg k "$1" '[.[] | select(.kind == $k)] | length' "$BM_HIST"; }
bm_bg_line() { grep -F "	--bg " "$BM_CLAUDE_LOG" || true; }

# C1·C2: A 폴더의 busy bg 세션 + launched_by가 같은 running 런 → driver stop → A로 claude stop → B로 claude --bg resume(같은 이름·런 repo).
# 이력 bg_move와 progress.log 한 줄을 남기고, 이어받기 지시는 resume만 쓰며 끝난 노드(history)는 그대로다.
bm_reset
bm_run run-20261210-aaaaaa running ui_review "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
BM_HISTORY_BEFORE="$(jq -c '.history' "$BM_RUNS/repo-key/run-20261210-aaaaaa/state.json")"
bm_move || fail "C1 move exits 0"
assert_eq "1" "$(bm_lines "$BM_DRIVER_LOG")" "C1 the runner is stopped once"
assert_contains "$(cat "$BM_DRIVER_LOG")" "stop --run run-20261210-aaaaaa" "C1 the runner stop names the run"
assert_eq "$BM_REPO" "$(cut -f1 "$BM_DRIVER_LOG")" "C1 the runner stop runs in the run repo"
BM_STOP_LINE="$(grep -F "	stop " "$BM_CLAUDE_LOG" || true)"
assert_eq "$BM_A" "$(printf '%s' "$BM_STOP_LINE" | cut -f1)" "C1 the old session is stopped in the old folder"
assert_eq "stop ${BM_SID:0:8}" "$(printf '%s' "$BM_STOP_LINE" | cut -f3)" "C1 the old session is stopped by its short id"
BM_BG="$(bm_bg_line)"
assert_eq "$BM_B" "$(printf '%s' "$BM_BG" | cut -f1)" "C1 the new session runs in the current account folder"
assert_eq "$BM_REPO" "$(printf '%s' "$BM_BG" | cut -f2)" "C1 the new session runs in the run repo"
assert_contains "$BM_BG" "--name acme-feature-ab12 " "C1 the new session keeps the name"
assert_contains "$BM_BG" "resume --run run-20261210-aaaaaa" "C1 the new session resumes the run"
assert_contains "$BM_BG" "runner-control.md" "C1 the new session follows runner-control.md"
BM_ORDER="$(cut -f3 "$BM_CLAUDE_LOG" | grep -v '^agents' | cut -d' ' -f1 | tr '\n' ' ')"
assert_eq "stop --bg " "$BM_ORDER" "C1 claude stop comes before claude --bg"
assert_eq "1" "$(bm_hist bg_move)" "C1 one bg_move history entry"
assert_eq "acme-feature-ab12|run-20261210-aaaaaa|ui_review|$BM_NEW_SHORT|sw1" \
  "$(jq -r 'select(.kind == "bg_move") | [.name, .run, .node, .new_session, .switch_id] | join("|")' "$BM_HIST")" "C1 the history names session, run, node and new session"
assert_eq "2" "$(bm_lines "$BM_RUNS/repo-key/run-20261210-aaaaaa/progress.log")" "C1 progress.log gets one line"
BM_PROG="$(tail -n 1 "$BM_RUNS/repo-key/run-20261210-aaaaaa/progress.log")"
assert_contains "$BM_PROG" "acme-feature-ab12" "C1 progress.log names the session"
assert_contains "$BM_PROG" "ui_review" "C1 progress.log names the node"
assert_contains "$BM_PROG" "$BM_NEW_SHORT" "C1 progress.log names the new session"
pass "C1 a busy bg session on another account moves to the current account"
assert_eq "0" "$(printf '%s' "$BM_BG" | grep -c 'start' || true)" "C2 the takeover prompt never starts a new run"
assert_eq "$BM_HISTORY_BEFORE" "$(jq -c '.history' "$BM_RUNS/repo-key/run-20261210-aaaaaa/state.json")" "C2 finished nodes stay as they were"
pass "C2 the moved session resumes the run without rerunning finished nodes"

# C3: failed 세션 + 러너가 없는(.process 없음) running 런은 죽은 런이라 옮기지 않는다(#1238) — 러너를 멈추지도 새 세션을 띄우지도 않는다.
bm_reset
bm_run run-20261210-bbbbbb running deliver "$BM_SID" none
bm_agents "$BM_A" "$(bm_agent "$BM_SID" failed)"
touch "$BM_A/stop.fail"
bm_move || fail "C3 move exits 0"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C3 a running run without a runner process is not stopped"
assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C3 a running run without a runner process does not resume on B"
assert_eq "0" "$(bm_hist bg_move)" "C3 no bg_move for a dead run"
# 이미 stopped인 런은 stop을 부르지 않고 바로 이어 간다.
bm_reset
bm_run run-20261210-cccccc stopped deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" failed)"
bm_move || fail "C3 move exits 0 for a stopped run"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C3 a stopped run is not stopped again"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-cccccc" "C3 the stopped run resumes on B"
pass "C3 a dead running run stays, a failed session's stopped run moves to the current account"

# C4: 대상 없음 — bg 세션 없음 / 런 없음 / 런이 done / busy 세션의 stopped 런이면 호출·기록이 없다.
bm_c4_none() {
  bm_move || fail "C4 move exits 0 ($1)"
  assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C4 no runner call ($1)"
  assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	stop ')" "C4 no claude stop ($1)"
  assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C4 no claude --bg ($1)"
  assert_not_file "$BM_HIST"
}
bm_reset
bm_run run-20261210-dddddd running deliver "$BM_SID"
bm_c4_none "no sessions"
bm_reset
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_c4_none "no runs"
bm_reset
bm_run run-20261210-dddddd "done" publish "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_c4_none "done run"
assert_eq "1" "$(bm_lines "$BM_RUNS/repo-key/run-20261210-dddddd/progress.log")" "C4 progress.log stays"
bm_reset
bm_run run-20261210-dddddd stopped deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_c4_none "stopped run of a busy session"
pass "C4 nothing to move means no calls and no records"

# C5: 현재 계정(B) 폴더의 세션과 kind != background 세션은 옮기지 않는다. B 폴더는 agents도 부르지 않는다.
bm_reset
bm_run run-20261210-eeeeee running deliver "$BM_SID"
bm_run run-20261210-ffffff running deliver "00000000-0000-4000-8000-00000000b001"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy interactive)"
bm_agents "$BM_B" "$(bm_agent 00000000-0000-4000-8000-00000000b001 busy)"
bm_move || fail "C5 move exits 0"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C5 no runner call"
assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C5 no claude --bg"
assert_eq "0" "$(cut -f1 "$BM_CLAUDE_LOG" | grep -cxF "$BM_B" || true)" "C5 the current account folder is not listed"
assert_not_file "$BM_HIST"
pass "C5 current-account and non-background sessions are left alone"

# C6: 러너 중지는 driver stop으로만 — 패턴 kill이 없다.
if grep -nE 'pkill|killall|pgrep -f|os\.kill|"kill"' "$ROOT/scripts/board/account_bg_move.py"; then
  fail "C6 account_bg_move.py has no pattern kill"
fi
pass "C6 the mover never pattern-kills"

# C8: 한 번 옮겨진 런 — launched_by가 맞지 않아도 bg_moves(새 세션 id)로 이어 간다. 같은 저장소에 다른 running 런이 있어 cwd로는 못 정한다.
bm_reset
bm_run run-20261210-gggggg running deliver "$BM_SID"
bm_run run-20261210-hhhhhh running review "00000000-0000-4000-8000-00000000c001"
mkdir -p "$(dirname "$BM_STATE")"
jq -n --arg repo "$BM_REPO" '{bg_moves:[{run:"run-20261210-gggggg", session:"77aa88bb", name:"acme-feature-ab12", cwd:$repo}]}' >"$BM_STATE"
bm_agents "$BM_A" "$(bm_agent 77aa88bb-0000-4000-8000-000000000001 busy background acme-feature-ab12)"
bm_move || fail "C8 move exits 0"
assert_contains "$(cat "$BM_DRIVER_LOG")" "stop --run run-20261210-gggggg" "C8 the previously moved run is stopped"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-gggggg" "C8 the previously moved run resumes"
assert_eq "0" "$(grep -c hhhhhh "$BM_DRIVER_LOG" || true)" "C8 the other run is left alone"
assert_eq "$BM_NEW_SHORT" "$(jq -r '.bg_moves | map(select(.run == "run-20261210-gggggg")) | last | .session' "$BM_STATE")" "C8 the new session id is kept for the next move"
pass "C8 a run moved before keeps moving with its new session"

# C8b: launched_by도 bg_moves도 없으면 cwd가 런 repo와 같고 옮길 런이 하나이면서 그 런의 살아 있는 러너 프로세스 조상에 세션 pid가 있을 때만 잇는다(#1238).
# 조상 근거가 없거나(같은 cwd의 무관한 세션) 옮길 런이 둘이면 옮기지 않는다.
bm_reset
bm_tree_new
bm_run run-20261210-iiiiii running deliver "" custom
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_REPO" "$BM_S_PID")"
bm_move || fail "C8b move exits 0"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-iiiiii" "C8b a single run in the same repo whose runner descends from the session is linked"
bm_reset
bm_spawn_idle
bm_run run-20261210-iiiiii running deliver
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_REPO" "$BM_P_PID")"
bm_move || fail "C8b move exits 0 without an ancestor"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C8b the same cwd alone does not link an unrelated session"
assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C8b the same cwd alone starts no new session"
bm_reset
bm_tree_new
bm_run run-20261210-iiiiii running deliver "" custom
bm_run run-20261210-jjjjjj running review "" custom
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_REPO" "$BM_S_PID")"
bm_move || fail "C8b move exits 0 with two runs"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C8b an ambiguous cwd moves nothing"
pass "C8b the cwd fallback links only an unambiguous run whose runner descends from the session"

# C8c: 계정을 여러 번 오가면(A→B→A→B) 런은 가장 최근 이어받은 세션에 잇는다. launched_by의 원래 세션(끝났거나 꺼짐)이
# 목록에 남아 있어도 그 세션이 아니라 지금 런을 돌리는 세션을 끈다.
bm_reset
bm_run run-20261210-kkkkkk running deliver "$BM_SID"
mkdir -p "$(dirname "$BM_STATE")"
jq -n --arg repo "$BM_REPO" '{bg_moves:[{run:"run-20261210-kkkkkk", session:"bbbbbbbb", name:"acme-feature-ab12", cwd:$repo},
  {run:"run-20261210-kkkkkk", session:"cccccccc", name:"acme-feature-ab12", cwd:$repo}]}' >"$BM_STATE"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" idle)" "$(bm_agent cccccccc-0000-4000-8000-000000000001 busy)"
bm_move || fail "C8c move exits 0"
assert_eq "1" "$(bm_lines "$BM_DRIVER_LOG")" "C8c the runner is stopped once"
assert_eq "stop cccccccc" "$(grep -F "	stop " "$BM_CLAUDE_LOG" | cut -f3)" "C8c the latest takeover session is the one stopped"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C8c one new session"
assert_eq "1" "$(bm_hist bg_move)" "C8c one bg_move history entry"
# 앞선 이동이 새 세션 id를 읽지 못했으면(session null) 이름·cwd로 잇되, launched_by의 원래 세션은 고르지 않는다.
bm_reset
bm_run run-20261210-kkkkkk running deliver "$BM_SID"
mkdir -p "$(dirname "$BM_STATE")"
jq -n --arg repo "$BM_REPO" '{bg_moves:[{run:"run-20261210-kkkkkk", session:null, name:"acme-feature-ab12", cwd:$repo}]}' >"$BM_STATE"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" idle)" "$(bm_agent dddddddd-0000-4000-8000-000000000001 busy)"
bm_move || fail "C8c move exits 0 without a recorded session id"
assert_eq "stop dddddddd" "$(grep -F "	stop " "$BM_CLAUDE_LOG" | cut -f3)" "C8c the name-matched takeover session is stopped, not the original"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C8c one new session without a recorded id"
pass "C8c repeated switches follow the latest takeover session"

# C1b: 옛 세션을 끄지 못하면(failed가 아님) 새 세션을 띄우지 않고 bg_move_skip을 사유와 함께 남긴다.
bm_reset
bm_run run-20261210-kkkkkk running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
touch "$BM_A/stop.fail"
bm_move || fail "C1b move exits 0"
assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "C1b no new session when the old one keeps running"
assert_eq "1" "$(bm_hist bg_move_skip)" "C1b one bg_move_skip entry"
assert_eq "true" "$(jq -s '[.[] | select(.kind == "bg_move_skip")][0] | (.reason | length > 0) and .run == "run-20261210-kkkkkk"' "$BM_HIST")" "C1b the skip has a reason and run"
pass "C1b a session that cannot be stopped is skipped with a reason"

# C7: 실행기가 자동·직접 전환 뒤 옮기기를 띄운다(switch_id·현재 계정 폴더). HM_ACCOUNT_SWITCH_MOVE_BG=0이면 띄우지 않는다.
BM_SPAWN="$BM_T/bgmove-spawn.log"
BM_CFG="$BM_DATA/account-switch.json"
bm_switch_reset() {
  rm -rf "$BM_DATA/account-switch" "$BM_SPAWN"
  jq -n '{enabled:true, primary:"a@example.com", secondaries:["b@example.com"], switch_at:80, secondary_max:90,
    return_below:30, min_hold_minutes:0, defer_when_busy:false, resume:false}' >"$BM_CFG"
  echo '[]' >"$BM_T/sessions.json"
}
bm_runner() {
  env PATH="$BM_BIN:$PATH" ORCA_CLI_COMMAND="$BM_BIN/orca" HARNESS_METRICS_DIR="$BM_DATA" HM_ACCOUNT_SWITCH_SESSIONS_FILE="$BM_T/sessions.json" \
    HARNESS_CLAUDE_SETTINGS="$BM_T/claude-settings.json" HARNESS_CLAUDE_JSON="$BM_T/claude.json" HM_ACCOUNT_OWNER_WATCH_SPAWN_LOG="$BM_T/owner-spawn.log" \
    HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$BM_SPAWN" "$@" python3 "$ROOT/scripts/board/account_switch.py"
}
bm_spawns() { if [ -f "$BM_SPAWN" ]; then grep -c . "$BM_SPAWN" || true; else echo 0; fi; }
# 자동 전환(a 95% → b): 한 번, 전환 id와 B 폴더
bm_switch_reset; bm_orca_accounts 95
bm_runner || fail "C7 runner exits 0 on an auto switch"
assert_eq "1" "$(bm_spawns)" "C7 one move after an auto switch"
assert_eq "$(jq -r 'select(.kind == "switch") | .switch_id' "$BM_HIST")" "$(jq -r '.switch_id' "$BM_SPAWN")" "C7 the move carries the switch id"
assert_eq "$BM_B" "$(jq -r '.home' "$BM_SPAWN")" "C7 the move targets the new account folder"
assert_eq "true" "$(jq --arg a "$BM_A" '.from | index($a) != null' "$BM_SPAWN")" "C7 the move looks at the other account folder"
# 직접 전환(active_seen b → 지금 a): 한 번, 새 전환 id와 A 폴더
bm_switch_reset; bm_orca_accounts 10
mkdir -p "$(dirname "$BM_STATE")"
echo '{"active_seen":"00000002-0000-4000-8000-000000000001"}' >"$BM_STATE"
bm_runner || fail "C7 runner exits 0 on a manual switch"
assert_eq "1" "$(bm_spawns)" "C7 one move after a manual switch"
[ -n "$(jq -r '.switch_id // ""' "$BM_SPAWN")" ] || fail "C7 the manual move has a switch id"
assert_eq "$BM_A" "$(jq -r '.home' "$BM_SPAWN")" "C7 the manual move targets the chosen account folder"
# 전환이 없으면 띄우지 않는다.
bm_switch_reset; bm_orca_accounts 10
mkdir -p "$(dirname "$BM_STATE")"
echo '{"active_seen":"00000001-0000-4000-8000-000000000001"}' >"$BM_STATE"
bm_runner || fail "C7 runner exits 0 without a switch"
assert_eq "0" "$(bm_spawns)" "C7 no move without a switch"
# 끄면 자동·직접 모두 띄우지 않는다.
bm_switch_reset; bm_orca_accounts 95
bm_runner HM_ACCOUNT_SWITCH_MOVE_BG=0 || fail "C7 runner exits 0 with the move off"
assert_eq "0" "$(bm_spawns)" "C7 no move after an auto switch when off"
bm_switch_reset; bm_orca_accounts 10
mkdir -p "$(dirname "$BM_STATE")"
echo '{"active_seen":"00000002-0000-4000-8000-000000000001"}' >"$BM_STATE"
bm_runner HM_ACCOUNT_SWITCH_MOVE_BG=0 || fail "C7 runner exits 0 on a manual switch with the move off"
assert_eq "manual" "$(jq -r '.kind' "$BM_HIST")" "C7 the manual switch is still noted when off"
assert_eq "0" "$(bm_spawns)" "C7 no move after a manual switch when off"
# LaunchAgent는 config를 환경에 싣지 않으므로 실행기가 <데이터 폴더>/config의 값(마지막 줄)을 직접 읽는다.
bm_switch_reset; bm_orca_accounts 95
printf 'HM_ACCOUNT_SWITCH_MOVE_BG=1\nHM_ACCOUNT_SWITCH_MOVE_BG=0  # 끔\n' >"$BM_DATA/config"
bm_runner || fail "C7 runner exits 0 with the move off in config"
rm -f "$BM_DATA/config"
assert_eq "0" "$(bm_spawns)" "C7 no move when config turns it off"
pass "C7 the runner spawns the move after auto and manual switches unless HM_ACCOUNT_SWITCH_MOVE_BG=0"

# C9: 보드 계정 전환 이력이 bg_move·bg_move_skip을 한국어 라벨과 '<이름> · 런 <끝 6자> · <노드>'로 보인다.
BM_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$BM_TPL" "bg_move: '위임 세션 옮김'" "C9 history names bg_move"
assert_contains "$BM_TPL" "bg_move_skip: '위임 세션 옮기지 못함'" "C9 history names bg_move_skip"
assert_contains "$BM_TPL" "\${h.name || '이름 없는 세션'} · 런 \${String(h.run || '').slice(-6)}" "C9 history shows session name and run tail"
pass "C9 the board history labels bg moves in Korean"

# ---- #1238 회귀: 폴더 고정·손으로 옮긴 세션·기록·재시도·cwd 근거·죽은 런 ----
BM_SID2="00000000-0000-4000-8000-00000000a002"
BM_ACCT_A="a@example.com"
BM_ACCT_B="b@example.com"
# 고정 규칙: $1=규칙 폴더, 나머지=계정(하나면 단일 규칙, 여럿이면 묶음 규칙)
bm_pin() {
  local p="$1"; shift
  jq -n --arg p "$p" '$ARGS.positional | (if length == 1 then {path: $p, account: .[0]} else {path: $p, accounts: .} end) | {enabled: true, rules: [.]}' --args "$@" >"$BM_DATA/account-pin.json"
}
bm_skip_reason() { jq -rs '[.[] | select(.kind == "bg_move_skip")][0].reason // ""' "$BM_HIST"; }
bm_run_status() { jq -r '.status' "$BM_RUNS/repo-key/$1/state.json"; }
# 옮기지 않았다: 러너 stop·claude stop·claude --bg가 모두 0회. $1=설명
bm_assert_untouched() {
  assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "$1: no runner stop"
  assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	stop ')" "$1: no claude stop"
  assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "$1: no claude --bg"
}

# R1: 세션 cwd나 런 repo가 폴더 고정 규칙에 걸리고 옮겨 갈 계정(현재 B)이 그 규칙(묶음) 밖이면 러너를 건드리지 않고
# bg_move_skip(폴더에 고정된 계정)으로 남기며 같은 런·사유는 한 번만 남긴다. 묶음 안이면 옮기고, 계정 목록을 읽지 못하고 규칙에 걸리면 옮기지 않는다.
bm_r1_setup() {
  bm_reset
  bm_run run-20261210-r1aaaa running deliver "$BM_SID"
  bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
}
bm_r1_setup
bm_pin "$BM_REPO" "$BM_ACCT_A"
bm_move || fail "R1 move exits 0 (single rule)"
bm_assert_untouched "R1 a single rule on another account"
assert_eq "0" "$(bm_hist bg_move)" "R1 no bg_move outside a single rule"
assert_eq "1" "$(bm_hist bg_move_skip)" "R1 one bg_move_skip outside a single rule"
assert_contains "$(bm_skip_reason)" "폴더에 고정된 계정" "R1 the skip names the pinned folder"
assert_eq "running" "$(bm_run_status run-20261210-r1aaaa)" "R1 the run keeps running"
BM_SWITCH=sw2 bm_move || fail "R1 second move exits 0"
assert_eq "1" "$(bm_hist bg_move_skip)" "R1 the same run and reason is recorded once"
assert_eq "2" "$(bm_lines "$BM_RUNS/repo-key/run-20261210-r1aaaa/progress.log")" "R1 progress.log gets one line for the repeated skip"
bm_r1_setup
bm_pin "$BM_REPO" "$BM_ACCT_A" "c@example.com"
bm_move || fail "R1 move exits 0 (group)"
bm_assert_untouched "R1 a group rule without the current account"
assert_contains "$(bm_skip_reason)" "폴더에 고정된 계정" "R1 the group skip names the pinned folder"
mkdir -p "$BM_T/pinned-cwd"
BM_PINNED="$(cd "$BM_T/pinned-cwd" && pwd -P)"
bm_reset
bm_run run-20261210-r1aaaa running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_PINNED")"
bm_pin "$BM_PINNED" "$BM_ACCT_A"
bm_move || fail "R1 move exits 0 (session cwd)"
bm_assert_untouched "R1 a rule on the session cwd"
assert_contains "$(bm_skip_reason)" "폴더에 고정된 계정" "R1 the session cwd skip names the pinned folder"
bm_r1_setup
bm_pin "$BM_REPO" "$BM_ACCT_A" "$BM_ACCT_B"
bm_move || fail "R1 move exits 0 (group with the current account)"
assert_eq "1" "$(bm_lines "$BM_DRIVER_LOG")" "R1 a group containing the current account moves the run"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-r1aaaa" "R1 the run resumes inside the group"
assert_eq "1" "$(bm_hist bg_move)" "R1 one bg_move inside the group"
bm_r1_setup
bm_pin "$BM_REPO" "$BM_ACCT_A"
touch "$BM_T/orca.fail"
bm_move || fail "R1 move exits 0 (accounts unreadable)"
bm_assert_untouched "R1 an unreadable account list with a matching rule"
assert_eq "0" "$(bm_hist bg_move)" "R1 no bg_move when the pin cannot be checked"
bm_r1_setup
bm_pin "$BM_T/unrelated" "$BM_ACCT_A"
touch "$BM_T/orca.fail"
bm_move || fail "R1 move exits 0 (accounts unreadable, no matching rule)"
assert_eq "1" "$(bm_hist bg_move)" "R1 an unreadable account list moves a run no rule matches"
pass "R1 a pinned folder is not moved outside its rule"

# R2: 사람이 이미 현재 계정(B)으로 옮겨 이어 가는 런은 또 옮기지 않는다 — 같은 이름·cwd의 살아 있는 세션이나 러너 조상의 세션이 B에 있으면 --bg 0회.
# 끝나서 pid가 없는 옛 세션은 막지 않는다.
bm_reset
bm_run run-20261210-r2aaaa running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_agents "$BM_B" "$(bm_agent 00000000-0000-4000-8000-00000000b001 busy)"
bm_move || fail "R2 move exits 0 (same name and cwd)"
bm_assert_untouched "R2 a live session with the same name and cwd on B"
assert_eq "running" "$(bm_run_status run-20261210-r2aaaa)" "R2 the run keeps running"
bm_reset
bm_tree_new
bm_run run-20261210-r2aaaa running deliver "$BM_SID" custom
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_agents "$BM_B" "$(bm_agent 00000000-0000-4000-8000-00000000b002 busy background manual-other-name "$BM_T/elsewhere" "$BM_S_PID")"
bm_move || fail "R2 move exits 0 (runner ancestor)"
bm_assert_untouched "R2 a runner started by a live session on B"
bm_reset
bm_run run-20261210-r2aaaa running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_agents "$BM_B" "$(bm_agent 00000000-0000-4000-8000-00000000b001 idle background acme-feature-ab12 "$BM_REPO" null)"
bm_move || fail "R2 move exits 0 (ended session)"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R2 an ended session without a pid does not block the move"
assert_eq "1" "$(bm_hist bg_move)" "R2 one bg_move with an ended session on B"
pass "R2 a run already continued by hand on the current account is not moved again"

# R3: 이동마다 잠금 안에서 바로 기록한다 — 두 번째 이동 도중 옮기기 프로세스가 SIGKILL돼도 첫 이동의 bg_moves와 이력이 남고,
# 다음 실행은 첫 런을 다시 옮기지 않고 두 번째 런을 이어 간다. 상태 잠금을 못 잡으면 stop·--bg·기록 없이 시작하지 않는다.
bm_r3_setup() {
  bm_reset
  bm_run run-20261210-r3aaaa running deliver "$BM_SID"
  bm_run run-20261210-r3bbbb running review "$BM_SID2"
  bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background r3-first)" "$(bm_agent "$BM_SID2" busy background r3-second)"
}
bm_r3_setup
bm_move BM_KILL_ON_BG=2 || true
assert_eq "2" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R3 the mover was killed inside the second --bg"
BM_R3_FIRST="$(sed -n '1s/.*stop --run \([^ ]*\) .*/\1/p' "$BM_DRIVER_LOG")"
BM_R3_SECOND="$(sed -n '2s/.*stop --run \([^ ]*\) .*/\1/p' "$BM_DRIVER_LOG")"
[ -n "$BM_R3_FIRST" ] && [ -n "$BM_R3_SECOND" ] || fail "R3 both runs were stopped before the kill"
assert_eq "1" "$(bm_hist bg_move)" "R3 the first move is in the history after the kill"
assert_eq "$BM_R3_FIRST" "$(jq -r 'select(.kind == "bg_move") | .run' "$BM_HIST")" "R3 the history names the first moved run"
assert_eq "true" "$(jq --arg r "$BM_R3_FIRST" '[(.bg_moves // [])[] | select(.run == $r)] | length >= 1' "$BM_STATE")" "R3 bg_moves keeps the first moved run"
: >"$BM_CLAUDE_LOG"; : >"$BM_DRIVER_LOG"
bm_move || fail "R3 move exits 0 after the kill"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG" "stop --run $BM_R3_FIRST ")" "R3 the first run is not moved again"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R3 only the interrupted run starts a new session"
assert_contains "$(bm_bg_line)" "resume --run $BM_R3_SECOND" "R3 the interrupted run resumes on the next execution"
assert_eq "2" "$(bm_hist bg_move)" "R3 both runs end up with one bg_move each"
# 새 세션이 뜬 직후 죽었으면(현재 계정에 같은 이름·cwd의 살아 있는 세션) 하나 더 띄우지 않고 그 세션을 최근 세션으로 확정한다.
bm_r3_setup
bm_move BM_KILL_ON_BG=2 || true
BM_R3_SECOND="$(sed -n '2s/.*stop --run \([^ ]*\) .*/\1/p' "$BM_DRIVER_LOG")"
BM_R3_NAME="$(grep -F "	--bg " "$BM_CLAUDE_LOG" | sed -n '2s/.*--name \([^ ]*\) .*/\1/p')"
[ -n "$BM_R3_SECOND" ] && [ -n "$BM_R3_NAME" ] || fail "R3 the killed move names its run and session"
bm_agents "$BM_B" "$(bm_agent 6eed5678-0000-4000-8000-000000000001 busy background "$BM_R3_NAME")"
: >"$BM_CLAUDE_LOG"; : >"$BM_DRIVER_LOG"
bm_move || fail "R3 move exits 0 when the new session is already up"
assert_eq "0" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R3 a session that is already up is not started twice"
assert_eq "6eed5678" "$(jq -r --arg r "$BM_R3_SECOND" '[(.bg_moves // [])[] | select(.run == $r)] | last | .session // "" | .[0:8]' "$BM_STATE")" "R3 the session that is already up becomes the latest session of the run"
bm_r3_setup
mkdir -p "$BM_DATA/account-switch"
: >"$BM_T/lock.held"
python3 -I -c 'import fcntl, sys, time
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
open(sys.argv[2], "w").write("held")
time.sleep(120)' "$BM_DATA/account-switch/lock" "$BM_T/lock.held" >/dev/null 2>&1 &
BM_HOLD_PID=$!
bm_track "$BM_HOLD_PID"
for _ in $(seq 1 50); do [ -s "$BM_T/lock.held" ] && break; sleep 0.1; done
[ -s "$BM_T/lock.held" ] || fail "R3 the lock holder is running"
BM_LOCK_WAIT=1 bm_move || fail "R3 move exits 0 while the lock is held"
bm_assert_untouched "R3 a held state lock"
assert_not_file "$BM_HIST"
assert_eq "0" "$(if [ -f "$BM_STATE" ]; then jq '(.bg_moves // []) | length' "$BM_STATE"; else echo 0; fi)" "R3 nothing in bg_moves while the lock is held"
kill "$BM_HOLD_PID" 2>/dev/null || true
bm_wait_gone "$BM_HOLD_PID"
bm_move || fail "R3 move exits 0 after the lock is released"
assert_eq "2" "$(bm_hist bg_move)" "R3 both runs move once the lock is free"
pass "R3 every move is recorded under the state lock and none starts without it"

# R4: 옮겨 갈 계정 폴더가 없거나 다시 로그인이 필요하면 러너를 멈추기 전에 건너뛴다. 러너를 멈춘 뒤 --bg가 실패해도 복구하고 다시 실행하면 같은 런을 잇는다.
# 원래 세션이 목록에 남아 있든 사라졌든 같다. 사람이 따로 멈춘 런은 건드리지 않는다.
bm_reset
bm_run run-20261210-r4aaaa running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
BM_CUR="$BM_T/missing-home" bm_move || fail "R4 move exits 0 (missing folder)"
bm_assert_untouched "R4 a missing account folder"
assert_eq "running" "$(bm_run_status run-20261210-r4aaaa)" "R4 the run keeps running without the folder"
bm_reset
bm_orca_accounts 10 true
bm_run run-20261210-r4aaaa running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_move || fail "R4 move exits 0 (sign-in needed)"
bm_assert_untouched "R4 an account that needs sign-in"
assert_eq "running" "$(bm_run_status run-20261210-r4aaaa)" "R4 the run keeps running when sign-in is needed"
bm_r4_fail() {
  bm_reset
  bm_run run-20261210-r4aaaa running deliver "$BM_SID"
  bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
  touch "$BM_T/bg.fail"
  bm_move || fail "R4 move exits 0 (--bg fails)"
  assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R4 --bg was tried once"
  assert_eq "0" "$(bm_hist bg_move)" "R4 a failed --bg is not a bg_move"
  rm -f "$BM_T/bg.fail"
  : >"$BM_CLAUDE_LOG"; : >"$BM_DRIVER_LOG"
}
bm_r4_fail
bm_move || fail "R4 retry exits 0 (original session still listed)"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R4 the retry starts a new session (original still listed)"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-r4aaaa" "R4 the retry resumes the same run (original still listed)"
assert_eq "1" "$(bm_hist bg_move)" "R4 one bg_move after the retry (original still listed)"
bm_r4_fail
bm_agents "$BM_A"
bm_move || fail "R4 retry exits 0 (original session gone)"
assert_eq "1" "$(bm_lines "$BM_CLAUDE_LOG" '	--bg ')" "R4 the retry starts a new session (original gone)"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-r4aaaa" "R4 the retry resumes the same run (original gone)"
assert_eq "1" "$(bm_hist bg_move)" "R4 one bg_move after the retry (original gone)"
bm_r4_fail
jq '.stopped.reason = "stopped by hand"' "$BM_RUNS/repo-key/run-20261210-r4aaaa/state.json" >"$BM_T/r4.json" && mv "$BM_T/r4.json" "$BM_RUNS/repo-key/run-20261210-r4aaaa/state.json"
bm_move || fail "R4 move exits 0 (stopped by hand)"
bm_assert_untouched "R4 a run stopped by hand after a failed move"
pass "R4 a missing folder or sign-in stops nothing and a failed --bg is retried"

# R5: cwd 대체 경로는 런이 그 세션에서 시작됐다는 근거(러너 프로세스의 조상에 세션 pid)가 있을 때만 쓴다.
# launched_by가 {human:true}인 런과 근거 없는 같은 cwd의 세션은 잇지 않고, 러너가 세션의 자식이면 잇는다.
bm_reset
bm_spawn_idle
bm_run run-20261210-r5aaaa running deliver human
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_REPO" "$BM_P_PID")"
bm_move || fail "R5 move exits 0 (human run)"
bm_assert_untouched "R5 a human run and an unrelated session in the same cwd"
bm_reset
bm_tree_new
bm_run run-20261210-r5aaaa running deliver human custom
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy background acme-feature-ab12 "$BM_REPO" "$BM_S_PID")"
bm_move || fail "R5 move exits 0 (human run with an ancestor)"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-r5aaaa" "R5 a human run whose runner descends from the session is linked"
assert_eq "1" "$(bm_hist bg_move)" "R5 one bg_move for the linked human run"
pass "R5 the cwd fallback needs evidence that the session started the run"

# R6: 죽은 런(repo 없음·드라이버 없음·.process 없음·죽은 pid·pid 재사용)은 옮기지 않고, 같은 런·같은 사유는 두 번 실행해도 이력과 progress.log에 한 줄씩만 남긴다.
bm_r6_dead() { # $1=설명 $2=러너 프로세스 종류 [$3=repo] [BM_DRIVER]
  bm_reset
  bm_run run-20261210-r6aaaa running deliver "$BM_SID" "$2" "${3:-}"
  bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
  bm_move || fail "R6 move exits 0 ($1)"
  BM_SWITCH=sw2 bm_move || fail "R6 second move exits 0 ($1)"
  bm_assert_untouched "R6 $1"
  assert_eq "0" "$(bm_hist bg_move)" "R6 no bg_move ($1)"
  assert_eq "1" "$(bm_hist bg_move_skip)" "R6 one bg_move_skip after two executions ($1)"
  assert_eq "run-20261210-r6aaaa" "$(jq -rs '[.[] | select(.kind == "bg_move_skip")][0].run' "$BM_HIST")" "R6 the skip names the run ($1)"
  assert_eq "2" "$(bm_lines "$BM_RUNS/repo-key/run-20261210-r6aaaa/progress.log")" "R6 progress.log grows by one line ($1)"
  assert_eq "running" "$(bm_run_status run-20261210-r6aaaa)" "R6 the dead run is left as it was ($1)"
}
bm_r6_dead "no repo folder" live "$BM_T/gone-repo"
BM_DRIVER="$BM_T/no-such-driver.sh"
bm_r6_dead "no driver file" live
BM_DRIVER=""
bm_r6_dead "no process" none
bm_r6_dead "dead pid" dead
bm_r6_dead "reused pid" reused
pass "R6 a dead run is not moved and its skip is recorded once"

bm_kill_all
kill "$BM_LIVE_PID" 2>/dev/null || true

finish_tests
