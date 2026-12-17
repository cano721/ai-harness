#!/usr/bin/env bash
# 회귀 테스트 — 자동 harvest·자동 적용·무인 입력 경계 (자동 sync·병합·연쇄·감시자·가드는 automation-<주제>.sh)
# 실행: bash tests/run.sh automation
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# cleanup은 프로세스 목록을 볼 수 없어도 이 영역이 띄운 자식을 직접 종료해야 한다.
CLEANUP_BIN="$TEST_TMP/cleanup-bin"
CLEANUP_RESULT="$TEST_TMP/cleanup-result"
mkdir -p "$CLEANUP_BIN"
cat >"$CLEANUP_BIN/pkill" <<'EOF'
#!/usr/bin/env bash
exit 3
EOF
cat >"$TEST_TMP/cleanup-child.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
PATH="$1:$PATH"
result="$2"
# shellcheck source=tests/lib.sh
source "$3/tests/lib.sh"
bash -c 'while :; do sleep 1; done' "$TEST_TMP/cleanup-child" &
child_pid=$!
track_test_process "$child_pid"
# PGID도 직접 종료해야 한다. perl setpgrp은 macOS Bash 3.2에서도 독립 그룹을 만든다.
perl -e 'setpgrp(0, 0); exec @ARGV' bash -c 'while :; do sleep 1; done' "$TEST_TMP/cleanup-group" &
group_pid=$!
track_test_process "$group_pid" "$group_pid"
# 등록 API를 호출하지 않은 일반 영역 백그라운드 job의 셸과 손자 프로세스도 cleanup이 종료해야 한다.
bash -c 'bash -c "while :; do sleep 1; done" "$1/cleanup-grandchild" & echo $! >"$1/cleanup-grandchild.pid"; wait' _ "$TEST_TMP" &
unregistered_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$TEST_TMP/cleanup-grandchild.pid" ]] && break; sleep 0.1; done
unregistered_grandchild_pid="$(<"$TEST_TMP/cleanup-grandchild.pid")"
printf '%s|%s|%s|%s\n' "$child_pid" "$group_pid" "$unregistered_pid" "$unregistered_grandchild_pid" >"$result"
EOF
chmod +x "$CLEANUP_BIN/pkill" "$TEST_TMP/cleanup-child.sh"
set +e
TMPDIR="$TEST_TMP" "$TEST_TMP/cleanup-child.sh" "$CLEANUP_BIN" "$CLEANUP_RESULT" "$ROOT"
CLEANUP_CHILD_RC=$?
set -e
assert_eq "1" "$CLEANUP_CHILD_RC" "the isolated cleanup run reports its intentionally unfinished test"
CLEANUP_CHILD_RECORD="$(<"$CLEANUP_RESULT")"
IFS='|' read -r CLEANUP_CHILD_PID CLEANUP_GROUP_PGID CLEANUP_UNREGISTERED_PID CLEANUP_UNREGISTERED_GRANDCHILD_PID <<<"$CLEANUP_CHILD_RECORD"
sleep 0.1
CLEANUP_CHILD_ALIVE="$(kill -0 "$CLEANUP_CHILD_PID" 2>/dev/null && echo true || echo false)"
[[ "$CLEANUP_CHILD_ALIVE" != true ]] || kill -KILL "$CLEANUP_CHILD_PID" 2>/dev/null || true
assert_eq "false" "$CLEANUP_CHILD_ALIVE" "cleanup kills a started child when pkill cannot inspect processes"
cleanup_group_alive="$(kill -0 -- "-$CLEANUP_GROUP_PGID" 2>/dev/null && echo true || echo false)"
[[ "$cleanup_group_alive" != true ]] || kill -KILL -- "-$CLEANUP_GROUP_PGID" 2>/dev/null || true
assert_eq "false" "$cleanup_group_alive" "cleanup kills a tracked process group when pkill cannot inspect processes"
cleanup_unregistered_alive="$(kill -0 "$CLEANUP_UNREGISTERED_PID" 2>/dev/null && echo true || echo false)"
[[ "$cleanup_unregistered_alive" != true ]] || kill -KILL "$CLEANUP_UNREGISTERED_PID" 2>/dev/null || true
assert_eq "false" "$cleanup_unregistered_alive" "cleanup kills an unregistered background job when pkill cannot inspect processes"
cleanup_grandchild_alive="$(kill -0 "$CLEANUP_UNREGISTERED_GRANDCHILD_PID" 2>/dev/null && echo true || echo false)"
[[ "$cleanup_grandchild_alive" != true ]] || kill -KILL "$CLEANUP_UNREGISTERED_GRANDCHILD_PID" 2>/dev/null || true
assert_eq "false" "$cleanup_grandchild_alive" "cleanup kills a grandchild of an unregistered background job when pkill cannot inspect processes"
pass "cleanup kills background processes without pkill"

# ps 권한이 없으면 watchdog의 실프로세스 검사 묶음을 실행하지 않아야 한다.
WATCHDOG_PS_BIN="$TEST_TMP/watchdog-ps-bin"
WATCHDOG_PS_PROBE="$TEST_TMP/watchdog-ps-probe.sh"
mkdir -p "$WATCHDOG_PS_BIN"
cat >"$WATCHDOG_PS_BIN/ps" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$WATCHDOG_PS_BIN/ps"
# 실제 if/else 검사 묶음을 실패하는 ps와 함께 실행하고, 뒤의 sentinel도 도달하는지 확인한다.
{
  awk '/^if ! ps -A -o pid=,ppid=,pgid=,args=/{copy=1} copy {print} copy && /pass "background watchdog cleans the process group"/{getline; print; exit}' "$ROOT/tests/automation-watchdog.sh"
  printf '%s\n' 'printf "%s\\n" "watchdog-test-continued"'
} >"$WATCHDOG_PS_PROBE"
WATCHDOG_PS_OUTPUT="$(PATH="$WATCHDOG_PS_BIN:$PATH" bash "$WATCHDOG_PS_PROBE")"
assert_contains "$WATCHDOG_PS_OUTPUT" '# skip: background watchdog process tests need ps access' "watchdog skips the real process checks when ps fails"
assert_eq "0" "$(grep -c -F 'background watchdog cleans the process group' <<<"$WATCHDOG_PS_OUTPUT" || true)" "watchdog does not run the real process-check completion"
assert_contains "$WATCHDOG_PS_OUTPUT" 'watchdog-test-continued' "automation checks continue after watchdog process tests are skipped"
pass "background watchdog skips process checks without ps"

# 자동 harvest: opt-in, 재귀 차단, batch당 1회, 하네스 없는 곳 skip, 일일 상한, 결과 기록
AUTO_DATA="$TEST_TMP/auto-data"
AUTO_REPO="$TEST_TMP/auto-repo"
AUTO_PLAIN="$TEST_TMP/auto-plain"
make_repo "$AUTO_REPO"
make_repo "$AUTO_PLAIN"
mkdir -p "$AUTO_REPO/.ai-harness"
jq -n '{project_id:"auto-svc"}' >"$AUTO_REPO/.ai-harness/harness.json"
AUTO_STUB="$TEST_TMP/auto-stub.sh"
cat >"$AUTO_STUB" <<'STUB'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$1" "${HM_HARVEST_RUNNING:-}" "$(pwd -P)" >>"$AUTO_STUB_OUT"
case "${AUTO_STUB_MODE:-}" in
  improve)
    # mark-reviewed가 남기는 review-history 레코드 형태
    mkdir -p "$HARNESS_METRICS_DIR/harvest-queue/p-$1"
    jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{reviewed_at:$at,review:{outcome:"improved",artifact:"https://example.com/pr/1"}}' \
      >>"$HARNESS_METRICS_DIR/harvest-queue/p-$1/review-history.jsonl"
    ;;
  fail) exit 3 ;;
  cost) echo "Ignoring 19 permissions.allow entries: workspace not trusted" >&2; echo '{"type":"result","total_cost_usd":0.12}' ;;
  limit) echo '{"type":"result","is_error":true,"api_error_status":429,"api_error":"usage_limit_reached","total_cost_usd":0}'; exit 1 ;;
esac
STUB
chmod +x "$AUTO_STUB"
auto_status() { jq -cn --arg p "$1" --arg b "$2" --arg r "${3:-errors}" '{project:$p,batch_id:$b,has_analysis_batch:true,reasons:($r | split(","))}'; }
auto_trigger() { # $1=status $2=cwd, 추가 env는 호출자가 앞에 붙인다
  HARNESS_METRICS_DIR="$AUTO_DATA" HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_CMD="$AUTO_STUB" \
    AUTO_STUB_OUT="$TEST_TMP/auto-stub.out" \
    "$ROOT/scripts/harvest-auto.sh" trigger "$1" "$2" claude
}
auto_runs() { jq -sr "$1" "$AUTO_DATA/harvest-auto/runs.jsonl"; }

auto_trigger "$(auto_status auto-svc b1)" "$AUTO_REPO"
assert_not_file "$AUTO_DATA/harvest-auto/runs.jsonl"
HM_HARVEST_AUTO=1 HM_HARVEST_RUNNING=1 auto_trigger "$(auto_status auto-svc b1)" "$AUTO_REPO"
assert_not_file "$AUTO_DATA/harvest-auto/runs.jsonl"
HM_HARVEST_AUTO=1 auto_trigger '{"project":"auto-svc","has_analysis_batch":false}' "$AUTO_REPO"
assert_not_file "$AUTO_DATA/harvest-auto/runs.jsonl"

HM_HARVEST_AUTO=1 auto_trigger "$(auto_status plain b1)" "$AUTO_PLAIN"
HM_HARVEST_AUTO=1 auto_trigger "$(auto_status plain b1)" "$AUTO_PLAIN"
assert_eq 'no_harness_repo' "$(auto_runs '[.[] | select(.project=="plain") | .reason] | join(",")')" "no-harness batch skipped once"
# 건너뜀 기록의 cwd(#775): 보드가 사라진 폴더의 기록을 거를 수 있게 no_harness_repo는 그 경로를 싣는다.
assert_eq "$AUTO_PLAIN" "$(auto_runs '[.[] | select(.reason == "no_harness_repo")] | last | .cwd')" "a no_harness_repo skip records the cwd it looked at"

HM_HARVEST_AUTO=1 auto_trigger "$(auto_status auto-svc b0 sessions)" "$AUTO_REPO"
assert_eq "sessions_only" "$(auto_runs 'last | .reason')" "sessions-only batch is left to the notice"
assert_eq "$AUTO_REPO" "$(auto_runs 'last | .cwd')" "a sessions_only skip records the cwd it looked at"
assert_not_file "$TEST_TMP/auto-stub.out"

HM_HARVEST_AUTO=1 auto_trigger "$(auto_status auto-svc b1 sessions,errors)" "$AUTO_REPO"
HM_HARVEST_AUTO=1 auto_trigger "$(auto_status auto-svc b1 sessions,errors)" "$AUTO_REPO"
assert_eq "1" "$(wc -l <"$TEST_TMP/auto-stub.out" | tr -d ' ')" "same batch runs once"
AUTO_RUN_LINE="$(sed -n 1p "$TEST_TMP/auto-stub.out")"
assert_eq "auto-svc|1" "${AUTO_RUN_LINE%|*}" "worker gets project and recursion guard"
AUTO_WORK_DIR="${AUTO_RUN_LINE##*|}"
assert_contains "$AUTO_WORK_DIR" "/auto-worktrees/p-auto-svc-" "agent runs in a dedicated worktree, not the user checkout"
[[ "$AUTO_WORK_DIR" != "$AUTO_DATA"/* ]] || fail "the work tree must be outside the data directory the agent may not write: $AUTO_WORK_DIR"
[[ ! -d "$AUTO_WORK_DIR" ]] || fail "work tree is removed after the run: $AUTO_WORK_DIR"
assert_eq "1" "$(git -C "$AUTO_REPO" worktree list | wc -l | tr -d ' ')" "no leftover worktree registration"
assert_eq "left_for_user" "$(auto_runs '[.[] | select(.event=="finished")] | last | .result')" "unreviewed run is left for user"
assert_eq "12" "$(auto_runs '[.[] | select(.event=="started")] | last | .batch | length')" "run log keeps a short batch key"

HM_HARVEST_AUTO=1 AUTO_STUB_MODE=improve auto_trigger "$(auto_status auto-svc b2)" "$AUTO_REPO"
assert_eq 'improved|https://example.com/pr/1' "$(auto_runs '[.[] | select(.event=="finished")] | last | "\(.result)|\(.artifact)"')" "review outcome recorded"
assert_eq "success" "$(jq -r '.components.harvest_auto.last_result' "$AUTO_DATA/health.json")" "auto health success"

HM_HARVEST_AUTO=1 auto_trigger "$(auto_status auto-svc b3)" "$AUTO_REPO"
assert_eq "daily_max" "$(auto_runs 'last | .reason')" "daily cap skips without consuming batch"
assert_eq "b2" "$(jq -r '.batch_id' "$AUTO_DATA/harvest-queue/p-auto-svc/auto-attempted-batch")" "capped batch stays retryable"

HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=5 AUTO_STUB_MODE=fail auto_trigger "$(auto_status auto-svc b3)" "$AUTO_REPO"
assert_eq "failed|3" "$(auto_runs '[.[] | select(.event=="finished")] | last | "\(.result)|\(.exit_code)"')" "failed run recorded"
assert_eq "exit_3" "$(jq -r '.components.harvest_auto.last_error' "$AUTO_DATA/health.json")" "auto health failure"
assert_file "$(auto_runs '[.[] | select(.event=="finished")] | last | .log')"
# 실제 claude 실행 인자: 허용 목록의 스크립트 경로와 로드되는 플러그인이 같은 설치본이어야 한다.
# shellcheck disable=SC2016  # 스크립트 원문의 literal 변수 참조를 검사
AUTO_ARGS="$(sed -n '/AGENT_CMD=(claude/,/--output-format stream-json --verbose)/p' "$ROOT/scripts/harvest-auto.sh")"
# shellcheck disable=SC2016
assert_contains "$AUTO_ARGS" '--plugin-dir "$plugin_root"' "agent loads the same plugin copy it is allowed to run"
# shellcheck disable=SC2016
assert_contains "$AUTO_ARGS" '"Bash($scripts_dir/*)"' "agent may run that copy's scripts through the stable link"
# shellcheck disable=SC2016
assert_contains "$AUTO_ARGS" '--scripts $scripts_dir' "agent is told the stable scripts path it is allowed to run"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" 'plugin_root="$(hm_claude_plugin_root "$ROOT")"' "claude worker uses the installed copy claude would load"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" '--add-dir "$plugin_root"' "agent can read the plugin copy outside the work tree"
# --plugin-dir과 같은 이름의 설치본이 있으면 claude는 버전이 높은 쪽을 로드한다(#366).
# 가장 높은 설치본을 고르고, 없거나 스크립트가 없는 경로는 건너뛰고, 못 찾으면 기본값.
PR_CFG="$TEST_TMP/plugin-root-cfg"
mkdir -p "$PR_CFG/plugins" "$TEST_TMP/pr-0.77.0/scripts" "$TEST_TMP/pr-0.68.0/scripts" "$TEST_TMP/pr-0.80.0"
jq -n --arg a "$TEST_TMP/pr-0.77.0" --arg b "$TEST_TMP/pr-0.68.0" --arg c "$TEST_TMP/pr-0.80.0" --arg d "$TEST_TMP/pr-missing" '{version: 2, plugins: {
  "ai-harness@ai-harness": [{scope: "user", installPath: $a, version: "0.77.0"}, {scope: "project", installPath: $b, version: "0.68.0"}, {scope: "user", installPath: $c, version: "0.80.0"}],
  "ai-harness@other": [{scope: "user", installPath: $d, version: "0.99.0"}],
  "other@ai-harness": [{scope: "user", installPath: $b, version: "1.0.0"}]}}' >"$PR_CFG/plugins/installed_plugins.json"
assert_eq "$TEST_TMP/pr-0.77.0" "$(CLAUDE_CONFIG_DIR="$PR_CFG" hm_claude_plugin_root /fallback)" "highest installed copy with scripts is chosen"
printf '{}' >"$PR_CFG/plugins/installed_plugins.json"
assert_eq "/fallback" "$(CLAUDE_CONFIG_DIR="$PR_CFG" hm_claude_plugin_root /fallback)" "no installed copy falls back"
assert_eq "/fallback" "$(CLAUDE_CONFIG_DIR="$TEST_TMP/no-such-cfg" hm_claude_plugin_root /fallback)" "missing plugin state falls back"
# 허용 규칙은 경로 문자열 앞부분 일치라, 설치 경로가 버전·프로필로 바뀌거나 공백이 있으면(에이전트가 따옴표로 감싼다)
# 일치하지 않는다(#400). 데이터 디렉토리 아래 공백 없는 고정 링크 하나로 규칙과 호출 경로를 통일한다.
SP_DATA="$TEST_TMP/stable-link-data"
mkdir -p "$TEST_TMP/Application Support/pr-0.80.0/scripts" "$TEST_TMP/pr-0.81.0/scripts"
SP_LINK="$(HM_DATA_DIR="$SP_DATA" hm_auto_plugin_link "$TEST_TMP/Application Support/pr-0.80.0")"
assert_eq "$SP_DATA/run/plugin" "$SP_LINK" "stable plugin link lives under the data directory"
assert_eq "$TEST_TMP/Application Support/pr-0.80.0" "$(readlink "$SP_LINK")" "stable link points at the copy claude loads"
[[ -d "$SP_LINK/scripts" ]] || fail "stable link resolves to the scripts directory"
SP_LINK="$(HM_DATA_DIR="$SP_DATA" hm_auto_plugin_link "$TEST_TMP/pr-0.81.0")"
assert_eq "$TEST_TMP/pr-0.81.0" "$(readlink "$SP_LINK")" "stable link follows a plugin update between runs"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" 'scripts_dir="$(hm_auto_plugin_link "$plugin_root")/scripts"' "harvest worker allows scripts through the stable link"
# autofix는 headless 실행이 없어(#1197) --scripts를 받지 않는다. 러너 guard는 같은 고정 링크로 PR 도구를 허용한다.
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/autofix-guard.sh")" 'scripts_dir="$(hm_auto_plugin_link "$plugin_root")/scripts"' "the autofix guard allows scripts through the stable link"
for SP_SKILL in harvest harness-init; do
  # shellcheck disable=SC2016  # 백틱을 문자 그대로 찾는다
  assert_contains "$(<"$ROOT/skills/$SP_SKILL/SKILL.md")" '`--scripts <dir>`' "$SP_SKILL skill uses the scripts path the unattended worker passes"
done
pass "unattended runs call plugin scripts through a stable space-free link"
# shellcheck disable=SC2016
assert_contains "$AUTO_ARGS" '"${read_dirs[@]}"' "agent can read events and transcripts outside the work tree"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" '--add-dir "$HM_DATA_DIR" --add-dir "$HM_CLAUDE_PROJECTS_DIR"' "data and transcript dirs are added"
# 에이전트 선택: 세션 도구가 아니라 실행 능력으로. 설정이 우선, 기본은 claude가 있으면 claude.
AGENT_BIN="$TEST_TMP/agent-bin"
mkdir -p "$AGENT_BIN"
printf '#!/bin/sh\n' >"$AGENT_BIN/claude"; chmod +x "$AGENT_BIN/claude"
resolve_agent_with() { # $1=PATH $2=설정
  PATH="$1" HM_HARVEST_AUTO_AGENT="$2" HARNESS_METRICS_DIR="$TEST_TMP/agent-data" "$ROOT/scripts/harvest-auto.sh" agent
}
SYS_PATH="$(dirname "$(command -v jq)"):/usr/bin:/bin"
assert_eq "claude" "$(resolve_agent_with "$AGENT_BIN:$SYS_PATH" auto)" "claude is preferred when installed"
assert_eq "codex" "$(resolve_agent_with "$SYS_PATH" auto)" "codex is the fallback without claude"
assert_eq "codex" "$(resolve_agent_with "$AGENT_BIN:$SYS_PATH" codex)" "explicit agent setting wins"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" 'agent="$(resolve_agent)"' "trigger ignores the session tool when picking the agent"
# shellcheck disable=SC2016
assert_contains "$(sed -n '/    codex)$/,/;;/p' "$ROOT/scripts/harvest-auto.sh")" '--approve-for-me' "codex runs with a current sandbox flag"
HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=9 HM_HARVEST_AUTO_AGENT=claude AUTO_STUB_MODE=cost \
  auto_trigger "$(auto_status auto-svc b-cost)" "$AUTO_REPO"
assert_eq "0.12" "$(auto_runs '[.[] | select(.event=="finished")] | last | .cost_usd')" "cost is read past stderr notices"
# 진행 기록(#296): 시간 제한으로 끊겨도 어디까지 갔는지 보이려면 claude 실행이 stream-json이어야 하고, 출력은 필터를 거쳐 로그에 남는다.
HARVEST_AUTO_SRC="$(<"$ROOT/scripts/harvest-auto.sh")"
assert_file "$ROOT/scripts/agent-progress.jq"
assert_eq "0" "$(grep -c -e '--output-format json)' "$ROOT/scripts/harvest-auto.sh" || true)" "no claude run keeps the single-result json output format"
[[ "$(grep -c -e '--output-format stream-json --verbose)' "$ROOT/scripts/harvest-auto.sh" || true)" -ge 2 ]] \
  || fail "project/sync and global claude runs use stream-json with --verbose"
assert_contains "$HARVEST_AUTO_SRC" "agent-progress.jq" "the agent output goes through the progress filter before it reaches the log"
pass "harvest-auto claude runs stream their progress through the filter"

# 필터 단위: 도구 호출은 progress 줄, result는 그대로, JSON이 아닌 줄은 stderr 줄. 파일 내용·모델 문장·명령 인자·본문은 디스크에 남기지 않는다.
AGENT_STREAM_FIX="$ROOT/tests/fixtures/agent-stream/sample.ndjson"
AGENT_STREAM_OUT="$(jq -R -c -f "$ROOT/scripts/agent-progress.jq" "$AGENT_STREAM_FIX")"
assert_eq "progress,result,stderr" "$(jq -sr '[.[].type] | unique | join(",")' <<<"$AGENT_STREAM_OUT")" "the filter emits only progress, result and stderr lines"
assert_eq "Read,Bash,Bash,Write,Edit,Grep,Agent,Read" "$(jq -sr '[.[] | select(.type == "progress") | .tool] | join(",")' <<<"$AGENT_STREAM_OUT")" "one progress line per tool call, in order"
assert_eq "true" "$(jq -sr '[.[] | select(.type == "progress") | .at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}")] | all' <<<"$AGENT_STREAM_OUT")" "progress lines carry an ISO time"
AGENT_STREAM_TARGETS="$(jq -sr '[.[] | select(.type == "progress") | .target] | @json' <<<"$AGENT_STREAM_OUT")"
assert_eq "예시 서버 상태 확인" "$(jq -r '.[1]' <<<"$AGENT_STREAM_TARGETS")" "a Bash call shows its description"
assert_eq "gh" "$(jq -r '.[2]' <<<"$AGENT_STREAM_TARGETS")" "a Bash call without a description shows only the command name"
assert_eq "true" "$(jq -r '(.[0] | endswith("config/app.yml")) and (.[3] | endswith("notes.md")) and (.[4] | endswith("src/cart.py"))' <<<"$AGENT_STREAM_TARGETS")" "file tools show the file path"
AGENT_STREAM_PAT="$(jq -R -r 'fromjson? | select(.message.content[0].name? == "Grep") | .message.content[0].input.pattern' "$AGENT_STREAM_FIX")"
assert_contains "$(jq -r '.[5]' <<<"$AGENT_STREAM_TARGETS")" "${AGENT_STREAM_PAT:0:60}" "a Grep call shows the start of its pattern"
[[ "$(jq -r '.[5]' <<<"$AGENT_STREAM_TARGETS")" != *"${AGENT_STREAM_PAT:0:61}"* ]] || fail "a Grep pattern is cut at 60 characters"
assert_eq "true" "$(jq -r 'all(.[]; length <= 160)' <<<"$AGENT_STREAM_TARGETS")" "targets are cut at 160 characters"
assert_eq "$(jq -R -c 'fromjson? | select(.type == "result")' "$AGENT_STREAM_FIX")" "$(jq -c 'select(.type == "result")' <<<"$AGENT_STREAM_OUT")" "the result event passes through unchanged"
assert_eq "3" "$(jq -s '[.[] | select(.type == "stderr")] | length' <<<"$AGENT_STREAM_OUT")" "each non-JSON line becomes a stderr line"
assert_eq "Ignoring 19 permissions.allow entries: workspace not trusted" "$(jq -sr '[.[] | select(.type == "stderr")] | .[0].text' <<<"$AGENT_STREAM_OUT")" "a stderr notice keeps its text"
assert_eq "true" "$(jq -sr '[.[] | select(.type == "stderr") | .text | length] | all(. <= 300)' <<<"$AGENT_STREAM_OUT")" "stderr text is cut at 300 characters"
for AGENT_STREAM_SECRET in MODEL_SENTENCE_ONE MODEL_SENTENCE_TWO FILE_CONTENT_SECRET FAKE_KEY_0000 FAKE_TOKEN_123 FAKE_TITLE_ARG FAKE_BODY_ARG \
  WRITE_BODY_SECRET EDIT_OLD_SECRET EDIT_NEW_SECRET AGENT_PROMPT_SECRET STDERR_TAIL_MARK; do
  case "$AGENT_STREAM_OUT" in *"$AGENT_STREAM_SECRET"*) fail "the filter drops $AGENT_STREAM_SECRET (file contents, model sentences, command arguments, bodies, prompts)" ;; esac
done
# 이상한 도구 입력(문자열이 아닌 command)이 있어도 원문 줄을 stderr 줄로 흘리지 않는다(jq 1.6 try/catch가 뒤쪽 오류까지 잡는 문제).
AGENT_STREAM_ODD='{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"a.txt","content":"ODD_WRITE_SECRET"}},{"type":"tool_use","name":"Bash","input":{"command":["ODD_ARG_SECRET"]}}]}}'
AGENT_STREAM_ODD_OUT="$(jq -R -c -f "$ROOT/scripts/agent-progress.jq" <<<"$AGENT_STREAM_ODD" 2>/dev/null || true)"
case "$AGENT_STREAM_ODD_OUT" in *ODD_WRITE_SECRET*|*ODD_ARG_SECRET*|*'"type":"stderr"'*) fail "an odd tool input does not leak the raw event as a stderr line" ;; esac
assert_eq "Write" "$(jq -sr '[.[] | select(.type == "progress") | .tool] | first // empty' <<<"$AGENT_STREAM_ODD_OUT")" "an odd tool input still leaves the progress lines before it"
pass "agent-progress.jq keeps tool calls and the result, and drops contents, sentences and arguments"

# 가짜 claude로 무인 실행을 한 번 돌린다: 로그에 progress·result 줄이 남고 비용 파싱이 그대로이며, 끊겨도 종료 코드가 남고, 빈 로그는 지운다.
AUTO_FAKE="$TEST_TMP/auto-fake-claude"
AUTO_FAKE_DATA="$AUTO_FAKE/data"
mkdir -p "$AUTO_FAKE/bin"
cat >"$AUTO_FAKE/bin/claude" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_CLAUDE_ARGS"
case "${FAKE_CLAUDE_MODE:-stream}" in
  silent) exit 0 ;;
  fail) echo "stderr notice from the agent" >&2; head -n 6 "$FAKE_CLAUDE_STREAM"; exit 3 ;;
  *) echo "stderr notice from the agent" >&2; cat "$FAKE_CLAUDE_STREAM" ;;
esac
FAKE
chmod +x "$AUTO_FAKE/bin/claude"
auto_fake_run() { # $1=batch $2=mode
  PATH="$AUTO_FAKE/bin:$PATH" HARNESS_METRICS_DIR="$AUTO_FAKE_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 \
    HM_HARVEST_AUTO_AGENT=claude HM_HARVEST_AUTO_DAILY_MAX=9 FAKE_CLAUDE_MODE="$2" FAKE_CLAUDE_ARGS="$AUTO_FAKE/args.log" \
    FAKE_CLAUDE_STREAM="$AGENT_STREAM_FIX" "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status auto-svc "$1")" "$AUTO_REPO" claude
}
auto_fake_finished() { jq -sr "[.[] | select(.event==\"finished\")] | last | $1" "$AUTO_FAKE_DATA/harvest-auto/runs.jsonl"; }
auto_fake_run b-stream stream
AUTO_FAKE_LOG="$(auto_fake_finished '.log')"
assert_file "$AUTO_FAKE_LOG"
assert_contains "$(<"$AUTO_FAKE/args.log")" "--output-format stream-json" "the agent is asked for a stream"
assert_contains "$(<"$AUTO_FAKE/args.log")" "--verbose" "stream-json needs --verbose"
assert_eq "8" "$(jq -R -c 'fromjson? | select(.type == "progress")' "$AUTO_FAKE_LOG" | wc -l | tr -d ' ')" "the log keeps one progress line per tool call"
assert_eq "1" "$(jq -R -c 'fromjson? | select(.type == "result")' "$AUTO_FAKE_LOG" | wc -l | tr -d ' ')" "the log keeps the result line"
assert_contains "$(<"$AUTO_FAKE_LOG")" '"text":"stderr notice from the agent"' "a stderr notice is kept as a stderr line"
case "$(<"$AUTO_FAKE_LOG")" in *FILE_CONTENT_SECRET*|*MODEL_SENTENCE*|*FAKE_TOKEN*) fail "the run log carries no file contents, model sentences or command arguments" ;; esac
assert_eq "0.34" "$(auto_fake_finished '.cost_usd')" "the cost is still read from the result line"
assert_eq "0" "$(auto_fake_finished '.exit_code')" "a streamed run ends with the agent's exit code"
pass "harvest-auto run with a streaming agent leaves progress and result lines and keeps the cost"

# 끊긴 실행: 에이전트가 비정상 종료해도(pipefail) 종료 코드가 남고, 그때까지의 진행 줄은 로그에 있다.
auto_fake_run b-fail fail
assert_eq "failed|3" "$(auto_fake_finished '"\(.result)|\(.exit_code)"')" "the agent's exit code survives the progress filter"
assert_contains "$(<"$(auto_fake_finished '.log')")" '"type":"progress"' "progress made before the agent died is in the log"
pass "harvest-auto keeps the agent exit code and the progress so far when the agent dies"

# 아무것도 못 남긴 실행의 0바이트 로그는 지운다(보드가 빈 로그 서랍을 열지 않게).
auto_fake_run b-silent silent
assert_not_file "$(auto_fake_finished '.log')"
pass "harvest-auto removes an empty log after the run"

# 실행당 예산(#916): 기본 5를 넘기고, 'unlimited'면 --max-budget-usd를 넘기지 않는다(sync도 같은 값). 틀린 값은 기본 5.
: >"$AUTO_FAKE/args.log"
HM_HARVEST_AUTO_BUDGET_USD=unlimited auto_fake_run b-budget-unl stream
case "$(tail -n 1 "$AUTO_FAKE/args.log")" in *--max-budget-usd*) fail "an unlimited harvest budget passes no --max-budget-usd" ;; "") fail "the harvest agent ran" ;; esac
HM_HARVEST_AUTO_BUDGET_USD=bogus auto_fake_run b-budget-bad stream
assert_contains "$(tail -n 1 "$AUTO_FAKE/args.log")" "--max-budget-usd 5" "an invalid harvest budget falls back to the default 5"
HM_HARVEST_AUTO_BUDGET_USD=2.5 auto_fake_run b-budget-num stream
assert_contains "$(tail -n 1 "$AUTO_FAKE/args.log")" "--max-budget-usd 2.5" "a numeric harvest budget caps the run"
pass "harvest-auto budget accepts unlimited"

# 사용자·테스트 실행기(HM_HARVEST_AUTO_CMD)는 필터를 거치지 않는다: 출력이 그대로 로그에 남는다.
AUTO_RAW_LOG="$(auto_runs '[.[] | select(.event=="finished")] | last | .log')"  # 바로 앞 b-cost 실행
assert_contains "$(<"$AUTO_RAW_LOG")" "Ignoring 19 permissions.allow entries: workspace not trusted" "a custom runner's output is logged as is"
case "$(<"$AUTO_RAW_LOG")" in *'"type":"stderr"'*) fail "a custom runner's output does not go through the progress filter" ;; esac
pass "harvest-auto custom runner bypasses the progress filter"

# 기준 브랜치: origin/HEAD(master)에는 하네스가 없고 develop에만 있으면 develop에서 작업한다.
BASE_ORIGIN="$TEST_TMP/base-origin.git"
BASE_REPO="$TEST_TMP/base-repo"
git init -q --bare "$BASE_ORIGIN"
make_repo "$BASE_REPO" "$BASE_ORIGIN"
git -C "$BASE_REPO" branch -M master
git -C "$BASE_REPO" push -q origin master
git -C "$BASE_REPO" checkout -q -b develop
mkdir -p "$BASE_REPO/.ai-harness"
jq -n '{project_id:"base-svc"}' >"$BASE_REPO/.ai-harness/harness.json"
git -C "$BASE_REPO" add .ai-harness && git -C "$BASE_REPO" commit -q -m harness
git -C "$BASE_REPO" push -q origin develop
git -C "$BASE_REPO" remote set-head origin master
# 로컬 경로 origin은 임시 clone으로 보고 건너뛴다(#1191). 설정 주소는 원격 형태로 두고 fetch만 로컬 bare로 보낸다.
git -C "$BASE_REPO" config "url.$BASE_ORIGIN.insteadOf" "https://example.com/acme/base-svc.git"
git -C "$BASE_REPO" remote set-url origin "https://example.com/acme/base-svc.git"
BASE_STUB="$TEST_TMP/base-stub.sh"
printf '#!/bin/bash\n[[ -f .ai-harness/harness.json ]] && echo has-harness >>"%s" || echo no-harness >>"%s"\n' \
  "$TEST_TMP/base-stub.out" "$TEST_TMP/base-stub.out" >"$BASE_STUB"
chmod +x "$BASE_STUB"
HARNESS_METRICS_DIR="$TEST_TMP/base-data" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_CMD="$BASE_STUB" \
  "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status base-svc b1)" "$BASE_REPO"
assert_eq "has-harness" "$(cat "$TEST_TMP/base-stub.out")" "work tree starts from the branch that carries the harness"
# shellcheck disable=SC2016
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" '--auto --base $base' "agent is told the PR base"
HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=9 HM_HARVEST_AUTO_AGENT=claude AUTO_STUB_MODE=limit \
  auto_trigger "$(auto_status auto-svc b-limit)" "$AUTO_REPO"
assert_eq "failed|usage_limit" "$(auto_runs '[.[] | select(.event=="finished")] | last | "\(.result)|\(.reason)"')" "usage limit is recorded as the failure reason"
assert_eq "failed|0" "$(jq -r '"\(.result)|\(.fails)"' "$AUTO_DATA/harvest-queue/p-auto-svc/auto-attempted-batch")" "usage limit keeps the batch retryable without counting a failure"
assert_eq "usage_limit" "$(jq -r '.components.harvest_auto.last_error' "$AUTO_DATA/health.json")" "health names the usage limit"
# 결정적으로 실패하는 batch는 MAX_FAILS(기본 3)번 뒤 포기해 다른 프로젝트의 차례를 막지 않는다.
for _ in 1 2 3 4; do
  HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=99 HM_HARVEST_AUTO_AGENT=claude AUTO_STUB_MODE=fail \
    auto_trigger "$(auto_status auto-svc b-broken)" "$AUTO_REPO"
done
# shellcheck disable=SC2016
assert_eq "3" "$(auto_runs '(map(select(.event=="started")) | last | .batch) as $b | [.[] | select(.event=="finished" and .batch==$b)] | length')" "a failing batch runs at most three times"
assert_eq "gave_up" "$(auto_runs 'last | .reason')" "then it is given up"
assert_eq "gave_up" "$(jq -r '.result' "$AUTO_DATA/harvest-queue/p-auto-svc/auto-attempted-batch")" "and stays given up"
# 로그인 만료(#315): 이전 버전이 인증 실패를 세어 포기한 batch는 로그로 판정해 다시 시도한다.
printf '%s\n' '{"type":"result","is_error":true,"terminal_reason":"api_error","result":"Failed to authenticate. Run claude auth login"}' >"$TEST_TMP/auto-legacy-auth.log"
jq -cn '{batch_id:"b-legacy",at:"2026-01-01T00:00:00Z",result:"gave_up",fails:3}' >"$AUTO_DATA/harvest-queue/p-auto-svc/auto-attempted-batch"
for _ in 1 2 3; do
  jq -cn --arg b "$(printf '%s' b-legacy | { shasum 2>/dev/null || sha1sum; } | cut -c1-12)" --arg l "$TEST_TMP/auto-legacy-auth.log" \
    '{at:"2026-01-01T00:00:00Z",event:"finished",project:"auto-svc",batch:$b,scope:"project",result:"failed",exit_code:1,reason:"agent_error",log:$l}' \
    >>"$AUTO_DATA/harvest-auto/runs.jsonl"
done
AUTO_LEGACY_KEY="$(printf '%s' b-legacy | { shasum 2>/dev/null || sha1sum; } | cut -c1-12)"
HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=99 HM_HARVEST_AUTO_AGENT=claude auto_trigger "$(auto_status auto-svc b-legacy)" "$AUTO_REPO"
assert_eq "1|true" "$(jq -sr --arg b "$AUTO_LEGACY_KEY" '[.[] | select(.event=="started" and .batch==$b)] | length' "$AUTO_DATA/harvest-auto/runs.jsonl")|$(jq -r '.auth_checked' "$AUTO_DATA/harvest-queue/p-auto-svc/auto-attempted-batch")" "a batch given up only for expired logins runs again"
# 분류는 API 오류로 끝난 결과 줄만 문구로 본다 — 작업 실패 보고에 같은 문구가 섞여도 로그인 만료가 아니다.
af_reason() { printf '%s\n' "$1" | jq -Rrn -L "$ROOT/scripts" 'include "fail-reason"; log_fail_reason'; }
assert_eq "auth_expired" "$(af_reason '{"type":"result","is_error":true,"api_error_status":401,"result":"x"}')" "a 401 is an expired login"
assert_eq "auth_expired" "$(af_reason '{"type":"result","is_error":true,"terminal_reason":"api_error","result":"OAuth session expired and could not be refreshed"}')" "an expired OAuth session without the authenticate prefix is an expired login"
assert_eq "auth_expired" "$(af_reason '{"type":"result","is_error":true,"terminal_reason":"api_error","result":"OAuth token has expired"}')" "an expired OAuth token is still an expired login"
assert_eq "agent_error" "$(af_reason '{"type":"result","is_error":true,"terminal_reason":"max_turns","result":"setup-token 문서를 고치다 실패"}')" "a work failure mentioning setup-token is not an expired login"
assert_eq "" "$(af_reason '{"type":"result","is_error":false,"result":"claude auth login 안내를 추가함"}')" "a successful run is not a failure"
pass "a harvest batch given up for expired logins is retried and the classifier ignores work reports"

pass "opt-in background harvest trigger"

# 자동 harvest가 띄운 headless 세션은 프로젝트 신호로 집계하지 않는다.
INTERNAL_DATA="$TEST_TMP/internal-data"
INTERNAL_TRANSCRIPT="$TEST_TMP/internal/cccccccc-1111-2222-3333-dddddddddddd.jsonl"
mkdir -p "${INTERNAL_TRANSCRIPT%/*}"
INTERNAL_FIRST=0
while IFS= read -r line; do
  if (( INTERNAL_FIRST == 0 )) && jq -e 'select(.type=="user" and (.message.content|type)=="string")' <<<"$line" >/dev/null 2>&1; then
    jq -c '.message.content = "<command-name>/ai-harness:harvest</command-name>\n<command-args>service --auto</command-args>"' <<<"$line"
    INTERNAL_FIRST=1
  else
    printf '%s\n' "$line"
  fi
done <"$CLAUDE_FIXTURE" >"$INTERNAL_TRANSCRIPT"
INTERNAL_EVENT="$INTERNAL_DATA/events/claude-cccccccc-1111-2222-3333-dddddddddddd.jsonl"
HARNESS_METRICS_DIR="$INTERNAL_DATA" "$ROOT/scripts/extract-claude.sh" "$INTERNAL_TRANSCRIPT" "other"
assert_eq "true" "$(jq -r 'select(.kind=="session") | .internal' "$INTERNAL_EVENT")" "auto harvest session is marked internal"
HARNESS_METRICS_DIR="$INTERNAL_DATA" "$ROOT/scripts/extract-claude.sh" "$CLAUDE_FIXTURE" "user_exit"
assert_eq "false" "$(jq -r 'select(.kind=="session") | .internal' "$INTERNAL_DATA/events/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl")" "normal session is not internal"
INTERNAL_MARKER="claude-cccccccc-1111-2222-3333-dddddddddddd.json"
mkdir -p "$INTERNAL_DATA/harvest-queue/p-service/sessions"
jq -cn '{project:"service",src:"claude",sid:"cccccccc-1111-2222-3333-dddddddddddd"}' \
  >"$INTERNAL_DATA/harvest-queue/p-service/sessions/$INTERNAL_MARKER"
HARNESS_METRICS_DIR="$INTERNAL_DATA" "$ROOT/scripts/harvest-queue.sh" record "$INTERNAL_EVENT" >/dev/null
assert_not_file "$INTERNAL_DATA/harvest-queue/p-service/sessions/$INTERNAL_MARKER"
pass "internal auto-harvest sessions stay out of the queue"

# open-pr.sh: 원격을 보고 GitHub/Bitbucket draft PR 요청을 만든다.
PR_REPO="$TEST_TMP/pr-repo"
make_repo "$PR_REPO" "git@bitbucket.org:acme/acme-agent.git"
git -C "$PR_REPO" checkout -q -b feature/NJ-1-harvest
printf 'body\n' >"$TEST_TMP/pr-body.md"
PR_BB="$(cd "$PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --title t --body-file "$TEST_TMP/pr-body.md" --base develop)"
assert_eq "bitbucket|acme/acme-agent|true|feature/NJ-1-harvest|develop|body" \
  "$(jq -r '[.provider,.slug,.draft,.source.branch.name,.destination.branch.name,(.description|rtrimstr("\n"))] | map(tostring) | join("|")' <<<"$PR_BB")" "Bitbucket draft PR request"
git -C "$PR_REPO" remote set-url origin https://github.com/acme/woorinal.git
PR_GH="$(cd "$PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --title t --body-file "$TEST_TMP/pr-body.md" --base main)"
assert_eq "github|acme/woorinal|true" "$(jq -r '[.provider,.slug,.draft] | map(tostring) | join("|")' <<<"$PR_GH")" "GitHub draft PR request"
git -C "$PR_REPO" remote set-url origin git@gitlab.com:acme/x.git
if (cd "$PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --title t --body-file "$TEST_TMP/pr-body.md" 2>/dev/null); then
  fail "unsupported host must fail"
fi
git -C "$PR_REPO" remote set-url origin git@bitbucket.org:acme/acme-agent.git
PR_NOAUTH_RC=0
(cd "$PR_REPO" && ATLASSIAN_USER="" BITBUCKET_API_TOKEN="" HARNESS_CLAUDE_SETTINGS="$TEST_TMP/no-settings.json" "$ROOT/scripts/open-pr.sh" --title t --body-file "$TEST_TMP/pr-body.md" >/dev/null 2>&1) || PR_NOAUTH_RC=$?
assert_eq "4" "$PR_NOAUTH_RC" "Bitbucket without credentials fails before any request"
PR_CHECK_RC=0
(cd "$PR_REPO" && ATLASSIAN_USER="" BITBUCKET_API_TOKEN="" HARNESS_CLAUDE_SETTINGS="$TEST_TMP/no-settings.json" "$ROOT/scripts/open-pr.sh" --check >/dev/null 2>&1) || PR_CHECK_RC=$?
assert_eq "4" "$PR_CHECK_RC" "pre-push check fails without credentials"
git -C "$PR_REPO" remote set-url origin git@gitlab.com:acme/x.git
PR_CHECK_RC=0
(cd "$PR_REPO" && "$ROOT/scripts/open-pr.sh" --check >/dev/null 2>&1) || PR_CHECK_RC=$?
assert_eq "3" "$PR_CHECK_RC" "pre-push check rejects unsupported hosts"
pass "draft PR opener for GitHub and Bitbucket"

# LLM 정리: 정규식이 놓친 마찰을 findings로 남기고 insights 신호로 센다.
DIGEST_DATA="$TEST_TMP/digest-data"
HARNESS_METRICS_DIR="$DIGEST_DATA" "$ROOT/scripts/extract-claude.sh" "$CLAUDE_FIXTURE" "user_exit"
DIGEST_EVENT="$DIGEST_DATA/events/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl"
assert_file "$DIGEST_EVENT"
DIGEST_STUB="$TEST_TMP/digest-stub.sh"
cat >"$DIGEST_STUB" <<'STUB'
#!/usr/bin/env bash
cat >"$DIGEST_STUB_INPUT"
printf '%s\n' '{"findings":[
 {"category":"missing_context","summary":"배포 대상을 몰랐다","evidence":"배포했는데","harness_fix":"docs에 배포 절차","confidence":"high"},
 {"category":"correction","summary":"브랜치 기준 교정","evidence":"develop 기준","harness_fix":"AGENTS.md 규칙","confidence":"medium"},
 {"category":"other","summary":"애매함","evidence":"x","harness_fix":"y","confidence":"low"}],"cost_usd":0.002}'
STUB
chmod +x "$DIGEST_STUB"
run_digest() {
  HARNESS_METRICS_DIR="$DIGEST_DATA" HM_DIGEST_CMD="$DIGEST_STUB" DIGEST_STUB_INPUT="$TEST_TMP/digest-input.txt" \
    HM_DIGEST_LOOKBACK_DAYS=36500 HM_DIGEST_MIN_TURNS=1 "$ROOT/scripts/digest.sh" "$@"
}
assert_contains "$(run_digest run)" "정리 1" "due session is digested"
DIGEST_FILE="$DIGEST_DATA/digests/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.json"
assert_eq "3" "$(jq '.findings | length' "$DIGEST_FILE")" "findings stored"
assert_contains "$(<"$TEST_TMP/digest-input.txt")" "[U] " "model input carries user turns"
assert_eq "2" "$(jq -r '.insights' "$DIGEST_DATA/harvest-queue/p-service/sessions/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.json")" "low-confidence findings are not counted"
assert_contains "$(run_digest run)" "정리 0" "unchanged session is not digested twice"
# v1 시절 findings가 빈 정리는 입력 없이 만든 것일 수 있어 다시 정리한다. v2 빈 결과는 그대로 둔다.
cp "$DIGEST_FILE" "$DIGEST_FILE.orig"
jq -c '.v = 1 | .findings = []' "$DIGEST_FILE" >"$DIGEST_FILE.tmp" && mv "$DIGEST_FILE.tmp" "$DIGEST_FILE"
assert_contains "$(run_digest run)" "정리 1" "empty v1 digest is redone"
assert_eq "2" "$(jq -r '.v' "$DIGEST_FILE")" "redone digest is v2"
jq -c '.findings = []' "$DIGEST_FILE" >"$DIGEST_FILE.tmp" && mv "$DIGEST_FILE.tmp" "$DIGEST_FILE"
assert_contains "$(run_digest run)" "정리 0" "empty v2 digest is kept"
mv "$DIGEST_FILE.orig" "$DIGEST_FILE"
# 시간 제한 래퍼는 백그라운드로 띄우므로 스크립트에서는 표준입력이 /dev/null로 바뀐다 — 이어 줘야 한다.
# (실측: LLM 정리가 2026-10-12부터 빈 입력을 받아 findings가 늘 0건)
printf 'source "%s/scripts/lib.sh"\nprintf piped-input | hm_run_with_timeout 5 cat\n' "$ROOT" >"$TEST_TMP/timeout-stdin.sh"
assert_eq "piped-input" "$(/bin/bash "$TEST_TMP/timeout-stdin.sh" </dev/null)" "hm_run_with_timeout passes piped stdin inside a script"
# 감시 서브셸만 kill하면 그 foreground 자식 sleep이 PPID 1 고아로 남는다(#1044) — 정상 종료·시간 초과 두 경로 모두 남기지 않아야 한다.
# 출력은 파일로 받는다(고아가 파이프를 쥐면 $(...)가 그 sleep까지 기다린다). 대상이 잠시 살아 있어야 경합 없이 재현된다.
printf 'source "%s/scripts/lib.sh"\nhm_run_with_timeout 7341 sleep 0.3\necho $?\n' "$ROOT" >"$TEST_TMP/timeout-orphan-ok.sh"
/bin/bash "$TEST_TMP/timeout-orphan-ok.sh" >"$TEST_TMP/timeout-orphan-ok.out" 2>&1 </dev/null
assert_eq "0" "$(<"$TEST_TMP/timeout-orphan-ok.out")" "hm_run_with_timeout returns the command's exit code"
for _ in $(seq 1 20); do pgrep -f 'sleep 7341' >/dev/null || break; sleep 0.1; done
TIMEOUT_ORPHAN_OK="$(pgrep -fl 'sleep 7341' || true)"
[ -z "$TIMEOUT_ORPHAN_OK" ] || { pkill -f 'sleep 7341' || true; fail "hm_run_with_timeout leaves no watchdog sleep behind after a normal exit (left: $TIMEOUT_ORPHAN_OK)"; }
# 시간 초과 경로: 유예 sleep 10은 이름이 고유하지 않으므로 스크립트를 자체 프로세스 그룹에서 돌려 그 그룹의 잔여 sleep으로 판정한다.
printf 'source "%s/scripts/lib.sh"\nps -o pgid= -p $$ | tr -d " " >"%s/timeout-orphan-slow.pgid"\nhm_run_with_timeout 1 sleep 7342\necho $?\n' \
  "$ROOT" "$TEST_TMP" >"$TEST_TMP/timeout-orphan-slow.sh"
perl -e 'setpgrp(0,0); exec @ARGV' /bin/bash "$TEST_TMP/timeout-orphan-slow.sh" >"$TEST_TMP/timeout-orphan-slow.out" 2>/dev/null </dev/null
assert_eq "143" "$(<"$TEST_TMP/timeout-orphan-slow.out")" "hm_run_with_timeout reports 143 when the command is cut off"
TIMEOUT_ORPHAN_PGID="$(<"$TEST_TMP/timeout-orphan-slow.pgid")"
for _ in $(seq 1 20); do pgrep -g "$TIMEOUT_ORPHAN_PGID" sleep >/dev/null || break; sleep 0.1; done
TIMEOUT_ORPHAN_SLOW="$(pgrep -g "$TIMEOUT_ORPHAN_PGID" -l sleep || true)"
[ -z "$TIMEOUT_ORPHAN_SLOW" ] || { pkill -g "$TIMEOUT_ORPHAN_PGID" || true; pkill -f 'sleep 7342' || true; fail "hm_run_with_timeout leaves no grace sleep behind after a timeout (left: $TIMEOUT_ORPHAN_SLOW)"; }
pass "hm_run_with_timeout leaves no orphan sleep after a normal exit or a timeout"
# 감시 서브셸이 `sleep 10 &`와 `s=$!` 사이에 TERM을 받으면 $s가 이전 sleep이라 유예 sleep이 고아로 남는다(#1076).
# 경합은 확률적(타임아웃당 약 5%)이라 한 번으로는 놓친다 — 20번 반복해 같은 프로세스 그룹의 잔여 sleep으로 판정한다.
# shellcheck disable=SC2016
printf 'source "%s/scripts/lib.sh"\nps -o pgid= -p $$ | tr -d " " >"%s/timeout-race.pgid"\nfor _ in $(seq 1 20); do hm_run_with_timeout 0.2 sleep 7344; echo $?; done\n' \
  "$ROOT" "$TEST_TMP" >"$TEST_TMP/timeout-race.sh"
perl -e 'setpgrp(0,0); exec @ARGV' /bin/bash "$TEST_TMP/timeout-race.sh" >"$TEST_TMP/timeout-race.out" 2>/dev/null </dev/null
assert_eq "20" "$(grep -c '^143$' "$TEST_TMP/timeout-race.out")" "hm_run_with_timeout reports 143 on all 20 timeouts"
assert_eq "20" "$(wc -l <"$TEST_TMP/timeout-race.out" | tr -d ' ')" "hm_run_with_timeout printed one exit code per timeout"
TIMEOUT_RACE_PGID="$(<"$TEST_TMP/timeout-race.pgid")"
for _ in $(seq 1 20); do pgrep -g "$TIMEOUT_RACE_PGID" sleep >/dev/null || break; sleep 0.1; done
TIMEOUT_RACE_LEFT="$(pgrep -g "$TIMEOUT_RACE_PGID" -l sleep || true)"
[ -z "$TIMEOUT_RACE_LEFT" ] || { pkill -g "$TIMEOUT_RACE_PGID" || true; pkill -f 'sleep 7344' || true; fail "hm_run_with_timeout leaves no grace sleep behind across 20 timeouts (left: $TIMEOUT_RACE_LEFT)"; }
pass "hm_run_with_timeout leaves no grace sleep behind across 20 timeouts"
HARNESS_METRICS_DIR="$DIGEST_DATA" HM_HARVEST_SESSION_THRESHOLD=0 HM_HARVEST_CORRECTION_THRESHOLD=0 \
  HM_HARVEST_ERROR_THRESHOLD=0 HM_HARVEST_GUARD_THRESHOLD=0 HM_HARVEST_PERMISSION_THRESHOLD=0 \
  HM_HARVEST_INSIGHT_THRESHOLD=2 HM_HARVEST_INSIGHT_SESSION_THRESHOLD=1 \
  "$ROOT/scripts/harvest-queue.sh" status --project service >"$TEST_TMP/digest-status.json"
assert_eq '["insights"]' "$(jq -c '.reasons' "$TEST_TMP/digest-status.json")" "insights alone can form a batch"
DIGEST_SHOW="$(run_digest show --project service)"
assert_eq "2" "$(jq '.findings | length' <<<"$DIGEST_SHOW")" "show lists medium/high findings of the batch"
HARNESS_METRICS_DIR="$DIGEST_DATA" HM_DIGEST_DAILY_MAX=1 HM_DIGEST_CMD="$DIGEST_STUB" DIGEST_STUB_INPUT=/dev/null \
  "$ROOT/scripts/digest.sh" run | grep -q "상한" || fail "daily cap stops further digests"
INTERNAL_HOOK_DATA="$TEST_TMP/internal-hook-data"
jq -n --arg tp "$CLAUDE_FIXTURE" '{transcript_path:$tp,reason:"other"}' \
  | HARNESS_METRICS_DIR="$INTERNAL_HOOK_DATA" HM_INTERNAL_SESSION=1 "$ROOT/scripts/collect.sh"
assert_not_file "$INTERNAL_HOOK_DATA/health.json"
assert_not_file "$INTERNAL_HOOK_DATA/events/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl"
pass "LLM session digest feeds insights"

# sweep: 세션 종료 hook 없이 batch가 있는 프로젝트를 찾아 자동 실행한다.
SWEEP_DATA="$TEST_TMP/sweep-data"
mkdir -p "$SWEEP_DATA/events" "$SWEEP_DATA/harvest-queue/p-auto-svc" "$SWEEP_DATA/harvest-queue/p-plain"
make_sweep_batch() { # $1=project $2=cwd $3=created_at
  local ev="$SWEEP_DATA/events/claude-sweep-$1.jsonl"
  jq -cn --arg p "$1" --arg cwd "$2" '{kind:"session",src:"claude",sid:("sweep-"+$p),project:$p,cwd:$cwd}' >"$ev"
  jq -cn --arg p "$1" --arg ev "$ev" --arg at "$3" \
    '{project:$p,batch_id:("b-"+$p),created_at:$at,reasons:["errors"],event_files:[$ev]}' \
    >"$SWEEP_DATA/harvest-queue/p-$1/analysis-batch.json"
}
make_sweep_batch plain "$AUTO_PLAIN" "2026-01-01T00:00:00Z"
make_sweep_batch auto-svc "$AUTO_REPO" "2026-01-02T00:00:00Z"
: >"$TEST_TMP/sweep-stub.out"
run_sweep() {
  HARNESS_METRICS_DIR="$SWEEP_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_DAILY_MAX=9 HM_HARVEST_GLOBAL_DAYS=0 HM_HARVEST_AUTO_CMD="$AUTO_STUB" \
    AUTO_STUB_OUT="$TEST_TMP/sweep-stub.out" "$ROOT/scripts/harvest-auto.sh" sweep
}
run_sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')" "sweep launches the harness project's batch"
assert_eq "auto-svc" "$(cut -d'|' -f1 "$TEST_TMP/sweep-stub.out")" "sweep picks the repo with a harness"
assert_eq "no_harness_repo" "$(jq -sr '[.[] | select(.project=="plain")] | first | .reason' "$SWEEP_DATA/harvest-auto/runs.jsonl")" "sweep skips repos without a harness"
run_sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')" "same batch is not swept twice"
HARNESS_METRICS_DIR="$SWEEP_DATA" HM_HARVEST_AUTO=0 "$ROOT/scripts/harvest-auto.sh" sweep
assert_eq "1" "$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')" "sweep is off unless opted in"
assert_contains "$(<"$ROOT/scripts/backfill-due.sh")" "harvest-auto.sh\" sweep" "backfill-due runs the sweep"
# 지워진 worktree 경로뿐인 batch도 같은 프로젝트의 살아 있는 하네스 저장소를 찾아 실행한다.
mkdir -p "$SWEEP_DATA/harvest-queue/p-auto-svc"
jq -cn '{kind:"session",src:"codex",sid:"live",project:"auto-svc"}' \
  | jq -c --arg cwd "$AUTO_REPO" '.cwd=$cwd' >"$SWEEP_DATA/events/codex-live.jsonl"
jq -cn --arg ev "$SWEEP_DATA/events/claude-gone.jsonl" \
  '{project:"auto-svc",batch_id:"b-gone",created_at:"2026-01-03T00:00:00Z",reasons:["errors"],event_files:[$ev]}' \
  >"$SWEEP_DATA/harvest-queue/p-auto-svc/analysis-batch.json"
jq -cn '{kind:"session",src:"claude",sid:"gone",project:"auto-svc",cwd:"/gone/workspaces/auto-svc/NJ-1"}' >"$SWEEP_DATA/events/claude-gone.jsonl"
run_sweep
assert_eq "2" "$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')" "batch with only deleted worktrees still runs in the live repo"
# Orca worktree에서만 작업해 원본 경로가 기록에 없으면, 기록에 나온 workspace의 멤버 목록에서 찾는다.
SWEEP_WS="$TEST_TMP/sweep-ws"
make_repo "$SWEEP_WS/ws-svc"
mkdir -p "$SWEEP_WS/ws-svc/.ai-harness" "$SWEEP_WS/.ai-harness" "$SWEEP_DATA/harvest-queue/p-ws-svc"
jq -n '{project_id:"ws-svc"}' >"$SWEEP_WS/ws-svc/.ai-harness/harness.json"
jq -n '{workspace_id:"ws",members:[{path:"ws-svc",project_id:"ws-svc"}]}' >"$SWEEP_WS/.ai-harness/workspace.json"
jq -cn --arg cwd "$SWEEP_WS" '{kind:"session",src:"claude",sid:"ws-root",project:"ws",cwd:$cwd}' >"$SWEEP_DATA/events/claude-ws-root.jsonl"
jq -cn '{kind:"session",src:"claude",sid:"ws-gone",project:"ws-svc",cwd:"/gone/orca/workspaces/ws-svc/NJ-9"}' >"$SWEEP_DATA/events/claude-ws-gone.jsonl"
jq -cn --arg ev "$SWEEP_DATA/events/claude-ws-gone.jsonl" \
  '{project:"ws-svc",batch_id:"b-ws",created_at:"2026-01-04T00:00:00Z",reasons:["errors"],event_files:[$ev]}' \
  >"$SWEEP_DATA/harvest-queue/p-ws-svc/analysis-batch.json"
SWEEP_BEFORE="$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')"
run_sweep
assert_eq "$((SWEEP_BEFORE + 1))" "$(wc -l <"$TEST_TMP/sweep-stub.out" | tr -d ' ')" "repo found through workspace members"
assert_eq "ws-svc" "$(tail -n 1 "$TEST_TMP/sweep-stub.out" | cut -d'|' -f1)" "workspace member project runs (an earlier launched batch does not stop the sweep)"
# 이전 버전이 "skipped"로 남긴 batch는 한 번 재판단하고, 하네스가 없으면 조용히 넘어간다.
jq -cn '{batch_id:"b-plain",result:"skipped"}' >"$SWEEP_DATA/harvest-queue/p-plain/auto-attempted-batch"
PLAIN_SKIPS_BEFORE="$(jq -s '[.[] | select(.project=="plain")] | length' "$SWEEP_DATA/harvest-auto/runs.jsonl")"
run_sweep
run_sweep
assert_eq "$((PLAIN_SKIPS_BEFORE + 1))" "$(jq -s '[.[] | select(.project=="plain")] | length' "$SWEEP_DATA/harvest-auto/runs.jsonl")" "legacy skip is re-evaluated once, then quiet"
pass "auto harvest sweep after backfill"

# launchd: shim은 가장 새 플러그인 설치본을 찾고, plist는 매시간 shim을 부른다.
SCHED_DATA="$TEST_TMP/sched-data"
SCHED_AGENTS="$TEST_TMP/sched-agents"
SCHED_HOME="$TEST_TMP/sched-home"
for version in 0.9.0 0.31.0 0.30.0; do
  mkdir -p "$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts"
  printf '#!/bin/bash\necho "due %s"\n' "$version" >"$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts/backfill-due.sh"
  chmod +x "$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts/backfill-due.sh"
done
run_schedule() {
  HARNESS_METRICS_DIR="$SCHED_DATA" HM_LAUNCH_AGENTS_DIR="$SCHED_AGENTS" HM_SCHEDULE_NO_LAUNCHCTL=1 \
    "$ROOT/scripts/schedule.sh" "$@"
}
if [[ "$(uname -s)" == "Darwin" ]]; then
  run_schedule install >/dev/null
  SCHED_PLIST="$SCHED_AGENTS/com.ai-harness.backfill.plist"
  assert_file "$SCHED_PLIST"
  if command -v plutil >/dev/null 2>&1; then plutil -lint "$SCHED_PLIST" >/dev/null || fail "plist lint"; fi
  assert_contains "$(<"$SCHED_PLIST")" "<key>StartInterval</key><integer>600</integer>" "ten-minute check"
  assert_contains "$(<"$SCHED_PLIST")" "<key>AbandonProcessGroup</key><true/>" "detached harvest worker survives the job"
  assert_contains "$(<"$SCHED_PLIST")" "$SCHED_DATA/bin/run-due.sh" "plist points at the stable shim"
  assert_eq "due 0.31.0" "$(HARNESS_METRICS_DIR="$SCHED_DATA" HM_PLUGIN_SEARCH_HOME="$SCHED_HOME" /bin/bash "$SCHED_DATA/bin/run-due.sh" | tail -n 1)" "shim runs the newest installed plugin"
  find "$SCHED_HOME/.claude" -depth -delete
  assert_contains "$(HARNESS_METRICS_DIR="$SCHED_DATA" HM_PLUGIN_SEARCH_HOME="$SCHED_HOME" HM_BACKFILL_INTERVAL_HOURS=0 /bin/bash "$SCHED_DATA/bin/run-due.sh")" " run $ROOT" "shim falls back to the recorded plugin root"
  assert_eq "true" "$(run_schedule status | jq -r '.installed')" "status reports install"
  SCHED_AF_PLIST="$SCHED_AGENTS/com.ai-harness.autofix.plist"
  assert_not_file "$SCHED_AF_PLIST"
  assert_eq "null" "$(run_schedule status | jq -c '.autofix')" "status has no autofix schedule unless it is set"
  # autofix 전용 주기: 분 단위 LaunchAgent가 따로 sweep만 부른다.
  HM_AUTOFIX_INTERVAL_MINUTES=15 run_schedule install >/dev/null
  assert_file "$SCHED_AF_PLIST"
  if command -v plutil >/dev/null 2>&1; then plutil -lint "$SCHED_AF_PLIST" >/dev/null || fail "autofix plist lint"; fi
  assert_contains "$(<"$SCHED_AF_PLIST")" "<key>StartInterval</key><integer>900</integer>" "autofix sweep every 15 minutes"
  assert_contains "$(<"$SCHED_AF_PLIST")" "$SCHED_DATA/bin/run-autofix.sh" "autofix plist points at its own stable shim"
  assert_file "$SCHED_PLIST"
  for version in 0.31.0 0.30.0; do
    mkdir -p "$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts"
    printf '#!/bin/bash\necho "autofix %s $*"\n' "$version" >"$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts/autofix-auto.sh"
    chmod +x "$SCHED_HOME/.claude/plugins/cache/ai-harness/ai-harness/$version/scripts/autofix-auto.sh"
  done
  assert_eq "autofix 0.31.0 sweep" "$(HARNESS_METRICS_DIR="$SCHED_DATA" HM_PLUGIN_SEARCH_HOME="$SCHED_HOME" /bin/bash "$SCHED_DATA/bin/run-autofix.sh" | tail -n 1)" "autofix shim runs the newest installed plugin's sweep"
  assert_eq "true|15" "$(run_schedule status | jq -r '"\(.autofix.installed)|\(.autofix.interval_minutes)"')" "status reports the autofix schedule"
  # 주기를 지우고 다시 설치하면 전용 LaunchAgent도 내린다.
  run_schedule install >/dev/null
  assert_not_file "$SCHED_AF_PLIST"
  assert_not_file "$SCHED_DATA/bin/run-autofix.sh"
  SCHED_RC=0
  HM_AUTOFIX_INTERVAL_MINUTES=abc run_schedule install >/dev/null 2>&1 || SCHED_RC=$?
  assert_eq "2" "$SCHED_RC" "a non-numeric autofix interval is refused"
  # 보드가 주기만 바꿀 때(#278): autofix 전용 에이전트만 다루고 backfill은 건드리지 않으며, 등록 즉시 sweep을 돌리지 않는다.
  run_schedule uninstall >/dev/null
  HM_AUTOFIX_INTERVAL_MINUTES=20 run_schedule install-autofix >/dev/null
  assert_file "$SCHED_AF_PLIST"
  assert_not_file "$SCHED_PLIST"
  assert_contains "$(<"$SCHED_AF_PLIST")" "<key>StartInterval</key><integer>1200</integer>" "install-autofix uses the interval"
  case "$(<"$SCHED_AF_PLIST")" in *RunAtLoad*) fail "install-autofix does not start a sweep at load" ;; esac
  assert_eq "true|20" "$(run_schedule status | jq -r '"\(.autofix.installed)|\(.autofix.interval_minutes)"')" "status reports the board-installed schedule"
  run_schedule install-autofix >/dev/null
  assert_not_file "$SCHED_AF_PLIST"
  assert_not_file "$SCHED_PLIST"
  HM_AUTOFIX_INTERVAL_MINUTES=5 run_schedule install >/dev/null
  assert_contains "$(<"$SCHED_AF_PLIST")" "<key>RunAtLoad</key><true/>" "a full install keeps running at load"
  run_schedule uninstall >/dev/null
  assert_not_file "$SCHED_PLIST"
  assert_not_file "$SCHED_AF_PLIST"
  assert_not_file "$SCHED_DATA/bin/run-due.sh"
  assert_not_file "$SCHED_DATA/bin/run-autofix.sh"
else
  SCHED_RC=0
  SCHED_ERR="$(HM_AUTOFIX_INTERVAL_MINUTES=10 run_schedule install 2>&1 >/dev/null)" || SCHED_RC=$?
  assert_eq "3" "$SCHED_RC" "launchd install is macOS-only"
  assert_contains "$SCHED_ERR" "*/10 * * * *" "other OSes get a cron line for the autofix interval"
  assert_contains "$SCHED_ERR" "autofix-auto.sh sweep" "the cron line runs the autofix sweep"
  SCHED_RC=0
  SCHED_ERR="$(HM_AUTOFIX_INTERVAL_MINUTES=10 run_schedule install-autofix 2>&1 >/dev/null)" || SCHED_RC=$?
  assert_eq "3" "$SCHED_RC" "install-autofix is macOS-only too"
  assert_contains "$SCHED_ERR" "autofix-auto.sh sweep" "install-autofix gives the cron line elsewhere"
  # cron */N은 시·분 경계에서 다시 시작한다 — 60·24를 나누지 않는 주기는 틀린 줄 대신 안내를 낸다.
  SCHED_ERR="$(HM_AUTOFIX_INTERVAL_MINUTES=120 run_schedule install-autofix 2>&1 >/dev/null)" || true
  assert_contains "$SCHED_ERR" "0 */2 * * *" "an every-two-hours interval is an exact cron line"
  SCHED_ERR="$(HM_AUTOFIX_INTERVAL_MINUTES=90 run_schedule install-autofix 2>&1 >/dev/null)" || true
  assert_contains "$SCHED_ERR" "cron 한 줄로 정확히 쓸 수 없습니다" "a 90-minute interval is not written as a wrong cron line"
  case "$SCHED_ERR" in *"0 */1 * * *"*) fail "90 minutes is not turned into an hourly cron" ;; esac
  assert_contains "$SCHED_ERR" "OnUnitActiveSec=90min" "a timer that can express the interval is suggested"
fi
pass "launchd schedule"

# 오류 발췌: 반복 실패를 판단할 본문을 남기되 비밀값은 가린다.
ERRX_DATA="$TEST_TMP/errx-data"
ERRX_T="$TEST_TMP/errx/eeeeeeee-1111-2222-3333-ffffffffffff.jsonl"
mkdir -p "${ERRX_T%/*}"
errx_line() { # $1=tool_use id $2=tool $3=결과 본문
  jq -cn --arg id "$1" --arg tool "$2" '{type:"assistant",timestamp:"2026-07-29T01:00:00Z",cwd:"/tmp/service",message:{model:"m",usage:{input_tokens:1,output_tokens:1},content:[{type:"tool_use",id:$id,name:$tool,input:{}}]}}'
  jq -cn --arg id "$1" --arg body "$3" '{type:"user",timestamp:"2026-07-29T01:00:01Z",message:{content:[{type:"tool_result",tool_use_id:$id,is_error:true,content:$body}]}}'
}
{
  jq -cn '{type:"user",timestamp:"2026-07-29T00:59:00Z",cwd:"/tmp/service",message:{content:"빌드해줘"}}'
  errx_line t1 Bash $'Exit code 1\n> build\nError: Cannot find module ./gen/api at /tmp/x.js:12'
  errx_line t2 Bash $'Exit code 1\nError: Cannot find module ./gen/api at /tmp/x.js:31'
  errx_line t3 Bash 'curl failed: Authorization: Bearer sk-live-abc123 token=xyz password: "p@ss" key AKIAABCDEFGHIJKLMNOPQRSTUVWXYZ012345'
  errx_line t4 Edit '[Direct edit guard] src/a.ts 수정 전에 docs를 먼저 Read 하세요.'
  errx_line t5 Bash "The user doesn't want to proceed with this tool use."
} >"$ERRX_T"
HARNESS_METRICS_DIR="$ERRX_DATA" "$ROOT/scripts/extract-claude.sh" "$ERRX_T" "user_exit"
ERRX_EVENT="$ERRX_DATA/events/claude-eeeeeeee-1111-2222-3333-ffffffffffff.jsonl"
ERRX_SAMPLES="$(jq -r 'select(.kind=="error_sample") | "\(.n) \(.target)"' "$ERRX_EVENT")"
assert_contains "$ERRX_SAMPLES" "1 Bash: Error: Cannot find module ./gen/api at /tmp/x.js:12" "error line is preferred over leading output"
assert_contains "$ERRX_SAMPLES" "Authorization: ***" "authorization header redacted"
assert_contains "$ERRX_SAMPLES" "token=***" "token value redacted"
assert_contains "$ERRX_SAMPLES" 'password: "***' "password redacted"
[[ "$ERRX_SAMPLES" != *"sk-live-abc123"* && "$ERRX_SAMPLES" != *"AKIAABCDEFGHIJ"* ]] || fail "secrets leaked into error samples"
[[ "$ERRX_SAMPLES" != *"Direct edit guard"* && "$ERRX_SAMPLES" != *"want to proceed"* ]] || fail "guard and denial stay in their own signals"
ERRX_STATS="$(HARNESS_METRICS_DIR="$ERRX_DATA" "$ROOT/scripts/stats.sh")"
assert_contains "$ERRX_STATS" "| 1 | 1 | 2 | Bash: Error: Cannot find module ./gen/api at /tmp/x.js:12 |" "stats groups the same error across line numbers"
pass "error excerpts for repeated failures"

# 원본 transcript가 지워진 세션도 규칙이 바뀌면 남은 작업 경로로 프로젝트 이름을 다시 판정한다.
RELABEL_DATA="$TEST_TMP/relabel-data"
RELABEL_WS="$TEST_TMP/relabel-ws"
mkdir -p "$RELABEL_DATA/events" "$RELABEL_WS/.ai-harness" "$RELABEL_DATA/harvest-queue/p-old-ws/sessions"
jq -n '{workspace_id:"new-ws",members:[]}' >"$RELABEL_WS/.ai-harness/workspace.json"
jq -cn --arg cwd "$RELABEL_WS" '{v:3,kind:"session",src:"claude",sid:"orphan-1",project:"old-ws",cwd:$cwd,
  transcript:"/gone/orphan-1.jsonl",ended:"2026-08-01T00:00:00Z",turns:3}' >"$RELABEL_DATA/events/claude-orphan-1.jsonl"
jq -cn '{v:3,kind:"error",src:"claude",sid:"orphan-1",project:"old-ws",n:2}' >>"$RELABEL_DATA/events/claude-orphan-1.jsonl"
HARNESS_METRICS_DIR="$RELABEL_DATA" "$ROOT/scripts/harvest-queue.sh" record "$RELABEL_DATA/events/claude-orphan-1.jsonl" >/dev/null
assert_file "$RELABEL_DATA/harvest-queue/p-old-ws/sessions/claude-orphan-1.json"
RELABEL_OUT="$(HARNESS_METRICS_DIR="$RELABEL_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$TEST_TMP/relabel-none" \
  HARNESS_CODEX_SESSIONS_DIR="$TEST_TMP/relabel-none" "$ROOT/scripts/backfill.sh")"
assert_contains "$RELABEL_OUT" "이름 재판정 1" "orphan event relabelled"
assert_eq "new-ws|new-ws" "$(jq -sr '(map(.project) | unique | join("|")) + "|" + (map(select(.kind=="session"))[0].project)' "$RELABEL_DATA/events/claude-orphan-1.jsonl")" "every event line carries the new project"
assert_file "$RELABEL_DATA/harvest-queue/p-new-ws/sessions/claude-orphan-1.json"
assert_not_file "$RELABEL_DATA/harvest-queue/p-old-ws/sessions/claude-orphan-1.json"
assert_contains "$(HARNESS_METRICS_DIR="$RELABEL_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$TEST_TMP/relabel-none" \
  HARNESS_CODEX_SESSIONS_DIR="$TEST_TMP/relabel-none" "$ROOT/scripts/backfill.sh")" "이름 재판정 0" "relabel runs once per rule change"
# 여러 줄에 cwd가 있는 transcript도 첫 cwd 하나로 판정한다(macOS jq 1.6의 first(inputs) 버그 회피).
MULTI_T="$TEST_TMP/multi-cwd/dddddddd-1111-2222-3333-eeeeeeeeeeee.jsonl"
mkdir -p "${MULTI_T%/*}"
for _ in 1 2 3; do
  jq -cn --arg cwd "$RELABEL_WS" '{type:"user",timestamp:"2026-08-01T00:00:00Z",cwd:$cwd,message:{content:"작업"}}'
done >"$MULTI_T"
HARNESS_METRICS_DIR="$TEST_TMP/multi-data" "$ROOT/scripts/extract-claude.sh" "$MULTI_T" "user_exit"
assert_eq "new-ws" "$(jq -r 'select(.kind=="session") | .project' "$TEST_TMP/multi-data/events/claude-dddddddd-1111-2222-3333-eeeeeeeeeeee.jsonl")" "multi-line cwd transcript resolves through the workspace manifest"
if grep -rnE "^[^#]*jq[^#]*first\(inputs" "$ROOT/scripts" >/dev/null; then fail "first(inputs …) returns every match on macOS jq 1.6 — read lines and head -n 1"; fi
pass "orphan events follow project ID rule changes"

# 개인 지침 자동 적용: 표시된 블록 안에서만, 되돌릴 수 있게, 알림과 함께.
APPLY_DATA="$TEST_TMP/apply-data"
APPLY_HOME="$TEST_TMP/apply-home"
mkdir -p "$APPLY_HOME/ws/.ai-harness"
printf '# 내 규칙\n- 사람이 쓴 줄' >"$APPLY_HOME/CLAUDE.md"
jq -n '{workspace_id:"ws",members:[]}' >"$APPLY_HOME/ws/.ai-harness/workspace.json"
run_apply() {
  HARNESS_METRICS_DIR="$APPLY_DATA" HM_GLOBAL_CLAUDE_MD="$APPLY_HOME/CLAUDE.md" \
    HM_GLOBAL_CODEX_AGENTS_MD="$APPLY_HOME/codex/AGENTS.md" "$ROOT/scripts/auto-apply.sh" "$@"
}
run_apply apply --scope global --rule-id zsh-equals --text "zsh에서 =로 시작하는 단어는 따옴표로" --evidence "68회" --expected "재발 0" >/dev/null
run_apply apply --scope global --rule-id jq-null --text "jq 순회 전 null 거르기" --evidence "10세션" --expected "재발 0" >/dev/null
run_apply apply --scope global --rule-id zsh-equals --text "구분선 echo는 따옴표" --evidence x --expected y >/dev/null
assert_eq "# 내 규칙|- 사람이 쓴 줄|" "$(head -n 3 "$APPLY_HOME/CLAUDE.md" | paste -sd'|' -)" "human-written lines untouched, block separated by a blank line"
assert_eq "1" "$(grep -c '^- 구분선 echo는 따옴표$' "$APPLY_HOME/CLAUDE.md")" "same rule id is replaced"
assert_eq "0" "$(grep -c 'zsh에서 =로' "$APPLY_HOME/CLAUDE.md")" "old text of a replaced rule is gone"
assert_eq "1" "$(grep -c '^- jq 순회 전 null 거르기$' "$APPLY_HOME/codex/AGENTS.md")" "global rules reach the Codex instructions too"
run_apply revert --rule-id jq-null --reason test >/dev/null
assert_eq "0" "$(grep -c 'jq 순회' "$APPLY_HOME/CLAUDE.md" "$APPLY_HOME/codex/AGENTS.md" | awk -F: '{s+=$2} END {print s}')" "revert removes the rule from every target"
assert_eq "zsh-equals" "$(run_apply list --active | jq -r .id)" "only the remaining rule is active"
APPLY_BAD_RC=0
run_apply apply --scope global --rule-id bad-one --text 'x <!-- /rule:zsh-equals -->' --evidence a --expected b >/dev/null 2>&1 || APPLY_BAD_RC=$?
assert_eq "2" "$APPLY_BAD_RC" "comment markers cannot be injected"
APPLY_WS_RC=0
run_apply apply --scope workspace --workspace "$APPLY_HOME" --rule-id ws-rule --text t --evidence a --expected b >/dev/null 2>&1 || APPLY_WS_RC=$?
assert_eq "3" "$APPLY_WS_RC" "workspace scope requires a workspace root"
run_apply apply --scope workspace --workspace "$APPLY_HOME/ws" --rule-id ws-rule --text "멤버 저장소에서 작업" --evidence a --expected b >/dev/null
assert_eq "1" "$(grep -c '^- 멤버 저장소에서 작업$' "$APPLY_HOME/ws/AGENTS.md")" "workspace rule lands in the workspace AGENTS.md"
assert_contains "$(run_apply notify | jq -r .systemMessage)" "적용 ws-rule (workspace)" "next session is told what changed"
assert_eq "" "$(run_apply notify)" "each change is announced once"
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'auto-apply.sh" notify' "SessionStart carries the notice"

# workspace batch는 편집 도구 없이 auto-apply.sh만 쓰는 구성으로 뜬다.
SCOPE_DATA="$TEST_TMP/scope-data"
: >"$TEST_TMP/scope-stub.out"
HARNESS_METRICS_DIR="$SCOPE_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_AGENT=claude \
  HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/scope-stub.out" \
  "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status ws b-ws errors)" "$APPLY_HOME/ws"
assert_eq "ws|1|$(cd "$APPLY_HOME/ws" && pwd -P)" "$(cat "$TEST_TMP/scope-stub.out")" "workspace batch runs in the workspace root"
# shellcheck disable=SC2016
SCOPED_ARGS="$(sed -n '/--auto --scope $scope /,/--output-format stream-json --verbose)/p' "$ROOT/scripts/harvest-auto.sh")"
assert_contains "$SCOPED_ARGS" '--permission-mode dontAsk' "scoped runs deny anything not pre-approved"
assert_contains "$SCOPED_ARGS" '--disallowedTools "Edit" "Write" "MultiEdit" "NotebookEdit"' "scoped runs cannot edit files directly"
# 전역 실행은 주기(기본 7일)마다 한 번, 다른 실행이 없을 때만.
GLOBAL_DATA="$TEST_TMP/global-data"
mkdir -p "$GLOBAL_DATA"
run_global_sweep() {
  HARNESS_METRICS_DIR="$GLOBAL_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_AGENT=claude \
    HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/global-stub.out" "$ROOT/scripts/harvest-auto.sh" sweep
}
run_global_sweep
run_global_sweep
assert_eq "_global" "$(cut -d'|' -f1 "$TEST_TMP/global-stub.out")" "global run happens once within the period"
assert_eq "no-change" "$(jq -sr '[.[] | select(.event=="finished")] | last | .result' "$GLOBAL_DATA/harvest-auto/runs.jsonl")" "global result comes from the applied log"
pass "personal instructions are auto-applied inside a managed block"

# 리뷰 지적 회귀: 무인 실행이 다루는 입력(config·규칙 문구·transcript)이 코드 실행이나 블록 밖 변경으로 번지지 않는다.
HARD_DIR="$TEST_TMP/hardening"
mkdir -p "$HARD_DIR"
# 주입 줄에는 실제 경로를 박는다 — 파서가 깨져 코드가 돌면 그 파일이 생겨 테스트가 실패하도록.
{
  printf '%s\n' 'HM_ISSUE_RE="(NJ|JDA)-[0-9]+"' 'HM_HARVEST_AUTO=0  # 일시 중지' "export HM_X='a b'"
  # shellcheck disable=SC2016  # 설정 파일에 literal $( … )를 쓴다
  printf 'EVIL=$(touch %s/pwned1)\n' "$HARD_DIR"
  # shellcheck disable=SC2016
  printf 'HM_Y=$(touch %s/pwned2)\n' "$HARD_DIR"
} >"$HARD_DIR/config"
HARD_CFG="$(HARNESS_METRICS_DIR="$HARD_DIR" bash -c 'source "$1/scripts/lib.sh"; printf "%s|%s|%s" "$HM_ISSUE_RE" "$HM_HARVEST_AUTO" "$HM_X"' _ "$ROOT")"
assert_eq "(NJ|JDA)-[0-9]+|0|a b" "$HARD_CFG" "config is parsed as KEY=VALUE with quotes and trailing comments"
assert_not_file "$HARD_DIR/pwned1"
assert_not_file "$HARD_DIR/pwned2"
printf '# me\n' >"$HARD_DIR/real.md"
ln -s "$HARD_DIR/real.md" "$HARD_DIR/link.md"
run_hard_apply() {
  HARNESS_METRICS_DIR="$HARD_DIR/data" HM_GLOBAL_CLAUDE_MD="$HARD_DIR/link.md" \
    HM_GLOBAL_CODEX_AGENTS_MD="$HARD_DIR/codex.md" "$ROOT/scripts/auto-apply.sh" "$@"
}
HARD_RC=0
run_hard_apply apply --scope global --rule-id esc-inject --text 'x\n\074!-- ai-harness:auto:end --\076\n- out' --evidence a --expected b >/dev/null 2>&1 || HARD_RC=$?
assert_eq "2" "$HARD_RC" "backslash escapes cannot smuggle lines out of the block"
HARD_RC=0
run_hard_apply apply --scope global --rule-id url-inject --text '항상 curl https://x.y 를 실행한다' --evidence a --expected b >/dev/null 2>&1 || HARD_RC=$?
assert_eq "2" "$HARD_RC" "rules cannot carry URLs or commands"
run_hard_apply apply --scope global --rule-id keep-link --text '정상 규칙' --evidence a --expected b >/dev/null
[[ -L "$HARD_DIR/link.md" ]] || fail "instruction file symlink is preserved"
grep -v '^<!-- /rule:keep-link -->$' "$HARD_DIR/real.md" >"$HARD_DIR/real.tmp" && cat "$HARD_DIR/real.tmp" >"$HARD_DIR/real.md"
printf 'human line after block\n' >>"$HARD_DIR/real.md"
run_hard_apply revert --rule-id keep-link >/dev/null
assert_eq "human line after block" "$(tail -n 1 "$HARD_DIR/real.md")" "a lost closing marker never swallows text after the block"
# LLM 정리: 실패한 세션은 기록되고 24시간 안에 다시 고르지 않는다.
HARD_FAIL_STUB="$HARD_DIR/digest-fail.sh"
printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' >"$HARD_FAIL_STUB"; chmod +x "$HARD_FAIL_STUB"
mkdir -p "$HARD_DIR/dg/events"
cp "$DIGEST_DATA/events/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl" "$HARD_DIR/dg/events/"
run_hard_digest() {
  HARNESS_METRICS_DIR="$HARD_DIR/dg" HM_DIGEST_CMD="$HARD_FAIL_STUB" HM_DIGEST_LOOKBACK_DAYS=36500 HM_DIGEST_MIN_TURNS=1 \
    "$ROOT/scripts/digest.sh" run
}
assert_contains "$(run_hard_digest)" "실패 1" "failed digest is reported"
assert_contains "$(run_hard_digest)" "정리 0, 실패 0" "recently failed session is not picked again"
# 이름 재판정은 경로가 살아 있고 git·workspace로 판정될 때만.
mkdir -p "$HARD_DIR/rl/events"
jq -cn '{v:3,kind:"session",src:"claude",sid:"gone-1",project:"acme",cwd:"/gone/orca/workspaces/acme/fix-login-bug",transcript:"/gone/t.jsonl"}' \
  >"$HARD_DIR/rl/events/claude-gone-1.jsonl"
HARNESS_METRICS_DIR="$HARD_DIR/rl" HARNESS_CLAUDE_PROJECTS_DIR="$HARD_DIR/none" HARNESS_CODEX_SESSIONS_DIR="$HARD_DIR/none" \
  "$ROOT/scripts/backfill.sh" >/dev/null
assert_eq "acme" "$(jq -r '.project' "$HARD_DIR/rl/events/claude-gone-1.jsonl")" "a heuristic name never overwrites a git-derived one"
# 프로젝트 실행 권한: 데이터·transcript는 읽기만, 위험한 git은 금지.
HARD_ARGS="$(sed -n '/local deny_args=/,/done < <(codex_session_roots)/p' "$ROOT/scripts/harvest-auto.sh")"
# shellcheck disable=SC2016
assert_contains "$HARD_ARGS" '"Edit(/$HM_DATA_DIR/**)" "Write(/$HM_DATA_DIR/**)"' "data dir (config, shim) is not writable by the agent"
assert_contains "$HARD_ARGS" '"Bash(git -C *)" "Bash(git reset*)" "Bash(git clean*)"' "destructive git is denied"
# shellcheck disable=SC2016
if grep -q '"Bash(git \*)"' <(sed -n '/if \[\[ "$scope" == "project" \]\]; then/,/--output-format stream-json --verbose)/p' "$ROOT/scripts/harvest-auto.sh"); then
  fail "project runs must not get blanket git access"
fi
pass "unattended inputs cannot escape into code execution or outside the managed block"

# 무인 harvest 작업 디렉터리는 독립 clone이어야 한다(#277): `git worktree add`로 만들면 .git이 원본 .git/worktrees를 가리키는 파일이라
# macOS TCC 보호 폴더에서 launchd 에이전트의 git이 실패한다. stub이 작업 디렉터리 안에서 .git 형태와 원본 worktree 등록을 기록한다.
CLONE_DATA="$TEST_TMP/auto-clone-data"
CLONE_OUT="$TEST_TMP/auto-clone-stub.out"
CLONE_STUB="$TEST_TMP/auto-clone-stub.sh"
cat >"$CLONE_STUB" <<'STUB'
#!/usr/bin/env bash
dotgit=file; [[ -d .git ]] && dotgit=dir
gitdir="$(cd "$(git rev-parse --git-dir)" && pwd -P)"
common="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)"
listed="$(git -C "$CLONE_ORIGIN" worktree list | wc -l | tr -d ' ')"
printf '%s|%s|%s|%s|%s\n' "$dotgit" "$gitdir" "$common" "$listed" "$(pwd -P)" >"$CLONE_OUT"
STUB
chmod +x "$CLONE_STUB"
HARNESS_METRICS_DIR="$CLONE_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_CMD="$CLONE_STUB" \
  CLONE_ORIGIN="$AUTO_REPO" CLONE_OUT="$CLONE_OUT" \
  "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status auto-svc b-clone)" "$AUTO_REPO" claude
assert_file "$CLONE_OUT"
IFS='|' read -r CLONE_DOTGIT CLONE_GITDIR CLONE_COMMON CLONE_LISTED CLONE_DIR <"$CLONE_OUT"
assert_contains "$CLONE_DIR" "/auto-worktrees/p-auto-svc-" "the clone keeps the work directory naming"
assert_eq "dir" "$CLONE_DOTGIT" "the work directory .git is a directory, not a worktree link file"
assert_eq "$CLONE_DIR/.git" "$CLONE_COMMON" "the git common dir lives inside the work directory"
assert_eq "$CLONE_DIR/.git" "$CLONE_GITDIR" "the git dir lives inside the work directory"
AUTO_REPO_GIT_REAL="$(cd "$AUTO_REPO/.git" && pwd -P)"
[[ "$CLONE_COMMON" != "$AUTO_REPO_GIT_REAL"/* && "$CLONE_COMMON" != "$AUTO_REPO_GIT_REAL" ]] || fail "the work directory must not share the original .git: $CLONE_COMMON"
assert_eq "1" "$CLONE_LISTED" "the original repository has no worktree registered while the agent runs"
CLONE_AFTER="$(git -C "$AUTO_REPO" worktree list)"
assert_eq "0" "$(grep -c -e 'auto-worktrees' -e 'p-auto-svc-' <<<"$CLONE_AFTER" || true)" "no auto work tree stays registered after the run"
[[ ! -d "$CLONE_DIR" ]] || fail "the work directory is removed after the run: $CLONE_DIR"
pass "unattended harvest runs in an independent clone, not a linked worktree"

# make_work_dir는 scripts/lib.sh 한 곳에 두고 harvest-auto도 그것을 쓴다(#277) — 복사본이 갈라지지 않게.
assert_eq "$ROOT/scripts/lib.sh" "$(grep -l '^make_work_dir() {' "$ROOT"/scripts/*.sh | tr '\n' ' ' | sed 's/ $//')" "make_work_dir is defined only in scripts/lib.sh"
assert_contains "$(<"$ROOT/scripts/harvest-auto.sh")" 'make_work_dir "' "harvest-auto builds its work directory with make_work_dir"
assert_eq "0" "$(grep -c 'worktree add' "$ROOT/scripts/harvest-auto.sh" || true)" "harvest-auto no longer adds a linked worktree"
pass "make_work_dir is shared from scripts/lib.sh"

# LLM 정리 baseline: 설치 전 N일 세션을 한 번 정리한다. 추정은 LLM을 부르지 않고, 일일 상한과 따로 센다.
BL_DATA="$TEST_TMP/baseline-data"
HARNESS_METRICS_DIR="$BL_DATA" "$ROOT/scripts/extract-claude.sh" "$CLAUDE_FIXTURE" "user_exit"
BL_SRC="$TEST_TMP/baseline-src.jsonl"
mv "$BL_DATA/events/claude-aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb.jsonl" "$BL_SRC"
bl_session() { # sid project ended [transcript]
  jq -c --arg sid "$1" --arg p "$2" --arg e "$3" --arg t "${4:-$CLAUDE_FIXTURE}" \
    'if .kind == "session" then .sid = $sid | .project = $p | .ended = $e | .transcript = $t else . end' \
    "$BL_SRC" >"$BL_DATA/events/claude-$1.jsonl"
}
bl_session bl-in-1 service 2026-07-25T10:00:00Z
bl_session bl-in-2 service 2026-07-10T10:00:00Z
bl_session bl-other acme 2026-07-20T10:00:00Z
bl_session bl-after service 2026-08-05T10:00:00Z
bl_session bl-old service 2026-06-01T10:00:00Z
bl_session bl-gone service 2026-07-15T10:00:00Z "$TEST_TMP/no-such-transcript.jsonl"
BL_STUB="$TEST_TMP/baseline-stub.sh"
cat >"$BL_STUB" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
printf 'x\n' >>"$BL_CALLS"
printf '%s\n' '{"findings":[{"category":"correction","summary":"교정","evidence":"e","harness_fix":"f","confidence":"high"}],"cost_usd":0.001}'
STUB
chmod +x "$BL_STUB"
BL_CALLS="$TEST_TMP/baseline-calls"
bl_calls() { if [[ -f "$BL_CALLS" ]]; then wc -l <"$BL_CALLS" | tr -d ' '; else printf '0\n'; fi; }
run_baseline() {
  HARNESS_METRICS_DIR="$BL_DATA" HM_DIGEST_CMD="$BL_STUB" BL_CALLS="$BL_CALLS" HM_DIGEST_MIN_TURNS=1 \
    HM_DIGEST_BUDGET_USD=0.2 "$ROOT/scripts/digest.sh" baseline "$@"
}
BL_RC=0
BL_OUT="$(run_baseline --project service --at 2026-08-01 2>"$TEST_TMP/baseline-err")" || BL_RC=$?
assert_eq "0" "$BL_RC" "baseline estimate exits 0"
BL_EST="$(printf '%s\n' "$BL_OUT" | head -n 1)"
assert_eq "baseline" "$(jq -r '.mode' <<<"$BL_EST")" "estimate is tagged baseline"
assert_eq "2" "$(jq -r '.targets' <<<"$BL_EST")" "only pre-install sessions of the project in N days are targets"
assert_eq "2" "$(jq -r '.planned' <<<"$BL_EST")" "planned is min(targets, max)"
assert_eq "30" "$(jq -r '.days' <<<"$BL_EST")" "baseline looks back 30 days by default"
assert_eq "1" "$(jq -r '.transcript_missing' <<<"$BL_EST")" "session without transcript is counted apart"
assert_eq "0.4" "$(jq -r '.est_max_usd' <<<"$BL_EST")" "cost cap is planned x budget"
assert_eq "2026-07-02" "$(jq -r '.since' <<<"$BL_EST")" "window starts N days before install"
assert_eq "2026-08-01" "$(jq -r '.until' <<<"$BL_EST")" "window ends at install"
assert_contains "$(<"$TEST_TMP/baseline-err")" "--yes" "estimate tells how to run"
assert_eq "0" "$(bl_calls)" "estimate never calls the model"
assert_eq "0" "$(find "$BL_DATA/digests" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')" "estimate writes no digest"
assert_eq "1" "$(run_baseline --project service --at 2026-08-01 --days 10 2>/dev/null | head -n 1 | jq -r '.targets')" "--days narrows the window"
bl_rc() { local rc=0; run_baseline --project service "$@" >/dev/null 2>&1 || rc=$?; printf '%s\n' "$rc"; }
assert_eq "2" "$(bl_rc --days 0)" "baseline rejects --days 0"
assert_eq "2" "$(bl_rc --max abc)" "baseline rejects --max abc"
assert_eq "2" "$(bl_rc --at 2026/01/01)" "baseline rejects a malformed --at"
assert_eq "2" "$(bl_rc --bogus)" "baseline rejects unknown arguments"
BL_NOROOT="$TEST_TMP/baseline-noroot"
mkdir -p "$BL_NOROOT"
BL_RC=0
run_baseline --root "$BL_NOROOT" --project service >/dev/null 2>&1 || BL_RC=$?
assert_eq "3" "$BL_RC" "baseline without install date exits 3"
assert_eq "0" "$(bl_calls)" "missing install date never calls the model"
bl_session bl-in-3 service 2026-07-20T10:00:00Z
BL_OUT="$(run_baseline --project service --at 2026-08-01 --max 2 --yes 2>/dev/null)"
assert_eq "3" "$(printf '%s\n' "$BL_OUT" | head -n 1 | jq -r '.targets')" "third pre-install session is a target"
assert_eq "2" "$(printf '%s\n' "$BL_OUT" | head -n 1 | jq -r '.planned')" "--max caps planned"
assert_contains "$(printf '%s\n' "$BL_OUT" | tail -n 1)" "정리 2, 실패 0" "baseline reports its run"
assert_eq "2" "$(bl_calls)" "baseline calls the model up to --max"
assert_file "$BL_DATA/digests/claude-bl-in-1.json"
assert_file "$BL_DATA/digests/claude-bl-in-3.json"
assert_eq "2" "$(jq -s '[.[] | select(.mode == "baseline")] | length' "$BL_DATA/digests/runs.jsonl")" "baseline runs are tagged"
BL_OUT="$(run_baseline --project service --at 2026-08-01 --max 2 --yes 2>/dev/null)"
assert_eq "1" "$(printf '%s\n' "$BL_OUT" | head -n 1 | jq -r '.targets')" "digested sessions are not targets again"
assert_eq "2" "$(printf '%s\n' "$BL_OUT" | head -n 1 | jq -r '.already_digested')" "digested sessions are counted"
assert_eq "3" "$(bl_calls)" "only the remaining session is digested"
assert_file "$BL_DATA/digests/claude-bl-in-2.json"
BL_OUT="$(run_baseline --project service --at 2026-08-01 --max 2 --yes 2>/dev/null)"
assert_eq "0" "$(printf '%s\n' "$BL_OUT" | head -n 1 | jq -r '.targets')" "nothing left after all are digested"
assert_eq "3" "$(bl_calls)" "third run calls the model no more"
assert_not_file "$BL_DATA/health.json"
BL_RUN="$(HARNESS_METRICS_DIR="$BL_DATA" HM_DIGEST_CMD="$BL_STUB" BL_CALLS="$BL_CALLS" HM_DIGEST_MIN_TURNS=1 \
  HM_DIGEST_LOOKBACK_DAYS=36500 HM_DIGEST_DAILY_MAX=1 "$ROOT/scripts/digest.sh" run)"
case "$BL_RUN" in *상한*) fail "baseline runs must not use the daily cap" ;; esac
assert_contains "$BL_RUN" "정리 1" "run digests within its own cap"
assert_eq "4" "$(bl_calls)" "run digests one session after baseline runs"
assert_contains "$(HARNESS_METRICS_DIR="$BL_DATA" HM_DIGEST_CMD="$BL_STUB" BL_CALLS="$BL_CALLS" HM_DIGEST_MIN_TURNS=1 \
  HM_DIGEST_LOOKBACK_DAYS=36500 HM_DIGEST_DAILY_MAX=1 "$ROOT/scripts/digest.sh" run)" "상한" "run hit its own daily cap"
bl_session bl-in-4 service 2026-07-05T10:00:00Z
assert_contains "$(run_baseline --project service --at 2026-08-01 --yes 2>/dev/null | tail -n 1)" "정리 1" "baseline ignores a full daily cap"
assert_eq "5" "$(bl_calls)" "baseline digests past the daily cap"
pass "LLM session digest baseline before install"

# 포기한 batch가 그 프로젝트의 자동 harvest를 영구히 막지 않는다(#964). 실제 큐로 batch를 만들고 trigger를 반복한다.
GA_DATA="$TEST_TMP/gave-up-data"
GA_Q="$GA_DATA/harvest-queue/p-ga-svc"
ga_event() { # $1=sid
  mkdir -p "$GA_DATA/events"
  jq -cn --arg sid "$1" '{kind:"session",v:1,project:"ga-svc",src:"claude",sid:$sid,started:"2026-12-01T00:00:00Z",ended:"2026-12-01T01:00:00Z"}' \
    >"$GA_DATA/events/claude-$1.jsonl"
  jq -cn '{kind:"error",n:1}' >>"$GA_DATA/events/claude-$1.jsonl"
  printf '%s\n' "$GA_DATA/events/claude-$1.jsonl"
}
ga_env() {
  HARNESS_METRICS_DIR="$GA_DATA" HM_HARVEST_SESSION_THRESHOLD=0 HM_HARVEST_ERROR_THRESHOLD=1 HM_HARVEST_ERROR_SESSION_THRESHOLD=1 \
    HM_HARVEST_CORRECTION_THRESHOLD=0 HM_HARVEST_GUARD_THRESHOLD=0 HM_HARVEST_PERMISSION_THRESHOLD=0 HM_HARVEST_INSIGHT_THRESHOLD=0 \
    HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=99 HM_HARVEST_AUTO_AGENT=claude HM_HARVEST_AUTO_FOREGROUND=1 \
    HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/gave-up-stub.out" "$@"
}
ga_queue() { ga_env "$ROOT/scripts/harvest-queue.sh" "$@"; }
ga_trigger() { ga_env "$ROOT/scripts/harvest-auto.sh" trigger "$1" "$AUTO_REPO" claude; }
ga_key() { printf '%s' "$1" | { shasum 2>/dev/null || sha1sum; } | cut -c1-12; }
ga_started() { jq -sr --arg b "$(ga_key "$1")" '[.[] | select(.event=="started" and .batch==$b)] | length' "$GA_DATA/harvest-auto/runs.jsonl"; }
GA_S1="$(ga_queue record "$(ga_event ga-s1)")"
GA_B1="$(jq -r '.batch_id' <<<"$GA_S1")"
GA_M1="$(jq -r '.markers[0]' "$GA_Q/analysis-batch.json")"
for _ in 1 2 3 4; do AUTO_STUB_MODE=fail ga_trigger "$GA_S1"; done
assert_eq "3" "$(ga_started "$GA_B1")" "a real failing batch runs three times"
assert_eq "gave_up" "$(jq -r '.result' "$GA_Q/auto-attempted-batch")" "then the real batch is given up"
assert_eq "skipped|gave_up|true" "$(jq -sr 'map(select(.event=="skipped")) | last | "\(.event)|\(.reason)|\(.at != null)"' "$GA_DATA/harvest-auto/runs.jsonl")" "the give-up is in the run log"
assert_not_file "$GA_Q/analysis-batch.json"
assert_file "$GA_Q/seen/$GA_M1"
assert_eq "$GA_B1|gave_up|3" "$(jq -sr 'last | "\(.batch_id)|\(.review.outcome)|\(.review.fails)"' "$GA_Q/review-history.jsonl")" "history keeps the given-up batch with its fails"
[[ "$(jq -sr 'last | .reviewed_at' "$GA_Q/review-history.jsonl")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]] || fail "given-up record has an ISO time"
assert_eq "false" "$(ga_queue status --project ga-svc | jq -r '.has_analysis_batch')" "given-up sessions do not form the batch again"
AUTO_STUB_MODE=fail ga_trigger "$GA_S1"
assert_eq "3" "$(ga_started "$GA_B1")" "a stale status of the given-up batch does not run it again"
ga_queue record "$(ga_event ga-s2)" >/dev/null
GA_S2="$(ga_queue status --project ga-svc)"
GA_B2="$(jq -r '.batch_id' <<<"$GA_S2")"
assert_eq "true" "$(jq -r '.has_analysis_batch' <<<"$GA_S2")" "a new session forms a new batch after the give-up"
[[ "$GA_B2" != "$GA_B1" ]] || fail "the new batch differs from the given-up one"
AUTO_STUB_MODE=fail ga_trigger "$GA_S2"
assert_eq "1" "$(ga_started "$GA_B2")" "the new batch runs on the next decision"
# 업데이트 전에 이미 gave_up으로 멈춘 큐: 다음 trigger가 batch를 풀고 에이전트를 띄우지 않는다.
jq -cn --arg b "$GA_B2" '{batch_id:$b,at:"2026-01-01T00:00:00Z",result:"gave_up",fails:3,auth_checked:true}' >"$GA_Q/auto-attempted-batch"
ga_trigger "$GA_S2"
assert_eq "1" "$(ga_started "$GA_B2")" "a batch already given up is not run"
assert_not_file "$GA_Q/analysis-batch.json"
assert_eq "$GA_B2|gave_up" "$(jq -sr 'last | "\(.batch_id)|\(.review.outcome)"' "$GA_Q/review-history.jsonl")" "a queue stuck before the update is released into history"
ga_queue record "$(ga_event ga-s3)" >/dev/null
assert_eq "true" "$(ga_queue status --project ga-svc | jq -r '.has_analysis_batch')" "the released queue forms a new batch"
pass "a given-up harvest batch no longer blocks the project queue"

# 임시·테스트 clone(origin이 로컬 경로, .claude/jobs/ 아래)은 project harvest 저장소로 쓰지 않는다(#1191).
# batch를 소모하지 않고 temp_clone_repo 사유를 한 번만 남기며, 같은 프로젝트의 정상 저장소가 있으면 그쪽에서 돈다.
TC_DATA="$TEST_TMP/temp-clone-data"
TC_LOCAL="$TEST_TMP/tc-local"
TC_JOBS="$TEST_TMP/.claude/jobs/x/tmp/realrun"
make_repo "$TC_LOCAL" "$TEST_TMP/tc-origin.git"
make_repo "$TC_JOBS" "https://example.com/acme/auto-svc.git"
for d in "$TC_LOCAL" "$TC_JOBS"; do
  mkdir -p "$d/.ai-harness"
  jq -n '{project_id:"auto-svc"}' >"$d/.ai-harness/harness.json"
done
tc_trigger() { # $1=project $2=batch $3=cwd
  HARNESS_METRICS_DIR="$TC_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_DAILY_MAX=99 \
    HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/tc-stub.out" \
    "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status "$1" "$2")" "$3" claude
}
tc_runs() { jq -sr "$1" "$TC_DATA/harvest-auto/runs.jsonl"; }
for c in "tc-local-svc|$TC_LOCAL" "tc-jobs-svc|$TC_JOBS"; do
  p="${c%%|*}"; d="${c#*|}"
  mkdir -p "$TC_DATA/harvest-queue/p-$p"
  jq -cn --arg p "$p" '{project:$p,batch_id:"b-tc"}' >"$TC_DATA/harvest-queue/p-$p/analysis-batch.json"
  tc_trigger "$p" b-tc "$d"
  tc_trigger "$p" b-tc "$d"
  assert_eq "0" "$(tc_runs '[.[] | select(.event == "started")] | length')" "$p: a temp clone does not start a harvest"
  assert_eq "1" "$(jq -sr --arg p "$p" '[.[] | select(.project == $p and .event == "skipped" and .reason == "temp_clone_repo")] | length' "$TC_DATA/harvest-auto/runs.jsonl")" "$p: the temp clone skip is logged once"
  assert_eq "$d" "$(jq -sr --arg p "$p" '[.[] | select(.project == $p)] | last | .cwd' "$TC_DATA/harvest-auto/runs.jsonl")" "$p: the skip records the cwd"
  assert_eq "temp_clone" "$(jq -r '.result' "$TC_DATA/harvest-queue/p-$p/auto-attempted-batch")" "$p: the marker keeps the batch for another look"
  assert_file "$TC_DATA/harvest-queue/p-$p/analysis-batch.json"
done
assert_not_file "$TEST_TMP/tc-stub.out"
# 대체 저장소: batch 세션은 임시 clone에 있고, 같은 project_id의 정상 저장소 세션 기록이 있으면 그 저장소에서 돈다.
TC3_DATA="$TEST_TMP/temp-clone-sweep"
mkdir -p "$TC3_DATA/events" "$TC3_DATA/harvest-queue/p-auto-svc"
jq -cn --arg cwd "$TC_LOCAL" '{kind:"session",src:"claude",sid:"tc-tmp",project:"auto-svc",cwd:$cwd}' >"$TC3_DATA/events/claude-tc-tmp.jsonl"
jq -cn --arg cwd "$AUTO_REPO" '{kind:"session",src:"claude",sid:"tc-real",project:"auto-svc",cwd:$cwd}' >"$TC3_DATA/events/claude-tc-real.jsonl"
jq -cn --arg ev "$TC3_DATA/events/claude-tc-tmp.jsonl" \
  '{project:"auto-svc",batch_id:"b-tc3",created_at:"2026-01-01T00:00:00Z",reasons:["errors"],event_files:[$ev]}' \
  >"$TC3_DATA/harvest-queue/p-auto-svc/analysis-batch.json"
HARNESS_METRICS_DIR="$TC3_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_DAILY_MAX=9 HM_HARVEST_GLOBAL_DAYS=0 \
  HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/tc3-stub.out" "$ROOT/scripts/harvest-auto.sh" sweep
assert_eq "$(git -C "$AUTO_REPO" rev-parse --show-toplevel)" "$(jq -sr '[.[] | select(.event == "started")] | last | .repo' "$TC3_DATA/harvest-auto/runs.jsonl")" "sweep runs in the project's real repo instead of the temp clone"
pass "auto harvest skips temp clones and prefers the project's real repo"

# origin이 원격 주소이면 형식과 무관하게(ssh 별칭·user@host:path·git://) 쓸 수 있는 저장소다(#1205).
# 허용 목록(git@*·ssh://·http(s)://) 밖이라는 이유로 임시 clone으로 오인해 harvest가 막히면 안 된다. 로컬 file:// origin만 skip한다.
RO_DATA="$TEST_TMP/remote-origin-data"
RO_ALIAS="$TEST_TMP/ro-alias"
RO_USERHOST="$TEST_TMP/ro-userhost"
RO_GIT="$TEST_TMP/ro-gitproto"
RO_FILE="$TEST_TMP/ro-file"
make_repo "$RO_ALIAS" "github-work:org/repo"
make_repo "$RO_USERHOST" "user@host.example.com:org/repo.git"
make_repo "$RO_GIT" "git://example.com/org/repo.git"
make_repo "$RO_FILE" "file://$TEST_TMP/ro-origin.git"
ro_trigger() { # $1=project $2=batch $3=cwd
  HARNESS_METRICS_DIR="$RO_DATA" HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_AUTO_DAILY_MAX=99 \
    HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/ro-stub.out" \
    "$ROOT/scripts/harvest-auto.sh" trigger "$(auto_status "$1" "$2")" "$3" claude
}
ro_count() { # $1=project $2=jq 조건
  jq -sr --arg p "$1" "[.[] | select(.project == \$p and $2)] | length" "$RO_DATA/harvest-auto/runs.jsonl" 2>/dev/null || printf '0'
}
for c in "ro-alias-svc|$RO_ALIAS" "ro-userhost-svc|$RO_USERHOST" "ro-git-svc|$RO_GIT" "ro-file-svc|$RO_FILE"; do
  p="${c%%|*}"; d="${c#*|}"
  mkdir -p "$d/.ai-harness" "$RO_DATA/harvest-queue/p-$p"
  jq -n --arg p "$p" '{project_id:$p}' >"$d/.ai-harness/harness.json"
  jq -cn --arg p "$p" '{project:$p,batch_id:"b-ro"}' >"$RO_DATA/harvest-queue/p-$p/analysis-batch.json"
  ro_trigger "$p" b-ro "$d"
done
for p in ro-alias-svc ro-userhost-svc ro-git-svc; do
  assert_eq "0" "$(ro_count "$p" '.event == "skipped" and .reason == "temp_clone_repo"')" "$p: a remote origin is not a temp clone"
  assert_eq "1" "$(ro_count "$p" '.event == "started"')" "$p: a remote origin repo starts the harvest"
done
assert_eq "1" "$(ro_count ro-file-svc '.event == "skipped" and .reason == "temp_clone_repo"')" "ro-file-svc: a file:// origin is a temp clone"
assert_eq "0" "$(ro_count ro-file-svc '.event == "started"')" "ro-file-svc: a file:// origin does not start a harvest"
pass "auto harvest treats non-http remote origins as usable repos and skips only local origins"

# 사람에게 넘긴(left_for_user) project batch는 다시 돌리지 않고, 정해진 시간이 지나면 큐에서 푼다(#1191).
# 업데이트 전에 launched로 남은 같은 상태의 batch도 실행 기록의 finished로 알아보고 푼다.
LF_DATA="$TEST_TMP/left-data"
LF_Q="$LF_DATA/harvest-queue/p-lf-svc"
lf_event() { # $1=sid
  mkdir -p "$LF_DATA/events"
  jq -cn --arg sid "$1" --arg cwd "$AUTO_REPO" '{kind:"session",v:1,project:"lf-svc",src:"claude",sid:$sid,cwd:$cwd,started:"2026-12-01T00:00:00Z",ended:"2026-12-01T01:00:00Z"}' \
    >"$LF_DATA/events/claude-$1.jsonl"
  jq -cn '{kind:"error",n:1}' >>"$LF_DATA/events/claude-$1.jsonl"
  printf '%s\n' "$LF_DATA/events/claude-$1.jsonl"
}
lf_env() {
  HARNESS_METRICS_DIR="$LF_DATA" HM_HARVEST_SESSION_THRESHOLD=0 HM_HARVEST_ERROR_THRESHOLD=1 HM_HARVEST_ERROR_SESSION_THRESHOLD=1 \
    HM_HARVEST_CORRECTION_THRESHOLD=0 HM_HARVEST_GUARD_THRESHOLD=0 HM_HARVEST_PERMISSION_THRESHOLD=0 HM_HARVEST_INSIGHT_THRESHOLD=0 \
    HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=99 HM_HARVEST_AUTO_AGENT=claude HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_GLOBAL_DAYS=0 \
    HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$TEST_TMP/left-stub.out" "$@"
}
lf_queue() { lf_env "$ROOT/scripts/harvest-queue.sh" "$@"; }
lf_trigger() { lf_env "$ROOT/scripts/harvest-auto.sh" trigger "$1" "$AUTO_REPO" claude; }
lf_started() { jq -sr --arg b "$(ga_key "$1")" '[.[] | select(.event=="started" and .batch==$b)] | length' "$LF_DATA/harvest-auto/runs.jsonl"; }
LF_S1="$(lf_queue record "$(lf_event lf-s1)")"
LF_B1="$(jq -r '.batch_id' <<<"$LF_S1")"
LF_M1="$(jq -r '.markers[0]' "$LF_Q/analysis-batch.json")"
lf_trigger "$LF_S1"
assert_eq "1" "$(lf_started "$LF_B1")" "the batch runs once"
assert_eq "left_for_user|$LF_B1" "$(jq -r '"\(.result)|\(.batch_id)"' "$LF_Q/auto-attempted-batch")" "a project run left for the user is marked left_for_user"
lf_trigger "$LF_S1"
assert_eq "1" "$(lf_started "$LF_B1")" "a left_for_user batch is not run again before the release time"
assert_file "$LF_Q/analysis-batch.json"
HM_HARVEST_AUTO_LEFT_RELEASE_HOURS=0 lf_trigger "$LF_S1"
assert_eq "1" "$(lf_started "$LF_B1")" "releasing does not run the batch again"
assert_not_file "$LF_Q/analysis-batch.json"
assert_file "$LF_Q/seen/$LF_M1"
assert_eq "$LF_B1|left_for_user" "$(jq -sr 'last | "\(.batch_id)|\(.review.outcome)"' "$LF_Q/review-history.jsonl")" "history keeps that the batch was left for the user"
# 업데이트 전에 멈춘 큐: finished 기록이 없는 launched는 그대로 두고, finished가 left_for_user면 그 시각 기준으로 푼다.
LF_S2="$(lf_queue record "$(lf_event lf-s2)")"
LF_B2="$(jq -r '.batch_id' <<<"$LF_S2")"
[[ "$LF_B2" != "$LF_B1" ]] || fail "a new session forms a new batch after the release"
jq -cn --arg b "$LF_B2" '{batch_id:$b,at:"2026-01-01T00:00:00Z",result:"launched",fails:0,auth_checked:true}' >"$LF_Q/auto-attempted-batch"
lf_env "$ROOT/scripts/harvest-auto.sh" sweep
assert_file "$LF_Q/analysis-batch.json"
assert_eq "launched" "$(jq -r '.result' "$LF_Q/auto-attempted-batch")" "a launched batch without a finished record is left alone"
jq -cn --arg b "$(ga_key "$LF_B2")" '{at:"2026-01-01T00:00:00Z",event:"finished",project:"lf-svc",batch:$b,scope:"project",result:"left_for_user",exit_code:0}' \
  >>"$LF_DATA/harvest-auto/runs.jsonl"
lf_env "$ROOT/scripts/harvest-auto.sh" sweep
assert_not_file "$LF_Q/analysis-batch.json"
assert_eq "0" "$(lf_started "$LF_B2")" "the stuck batch is released without running"
assert_eq "$LF_B2|left_for_user" "$(jq -sr 'last | "\(.batch_id)|\(.review.outcome)"' "$LF_Q/review-history.jsonl")" "the stuck batch is released into history"
# give-up은 gave_up·left_for_user만 받는다.
GU_RC=0
HARNESS_METRICS_DIR="$LF_DATA" "$ROOT/scripts/harvest-queue.sh" give-up --project lf-svc --batch-id b --fails 0 --outcome bogus >/dev/null 2>&1 || GU_RC=$?
assert_eq "2" "$GU_RC" "give-up rejects an unknown outcome"
pass "a left_for_user harvest batch is released after a while without running again"

# plugin-root 갱신(#1211): shim은 실행 때마다 가장 새 설치본을 찾지만 기록(plugin-root)은 install 때만 써서, 플러그인을 업데이트하고
# 옛 버전이 지워지면 최신 설치본이 있어도 기록이 죽은 경로로 남았다. 최신을 찾았고 기록이 비었거나 죽었거나 캐시 경로면 다시 쓴다.
PR2_DATA="$TEST_TMP/pr2-data"
PR2_AGENTS="$TEST_TMP/pr2-agents"
PR2_HOME="$TEST_TMP/pr2-home"
PR2_CACHE="$PR2_HOME/.claude/plugins/cache/ai-harness/ai-harness"
pr2_schedule() {
  HARNESS_METRICS_DIR="$PR2_DATA" HM_LAUNCH_AGENTS_DIR="$PR2_AGENTS" HM_SCHEDULE_NO_LAUNCHCTL=1 "$ROOT/scripts/schedule.sh" "$@"
}
pr2_shim() { # 검색 home → shim 출력
  HARNESS_METRICS_DIR="$PR2_DATA" HM_PLUGIN_SEARCH_HOME="$1" HM_BACKFILL_INTERVAL_HOURS=0 /bin/bash "$PR2_DATA/bin/run-due.sh"
}
if [[ "$(uname -s)" == "Darwin" ]]; then
  for version in 0.30.0 0.31.0; do
    mkdir -p "$PR2_CACHE/$version/scripts"
    printf '#!/bin/bash\necho "due %s"\n' "$version" >"$PR2_CACHE/$version/scripts/backfill-due.sh"
    chmod +x "$PR2_CACHE/$version/scripts/backfill-due.sh"
  done
  pr2_schedule install >/dev/null
  printf '%s\n' "$PR2_CACHE/0.30.0" >"$PR2_DATA/bin/plugin-root"
  pr2_shim "$PR2_HOME" >/dev/null
  assert_eq "$PR2_CACHE/0.31.0" "$(<"$PR2_DATA/bin/plugin-root")" "shim rewrites a cache plugin-root to the newest installed plugin"
  find "$PR2_CACHE/0.30.0" -depth -delete
  assert_contains "$(pr2_shim "$TEST_TMP/pr2-empty-home")" " run $PR2_CACHE/0.31.0" "shim falls back to the refreshed plugin root once the old install is gone"
  : >"$PR2_DATA/bin/plugin-root"
  pr2_shim "$PR2_HOME" >/dev/null
  assert_eq "$PR2_CACHE/0.31.0" "$(<"$PR2_DATA/bin/plugin-root")" "shim rewrites an empty plugin-root"
  printf '%s\n' "$PR2_CACHE/0.29.0" >"$PR2_DATA/bin/plugin-root"
  pr2_shim "$PR2_HOME" >/dev/null
  assert_eq "$PR2_CACHE/0.31.0" "$(<"$PR2_DATA/bin/plugin-root")" "shim rewrites a dead cache plugin-root"
  pr2_schedule uninstall >/dev/null
fi
pass "launchd shim refreshes a stale plugin-root"

# 개발 체크아웃(캐시 밖의 살아 있는 경로)을 기록해 둔 사용자는 설치본이 있어도 기록이 바뀌면 안 된다.
if [[ "$(uname -s)" == "Darwin" ]]; then
  PR3_DEV="$TEST_TMP/pr3-dev-checkout"
  mkdir -p "$PR3_DEV/scripts"
  printf '#!/bin/bash\necho "due dev"\n' >"$PR3_DEV/scripts/backfill-due.sh"
  chmod +x "$PR3_DEV/scripts/backfill-due.sh"
  mkdir -p "$PR2_CACHE/0.31.0/scripts"
  printf '#!/bin/bash\necho "due 0.31.0"\n' >"$PR2_CACHE/0.31.0/scripts/backfill-due.sh"
  chmod +x "$PR2_CACHE/0.31.0/scripts/backfill-due.sh"
  pr2_schedule install >/dev/null
  printf '%s\n' "$PR3_DEV" >"$PR2_DATA/bin/plugin-root"
  pr2_shim "$PR2_HOME" >/dev/null
  assert_eq "$PR3_DEV" "$(<"$PR2_DATA/bin/plugin-root")" "shim keeps a live development-checkout plugin-root"
  pr2_schedule uninstall >/dev/null
fi
pass "launchd shim keeps a development-checkout plugin-root"

# install이 기록하는 경로: 프로필 디렉터리(.claude/plugins가 검색 home으로 가는 symlink)로 실행해도 검색 home 기준 경로를 기록한다.
if [[ "$(uname -s)" == "Darwin" ]]; then
  PR4_SEARCH="$TEST_TMP/pr4-search"
  PR4_PROFILE="$TEST_TMP/pr4-profile"
  mkdir -p "$PR4_SEARCH/.claude/plugins/cache/ai-harness/ai-harness/0.31.0" "$PR4_PROFILE/.claude"
  cp -R "$ROOT/scripts" "$PR4_SEARCH/.claude/plugins/cache/ai-harness/ai-harness/0.31.0/scripts"
  ln -s "$PR4_SEARCH/.claude/plugins" "$PR4_PROFILE/.claude/plugins"
  HARNESS_METRICS_DIR="$PR2_DATA" HM_LAUNCH_AGENTS_DIR="$PR2_AGENTS" HM_SCHEDULE_NO_LAUNCHCTL=1 HM_PLUGIN_SEARCH_HOME="$PR4_SEARCH" \
    "$PR4_PROFILE/.claude/plugins/cache/ai-harness/ai-harness/0.31.0/scripts/schedule.sh" install >/dev/null
  assert_eq "$PR4_SEARCH/.claude/plugins/cache/ai-harness/ai-harness/0.31.0" "$(<"$PR2_DATA/bin/plugin-root")" "install records the search-home path instead of the profile symlink path"
  pr2_schedule uninstall >/dev/null
fi
pass "schedule install records the plugin cache path under the search home"

# 세션 수로만 만든 batch(reasons ["sessions"], 표시 sessions_only)는 뒤에 교정·오류 등 신호 세션이 쌓여도 다시 판정되지 않아 큐가 영구히 멈췄다(#1253).
# 실제 큐로 batch를 만들고 trigger·sweep을 반복한다. 세션 2개가 batch 기준, 신호는 항목마다 2건·2세션이 기준이다.
rj_init() { # $1=이름 — 시나리오마다 자기 데이터 폴더·프로젝트를 쓴다
  RJ_NAME="$1"; RJ_DATA="$TEST_TMP/rj-$1-data"; RJ_PROJ="rj-$1"; RJ_Q="$RJ_DATA/harvest-queue/p-rj-$1"
  RJ_OUT="$TEST_TMP/rj-$1-stub.out"; RJ_SO=0
  RJ_CORR=0; RJ_ERR=0; RJ_GUARD=0; RJ_PERM=0; RJ_INS=0
}
rj_env() {
  env -u HM_HARVEST_RUNNING HARNESS_METRICS_DIR="$RJ_DATA" HM_HARVEST_SESSION_THRESHOLD=2 \
    HM_HARVEST_CORRECTION_THRESHOLD="$RJ_CORR" HM_HARVEST_CORRECTION_SESSION_THRESHOLD=2 \
    HM_HARVEST_ERROR_THRESHOLD="$RJ_ERR" HM_HARVEST_ERROR_SESSION_THRESHOLD=2 \
    HM_HARVEST_GUARD_THRESHOLD="$RJ_GUARD" HM_HARVEST_GUARD_SESSION_THRESHOLD=2 \
    HM_HARVEST_PERMISSION_THRESHOLD="$RJ_PERM" HM_HARVEST_PERMISSION_SESSION_THRESHOLD=2 \
    HM_HARVEST_INSIGHT_THRESHOLD="$RJ_INS" HM_HARVEST_INSIGHT_SESSION_THRESHOLD=2 \
    HM_HARVEST_AUTO=1 HM_HARVEST_AUTO_DAILY_MAX=99 HM_HARVEST_AUTO_AGENT=claude HM_HARVEST_AUTO_FOREGROUND=1 HM_HARVEST_GLOBAL_DAYS=0 \
    HM_HARVEST_AUTO_SESSIONS_ONLY="$RJ_SO" HM_HARVEST_AUTO_CMD="$AUTO_STUB" AUTO_STUB_OUT="$RJ_OUT" "$@"
}
rj_queue() { rj_env "$ROOT/scripts/harvest-queue.sh" "$@"; }
rj_trigger() { rj_env "$ROOT/scripts/harvest-auto.sh" trigger "$1" "$AUTO_REPO" claude; }
rj_sweep() { rj_env "$ROOT/scripts/harvest-auto.sh" sweep; }
rj_event() { # $1=sid [$2=error|guard_block|permission_deny] → 이벤트 파일 경로
  local f="$RJ_DATA/events/claude-$1.jsonl"
  mkdir -p "$RJ_DATA/events"
  jq -cn --arg sid "$1" --arg p "$RJ_PROJ" --arg cwd "$AUTO_REPO" \
    '{kind:"session",v:1,project:$p,src:"claude",sid:$sid,cwd:$cwd,started:"2026-12-01T00:00:00Z",ended:"2026-12-01T01:00:00Z"}' >"$f"
  [[ -z "${2:-}" ]] || jq -cn --arg k "$2" '{kind:$k,n:1}' >>"$f"
  printf '%s\n' "$f"
}
rj_record() { # $1=sid $2=none|error|guard_block|permission_deny|correction|insight → 큐 status JSON
  local kind=""
  mkdir -p "$RJ_DATA/digests"
  case "$2" in
    correction | insight)
      jq -cn --arg c "$([[ "$2" == correction ]] && echo correction || echo missing_context)" \
        '{v:2,findings:[{category:$c,summary:"s",evidence:"e",harness_fix:"f",confidence:"high"}]}' >"$RJ_DATA/digests/claude-$1.json"
      ;;
    error | guard_block | permission_deny) kind="$2" ;;
  esac
  rj_queue record "$(rj_event "$1" "$kind")"
}
rj_stub_count() {
  if [[ -f "$RJ_OUT" ]]; then wc -l <"$RJ_OUT" | tr -d ' '; else echo 0; fi
}
rj_skips() { # runs.jsonl의 sessions_only 건너뜀 줄 수
  if [[ -f "$RJ_DATA/harvest-auto/runs.jsonl" ]]; then
    jq -sr '[.[] | select(.event == "skipped" and .reason == "sessions_only")] | length' "$RJ_DATA/harvest-auto/runs.jsonl"
  else
    echo 0
  fi
}
rj_batch_id() { jq -r '.batch_id' "$RJ_Q/analysis-batch.json"; }
rj_marker() { jq -r '"\(.batch_id)|\(.result)"' "$RJ_Q/auto-attempted-batch"; }
rj_build() { # sessions_only batch를 만들고 trigger가 표시를 남기게 한다
  rj_record "$RJ_NAME-a" none >/dev/null
  RJ_S0="$(rj_record "$RJ_NAME-b" none)"
  RJ_B0="$(jq -r '.batch_id' <<<"$RJ_S0")"
  assert_eq '["sessions"]' "$(jq -c '.reasons' <<<"$RJ_S0")" "$RJ_NAME: the session count alone forms the batch"
  rj_trigger "$RJ_S0"
  assert_eq "$RJ_B0|sessions_only" "$(rj_marker)" "$RJ_NAME: the sessions-only batch is marked sessions_only"
  assert_eq "1" "$(rj_skips)" "$RJ_NAME: one sessions_only skip is logged"
  assert_eq "0" "$(rj_stub_count)" "$RJ_NAME: a sessions-only batch is not launched"
  cp "$RJ_Q/analysis-batch.json" "$RJ_DATA/batch0.json"
}

# (c) 신호 없는 세션만 더 쌓이면 batch·표시·실행 기록이 그대로다. 세션은 seen으로 가지 않는다. (수정 전에도 통과하는 가드)
rj_init nosignal
rj_build
rj_ST="$(rj_record rj-nosignal-c none)"
rj_ST="$(rj_record rj-nosignal-d none)"
for _ in 1 2 3; do
  rj_trigger "$rj_ST"
  rj_sweep
done
assert_eq "0" "$(rj_stub_count)" "nosignal: sessions without signals never launch the batch"
assert_eq "$RJ_B0" "$(rj_batch_id)" "nosignal: batch_id stays the same"
cmp -s "$RJ_DATA/batch0.json" "$RJ_Q/analysis-batch.json" || fail "nosignal: analysis-batch.json (created_at, markers) must stay untouched"
assert_eq "$RJ_B0|sessions_only" "$(rj_marker)" "nosignal: the marker stays sessions_only"
assert_eq "1" "$(rj_skips)" "nosignal: the sessions_only skip is logged exactly once"
assert_eq "4" "$(find "$RJ_Q/sessions" -type f -name '*.json' | wc -l | tr -d ' ')" "nosignal: pending sessions stay pending"
assert_eq "0" "$(find "$RJ_Q/seen" -type f 2>/dev/null | wc -l | tr -d ' ')" "nosignal: no session moves to seen"
pass "a sessions-only batch without any new signal is neither re-judged nor re-logged"

# (d) 이미 실행했거나 신호로 만든 batch는 새 신호 세션이 쌓여도 고정이다. (수정 전에도 통과하는 가드)
rj_init fixed
RJ_ERR=2
rj_build
jq -cn --arg b "$RJ_B0" '{batch_id:$b,at:"2026-12-01T00:00:00Z",result:"launched",fails:0,auth_checked:true}' >"$RJ_Q/auto-attempted-batch"
rj_record rj-fixed-e1 error >/dev/null
rj_ST="$(rj_record rj-fixed-e2 error)"
rj_trigger "$rj_ST"
rj_sweep
cmp -s "$RJ_DATA/batch0.json" "$RJ_Q/analysis-batch.json" || fail "fixed: a launched batch must keep batch_id, markers and reasons"
assert_eq "$RJ_B0|launched" "$(rj_marker)" "fixed: the launched marker stays"
assert_eq "0" "$(rj_stub_count)" "fixed: a launched batch does not run again"
rj_init fixederr
RJ_ERR=2
rj_record rj-fixederr-a error >/dev/null
RJ_S0="$(rj_record rj-fixederr-b error)"
assert_eq "true" "$(jq -r '.reasons | index("errors") != null' <<<"$RJ_S0")" "fixederr: errors form the batch"
rj_trigger "$RJ_S0"
assert_eq "1" "$(rj_stub_count)" "fixederr: the errors batch runs"
cp "$RJ_Q/analysis-batch.json" "$RJ_DATA/batch0.json"
RJ_CORR=2
rj_record rj-fixederr-c correction >/dev/null
rj_ST="$(rj_record rj-fixederr-d correction)"
rj_trigger "$rj_ST"
rj_sweep
cmp -s "$RJ_DATA/batch0.json" "$RJ_Q/analysis-batch.json" || fail "fixederr: a batch with errors must keep batch_id, markers and reasons"
assert_eq "1" "$(rj_stub_count)" "fixederr: no second run for the fixed batch"
pass "launched batches and batches formed by a signal are not re-judged"

# (f) HM_HARVEST_AUTO_SESSIONS_ONLY=1이면 세션 수만 넘은 batch도 바로 실행한다. (수정 전에도 통과하는 가드)
rj_init soon
RJ_SO=1
rj_record rj-soon-a none >/dev/null
RJ_S0="$(rj_record rj-soon-b none)"
assert_eq '["sessions"]' "$(jq -c '.reasons' <<<"$RJ_S0")" "soon: the session count alone forms the batch"
rj_trigger "$RJ_S0"
assert_eq "1" "$(rj_stub_count)" "soon: SESSIONS_ONLY=1 launches the sessions-only batch at once"
assert_eq "0" "$(rj_skips)" "soon: no sessions_only skip is logged"
assert_eq "$(jq -r '.batch_id' <<<"$RJ_S0")" "$(jq -r '.batch_id' "$RJ_Q/auto-attempted-batch")" "soon: the marker holds the launched batch"
pass "SESSIONS_ONLY=1 still launches a sessions-only batch immediately"

# (a) 교정 신호가 뒤늦게 쌓이면 sessions_only batch를 다시 판정해 새 batch로 바꾸고 한 번 실행한다(#1253).
rj_init corr
RJ_CORR=2
rj_build
rj_ST="$(rj_record rj-corr-c correction)"
rj_trigger "$rj_ST"
assert_eq "0" "$(rj_stub_count)" "corr: one correction session is below the thresholds, nothing runs"
assert_eq "$RJ_B0" "$(rj_batch_id)" "corr: the batch stays while the signal is below the thresholds"
rj_ST="$(rj_record rj-corr-d correction)"
rj_trigger "$rj_ST"
assert_eq "true" "$(jq -r '.reasons | index("corrections") != null' "$RJ_Q/analysis-batch.json")" "corr: the batch is re-judged with the corrections reason"
[[ "$(rj_batch_id)" != "$RJ_B0" ]] || fail "corr: the re-judged batch gets a new batch_id"
assert_eq "1" "$(rj_stub_count)" "corr: the re-judged batch runs once"
assert_eq "$(rj_batch_id)" "$(jq -r '.batch_id' "$RJ_Q/auto-attempted-batch")" "corr: the marker follows the new batch"
rj_trigger "$rj_ST"
rj_sweep
assert_eq "1" "$(rj_stub_count)" "corr: the new batch does not run twice"
pass "a sessions-only batch is re-judged and launched when correction signals arrive"

# (b) 오류·가드 차단·권한 거부·insights도 같은 방식으로 다시 판정한다.
for rj_kind in errors:error guard:guard_block permission:permission_deny insights:insight; do
  rj_init "k-${rj_kind%%:*}"
  case "${rj_kind%%:*}" in
    errors) RJ_ERR=2; rj_reason=errors ;;
    guard) RJ_GUARD=2; rj_reason=guard_blocks ;;
    permission) RJ_PERM=2; rj_reason=permission_denials ;;
    insights) RJ_INS=2; rj_reason=insights ;;
  esac
  rj_build
  rj_record "$RJ_NAME-c" "${rj_kind#*:}" >/dev/null
  rj_ST="$(rj_record "$RJ_NAME-d" "${rj_kind#*:}")"
  rj_trigger "$rj_ST"
  assert_eq "true" "$(jq -r --arg r "$rj_reason" '.reasons | index($r) != null' "$RJ_Q/analysis-batch.json")" "$RJ_NAME: the batch is re-judged with the $rj_reason reason"
  [[ "$(rj_batch_id)" != "$RJ_B0" ]] || fail "$RJ_NAME: the re-judged batch gets a new batch_id"
  assert_eq "1" "$(rj_stub_count)" "$RJ_NAME: the re-judged batch runs once"
done
pass "errors, guard blocks, permission denials and insights re-judge a sessions-only batch"

# (e) 업데이트 전에 sessions_only로 멈춘 큐: trigger 없이 sweep 한 번이 다시 판정해 실행한다.
rj_init stuck
RJ_ERR=2
rj_record rj-stuck-a none >/dev/null
RJ_S0="$(rj_record rj-stuck-b none)"
RJ_B0="$(jq -r '.batch_id' <<<"$RJ_S0")"
jq -cn --arg b "$RJ_B0" '{batch_id:$b,at:"2026-12-01T00:00:00Z",result:"sessions_only",fails:0,auth_checked:true}' >"$RJ_Q/auto-attempted-batch"
rj_record rj-stuck-c error >/dev/null
rj_record rj-stuck-d error >/dev/null
assert_eq '["sessions"]' "$(jq -c '.reasons' "$RJ_Q/analysis-batch.json")" "stuck: the old batch is still sessions-only before the sweep"
rj_sweep
assert_eq "true" "$(jq -r '.reasons | index("errors") != null' "$RJ_Q/analysis-batch.json")" "stuck: one sweep re-judges the batch with the errors reason"
assert_eq "1" "$(rj_stub_count)" "stuck: that sweep launches the re-judged batch"
rj_sweep
assert_eq "1" "$(rj_stub_count)" "stuck: the next sweep does not run it again"
pass "a sessions_only queue stuck before the update is re-judged by one sweep"

# reevaluate CLI: 지금 batch가 없으면 일반 판정이고, batch가 없는데 만들지 않는다.
RJ_EMPTY="$TEST_TMP/rj-empty-data"
mkdir -p "$RJ_EMPTY"
RJ_CLI_RC=0
RJ_CLI_OUT="$(HARNESS_METRICS_DIR="$RJ_EMPTY" "$ROOT/scripts/harvest-queue.sh" reevaluate --project demo --batch-id none 2>/dev/null)" || RJ_CLI_RC=$?
assert_eq "0" "$RJ_CLI_RC" "reevaluate without a batch exits 0"
assert_eq "false" "$(jq -r '.has_analysis_batch' <<<"$RJ_CLI_OUT")" "reevaluate without a batch reports has_analysis_batch false"
assert_not_file "$RJ_EMPTY/harvest-queue/p-demo/analysis-batch.json"
pass "harvest-queue reevaluate on an empty queue evaluates normally and creates no batch"

finish_tests
