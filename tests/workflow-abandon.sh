#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — abandon 명령(#431): 더 이어 가지 않는 실행을 에이전트 없이 abandoned로 끝내고 사유·시각을 이력에 남긴다.
# abandoned 실행은 resume·approve·revise가 거부하고 status·ps·wait이 끝남으로 보이며, 실행 폴더와 이력은 남는다.
# 실행: bash tests/run.sh workflow-abandon
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
state_of() { jq -r "$2" "$(find "$DRIVER_TMP/runs" -path "*/$1/state.json" | head -n 1)"; } # run-id jq-filter
fake_calls() { wc -l <"$FAKE_LOG" | tr -d ' '; }
progress_lines() { wc -l <"$(run_dir)/progress.log" | tr -d ' '; }
OUT_CWD="$TEST_TMP/not-a-repo"
mkdir -p "$OUT_CWD"
outside() { # args... → OUT_RC, OUT_TEXT. 저장소가 아닌 cwd에서 --repo 없이 러너를 부른다
  OUT_RC=0
  OUT_TEXT="$(cd "$OUT_CWD" && HARNESS_METRICS_DIR="$DRIVER_TMP/data" HM_FEATURE_RUNS_DIR="$DRIVER_TMP/runs" bash "$DRIVER" "$@" 2>&1 </dev/null)" || OUT_RC=$?
}
use_repo() { # name → 그 저장소의 hang 시나리오로 driver·run_state를 맞춘다
  DRIVER_REPO="$(git -C "$DRIVER_TMP/repo-$1" rev-parse --show-toplevel)"
  FAKE_LOG="$DRIVER_TMP/$1.log"
  FAKE_SCENARIO=hang
}
start_hang() { # name → discover 노드에서 버티는 런을 백그라운드로 띄우고, 노드 자식 그룹이 기록될 때까지 기다린다(workflow-stop.sh와 같은 패턴)
  new_driver_repo "$1"
  use_repo "$1"
  touch "$FAKE_LOG.hold"
  LC_ALL=C TZ=UTC driver start --runtime codex --request "add feature" >/dev/null 2>&1 &
  local child=""
  for _ in $(seq 1 50); do
    child="$(run_state '.process.child_pgid // ""' 2>/dev/null || true)"
    [[ -z "$child" ]] || return 0
    sleep 0.2
  done
  fail "the runner for $1 did not record its node process group within 10s"
}

# A1. 승인 대기에서 멈춘 실행을 abandon하면 에이전트를 부르지 않고 abandoned로 바꾸고 사유·시각을 상태와 이력에 남긴다.
new_driver_repo abn
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval ($DRIVER_OUT)"
ABN_ID="$(run_state .run_id)" ABN_DIR="$(run_dir)"
ABN_HISTORY="$(run_state '.history | length')" ABN_CALLS="$(fake_calls)"
ABN_FILES="$(cd "$ABN_DIR" && find . -type f | sort)"
ABN_REASON="superseded by a new run"
driver abandon --reason "$ABN_REASON"
assert_eq "0" "$DRIVER_RC" "abandon of a run waiting for approval exits 0 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "abandoned run $ABN_ID at approval" "abandon says which run ended at which node"
assert_eq "abandoned:$ABN_REASON:approval:waiting_approval:false" \
  "$(run_state '"\(.status):\(.abandoned.reason):\(.abandoned.node):\(.abandoned.from_status):\(has("process"))"')" "the state records abandoned, reason, node, and the status it left, without a process record"
[[ "$(run_state .abandoned.at)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || fail "abandoned.at is a UTC ISO time ($(run_state .abandoned.at))"
assert_eq "$((ABN_HISTORY + 1))" "$(run_state '.history | length')" "abandon adds one history entry"
assert_eq "approval:abandoned:approval:$ABN_REASON:$(run_state .abandoned.at)" \
  "$(run_state '.history[-1] | "\(.from):\(.outcome):\(.to):\(.reason):\(.at)"')" "the history entry keeps the from/outcome/to/at shape and adds the reason"
assert_eq "$ABN_CALLS" "$(fake_calls)" "abandon calls no agent"
pass "abandon marks a waiting run abandoned with reason and time in state and history, without calling an agent"

# A2. abandoned 실행은 resume·approve·revise가 2와 안내로 거부한다. 상태·progress.log를 바꾸지 않고 에이전트를 부르지 않는다.
ABN_PROGRESS="$(progress_lines)"
for abn_cmd in "resume" "resume --accept-changes" "approve" "revise --feedback x"; do
  # shellcheck disable=SC2086  # 명령과 옵션을 낱말로 나눠 넘긴다
  driver $abn_cmd
  assert_eq "2" "$DRIVER_RC" "$abn_cmd of an abandoned run exits 2 ($DRIVER_OUT)"
  assert_contains "$DRIVER_OUT" "was abandoned" "$abn_cmd says the run was abandoned"
  assert_contains "$DRIVER_OUT" "$ABN_REASON" "$abn_cmd shows the reason"
  assert_contains "$DRIVER_OUT" "start a new run" "$abn_cmd points to a new run"
  assert_eq "abandoned:$ABN_CALLS:$ABN_PROGRESS" "$(run_state .status):$(fake_calls):$(progress_lines)" "$abn_cmd leaves state, agents, and progress.log alone"
done
pass "resume, approve, and revise refuse an abandoned run and change nothing"

# A3. 실행 폴더와 이력은 남고, status는 끝난 실행으로 보인다.
assert_file "$ABN_DIR/state.json"
assert_file "$ABN_DIR/progress.log"
assert_file "$ABN_DIR/brief.json"
assert_eq "" "$(comm -23 <(printf '%s\n' "$ABN_FILES") <(cd "$ABN_DIR" && find . -type f | sort))" "every file from before the abandon is still in the run folder"
driver status
assert_eq "0" "$DRIVER_RC" "status of an abandoned run exits 0"
assert_contains "$DRIVER_OUT" "status abandoned" "the status head line says abandoned"
assert_contains "$DRIVER_OUT" "approval --abandoned--> approval" "the history shows the abandon"
assert_contains "$DRIVER_OUT" "abandoned at approval" "status says where the run was abandoned"
assert_contains "$DRIVER_OUT" "$ABN_REASON; this run is over" "status shows the reason and that the run is over"
[[ "$DRIVER_OUT" != *"continue with resume"* ]] || fail "status of an abandoned run does not point to resume"
pass "an abandoned run keeps its folder and history, and status shows it as over"

# A4. ps 기본 목록과 --line에는 없고 --all에만 abandoned로 보인다.
outside ps
assert_eq "0" "$OUT_RC" "ps exits 0"
[[ "$OUT_TEXT" != *"$ABN_ID"* ]] || fail "ps does not list an abandoned run by default ($OUT_TEXT)"
outside ps --all
assert_contains "$(grep -F -- "$ABN_ID" <<<"$OUT_TEXT" || true)" "· abandoned ·" "ps --all lists the run as abandoned"
outside ps --line
assert_eq "0:" "$OUT_RC:$OUT_TEXT" "ps --line leaves an abandoned run out"
pass "ps hides an abandoned run from the active list and the status line, and shows it with --all"

# A5. wait은 기다리지 않고 abandoned 한 줄과 20으로 끝난다.
driver wait
assert_eq "20" "$DRIVER_RC" "wait of an abandoned run exits 20 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "run $ABN_ID · abandoned · abandoned at approval" "wait prints the abandoned line"
assert_contains "$DRIVER_OUT" "$ABN_REASON" "wait shows the reason"
pass "wait reports an abandoned run with exit 20"

# A6. --run으로 최근이 아닌 실행을 가리키면 그 실행만 끝난다.
new_driver_repo abtwo
driver start --runtime codex --request "add feature"
TWO_OLD="$(run_state .run_id)"
# 실행 id는 초 단위 시각과 PID라 겹치지 않지만, latest가 둘째 실행을 가리키는지는 직접 확인한다.
driver start --runtime codex --request "add another feature"
assert_eq "10" "$DRIVER_RC" "the second run waits for approval ($DRIVER_OUT)"
TWO_NEW="$(<"$(dirname "$(run_dir)")/latest")"
[[ "$TWO_OLD" != "$TWO_NEW" ]] || fail "the second start made a new run"
driver abandon --run "$TWO_OLD" --reason old
assert_eq "0" "$DRIVER_RC" "abandon --run exits 0 ($DRIVER_OUT)"
assert_eq "abandoned:old" "$(state_of "$TWO_OLD" '"\(.status):\(.abandoned.reason)"')" "the named run is abandoned"
assert_eq "waiting_approval" "$(state_of "$TWO_NEW" .status)" "the latest run is left alone"
pass "abandon --run ends the named run and leaves the latest run alone"

# A7. --reason은 선택이고(#1124, 빠지면 manual) stop·abandon·decline에만 받는다. 명시한 빈 사유·실행이 없거나 이미 끝난 실행은
# 2로 거부하고 상태를 바꾸지 않는다.
driver abandon --reason ""
assert_eq "2:waiting_approval" "$DRIVER_RC:$(state_of "$TWO_NEW" .status)" "abandon with an empty reason exits 2 and changes nothing"
driver abandon
assert_eq "0" "$DRIVER_RC" "abandon without --reason exits 0 ($DRIVER_OUT)"
assert_eq "abandoned:manual:waiting_approval" "$(state_of "$TWO_NEW" '"\(.status):\(.abandoned.reason):\(.abandoned.from_status)"')" "abandon without --reason records the reason manual"
assert_eq "abandoned:manual" "$(state_of "$TWO_NEW" '.history[-1] | "\(.outcome):\(.reason)"')" "the history entry carries the default reason"
driver status --reason x
assert_eq "2" "$DRIVER_RC" "--reason belongs to stop, abandon, decline, skip-qa and resume --accept-ui"
assert_contains "$DRIVER_OUT" "--reason is an option of stop, abandon, decline, skip-qa and resume --accept-ui" "the refusal names every command that takes it"
driver abandon --run "$TWO_OLD" --reason "second try"
assert_eq "2" "$DRIVER_RC" "a second abandon exits 2"
assert_contains "$DRIVER_OUT" "run $TWO_OLD is already abandoned" "the refusal says the run is already abandoned"
assert_contains "$DRIVER_OUT" ": old)" "the refusal shows the first reason"
assert_eq "old" "$(state_of "$TWO_OLD" .abandoned.reason)" "the first reason stays"
assert_eq "1" "$(state_of "$TWO_OLD" '[.history[] | select(.outcome == "abandoned")] | length')" "the refused abandon adds no history entry"
new_driver_repo abnone
driver abandon --reason x
assert_eq "2" "$DRIVER_RC" "abandon without a run exits 2"
assert_contains "$DRIVER_OUT" "use start" "the refusal points to start"
start_and_approve ok
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the ok scenario ends done ($DRIVER_OUT)"
driver abandon --reason "too late"
assert_eq "2:done" "$DRIVER_RC:$(run_state .status)" "abandon of a finished run exits 2 and keeps done"
assert_contains "$DRIVER_OUT" "already finished (status done); nothing to abandon" "the refusal says the run already finished"
pass "abandon defaults the reason to manual, and refuses an empty reason or a missing, finished, or already abandoned run without changing it"

# A8. 러너가 살아 있는 실행은 abandon이 거부하고 stop을 안내한다. stop으로 멈춘 뒤에는 받는다.
start_hang ablive
LIVE_ID="$(run_state .run_id)" LIVE_PID="$(run_state .process.pid)"
driver abandon --reason "not continuing"
assert_eq "2" "$DRIVER_RC" "abandon of a live run exits 2 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "run $LIVE_ID is running (pid $LIVE_PID); stop it first: stop --run $LIVE_ID" "the refusal points to stop"
assert_eq "running" "$(run_state .status)" "the live run stays running"
kill -0 "$LIVE_PID" 2>/dev/null || fail "a refused abandon leaves the runner alive"
driver stop
assert_eq "0:stopped" "$DRIVER_RC:$(run_state .status)" "stop ends the live run ($DRIVER_OUT)"
driver abandon --reason "not continuing"
assert_eq "0" "$DRIVER_RC" "abandon of a stopped run exits 0 ($DRIVER_OUT)"
assert_eq "abandoned:stopped:discover" "$(run_state '"\(.status):\(.abandoned.from_status):\(.abandoned.node)"')" "the stopped run is abandoned at its node"
rm -f "$FAKE_LOG.hold"
pass "abandon refuses a live run and points to stop, then ends the stopped run"

# A9. 밖에서 끊긴 실행(러너 없이 running)은 abandon이 받는다.
start_hang abstale
STALE_PID="$(run_state .process.pid)" STALE_CHILD="$(run_state .process.child_pgid)"
kill -KILL "$STALE_PID" 2>/dev/null || true
kill -KILL -- "-$STALE_CHILD" 2>/dev/null || true
for _ in $(seq 1 25); do
  kill -0 "$STALE_PID" 2>/dev/null || kill -0 -- "-$STALE_CHILD" 2>/dev/null || break
  sleep 0.2
done
! kill -0 "$STALE_PID" 2>/dev/null || fail "the killed runner is gone"
! kill -0 -- "-$STALE_CHILD" 2>/dev/null || fail "the killed node process group is gone"
assert_eq "running" "$(run_state .status)" "the cut-off run still says running"
driver abandon --reason "killed outside"
assert_eq "0" "$DRIVER_RC" "abandon of a stale run exits 0 ($DRIVER_OUT)"
assert_eq "abandoned:running" "$(run_state '"\(.status):\(.abandoned.from_status)"')" "the stale run is abandoned"
rm -f "$FAKE_LOG.hold"
pass "abandon ends a run cut off outside the runner"

# A10. 저장소(worktree)가 사라진 실행도 저장소 밖 cwd에서 --run <id>로 끝낸다. 없는 id는 2.
new_driver_repo abgone
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval ($DRIVER_OUT)"
GONE_ID="$(run_state .run_id)" GONE_DIR="$(run_dir)"
rm -rf "$DRIVER_REPO"
outside abandon --run "$GONE_ID" --reason "worktree removed"
assert_eq "0" "$OUT_RC" "abandon --run works without the repository ($OUT_TEXT)"
assert_contains "$OUT_TEXT" "abandoned run $GONE_ID at approval" "abandon says which run ended"
assert_eq "abandoned:worktree removed" "$(state_of "$GONE_ID" '"\(.status):\(.abandoned.reason)"')" "the run whose repository is gone is abandoned"
outside abandon --run 20000101T000000Z-1 --reason x
assert_eq "2" "$OUT_RC" "an unknown run id exits 2"
assert_contains "$OUT_TEXT" "run not found" "the refusal says the run was not found"
outside abandon --reason x
assert_eq "2" "$OUT_RC" "abandon without --run outside a repository exits 2"
# 같은 id가 두 실행 폴더에 있으면 고르지 않고 후보를 나열한다.
mkdir -p "$DRIVER_TMP/runs/other-00000000/$GONE_ID"
cp "$GONE_DIR/state.json" "$DRIVER_TMP/runs/other-00000000/$GONE_ID/state.json"
outside abandon --run "$GONE_ID" --reason x
assert_eq "2" "$OUT_RC" "an ambiguous run id exits 2"
assert_contains "$OUT_TEXT" "$DRIVER_TMP/runs/other-00000000/$GONE_ID" "the refusal lists the candidates"
rm -rf "$DRIVER_TMP/runs/other-00000000"
pass "abandon --run finds a run whose repository is gone, and refuses an unknown or ambiguous id"

# A11. usage·문서가 abandon을 안내하고, 설치 사본이 원본과 같다.
ABN_USAGE="$(bash "$DRIVER" --help 2>&1 || true)"
assert_contains "$ABN_USAGE" "  abandon " "usage lists the abandon command"
assert_contains "$ABN_USAGE" "exit(abandon)" "usage lists the abandon exit codes"
assert_contains "$(<"$ROOT/docs/workflows.md")" "workflow-driver.sh abandon" "docs/workflows.md describes abandon"
assert_contains "$(<"$ROOT/skills/harness-init/SKILL.md")" "workflow-driver.sh abandon" "the harness-init skill names abandon"
cmp -s "$ROOT/templates/workflow-driver/workflow-driver.sh" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the installed runner copy matches the template"
pass "usage and docs describe abandon, and the installed runner copy matches the template"

finish_tests
