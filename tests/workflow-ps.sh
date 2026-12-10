#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 진행 조회(#809): ps(모든 저장소 런 한 줄씩)·status 경과·quiet 경고·watch --once·usage·문서
# 실행: bash tests/run.sh workflow-ps
# shellcheck disable=SC2016  # edit_state 필터의 $p는 셸이 아니라 jq 변수다
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

state_file() { find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1; }
run_dir() { dirname "$(state_file)"; }
edit_state() { # jq-filter [jq args...] → 지금 저장소 실행의 상태 파일을 고친다
  local f filter="$1"
  shift
  f="$(state_file)"
  jq "$@" "$filter" "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}
dead_pid() { # → 이미 끝난 프로세스의 PID
  sleep 0 &
  local p=$!
  wait "$p" 2>/dev/null || true
  printf '%s' "$p"
}
age_file() { # file seconds → mtime을 seconds초 전으로 돌린다
  python3 -I -c 'import os, sys, time; t = time.time() - int(sys.argv[2]); os.utime(sys.argv[1], (t, t))' "$1" "$2"
}
PS_CWD="$TEST_TMP/not-a-repo"
mkdir -p "$PS_CWD"
ps_cmd() { # [ps args...] → PS_RC, PS_OUT(stdout), PS_ERR. 저장소가 아닌 cwd에서 --repo 없이 부른다
  PS_RC=0
  PS_OUT="$(cd "$PS_CWD" && HM_FEATURE_RUNS_DIR="${PS_ROOT:-$DRIVER_TMP/runs}" bash "$DRIVER" ps "$@" 2>"$TEST_TMP/ps.err")" || PS_RC=$?
  PS_ERR="$(<"$TEST_TMP/ps.err")"
}
line_of() { grep -F -- "$1" <<<"$PS_OUT" || true; } # run-id → 그 런의 ps 줄

# P1(AC1). 저장소 두 개의 런(승인 대기·실행 중)을 저장소 밖 cwd에서 --repo 없이 한 줄씩, 최근 시작 순으로 낸다.
new_driver_repo psa
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "repo A waits for approval ($DRIVER_OUT)"
PSA_REPO="$DRIVER_REPO" PSA_ID="$(run_state .run_id)" PSA_DIR="$(run_dir)"
# 시작 시각을 한 시간 앞으로 돌려 정렬 순서를 확정한다(둘 다 같은 초에 시작할 수 있다).
edit_state '.started_at = "2000-01-01T00:00:00Z"'
new_driver_repo psb
FAKE_SCENARIO=hang
touch "$FAKE_LOG.hold"
( driver start --runtime codex --request "add feature"; printf '%s' "$DRIVER_RC" >"$DRIVER_TMP/psb.rc" ) >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [[ -n "$(run_state '.process.child_pgid // ""' 2>/dev/null || true)" ]] && break
  sleep 0.2
done
[[ -n "$(run_state '.process.child_pgid // ""' 2>/dev/null || true)" ]] || fail "the hanging runner for repo B did not record its node process group within 10s"
PSB_REPO="$DRIVER_REPO" PSB_ID="$(run_state .run_id)" PSB_DIR="$(run_dir)"
ps_cmd
assert_eq "0" "$PS_RC" "ps exits 0 outside any repository ($PS_ERR)"
assert_eq "2" "$(grep -c . <<<"$PS_OUT")" "ps prints one line per active run ($PS_OUT)"
assert_contains "$(sed -n 1p <<<"$PS_OUT")" "$PSB_ID" "the run started last comes first"
assert_contains "$(sed -n 2p <<<"$PS_OUT")" "$PSA_ID" "the older run comes second"
assert_contains "$(line_of "$PSB_ID")" "$PSB_REPO · $PSB_ID · feature · discover · running · runner alive · node " "the running line names repo, run, workflow, node, status, and a live runner"
assert_contains "$(line_of "$PSA_ID")" "$PSA_REPO · $PSA_ID · feature · approval · waiting_approval · runner gone · node " "the waiting line names its repo, run, workflow, node, and status"
pass "ps lists the active runs of every repository from outside a repository, newest first"

# P2(AC5). 각 줄에 마지막 활동 경과와 progress.log 마지막 줄(80자까지 잘라서)이 있다. 깨진 state는 건너뛰고 경고한다.
PS_LONG="$(printf 'x%.0s' $(seq 1 130))"
printf '12:00:00 %s\n' "$PS_LONG" >>"$PSA_DIR/progress.log"
mkdir -p "$DRIVER_TMP/runs/broken-00000000/r1"
printf '{' >"$DRIVER_TMP/runs/broken-00000000/r1/state.json"
ps_cmd
assert_eq "0" "$PS_RC" "ps exits 0 with a broken state file"
assert_contains "$(line_of "$PSA_ID")" " · last activity " "the line has a last activity field"
assert_contains "$(line_of "$PSA_ID")" " ago: 12:00:00 xxxx" "the line has the last activity age and its line"
assert_contains "$(line_of "$PSA_ID")" "$(printf '12:00:00 %s...' "${PS_LONG:0:68}")" "a long last line is cut to 80 characters"
[[ "$(line_of "$PSA_ID")" != *"$PS_LONG"* ]] || fail "the whole 130-character line is not printed"
assert_contains "$PS_ERR" "skipping unreadable run state: $DRIVER_TMP/runs/broken-00000000/r1/state.json" "a broken state is skipped with a warning on stderr"
assert_eq "2" "$(grep -c . <<<"$PS_OUT")" "a broken state adds no line"
rm -rf "$DRIVER_TMP/runs/broken-00000000"
pass "ps shows the last activity and its clipped line, and skips broken states"

# P3(AC8). running이고 러너가 살아 있는데 progress.log가 임계값 넘게 조용하면 status가 quiet 줄을 낸다.
DRIVER_REPO="$PSB_REPO"
age_file "$PSB_DIR/progress.log" 900
driver status
assert_eq "0" "$DRIVER_RC" "status exits 0 for a running run ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "quiet: 15 min without a progress line" "a live runner quiet for 15 minutes gets a quiet line"
assert_contains "$DRIVER_OUT" "(15m 0" "the last activity age follows the progress.log mtime"
HM_RUN_QUIET_MINUTES=30 driver status
[[ "$DRIVER_OUT" != *"quiet:"* ]] || fail "HM_RUN_QUIET_MINUTES=30 raises the threshold above 15 minutes ($DRIVER_OUT)"
HM_RUN_QUIET_MINUTES=abc driver status
assert_contains "$DRIVER_OUT" "quiet: 15 min" "a non-numeric HM_RUN_QUIET_MINUTES falls back to 10 minutes"
touch "$PSB_DIR/progress.log"
driver status
[[ "$DRIVER_OUT" != *"quiet:"* ]] || fail "a fresh progress line clears the quiet warning ($DRIVER_OUT)"
rm -f "$DRIVER_TMP/psb.log.hold"
for _ in $(seq 1 150); do [[ -f "$DRIVER_TMP/psb.rc" ]] && break; sleep 0.2; done
[[ -f "$DRIVER_TMP/psb.rc" ]] || fail "the hanging runner for repo B did not end within 30s"
pass "status warns when a live runner wrote no progress line for HM_RUN_QUIET_MINUTES"

# P4(AC2). running인데 기록된 러너 PID가 죽었으면 ps가 stale·runner gone으로 낸다.
new_driver_repo psc
driver start --runtime codex --request "add feature"
PSC_ID="$(run_state .run_id)"
edit_state '.status = "running" | .process.pid = $p' --argjson p "$(dead_pid)"
ps_cmd
assert_contains "$(line_of "$PSC_ID")" " · stale · runner gone · " "a running run whose runner is gone is stale"
pass "ps marks a running run with a dead runner as stale"

# P5(AC3). 끝난 런은 기본 목록에 없고 --all에는 있다.
start_and_approve ok
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the ok run is done"
PSD_ID="$(run_state .run_id)"
ps_cmd
assert_eq "" "$(line_of "$PSD_ID")" "a finished run is not in the default list"
ps_cmd --all
assert_contains "$(line_of "$PSD_ID")" " · done · " "ps --all lists the finished run"
assert_contains "$(line_of "$PSC_ID")" " · stale · " "ps --all still lists active runs"
pass "ps hides finished runs unless --all"

# P6(AC4). 런이 없거나 루트가 없으면 안내 한 줄과 0. 루트를 만들지 않는다.
PS_ROOT="$TEST_TMP/no-runs-root" ps_cmd
assert_eq "0:no active runs under $TEST_TMP/no-runs-root" "$PS_RC:$PS_OUT" "a missing root prints one notice"
assert_not_file "$TEST_TMP/no-runs-root" "ps does not create the runs root"
PS_ROOT="$TEST_TMP/no-runs-root" ps_cmd --all
assert_eq "0:no runs under $TEST_TMP/no-runs-root" "$PS_RC:$PS_OUT" "ps --all on a missing root prints its notice"
mkdir -p "$TEST_TMP/empty-root"
PS_ROOT="$TEST_TMP/empty-root" ps_cmd
assert_eq "0:no active runs under $TEST_TMP/empty-root" "$PS_RC:$PS_OUT" "an empty root prints one notice"
[[ -z "$(ls -A "$TEST_TMP/empty-root")" ]] || fail "ps writes nothing into the runs root"
pass "ps with no runs prints a notice and exits 0 without creating the root"

# P7(AC6). status는 노드 진입 시각·경과와 마지막 활동을 내고, 이력 줄에 전이 시각을 붙인다.
DRIVER_REPO="$PSA_REPO"
driver status
assert_eq "0" "$DRIVER_RC" "status exits 0 ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "node approval since $(run_state '.history[-1].at') (" "status names when the node was entered"
assert_contains "$DRIVER_OUT" "last activity " "status shows the last activity"
assert_contains "$DRIVER_OUT" "ago): 12:00:00 xxxx" "the last activity carries the last progress line"
assert_contains "$DRIVER_OUT" "  discover --next--> brief ($(run_state '.history[0].at'))" "a history line carries its transition time"
[[ "$DRIVER_OUT" != *"quiet:"* ]] || fail "a run waiting for approval gets no quiet line"
pass "status shows node and last activity ages and transition times"

# P8(AC7). 시각이 없는 옛 state에서도 status는 0이고, since를 빼고 이력 줄은 옛 형식이다.
edit_state 'del(.started_at) | .history |= map(del(.at))'
driver status
assert_eq "0" "$DRIVER_RC" "status on an old state exits 0 ($DRIVER_OUT)"
grep -qx 'node approval' <<<"$DRIVER_OUT" || fail "the node line has no since part without times ($DRIVER_OUT)"
grep -qx '  discover --next--> brief' <<<"$DRIVER_OUT" || fail "a history line without a time keeps the old format ($DRIVER_OUT)"
pass "status stays compatible with states that recorded no times"

# P9(AC9). watch --once는 progress.log 최근 N줄(기본 50)을 내고 바로 끝나며 progress.log에 줄을 더하지 않는다.
seq -f 'line %g' 1 60 >"$PSA_DIR/progress.log"
driver watch --once
assert_eq "0" "$DRIVER_RC" "watch --once exits 0"
assert_eq "50:line 11:line 60" "$(grep -c . <<<"$DRIVER_OUT"):$(sed -n 1p <<<"$DRIVER_OUT"):$(sed -n '$p' <<<"$DRIVER_OUT")" "watch --once prints the last 50 lines"
driver watch --once --lines 5
assert_eq "5:line 56" "$(grep -c . <<<"$DRIVER_OUT"):$(sed -n 1p <<<"$DRIVER_OUT")" "--lines 5 prints the last 5 lines"
assert_eq "60" "$(wc -l <"$PSA_DIR/progress.log" | tr -d ' ')" "watch --once adds no progress line"
for bad in "watch --once --lines 0" "watch --once --lines x" "watch --lines 5" "status --all" "ps --once"; do
  # shellcheck disable=SC2086  # 인자 목록을 단어로 나눈다
  driver $bad
  assert_eq "2" "$DRIVER_RC" "$bad is a usage error"
done
rm -f "$PSA_DIR/progress.log"
driver watch --once
assert_eq "0" "$DRIVER_RC" "watch --once without progress.log exits 0"
assert_contains "$DRIVER_OUT" "has no progress lines yet" "watch --once without progress.log says so"
assert_not_file "$PSA_DIR/progress.log" "watch --once does not create progress.log"
pass "watch --once prints recent progress lines and ends"

# P10(AC11). usage와 사람이 읽는 문서가 ps·watch --once를 안내한다.
PS_USAGE="$(bash "$DRIVER" --help 2>&1 || true)"
assert_contains "$PS_USAGE" "  ps      [--all]" "usage lists ps"
assert_contains "$PS_USAGE" "watch --once" "usage lists watch --once"
assert_contains "$PS_USAGE" "HM_RUN_QUIET_MINUTES" "usage names the quiet threshold"
assert_contains "$PS_USAGE" "HM_WAIT_LOG_SECONDS" "usage names the waiting line interval"
for doc in "$ROOT/templates/workflow-driver/runner-control.md" "$ROOT/docs/workflows.md"; do
  assert_contains "$(<"$doc")" "workflow-driver.sh ps" "$(basename "$doc") mentions ps"
  assert_contains "$(<"$doc")" "watch --once" "$(basename "$doc") mentions watch --once"
done
pass "usage and docs mention ps and watch --once"

# L0(#810). ps --line 픽스처: 런 상태를 state.json·progress.log로 직접 만든다. 살아 있는 러너는 이 영역 셸($$)이다.
# 경과는 분 단위로 단언한다 — 초 단위는 픽스처를 만든 뒤 흐른 시간에 따라 흔들린다.
LIVE_PID=$$
LIVE_LSTART="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$LIVE_PID")"
LINE_AT="$(python3 -I -c 'import time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 300)))')"
line_run() { # root id status pid issue activity-age-seconds [repo] → 노드 진입은 5분 전
  local root="$1" id="$2" st="$3" pid="$4" issue="$5" age="$6" repo="${7:-$TEST_TMP/wt/repo-$2}" node=deliver d
  case "$st" in waiting_*) node=approval ;; esac
  d="$root/$(basename "$repo")-00000000/$id"
  mkdir -p "$d"
  jq -n --arg repo "$repo" --arg id "$id" --arg st "$st" --arg node "$node" --arg pid "$pid" --arg ls "$LIVE_LSTART" --arg issue "$issue" --arg at "$LINE_AT" \
    '{repo:$repo, run_id:$id, workflow:"feature", node:$node, status:$st, started_at:$at, history:[{from:"brief", to:$node, outcome:"", at:$at}]}
     + (if $pid == "" then {} else {process:{pid:($pid | tonumber), lstart:$ls}} end)
     + (if $issue == "" then {} else {issue:{ref:$issue}} end)' >"$d/state.json"
  printf '12:00:00 step\n' >"$d/progress.log"
  age_file "$d/progress.log" "$age"
}
line_cmd() { # root [ps args...] → LINE_RC, LINE_OUT, LINE_ERR, LINE_RAW(끝 줄바꿈 포함)
  local root="$1"
  shift
  LINE_RC=0
  (cd "$PS_CWD" && HM_FEATURE_RUNS_DIR="$root" bash "$DRIVER" ps --line "$@" >"$TEST_TMP/line.out" 2>"$TEST_TMP/line.err") || LINE_RC=$?
  LINE_RAW="$(cat "$TEST_TMP/line.out"; printf x)"
  LINE_RAW="${LINE_RAW%x}"
  LINE_OUT="$LINE_RAW"
  LINE_ERR="$(<"$TEST_TMP/line.err")"
}

# L1(A1·A2). 살아 있는 이슈 런 하나는 줄바꿈 없는 한 줄, 이슈 없는 런은 worktree 이름표.
L1_ROOT="$TEST_TMP/line-one"
line_run "$L1_ROOT" r809 running "$LIVE_PID" 809 60
line_cmd "$L1_ROOT"
assert_eq "0:▶ #809 deliver 5m · 1m 전" "$LINE_RC:$LINE_OUT" "a live issue run is one short line"
[[ "$LINE_RAW" != *$'\n'* ]] || fail "ps --line prints no newline"
L2_ROOT="$TEST_TMP/line-noissue"
line_run "$L2_ROOT" rx running "$LIVE_PID" "" 150 "$TEST_TMP/wt/feat-x"
line_cmd "$L2_ROOT"
assert_eq "▶ feat-x deliver 5m · 2m 전" "$LINE_OUT" "a run without an issue is labeled by its worktree name"
pass "ps --line prints one line with issue or worktree label, node and ages"

# L2(A3·A5·A8). 대기·stale·quiet·생존 미상은 기호로 나뉘고, 최근 활동 순으로 최대 N개와 +K를 낸다. git·깨진 state는 출력에 닿지 않는다.
L3_ROOT="$TEST_TMP/line-many"
line_run "$L3_ROOT" ra waiting_approval "" 1 120
line_run "$L3_ROOT" rb waiting_decision "" 2 180
line_run "$L3_ROOT" rc running "$(dead_pid)" 3 240
line_run "$L3_ROOT" rd running "$LIVE_PID" 4 900
line_run "$L3_ROOT" re running "" 5 360
line_run "$L3_ROOT" rf "done" "" 6 60
mkdir -p "$L3_ROOT/broken-00000000/r1"
printf '{' >"$L3_ROOT/broken-00000000/r1/state.json"
HM_RUN_LINE_MAX=9 line_cmd "$L3_ROOT"
assert_eq "0" "$LINE_RC" "ps --line exits 0 with a broken state"
assert_eq "" "$LINE_ERR" "a broken state is skipped silently"
assert_eq "⏸ #1 approval 5m · 2m 전 승인 대기 | ⏸ #2 approval 5m · 3m 전 결정 대기 | ⚠ #3 deliver 5m · 4m 전 | ? #5 deliver 5m · 6m 전 | … #4 deliver 5m · 15m 전" \
  "$LINE_OUT" "symbols tell waiting, stale, unknown and quiet runs apart, newest activity first"
line_cmd "$L3_ROOT"
assert_eq "⏸ #1 approval 5m · 2m 전 승인 대기 | ⏸ #2 approval 5m · 3m 전 결정 대기 | ⚠ #3 deliver 5m · 4m 전 | +2" "$LINE_OUT" "three items and +2 by default"
HM_RUN_LINE_MAX=1 line_cmd "$L3_ROOT"
assert_eq "⏸ #1 approval 5m · 2m 전 승인 대기 | +4" "$LINE_OUT" "HM_RUN_LINE_MAX=1 keeps one item"
HM_RUN_LINE_MAX=x line_cmd "$L3_ROOT"
assert_contains "$LINE_OUT" " | +2" "a non-numeric HM_RUN_LINE_MAX falls back to 3"
NOGIT="$TEST_TMP/nogit"
mkdir -p "$NOGIT"
printf '#!/bin/sh\ntouch "%s/called"\nexit 1\n' "$NOGIT" >"$NOGIT/git"
chmod +x "$NOGIT/git"
L3_EXPECT="$LINE_OUT"
PATH="$NOGIT:$PATH" line_cmd "$L3_ROOT"
assert_eq "$L3_EXPECT" "$LINE_OUT" "ps --line gives the same line without git"
assert_not_file "$NOGIT/called" "ps --line calls no git"
pass "ps --line tells states apart by symbol, limits items, and reads no git"

# L3(A6). 마지막 활동이 HM_RUN_OLD_HOURS(기본 24)시간보다 오래된 런은 빠지고 개수만 +K 낡음으로 보인다.
L4_ROOT="$TEST_TMP/line-old"
line_run "$L4_ROOT" oa waiting_approval "" 11 90000
line_run "$L4_ROOT" ob running "" 12 90000
line_cmd "$L4_ROOT"
assert_eq "0:+2 낡음" "$LINE_RC:$LINE_OUT" "runs older than 24 hours show only as a count"
HM_RUN_OLD_HOURS=48 line_cmd "$L4_ROOT"
assert_contains "$LINE_OUT" "⏸ #11 approval" "HM_RUN_OLD_HOURS=48 shows the waiting run again"
assert_contains "$LINE_OUT" "? #12 deliver" "HM_RUN_OLD_HOURS=48 shows the unknown run again"
line_run "$L4_ROOT" oc running "$LIVE_PID" 13 120
line_cmd "$L4_ROOT"
assert_eq "▶ #13 deliver 5m · 2m 전 | +2 낡음" "$LINE_OUT" "old runs are counted after the items"
pass "ps --line drops runs older than HM_RUN_OLD_HOURS and counts them"

# L4(A4·A7). 런이 없으면 빈 출력과 0이고 루트를 만들지 않는다. --line은 ps 전용이고 --all과 함께 쓰지 않는다.
line_cmd "$TEST_TMP/line-missing"
assert_eq "0:" "$LINE_RC:$LINE_OUT" "a missing root prints nothing"
assert_not_file "$TEST_TMP/line-missing" "ps --line does not create the runs root"
mkdir -p "$TEST_TMP/line-empty"
line_cmd "$TEST_TMP/line-empty"
assert_eq "0:" "$LINE_RC:$LINE_OUT" "an empty root prints nothing"
line_cmd "$L3_ROOT" --all
assert_eq "2" "$LINE_RC" "ps --line --all is a usage error"
LINE_RC=0
(cd "$PS_CWD" && bash "$DRIVER" status --line >/dev/null 2>&1) || LINE_RC=$?
assert_eq "2" "$LINE_RC" "status --line is a usage error"
pass "ps --line is empty without runs and rejects other commands and --all"

# L5(A16). 러너 원본과 생성물 사본, usage·문서가 --line을 안내한다.
cmp -s "$DRIVER" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the generated runner copy matches the template"
PS_USAGE="$(bash "$DRIVER" --help 2>&1 || true)"
assert_contains "$PS_USAGE" "  ps      [--all] [--line]" "usage lists ps --line"
for word in HM_RUN_LINE_MAX HM_RUN_OLD_HOURS; do
  assert_contains "$PS_USAGE" "$word" "usage names $word"
  assert_contains "$(<"$ROOT/docs/workflows.md")" "$word" "docs/workflows.md names $word"
done
assert_contains "$(<"$ROOT/docs/workflows.md")" "ps --line" "docs/workflows.md mentions ps --line"
assert_contains "$(<"$ROOT/docs/workflows.md")" "refreshInterval" "docs/workflows.md records the refresh check"
pass "the runner copy matches and usage and docs mention ps --line"

# L6(#781). 사용량 한도로 기다리는 running 런은 ps·ps --line에 "usage limit · resumes HH:MM"이 붙는다.
L6_ROOT="$TEST_TMP/line-limit"
line_run "$L6_ROOT" r781 running "$LIVE_PID" 781 60
L6_RESUME="$(($(date +%s) + 3600))"
L6_STATE="$(find "$L6_ROOT" -name state.json)"
jq --argjson ra "$L6_RESUME" '.limit_wait = {node: "deliver", resume_at: $ra, resets_at: ($ra - 120)}' "$L6_STATE" >"$L6_STATE.tmp" && mv "$L6_STATE.tmp" "$L6_STATE"
age_file "$(dirname "$L6_STATE")/progress.log" 60
L6_HM="$(date -r "$L6_RESUME" +%H:%M 2>/dev/null || date -d "@$L6_RESUME" +%H:%M)"
line_cmd "$L6_ROOT"
assert_eq "▶ #781 deliver 5m · 1m 전 usage limit · resumes $L6_HM" "$LINE_OUT" "ps --line shows the usage limit wait"
L6_PS="$(cd "$PS_CWD" && HM_FEATURE_RUNS_DIR="$L6_ROOT" bash "$DRIVER" ps 2>/dev/null)"
assert_contains "$L6_PS" "running · runner alive · usage limit · resumes $L6_HM" "ps shows the usage limit wait"
pass "ps and ps --line show a usage limit wait"

finish_tests
