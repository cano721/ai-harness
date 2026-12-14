#!/usr/bin/env bash
# 회귀 테스트 — 계정 전환 때 다른 계정에 남은 `--bg` 위임 세션과 러너를 현재 계정으로 옮겨 이어 가기(#1055):
# scripts/board/account_bg_move.py(세션 모으기·런 잇기·대상 판정·stop → claude stop → claude --bg resume·이력·progress.log),
# 실행기(account_switch.py)의 옮기기 띄우기(HM_ACCOUNT_SWITCH_MOVE_BG), 보드 계정 전환 이력 라벨.
# 가짜 claude는 CLAUDE_CONFIG_DIR 폴더의 agents.json을 내고 받은 인자를 $BM_CLAUDE_LOG에, 가짜 러너는 $BM_DRIVER_LOG에 남긴다.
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
log="$BM_CLAUDE_LOG"; new_short="$BM_NEW_SHORT"
EOF
cat >>"$BM_BIN/claude" <<'EOF'
printf '%s\t%s\t%s\n' "${CLAUDE_CONFIG_DIR:-}" "$PWD" "$*" >>"$log"
case "$1" in
  agents) if [[ -f "${CLAUDE_CONFIG_DIR:-/nonexistent}/agents.json" ]]; then cat "$CLAUDE_CONFIG_DIR/agents.json"; else echo '[]'; fi ;;
  stop) [[ -f "${CLAUDE_CONFIG_DIR:-/nonexistent}/stop.fail" ]] && { echo "no such session" >&2; exit 1; }; echo "stopped" ;;
  --bg) echo "backgrounded · $new_short" ;;
  *) exit 1 ;;
esac
EOF
# 가짜 러너: 한 줄 `<cwd>\t<인자>`를 남기고 stop이면 그 런의 status를 stopped로 바꾼다.
cat >"$BM_BIN/driver.sh" <<EOF
#!/usr/bin/env bash
log="$BM_DRIVER_LOG"; runs="$BM_RUNS"
EOF
cat >>"$BM_BIN/driver.sh" <<'EOF'
printf '%s\t%s\n' "$PWD" "$*" >>"$log"
if [[ "$1" == stop ]]; then
  for f in "$runs"/*/"$3"/state.json; do
    [[ -f "$f" ]] || continue
    jq '.status = "stopped"' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  done
fi
EOF
chmod +x "$BM_BIN/claude" "$BM_BIN/driver.sh"

# 세션 항목: $1=sessionId $2=status [$3=kind(기본 background)] [$4=name] [$5=cwd]
bm_agent() {
  jq -cn --arg sid "$1" --arg st "$2" --arg k "${3:-background}" --arg n "${4:-acme-feature-ab12}" --arg cwd "${5:-$BM_REPO}" \
    '{sessionId:$sid, id:($sid[0:8]), kind:$k, status:$st, name:$n, cwd:$cwd, pid:(if $st == "failed" then null else 4321 end)}'
}
# 폴더의 agents.json: $1=폴더, 나머지=bm_agent 출력
bm_agents() { local home="$1"; shift; if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -s .; fi >"$home/agents.json"; }
# 런: $1=run id $2=status $3=node [$4=launched_by session id(빈 값이면 없음)]
bm_run() {
  mkdir -p "$BM_RUNS/repo-key/$1"
  jq -n --arg id "$1" --arg st "$2" --arg node "$3" --arg repo "$BM_REPO" --arg lb "${4:-}" \
    '{run_id:$id, workflow:"feature", repo:$repo, node:$node, status:$st,
      history:[{from:"brief", to:"approve"}, {from:"approve", to:"deliver"}]}
     + (if $lb == "" then {} else {launched_by:{runtime:"claude", session_id:$lb}} end)' >"$BM_RUNS/repo-key/$1/state.json"
  printf 'started\n' >"$BM_RUNS/repo-key/$1/progress.log"
}
bm_reset() {
  rm -rf "$BM_DATA/account-switch" "$BM_RUNS" "$BM_A/agents.json" "$BM_B/agents.json" "$BM_A/stop.fail"
  : >"$BM_CLAUDE_LOG"; : >"$BM_DRIVER_LOG"
}
# 옮기기를 직접 부른다: 현재 계정은 B, 대상 폴더는 A·B.
bm_move() {
  env PATH="$BM_BIN:$PATH" HARNESS_METRICS_DIR="$BM_DATA" HM_FEATURE_RUNS_DIR="$BM_RUNS" HM_ACCOUNT_BG_MOVE_DRIVER="$BM_BIN/driver.sh" \
    python3 "$ROOT/scripts/board/account_bg_move.py" --switch-id "${BM_SWITCH:-sw1}" --home "$BM_B" --from "$BM_A" --from "$BM_B"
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

# C3: failed 세션 + stale running 런 → stop 뒤 B로 이어 간다. claude stop이 실패해도 failed 세션이면 넘어간다.
bm_reset
bm_run run-20261210-bbbbbb running deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" failed)"
touch "$BM_A/stop.fail"
bm_move || fail "C3 move exits 0"
assert_contains "$(cat "$BM_DRIVER_LOG")" "stop --run run-20261210-bbbbbb" "C3 the stale runner is stopped"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-bbbbbb" "C3 the failed session's run resumes on B"
assert_eq "1" "$(bm_hist bg_move)" "C3 one bg_move history entry"
# 이미 stopped인 런은 stop을 부르지 않고 바로 이어 간다.
bm_reset
bm_run run-20261210-cccccc stopped deliver "$BM_SID"
bm_agents "$BM_A" "$(bm_agent "$BM_SID" failed)"
bm_move || fail "C3 move exits 0 for a stopped run"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C3 a stopped run is not stopped again"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-cccccc" "C3 the stopped run resumes on B"
pass "C3 a failed session's stale or stopped run moves to the current account"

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

# C8b: launched_by도 bg_moves도 없으면 cwd가 런 repo와 같고 옮길 런이 하나일 때만 잇는다 — 둘이면 옮기지 않는다.
bm_reset
bm_run run-20261210-iiiiii running deliver
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_move || fail "C8b move exits 0"
assert_contains "$(bm_bg_line)" "resume --run run-20261210-iiiiii" "C8b a single run in the same repo is linked by cwd"
bm_reset
bm_run run-20261210-iiiiii running deliver
bm_run run-20261210-jjjjjj running review
bm_agents "$BM_A" "$(bm_agent "$BM_SID" busy)"
bm_move || fail "C8b move exits 0 with two runs"
assert_eq "0" "$(bm_lines "$BM_DRIVER_LOG")" "C8b an ambiguous cwd moves nothing"
pass "C8b the cwd fallback links only an unambiguous run"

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
BM_ORCA_ACCOUNTS="$BM_T/orca-accounts.json"
BM_SPAWN="$BM_T/bgmove-spawn.log"
BM_CFG="$BM_DATA/account-switch.json"
cat >"$BM_BIN/orca" <<EOF
#!/usr/bin/env bash
accounts="$BM_ORCA_ACCOUNTS"
EOF
cat >>"$BM_BIN/orca" <<'EOF'
arg() { local want="$1"; shift; while [[ $# -gt 0 ]]; do [[ "$1" == "$want" ]] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
  "account list") cat "$accounts" ;;
  "account select")
    id="$(arg --account "$@")"
    jq --arg id "$id" '.result.claude.activeAccountId = $id' "$accounts" >"$accounts.tmp" && mv "$accounts.tmp" "$accounts"
    echo '{"ok":true,"result":{}}' ;;
  "terminal list") echo '{"ok":true,"result":{"terminals":[]}}' ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
chmod +x "$BM_BIN/orca"
# 계정 a(기본, 활성, A 폴더)·b(보조, B 폴더). $1 = a 사용량
bm_orca_accounts() {
  jq -n --argjson ua "$1" --arg ah "$BM_A" --arg bh "$BM_B" '
    def id($n): "0000000\($n)-0000-4000-8000-000000000001";
    {ok: true, result: {
      claude: {activeAccountId: id(1), accounts: [{id: id(1), email: "a@example.com", home: $ah}, {id: id(2), email: "b@example.com", home: $bh}]},
      rateLimits: {
        claude: {status: "ok", session: {usedPercent: $ua}, usageMetadata: {readingAccount: {accountId: id(1)}}},
        inactiveClaudeAccounts: [{accountId: id(2), rateLimits: {status: "ok", session: {usedPercent: 10}}}]}}}' >"$BM_ORCA_ACCOUNTS"
}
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

finish_tests
