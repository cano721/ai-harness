#!/usr/bin/env bash
# 이슈 감시 큐의 고아 러너(#1347, scripts/issue-auto.sh): worker만 죽고 러너가 살아 있거나 결과를 남긴 working 기록을 worker_lost로 버리지 않고
# run 회차가 결과를 인수한다. worker는 별도 세션에서 돌고, 신호로 끝나면 worker_signaled를 남긴다. 실제 worker를 IA_FOREGROUND=0으로 띄우고
# 가짜 러너 hold 모드로 붙잡은 뒤 worker 본체에만 신호를 보낸다. 공용 준비는 tests/lib-issue-auto.sh.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_ST="$IA_DATA/issue-auto/state.json"
IA_EVENTS="$IA_DATA/issue-auto/runs.jsonl"
IA_PR="https://github.com/acme/svc/pull/7"
OR_WORKERS="" OR_RUNNERS="" OR_WRAPPERS="" OR_EXTRA=""
R="" S="" W=""

# ── 프로세스 헬퍼: 이 영역이 띄운 것으로 확인한 pid에만 신호를 보낸다 ──
alive_pid() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }
gone() { ! alive_pid "$1"; }
args_of() { ps -o args= -p "$1" 2>/dev/null || true; }
ppid_of() { ps -o ppid= -p "$1" 2>/dev/null | tr -d ' ' || true; }
pgid_of() { ps -o pgid= -p "$1" 2>/dev/null | tr -d ' ' || true; }
sid_of() { python3 -I -c 'import os, sys; print(os.getsid(int(sys.argv[1])))' "$1"; }
is_worker() { [[ "$(args_of "$1")" == *"$ROOT/scripts/issue-auto.sh worker $2" ]]; } # $1=pid $2=key
# 러너의 조상 중 가장 위의 "issue-auto.sh worker <key>" 프로세스가 worker 본체다(감싼 서브셸도 인자가 같다).
worker_of() { # $1=러너 pid $2=key
  local p="" top=""
  p="$(ppid_of "$1")"
  while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )); do
    ! is_worker "$p" "$2" || top="$p"
    p="$(ppid_of "$p")"
  done
  printf '%s\n' "$top"
}
wait_for() { # $1=설명, 나머지=조건 명령(최대 90초)
  local what="$1" f=""
  shift
  for _ in $(seq 1 900); do "$@" && return 0; sleep 0.1; done
  for f in "$IA_ST" "$IA_EVENTS" "$IA_STUB/runner.log"; do
    printf '# --- %s\n' "$f" >&2
    sed 's/^/# /' "$f" >&2 2>/dev/null || printf '# (없음)\n' >&2
  done
  fail "timed out waiting: $what"
}
has_file() { [[ -f "$1" ]]; }
has_run_id() { [[ "$(ia_rec "$1" .run_id)" != null ]]; }
# hold 중인 러너를 읽어 R(러너)·S(러너의 부모인 감싼 서브셸)·W(worker 본체)를 정한다.
read_hold() { # $1=hold 키 $2=이슈 번호
  wait_for "the held runner of issue $2 starts" has_file "$IA_STUB/hold-$1"
  read -r R S <"$IA_STUB/hold-$1"
  W="$(worker_of "$R" "acme#$2")"
  [[ -n "$W" ]] || fail "cannot find the worker process of issue $2 (runner $R)"
  OR_RUNNERS="$OR_RUNNERS $R" OR_WRAPPERS="$OR_WRAPPERS $S" OR_WORKERS="$OR_WORKERS $W"
}
launch() { # $1=이슈 번호 — run 회차로 worker를 띄우고 러너가 붙잡히고 run_id가 기록될 때까지
  IA_FOREGROUND=0 ia run >/dev/null 2>&1
  read_hold "$1" "$1"
  wait_for "issue $1 records its run id" has_run_id "$1"
}
term_worker() { # $1=이슈 번호 — worker 본체에만 TERM
  is_worker "$W" "acme#$1" || fail "pid $W is not the worker of issue $1: $(args_of "$W")"
  kill -TERM "$W"
  wait_for "the worker of issue $1 ends on TERM" gone "$W"
  alive_pid "$R" || fail "the runner of issue $1 must survive the worker's TERM"
}
kill_wrapper() { # $1=이슈 번호 — 감싼 서브셸을 KILL(종료 코드를 남길 쪽이 없어진다). 남는 감시 서브셸·sleep은 따로 모은다.
  local c=""
  if [[ "$S" == "$W" ]] || ! is_worker "$S" "acme#$1"; then fail "pid $S is not the runner's wrapper subshell: $(args_of "$S")"; fi
  for c in $(pgrep -P "$S" 2>/dev/null || true); do
    [[ "$c" != "$R" ]] || continue
    OR_EXTRA="$OR_EXTRA $c $(pgrep -P "$c" 2>/dev/null | tr '\n' ' ' || true)"
  done
  kill -KILL "$S"
  wait_for "the wrapper of issue $1 is gone" gone "$S"
}
kill_runner() { # hold 중인 러너를 KILL(결과를 남기지 않는다)
  [[ "$(args_of "$R")" == *"$TEST_TMP"* ]] || fail "pid $R is not this test's runner: $(args_of "$R")"
  kill -KILL "$R"
  wait_for "the runner is gone" gone "$R"
}
release_runner() { # $1=hold 키 — 러너를 풀고 러너와 감싼 서브셸이 끝날 때까지
  touch "$IA_STUB/release-$1"
  wait_for "the released runner ends" gone "$R"
  wait_for "the runner's wrapper ends" gone "$S"
}
# 블록 사이와 EXIT: 이어 실행을 끄고 러너를 풀고, 띄운 worker·러너를 모두 끝낸다(실패로 끝나는 경로 포함).
orphan_stop() {
  local f="" r="" s="" p="" i=0 alive=0
  [[ ! -f "$IA_DATA/config" ]] || printf 'HM_ISSUE_AUTO=0\n' >>"$IA_DATA/config"
  touch "$IA_STUB/release"
  for f in "$IA_STUB"/hold-*; do
    [[ -f "$f" ]] || continue
    read -r r s <"$f" || continue
    alive_pid "$r" || continue
    OR_RUNNERS="$OR_RUNNERS $r" OR_WRAPPERS="$OR_WRAPPERS $s"
    OR_WORKERS="$OR_WORKERS $(worker_of "$r" "acme#${f##*/hold-}")"
  done
  while (( i < 50 )); do
    alive=0
    for p in $OR_RUNNERS $OR_WRAPPERS $OR_WORKERS; do ! alive_pid "$p" || alive=1; done
    (( alive )) || break
    sleep 0.1
    i=$((i + 1))
  done
  for p in $OR_WORKERS $OR_WRAPPERS; do
    [[ "$(args_of "$p")" != *"$ROOT/scripts/issue-auto.sh worker acme#"* ]] || kill -KILL "$p" 2>/dev/null || true
  done
  for p in $OR_RUNNERS; do [[ "$(args_of "$p")" != *"$TEST_TMP"* ]] || kill -KILL "$p" 2>/dev/null || true; done
  for p in $OR_EXTRA; do
    case "$(args_of "$p")" in *"$ROOT/scripts/issue-auto.sh worker acme#"* | "sleep "*) kill -KILL "$p" 2>/dev/null || true ;; esac
  done
  OR_WORKERS="" OR_RUNNERS="" OR_WRAPPERS="" OR_EXTRA=""
}
trap 'orphan_stop || true; cleanup' EXIT
orphan_reset() { # $@=ia_conf 추가 줄 — 앞 블록의 프로세스를 끝내고 비운다
  orphan_stop
  ia_reset
  rm -f "${IA_STUB:?}"/release "${IA_STUB:?}"/am-reply "${IA_STUB:?}"/am-kill-worker "${IA_STUB:?}"/release-* "${IA_STUB:?}"/hold-*
  ia_conf "$@"
}
hold_mode() { # [$1=덮어 합칠 JSON]
  local x="${1:-}"
  [[ -n "$x" ]] || x='{}'
  ia_mode "$(jq -cn --arg pr "$IA_PR" --argjson x "$x" '{hold:true, exit:0, status:"done", pr:$pr} + $x')"
}
st_edit() { jq "$@" "$IA_ST" >"$IA_ST.tmp" && mv "$IA_ST.tmp" "$IA_ST"; }
enqueues() {
  [[ -f "$IA_STUB/am.log" ]] || { echo 0; return; }
  grep -c '^enqueue ' "$IA_STUB/am.log" || true
}
assert_kept_working() { # $1=번호 $2=설명 [$3=기대 라벨, 기본 working — PR을 연 러너는 스스로 pr-open을 붙인다] — sync가 exit 0이고 기록·라벨·코멘트·이벤트를 그대로 둔다
  local rc=0
  ia sync >/dev/null 2>&1 || rc=$?
  assert_eq 0 "$rc" "$2: sync exits 0"
  assert_eq working "$(ia_rec "$1" .status)" "$2: sync keeps the record working"
  assert_eq "[\"harness:${3:-working}\"]" "$(ia_labels "$1")" "$2: sync leaves the label alone"
  assert_eq 0 "$(ia_issue_comments "$1")" "$2: no comment"
  assert_eq 0 "$(ia_ev_count finished)" "$2: no finished event"
}

# 가짜 auto-merge: enqueue마다 실제 형식의 대기열 파일·관문 기록을 남긴다. am-reply가 있으면 그 판정을 낸다.
# am-kill-worker가 있으면 기록을 남긴 직후 worker 본체를 KILL한다(enqueue 뒤 큐 기록 전에 죽는 상황).
cat >"$IA_STUB/or-am" <<EOF
#!/usr/bin/env bash
WORKER_SCRIPT="$ROOT/scripts/issue-auto.sh"
EOF
cat >>"$IA_STUB/or-am" <<'EOF'
printf '%s\n' "$*" >>"$IA_STUB/am.log"
[[ "$1" == enqueue ]] || exit 0
pr="" prev=""
for a in "$@"; do [[ "$prev" != --pr ]] || pr="$a"; prev="$a"; done
reply="$(cat "$IA_STUB/am-reply" 2>/dev/null || echo auto_merge_queued)"
data="${HARNESS_METRICS_DIR:?}"
mkdir -p "$data/auto-merge/pending" "$data/harvest-auto"
event=auto_merge_queued reason=""
if [[ "$reply" == auto_merge_queued ]]; then
  jq -cn --arg pr "$pr" '{project:"acme", scope:"issue", pr:$pr, at:(now | todate)}' \
    >"$data/auto-merge/pending/$(printf '%s' "$pr" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16).json"
else
  event=auto_merge_skipped reason="${reply#auto_merge_skipped }"
fi
jq -cn --arg pr "$pr" --arg e "$event" --arg r "$reason" '{at:(now | todate), event:$e, project:"acme", scope:"issue", artifact:$pr}
  + (if $r == "" then {} else {reason:$r} end)' >>"$data/harvest-auto/runs.jsonl"
if [[ -f "$IA_STUB/am-kill-worker" ]]; then
  rm -f "${IA_STUB:?}/am-kill-worker"
  p="$PPID" top=""
  while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )); do
    [[ "$(ps -o args= -p "$p")" != *"$WORKER_SCRIPT worker acme#"* ]] || top="$p"
    p="$(ps -o ppid= -p "$p" | tr -d ' ')"
  done
  [[ -z "$top" ]] || { printf '%s\n' "$top" >"$IA_STUB/am-killed"; kill -KILL "$top"; }
fi
echo "$reply"
EOF
chmod +x "$IA_STUB/or-am"
GATE_LINES=('HM_ISSUE_ACTION_REPOS=acme=merge' 'HM_ISSUE_AUTO_MERGE=1' "HM_AUTO_MERGE_CMD=\"$IA_STUB/or-am\"")

# O1 worker만 TERM, 러너 생존: sync는 기록을 working으로 두고 실패를 알리지 않으며, status는 고아 러너를 칸 하나로 센다.
orphan_reset
hold_mode
ia_issue 81 alice "" "$ACC"
launch 81
term_worker 81
assert_kept_working 81 "orphan runner alive"
assert_eq '1|true' "$(ia status | jq -r '"\(.runner_slots_busy)|\(.runner_lock_busy)"')" "status counts the orphan runner as one busy slot"
pass "issue-auto sync keeps a record whose runner outlives its worker"

# O1b 이미 한 번 이어 간(auto_resumed) 기록도 러너가 살아 있으면 버리지 않는다.
st_edit '.issues["acme#81"].auto_resumed = true'
assert_kept_working 81 "auto-resumed orphan"
pass "issue-auto keeps an auto-resumed record while its runner is alive"

# O1c run_id를 기록하기 전에 worker가 죽은 기록(run_id·runner_dir·clone 없음)도 log로 런을 찾아 둔다.
orphan_reset
hold_mode
ia_issue 82 alice "" "$ACC"
launch 82
term_worker 82
st_edit '.issues["acme#82"] |= (.run_id = null | .runner_dir = null | .clone = null)'
assert_kept_working 82 "worker lost before the run id was recorded"
pass "issue-auto recovers the run of a record without run_id from its log"

# O2 고아가 PR을 남기고 끝난 뒤 run 회차가 결과를 인수한다: 관문 enqueue는 정확히 한 번. 앞선 런의 낡은 관문 이벤트는 쓰지 않는다.
orphan_reset "${GATE_LINES[@]}"
mkdir -p "$IA_DATA/harvest-auto"
jq -cn --arg pr "$IA_PR" '{at:"2020-01-01T00:00:00Z", event:"auto_merge_skipped", project:"acme", scope:"issue", artifact:$pr, reason:"stale_reason"}' \
  >"$IA_DATA/harvest-auto/runs.jsonl"
hold_mode
ia_issue 83 alice "" "$ACC"
launch 83
term_worker 83
release_runner 83
assert_kept_working 83 "orphan finished with a result" pr-open
assert_eq 0 "$(enqueues)" "sync never calls the merge gate"
ia run >/dev/null 2>&1
assert_eq "merge-queued|$IA_PR" "$(ia_rec 83 '| "\(.status)|\(.pr)"')" "run takes over the orphan result and queues the PR"
assert_eq '["harness:pr-open"]' "$(ia_labels 83)" "the taken-over PR is pr-open"
assert_eq 1 "$(enqueues)" "the takeover enqueues once"
assert_eq '1|1' "$(ia_launches)|$(ia status | jq -r .started_today)" "a takeover starts no runner and does not count toward the daily max"
ia run >/dev/null 2>&1
ia run >/dev/null 2>&1
assert_eq 'merge-queued|1' "$(ia_rec 83 .status)|$(enqueues)" "more ticks do not enqueue again"
pass "issue-auto takes over an orphan's PR and enqueues it exactly once"

# O2b 관문 enqueue 뒤 큐 기록 전에 죽은 worker: 인수는 대기열 파일·이번 런의 관문 이벤트를 쓰고 다시 enqueue하지 않는다.
for reply in auto_merge_queued 'auto_merge_skipped too_many_files:12'; do
  orphan_reset "${GATE_LINES[@]}"
  printf '%s\n' "$reply" >"$IA_STUB/am-reply"
  touch "$IA_STUB/am-kill-worker"
  rm -f "${IA_STUB:?}/am-killed"
  ia_issue 84 alice "" "$ACC"
  ia run >/dev/null 2>&1 || true
  assert_file "$IA_STUB/am-killed"
  assert_eq 'working|1' "$(ia_rec 84 .status)|$(enqueues)" "precondition: the worker died after enqueue ($reply)"
  ia run >/dev/null 2>&1
  if [[ "$reply" == auto_merge_queued ]]; then
    assert_eq "merge-queued|$IA_PR" "$(ia_rec 84 '| "\(.status)|\(.pr)"')" "the takeover uses the queued gate result"
  else
    assert_eq 'needs-review|too_many_files:12' "$(ia_rec 84 '| "\(.status)|\(.merge_gate_reason)"')" "the takeover uses the skipped gate result"
  fi
  ia run >/dev/null 2>&1
  assert_eq 1 "$(enqueues)" "the gate is called only once ($reply)"
done
pass "issue-auto does not call the merge gate twice when a worker died after enqueue"

# O3 인수한 결과는 기존 분류를 탄다. $3=kill이면 종료 코드를 남길 감싼 서브셸을 먼저 KILL해 상태 표로 판정한다.
takeover() { # $1=번호 $2=러너 mode 추가 JSON $3=keep|kill $4=기대 status $5=기대 reason $6=설명
  orphan_reset
  hold_mode "$2"
  ia_issue "$1" alice "" "$ACC"
  launch "$1"
  term_worker "$1"
  [[ "$3" != kill ]] || kill_wrapper "$1"
  release_runner "$1"
  ia run >/dev/null 2>&1
  # reason은 finished 이벤트로 본다 — 기록의 reason은 뒤 스캔이 상태 라벨(state:*)로 덮을 수 있다.
  assert_eq "$4|$5" "$(ia_rec "$1" .status)|$(jq -Rrn '[inputs | fromjson? | objects | select(.event == "finished")] | last.reason // ""' "$IA_EVENTS")" "$6"
  assert_eq 1 "$(ia_launches)" "$6: the takeover starts no runner"
}
OPEN_DECISION='"decisions":"[{\"id\":\"D1\",\"status\":\"open\"}]"'
takeover 85 '' keep needs-review pr_opened "a PR with the gate off needs review"
takeover 86 "{\"exit\":10,\"status\":\"waiting_decision\",\"pr\":\"\",$OPEN_DECISION}" keep needs-decision runner_exit_10 "exit 10 needs a decision"
takeover 87 '{"exit":30,"status":"incomplete","pr":""}' keep failed runner_exit_30 "a failure without a PR"
takeover 88 '{"exit":40,"status":"incomplete","pr":""}' keep failed runner_exit_40 "the recorded exit code wins over the state table"
pass "issue-auto classifies a taken-over result like a normal run"

# O3b 종료 코드 파일이 없으면 러너 status_exit_code와 같은 표를 쓴다.
takeover 89 '' kill needs-review pr_opened "no exit file: done with a PR"
takeover 90 "{\"status\":\"waiting_decision\",\"pr\":\"\",$OPEN_DECISION}" kill needs-decision runner_exit_10 "no exit file: waiting_decision is 10"
takeover 91 '{"status":"incomplete","pr":""}' kill failed runner_exit_30 "no exit file: incomplete is 30"
takeover 92 '{"status":"invariant_violation","pr":""}' kill failed runner_exit_40 "no exit file: invariant_violation is 40"
takeover 93 '{"status":"user_decision","pr":""}' kill needs-decision runner_exit_20 "no exit file: other statuses are 20"
pass "issue-auto derives the exit code from the runner status without an exit file"

# O4 상한 1: 고아 러너가 살아 있으면 다음 이슈를 시작하지 않는다.
orphan_reset
hold_mode
ia_issue 94 alice "" "$ACC" 2026-11-02T00:00:00Z
launch 94
term_worker 94
ia_issue 95 alice "" "$ACC" 2026-11-02T00:00:05Z
IA_FOREGROUND=0 ia run >/dev/null 2>&1
assert_eq queued "$(ia_rec 95 .status)" "with one slot the next issue waits for the orphan runner"
assert_eq 'working|1' "$(ia_rec 94 .status)|$(ia_launches)" "the orphan stays working and nothing else starts"
pass "issue-auto counts an orphan runner against the only slot"

# O4b 상한 2: 고아는 칸 하나만 차지하고, 그와 겹치는 이슈는 overlap:<run>으로 기다린다.
orphan_reset 'HM_ISSUE_AUTO_CONCURRENCY=2'
hold_mode
ia_issue 96 alice "" "$ACC"$'\n`scripts/foo.sh`' 2026-11-02T00:00:00Z
launch 96
term_worker 96
orun="$(ia_rec 96 .run_id)"
ia_issue 97 alice "" "$ACC"$'\n`scripts/foo.sh`' 2026-11-02T00:00:05Z
ia_issue 98 alice "" "$ACC"$'\ndocs/b.md' 2026-11-02T00:00:07Z
ia_issue 99 alice "" "$ACC"$'\ndocs/c.md' 2026-11-02T00:00:09Z
IA_FOREGROUND=0 ia run >/dev/null 2>&1
assert_eq "queued|overlap:$orun" "$(ia_rec 97 '| "\(.status)|\(.wait_reason)"')" "an issue overlapping the orphan run waits"
assert_eq 'working|working|queued' "$(ia_rec 96 .status)|$(ia_rec 98 .status)|$(ia_rec 99 .status)" "the orphan takes exactly one of two slots"
read_hold 98 98
assert_eq 2 "$(ia status | jq -r .runner_slots_busy)" "status counts the orphan and the live worker once each"
pass "issue-auto holds overlapping issues behind an orphan run and counts it once"

# O5 러너도 죽고 결과가 없고 이어 갈 수 없으면(이미 한 번 이음) 예전처럼 worker_lost다.
orphan_reset
hold_mode
ia_issue 101 alice "" "$ACC"
launch 101
term_worker 101
kill_wrapper 101
kill_runner
st_edit '.issues["acme#101"].auto_resumed = true'
ia sync >/dev/null 2>&1
assert_eq 'failed|worker_lost' "$(ia_rec 101 '| "\(.status)|\(.reason)"')" "a dead runner without a result is worker_lost"
assert_eq '["harness:failed"]' "$(ia_labels 101)" "the lost run is labelled failed"
pass "issue-auto still fails a record whose runner died without a result"

# O5b 러너 pid를 다른 프로세스가 다시 쓴 경우(시작 시각 불일치)는 살아 있다고 보지 않는다.
orphan_reset
hold_mode
ia_issue 102 alice "" "$ACC"
launch 102
term_worker 102
kill_wrapper 102
kill_runner
rdir="$(ia_rec 102 .runner_dir)"
sleep 300 >/dev/null 2>&1 &
other=$!
track_test_process "$other"
jq --argjson p "$other" '.process = {pid:$p, pgid:$p, lstart:"Thu Jan  1 00:00:00 1970"}' "$rdir/state.json" >"$rdir/state.json.x" && mv "$rdir/state.json.x" "$rdir/state.json"
st_edit '.issues["acme#102"].auto_resumed = true'
ia sync >/dev/null 2>&1
assert_eq 'failed|worker_lost' "$(ia_rec 102 '| "\(.status)|\(.reason)"')" "a reused runner pid does not keep the record"
alive_pid "$other" || fail "the unrelated process must not be touched"
kill "$other" 2>/dev/null || true
pass "issue-auto does not mistake a reused pid for the runner"

# O6 worker는 launcher와 다른 세션·프로세스 그룹에서 돌아, launcher 그룹 TERM(터미널 종료 등)에 죽지 않는다.
# launcher는 새 그룹의 서브셸이고, run 뒤에 sleep으로 남아 그룹이 비지 않는다.
LPG=""
start_launcher() {
  local mine=""
  rm -f "${IA_STUB:?}/launched"
  ( set +m; IA_FOREGROUND=0 ia run >/dev/null 2>&1; : >"$IA_STUB/launched"; exec sleep 300 ) </dev/null >/dev/null 2>&1 &
  LPG=$!
  track_test_process "$LPG" "$LPG"
  mine="$(pgid_of "$$")"
  [[ "$(pgid_of "$LPG")" == "$LPG" && "$LPG" != "$mine" ]] || fail "the launcher needs its own process group (launcher=$(pgid_of "$LPG") test=$mine)"
  wait_for "the launcher finishes its run tick" has_file "$IA_STUB/launched"
}
term_launcher_group() {
  [[ "$(pgid_of "$LPG")" == "$LPG" && "$LPG" != "$(pgid_of "$$")" ]] || fail "refusing to signal process group $LPG"
  kill -TERM -- "-$LPG"
  wait "$LPG" 2>/dev/null || true
  # "신호에 죽지 않음"을 보는 대기: worker는 poll sleep(0.05초)이 끝나면 신호를 처리하므로 1초면 충분하다.
  sleep 1
}
assert_detached() { # $1=설명 — W가 launcher와 다른 그룹·세션
  [[ "$(pgid_of "$W")" != "$LPG" ]] || fail "$1: the worker shares the launcher's process group (pgid=$LPG)"
  [[ "$(sid_of "$W")" != "$(sid_of "$LPG")" ]] || fail "$1: the worker shares the launcher's session"
}
orphan_reset
hold_mode
ia_issue 103 alice "" "$ACC"
start_launcher
read_hold 103 103
wait_for "issue 103 records its run id" has_run_id 103
assert_eq "$W" "$(ia_rec 103 .worker_pid)" "the record's worker_pid is the real worker"
assert_detached "new run"
term_launcher_group
alive_pid "$W" || fail "the worker must survive a TERM to the launcher group"
alive_pid "$R" || fail "the runner must survive a TERM to the launcher group"
release_runner 103
wait_for "the detached worker finishes" gone "$W"
assert_eq needs-review "$(ia_rec 103 .status)" "the detached worker records the result"
pass "issue-auto workers run in their own session"

# O6b 끊긴 런을 이어 가는 worker(resume)도 같다.
orphan_reset
hold_mode
ia_issue 104 alice "harness:working" "$ACC"
clone="$TEST_TMP/or-clone" rdir="$IA_STUB/runs/lost-104"
mkdir -p "$clone/.ai-harness/workflows" "$rdir"
cp "$IA_RUNNER" "$clone/.ai-harness/workflows/workflow-driver.sh"
( : ) & dead=$!
wait "$dead" 2>/dev/null || true
jq -n --argjson p "$dead" '{run_id:"lost-104", status:"running", process:{pid:$p}}' >"$rdir/state.json"
# shellcheck disable=SC2016  # jq 변수라 셸이 펼치지 않는다
st_edit --argjson p "$dead" --arg c "$clone" --arg d "$rdir" \
  '.issues["acme#104"] = {project:"acme", id:"104", status:"working", worker_pid:$p, action:"pr", run_id:"lost-104", clone:$c, runner_dir:$d, started_at:"2026-11-02T00:00:00Z"}'
start_launcher
read_hold lost-104 104
assert_detached "resumed run"
term_launcher_group
alive_pid "$W" || fail "the resuming worker must survive a TERM to the launcher group"
release_runner lost-104
wait_for "the resuming worker finishes" gone "$W"
pass "issue-auto resume workers run in their own session"

# O7 TERM을 받은 worker는 worker_signaled에 신호·시각·worker pid·런 ID를 남기고 칸 lock을 푼다. 러너는 끄지 않는다.
orphan_reset
hold_mode
ia_issue 105 alice "" "$ACC"
launch 105
run="$(ia_rec 105 .run_id)"
term_worker 105
assert_eq 1 "$(ia_ev_count worker_signaled)" "a TERM'd worker leaves one worker_signaled event"
ev="$(ia runs | jq -c 'select(.event == "worker_signaled")')"
assert_eq true "$(jq -r 'any(.[]; . == "TERM")' <<<"$ev")" "the event names the signal"
assert_eq true "$(jq -r '(.at // "") | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")' <<<"$ev")" "the event has a time"
assert_eq true "$(jq -r --arg p "$W" 'any(.[]; tostring == $p)' <<<"$ev")" "the event has the worker pid"
assert_eq true "$(jq -r --arg r "$run" 'any(.[]; . == $r)' <<<"$ev")" "the event has the run id"
assert_not_file "$IA_DATA/issue-auto/running.lock/pid"
alive_pid "$R" || fail "the worker's TERM must not stop the runner"
pass "issue-auto records a signalled worker and releases its slot"

# O8 앞 시도의 낡은 state.json은 이번 시도의 결과가 아니다: 연결 오류로 되돌린 이슈를 새로 시작하다 clone 단계에서 worker가 죽으면 worker_lost다.
orphan_reset
ia_mode '{"exit":20,"status":"user_decision","pr":"","state":{"publish":{"transient":true}}}'
ia_issue 106 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 'queued|network_retry' "$(ia_rec 106 '| "\(.status)|\(.reason)"')" "precondition: the first run is queued for a network retry"
st_edit '.issues["acme#106"].retry_after = "2020-01-01T00:00:00Z"'
real_git="$(command -v git)"
{
  printf '#!/usr/bin/env bash\nREAL_GIT=%q\nWORKER_SCRIPT=%q\n' "$real_git" "$ROOT/scripts/issue-auto.sh"
  cat <<'GIT'
if [[ "$1" == clone && ! -f "$IA_STUB/clone-killed" ]]; then
  p="$PPID" top=""
  while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )); do
    [[ "$(ps -o args= -p "$p")" != *"$WORKER_SCRIPT worker acme#"* ]] || top="$p"
    p="$(ps -o ppid= -p "$p" | tr -d ' ')"
  done
  if [[ -n "$top" ]]; then printf '%s\n' "$top" >"$IA_STUB/clone-killed"; kill -KILL "$top"; exit 1; fi
fi
exec "$REAL_GIT" "$@"
GIT
} >"$IA_STUB/bin/git"
chmod +x "$IA_STUB/bin/git"
ia run >/dev/null 2>&1 || true
wait_for "the worker dies while cloning" has_file "$IA_STUB/clone-killed"
wait_for "the cloning worker is gone" gone "$(cat "$IA_STUB/clone-killed")"
rm -f "${IA_STUB:?}/bin/git"
assert_eq 'working|1' "$(ia_rec 106 .status)|$(ia_launches)" "precondition: the second runner never started"
ia sync >/dev/null 2>&1
assert_eq 'failed|worker_lost' "$(ia_rec 106 '| "\(.status)|\(.reason)"')" "the previous run's state is not this attempt's result"
assert_eq '["harness:failed"]' "$(ia_labels 106)" "the lost new start is labelled failed"
assert_eq 0 "$(ia_ev_count run_adopted)" "nothing is taken over"
pass "issue-auto does not take over a previous run's state for a start that never launched"

# O8b 결정 답 resume: 러너가 state를 running으로 바꾸기 전에 worker·서브셸·러너가 함께 죽으면 옛 waiting_decision은 결과가 아니다.
# 실제 러너는 답을 받으면 status를 그대로 둔 채 .feedback부터 쓰므로, 내용이 바뀐 것만으로 이번 시도의 결과로 보지 않는지도 함께 본다.
answer_resume() { # $1=번호 $2=resume 러너 mode JSON — 결정 대기로 끝난 런에 답해 분리된 worker로 이어 가고 hook이 붙잡을 때까지
  orphan_reset
  ia_mode '{"exit":10,"status":"waiting_decision","state":{"process":{"pid":1,"lstart":"Thu Jan  1 00:00:00 1970"}},"decisions":"[{\"id\":\"D1\",\"status\":\"open\",\"options\":[{\"key\":\"A\",\"text\":\"a\"}]}]"}'
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  assert_eq needs-decision "$(ia_rec "$1" .status)" "precondition: issue $1 waits for a decision"
  rdir="$(ia_rec "$1" .runner_dir)"
  run="$(ia_rec "$1" .run_id)"
  ia_mode "$2"
  IA_FOREGROUND=0 ia answer --run "$run" --decide D1=A --decided-by board >/dev/null 2>&1
  read_hold "$run" "$1"
  wait_for "issue $1 records its wrapper" has_wrapper "$1"
}
has_wrapper() { [[ "$(ia_rec "$1" .run_ctx.pid)" == "$S" ]]; }
# 러너의 hook: 러너 pid와 그 부모(감싼 서브셸)를 남기고 release까지 붙잡는다. state.json의 status는 건드리지 않는다.
cat >"$IA_STUB/before-running" <<'EOF_HOOK'
#!/usr/bin/env bash
sf="$(ls -t "$IA_STUB"/runs/*/state.json | head -n 1)"
id="$(jq -r .run_id "$sf")"
jq '.feedback = "D1=A" | .decisions_rewrite = true' "$sf" >"$sf.h" && mv "$sf.h" "$sf"
shell="$PPID"
printf '%s %s\n' "$shell" "$(ps -o ppid= -p "$shell" | tr -d ' ')" >"$IA_STUB/hold-$id.tmp" && mv "$IA_STUB/hold-$id.tmp" "$IA_STUB/hold-$id"
for _ in $(seq 1 1800); do [[ ! -f "$IA_STUB/release" && ! -f "$IA_STUB/release-$id" ]] || break; sleep 0.05; done
EOF_HOOK
hook="exec bash $IA_STUB/before-running"
answer_resume 107 "$(jq -cn --arg h "$hook" '{hook:$h, exit:0, status:"done"}')"
term_worker 107
kill_wrapper 107
kill_runner
assert_eq waiting_decision "$(jq -r .status "$rdir/state.json")" "precondition: the runner never reached running"
ia sync >/dev/null 2>&1
assert_eq 'failed|worker_lost' "$(ia_rec 107 '| "\(.status)|\(.reason)"')" "the answered decision is not reported as a new result"
assert_eq 1 "$(ia_issue_comments 107)" "the lost resume is reported on the issue"
assert_eq 0 "$(ia_ev_count run_adopted)" "nothing is taken over"
pass "issue-auto does not take over the old waiting_decision of a resume that died before running"

# O8c 반대로 이어 간 러너가 실행에 들어가(.process를 새로 씀) 끝났으면 종료 코드 파일이 없어도 인수한다.
answer_resume 108 "$(jq -cn --arg h "$hook" --arg pr "$IA_PR" '{hook:$h, exit:0, status:"done", pr:$pr, state:{process:{pid:2, lstart:"Thu Jan  1 00:00:01 1970"}}}')"
term_worker 108
kill_wrapper 108
release_runner "$run"
ia run >/dev/null 2>&1
assert_eq "needs-review|$IA_PR" "$(ia_rec 108 '| "\(.status)|\(.pr)"')" "the resumed runner's own result is taken over"
pass "issue-auto takes over a resumed run that wrote its own state"

orphan_stop
finish_tests
