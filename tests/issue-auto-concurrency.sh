#!/usr/bin/env bash
# 이슈 감시 동시 실행 수(#901, HM_ISSUE_AUTO_CONCURRENCY 1~5, #1041에서 상한 5): configure 검증, 기본 1의 동작·기록 유지, 칸별 lock(running.lock·running.<n>.lock)으로
# 여러 칸 동시 실행, 같은 이슈 중복 시작 방지, 모든 칸을 합친 하루 상한, 칸별 테스트 동시 실행 수(HM_TEST_JOBS). worker를 nohup으로 띄우고(IA_FOREGROUND=0) 가짜 러너 hang 모드로
# 실행을 붙잡은 뒤 stop 신호(stop-requested)로 끝낸다. 기다림은 조건 대기다. 공용 준비는 tests/lib-issue-auto.sh.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_ST="$IA_DATA/issue-auto/state.json"
IA_RUNS="$IA_DATA/issue-auto/runs.jsonl"
lock_alive() { local p=""; p="$(sed -n 1p "$IA_DATA/issue-auto/$1/pid" 2>/dev/null)"; [[ "$p" =~ ^[0-9]+$ ]] && kill -0 "$p" 2>/dev/null; }
count_status() { jq -r --arg s "$1" '[.issues[] | select(.status == $s)] | length' "$IA_ST"; }
ev_count() { # $1=event [$2=reason] [$3=issue]
  jq -Rn --arg e "$1" --arg r "${2:-}" --arg k "${3:-}" '[inputs | fromjson? | objects
    | select(.event == $e and ($r == "" or .reason == $r) and ($k == "" or .issue == $k))] | length' "$IA_RUNS" 2>/dev/null || echo 0
}
wait_for() { # $1=설명, 나머지=조건 명령(최대 90초 — 병렬 샤드로 붐비는 CI 러너에서 nohup worker 시작이 30초를 넘긴 적이 있다. IA_WAIT_TICKS는 0.1초 단위 횟수)
  local what="$1" f="" k=""
  shift
  for _ in $(seq 1 "${IA_WAIT_TICKS:-900}"); do "$@" && return 0; sleep 0.1; done
  for f in "$IA_ST" "$IA_RUNS" "$IA_STUB/runner.log"; do
    printf '# --- %s\n' "$f" >&2
    sed 's/^/# /' "$f" >&2 2>/dev/null || printf '# (없음)\n' >&2
  done
  find "$IA_DATA/issue-auto" -maxdepth 2 2>/dev/null | sed 's/^/# /' >&2 || true
  # clone 단계에서 끝난 worker의 git 오류 원문은 worker 로그에만 있다(#1118).
  while IFS=$'\t' read -r k f; do
    [[ -n "$k" ]] || continue
    [[ -n "$f" ]] || f="$(jq -r --arg k "$k" '.issues[$k].log // empty' "$IA_ST" 2>/dev/null)"
    printf '# --- clone_failed %s: %s\n' "$k" "${f:-(로그 경로 없음)}" >&2
    sed 's/^/# /' "$f" >&2 2>/dev/null || printf '# (없음)\n' >&2
  done <<<"$(jq -Rr '[inputs | fromjson? | objects | select(.reason == "clone_failed")] | unique_by(.issue)[] | [.issue, (.log // "")] | @tsv' "$IA_RUNS" 2>/dev/null)"
  fail "timed out waiting: $what"
}
idle() { # 칸 lock·상태 lock·회차 lock 디렉토리도 working 기록도 없다
  # pid만 보면 안 된다: worker는 끝에서 hm_release_lock(find -depth -delete)으로 pid 파일부터 지우므로, pid가 사라진 순간에도
  # lock 디렉토리 정리가 남아 다음 ia_reset의 rm -rf와 겹친다("Directory not empty"). lock은 worker의 마지막 동작이라 디렉토리가 사라질 때까지 기다린다.
  local n=""
  for n in running.lock running.2.lock running.3.lock running.4.lock running.5.lock .state.lock .tick.lock; do [[ ! -e "$IA_DATA/issue-auto/$n" ]] || return 1; done
  [[ "$(count_status working)" == 0 ]]
}
started_is() { [[ "$(ev_count started)" == "$1" ]]; }
slots_held() { lock_alive running.lock && lock_alive running.2.lock && [[ "$(count_status working)" == 2 ]]; }
pending_cleared() { [[ "$(jq -r --arg k "acme#$1" '.issues[$k] | has("launch_pending")' "$IA_ST")" == false ]]; }
# 멈춘 worker는 칸 lock을 놓은 뒤 설정을 다시 읽고 큐의 다음 이슈를 이어 띄운다(chain_next). lock 해제와 다음 클레임 사이에 idle이
# 참이 되면 다음 ia_reset이 새 worker가 쓰는 issue-auto 폴더를 지우다 실패하므로, 멈추기 전에 감시를 꺼 이어 실행을 막는다.
stop_all() {
  printf 'HM_ISSUE_AUTO=0\n' >>"$IA_DATA/config"
  touch "$IA_STUB/stop-requested"
  wait_for "every run finishes after the stop signal" idle
}

# A5(#901·#1041) configure --concurrency: 1~5 정수만 받고, 틀리면 exit 2와 아무것도 바꾸지 않는다. 설정이 없으면 1이다.
ia_reset
assert_eq 1 "$(ia configure | jq -r .concurrency)" "concurrency defaults to 1"
out="$(ia configure --concurrency 3)"
assert_eq 3 "$(jq -r .concurrency <<<"$out")" "configure shows the new concurrency"
assert_contains "$(cat "$IA_DATA/config")" 'HM_ISSUE_AUTO_CONCURRENCY="3"' "configure writes HM_ISSUE_AUTO_CONCURRENCY"
out="$(ia configure --concurrency 5)"
assert_eq 5 "$(jq -r .concurrency <<<"$out")" "configure accepts concurrency 5"
assert_contains "$(cat "$IA_DATA/config")" 'HM_ISSUE_AUTO_CONCURRENCY="5"' "configure writes concurrency 5"
cp "$IA_DATA/config" "$TEST_TMP/config.before"
for v in 0 6 02 x; do
  rc=0; ia configure --concurrency "$v" >/dev/null 2>"$TEST_TMP/err" || rc=$?
  assert_eq 2 "$rc" "--concurrency $v is exit 2"
  assert_contains "$(cat "$TEST_TMP/err")" "1~5" "--concurrency $v names the 1~5 range"
  cmp -s "$TEST_TMP/config.before" "$IA_DATA/config" || fail "--concurrency $v must not change the config"
done
rc=0; ia configure --concurrency 2 --daily-max x >/dev/null 2>&1 || rc=$?
assert_eq 2 "$rc" "a bad value next to --concurrency is exit 2"
cmp -s "$TEST_TMP/config.before" "$IA_DATA/config" || fail "a rejected configure writes nothing"
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=9'
assert_eq 1 "$(ia configure | jq -r .concurrency)" "an out-of-range value falls back to 1"
pass "issue-auto configure validates --concurrency"

# A1(#901) 기본 1: 칸 하나(running.lock)에서 nohup worker가 돌면 다음 회차는 시작하지 않고 skipped busy를 한 번 남긴다.
# started 이벤트·기록에 slot·launch_pending이 남지 않는다(지금 기록과 같다). 틀린 설정 값(9)도 1칸으로 돈다.
for conf in "" 'HM_ISSUE_AUTO_CONCURRENCY=9'; do
  ia_reset
  ia_conf ${conf:+"$conf"}
  ia_mode '{"hang":true}'
  ia_issue 41 alice "" "$ACC" "2026-11-02T00:00:00Z"
  ia_issue 42 alice "" "$ACC" "2026-11-02T00:00:05Z"
  IA_FOREGROUND=0 ia run >/dev/null 2>&1
  wait_for "the first run holds running.lock" lock_alive running.lock
  wait_for "the first run records started" started_is 1
  wait_for "the claim mark is cleared after started" pending_cleared 41
  IA_FOREGROUND=0 ia run >/dev/null 2>&1
  assert_eq queued "$(ia_rec 42 .status)" "the second issue stays queued with one slot (${conf:-default})"
  assert_eq 1 "$(ev_count skipped busy acme#42)" "busy is recorded once (${conf:-default})"
  assert_not_file "$IA_DATA/issue-auto/running.2.lock"
  assert_eq false "$(jq -Rn '[inputs | fromjson? | select(.event == "started") | has("slot")] | any' "$IA_RUNS")" "started has no slot with one slot"
  assert_eq false "$(ia_rec 41 '| has("slot") or has("launch_pending")')" "the record has no slot fields with one slot"
  st="$(ia status)"
  assert_eq '1|1|true' "$(jq -r '"\(.config.concurrency)|\(.runner_slots_busy)|\(.runner_lock_busy)"' <<<"$st")" "status shows one busy slot (${conf:-default})"
  stop_all
done
pass "issue-auto keeps one run at a time by default"

# A2(#901) 동시 2칸: 큐 3건이 한 회차에 두 칸(running.lock·running.2.lock)을 채우고 하나는 queued에 남는다.
# status가 칸 수를 보이고, started 이벤트에 칸 번호가 붙는다. stop 신호 뒤 모두 끝난다.
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2'
ia_mode '{"hang":true}'
ia_issue 41 alice "" "$ACC" "2026-11-02T00:00:00Z"
ia_issue 42 alice "" "$ACC" "2026-11-02T00:00:05Z"
ia_issue 43 alice "" "$ACC" "2026-11-02T00:00:09Z"
IA_FOREGROUND=0 ia run >/dev/null 2>&1
wait_for "two slots are held by live workers" slots_held
assert_eq queued "$(ia_rec 43 .status)" "the third issue waits for a free slot"
assert_eq 'working|working' "$(ia_rec 41 .status)|$(ia_rec 42 .status)" "the two oldest issues run together"
assert_eq 0 "$(ev_count skipped busy)" "filling free slots records no busy"
st="$(ia status)"
assert_eq '2|2|true' "$(jq -r '"\(.config.concurrency)|\(.runner_slots_busy)|\(.runner_lock_busy)"' <<<"$st")" "status shows two busy slots"
wait_for "both runs record started" started_is 2
assert_eq '[1,2]' "$(jq -Rnc '[inputs | fromjson? | select(.event == "started") | .slot] | sort' "$IA_RUNS")" "started events carry their slot"
stop_all
assert_eq 1 "$(ev_count finished "" acme#41)" "the first run finishes"
assert_eq 1 "$(ev_count finished "" acme#42)" "the second run finishes"
pass "issue-auto runs up to HM_ISSUE_AUTO_CONCURRENCY issues at once"

# A3(#901) 같은 이슈 중복 시작 방지: 클레임이 끝난 기록에 worker 두 개가 동시에 붙어도 칸이 남아 있든 말든 러너는 한 번만 돈다.
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2'
ia_mode '{"hang":true}'
ia_issue 71 alice "" "$ACC"
jq '.issues["acme#71"] = {project:"acme", id:"71", status:"working", type:"feature", launch_pending:"start", worker_pid:null}' "$IA_ST" >"$TEST_TMP/st" && mv "$TEST_TMP/st" "$IA_ST"
IA_FOREGROUND=0 ia worker acme#71 >/dev/null 2>&1 &
w1=$!
IA_FOREGROUND=0 ia worker acme#71 >/dev/null 2>&1 &
w2=$!
wait_for "one worker starts the runner" started_is 1
touch "$IA_STUB/stop-requested"
wait "$w1" "$w2" 2>/dev/null || true
wait_for "the run finishes" idle
assert_eq 1 "$(ia_starts)" "the runner starts once for one claimed record"
assert_eq 1 "$(ev_count started "" acme#71)" "started is recorded once"
assert_not_file "$IA_DATA/issue-auto/running.2.lock"
pass "issue-auto never starts the same issue in two slots"

# A4(#901) 하루 상한은 모든 칸의 시작 수를 합친다: 2칸·상한 1이면 한 회차에 하나만 시작하고 나머지는 queued + skipped daily_max.
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2' 'HM_ISSUE_AUTO_DAILY_MAX=1'
ia_mode '{"hang":true}'
ia_issue 41 alice "" "$ACC" "2026-11-02T00:00:00Z"
ia_issue 42 alice "" "$ACC" "2026-11-02T00:00:05Z"
IA_FOREGROUND=0 ia run >/dev/null 2>&1
assert_eq 1 "$(ev_count skipped daily_max acme#42)" "the second slot is not filled past the daily max"
wait_for "the first run records started" started_is 1
assert_eq 'working|queued' "$(ia_rec 41 .status)|$(ia_rec 42 .status)" "one run starts and the other stays queued"
assert_eq 1 "$(count_status working)" "only one record is working"
stop_all
assert_eq 1 "$(ia_starts)" "the runner started once under the daily max"
# 오늘 이미 다른 칸이 하나 시작했으면(상한 2) 하나만 더 시작한다.
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2' 'HM_ISSUE_AUTO_DAILY_MAX=2'
jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at, event:"started", project:"acme", issue:"acme#99", action:"pr", slot:2}' >>"$IA_RUNS"
ia_issue 41 alice "" "$ACC" "2026-11-02T00:00:00Z"
ia_issue 42 alice "" "$ACC" "2026-11-02T00:00:05Z"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "one more run starts with one already started today"
assert_eq queued "$(ia_rec 42 .status)" "the next issue waits at the daily max"
pass "issue-auto counts the daily max across all slots"

# C3(#1041) 상한 5: 큐 5건·동시 실행 5면 한 회차에 다섯 칸(running.lock~running.5.lock)을 모두 채운다.
# 하루 상한(기본 5)은 started와 아직 지우지 않은 클레임을 잠깐 겹쳐 세므로, 칸 검사가 상한에 걸리지 않게 넉넉히 둔다.
five_held() { lock_alive running.5.lock && [[ "$(count_status working)" == 5 ]]; }
ia_reset
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=5' 'HM_ISSUE_AUTO_DAILY_MAX=10'
ia_mode '{"hang":true}'
for n in 41 42 43 44 45; do ia_issue "$n" alice "" "$ACC" "2026-11-02T00:00:$n"Z; done
IA_FOREGROUND=0 ia run >/dev/null 2>&1
wait_for "five slots are held by live workers" five_held
wait_for "all five runs record started" started_is 5
assert_eq '[1,2,3,4,5]' "$(jq -Rnc '[inputs | fromjson? | select(.event == "started") | .slot] | sort' "$IA_RUNS")" "started events use slots 1~5"
assert_eq 0 "$(ev_count skipped busy)" "filling five free slots records no busy"
stop_all
pass "issue-auto runs five issues at once with concurrency 5"

# C4·C5·C6(#1041) 칸별 테스트 동시 실행 수: 동시 실행이 2 이상이면 worker가 러너에 HM_TEST_JOBS=max(1, floor(전체/칸 수))를 넘긴다.
# 전체는 사용자 HM_TEST_JOBS(선행 0은 뗀다), 없으면 max(1, min(ncpu/2, 6)). 동시 실행 1이면 더하지 않는다(지금과 같은 env).
runner_jobs() { sed -n 's/^HM_TEST_JOBS=//p' "$IA_STUB/runner-env.log" 2>/dev/null; }
jobs_case() { # $1=기대 값(빈 값=넘기지 않음) $2=설명, 나머지=추가 설정 줄
  local want="$1" what="$2"
  shift 2
  ia_reset
  ia_conf "$@"
  ia_issue 41 alice "" "$ACC"
  ia run >/dev/null 2>&1
  assert_eq 1 "$(ia_starts)" "the runner starts once ($what)"
  assert_eq "$want" "$(runner_jobs)" "worker passes HM_TEST_JOBS=${want:-<none>} ($what)"
}
ia_ncpu 12
jobs_case 1 "concurrency 4 with 12 CPUs" 'HM_ISSUE_AUTO_CONCURRENCY=4'
jobs_case 2 "user HM_TEST_JOBS=8 with concurrency 4" 'HM_ISSUE_AUTO_CONCURRENCY=4' 'HM_TEST_JOBS=8'
jobs_case 4 "user HM_TEST_JOBS=08 with concurrency 2" 'HM_ISSUE_AUTO_CONCURRENCY=2' 'HM_TEST_JOBS=08'
jobs_case 1 "user HM_TEST_JOBS=3 with concurrency 5 stays at least 1" 'HM_ISSUE_AUTO_CONCURRENCY=5' 'HM_TEST_JOBS=3'
jobs_case 3 "invalid user HM_TEST_JOBS falls back to the default" 'HM_ISSUE_AUTO_CONCURRENCY=2' 'HM_TEST_JOBS=lots'
ia_ncpu 2
jobs_case 1 "concurrency 3 with 2 CPUs" 'HM_ISSUE_AUTO_CONCURRENCY=3'
jobs_case "" "concurrency 1 adds nothing" 'HM_ISSUE_AUTO_CONCURRENCY=1'
assert_eq "HM_INTERNAL_SESSION=1" "$(cat "$IA_STUB/runner-env.log")" "concurrency 1 keeps the runner env as before"
ia_ncpu
pass "issue-auto worker splits HM_TEST_JOBS across slots"

# A7(#901) 문서: automation·configuration이 설정과 트레이드오프(부하·사용량 한도·PR 충돌)를, issue 스킬이 configure 플래그를 적는다.
auto_doc="$(sed -n '/^## 이슈 감시 큐/,/^## /p' "$ROOT/docs/automation.md")"
for w in HM_ISSUE_AUTO_CONCURRENCY 'running.<n>.lock' 부하 '사용량 한도에 더 빨리' 충돌; do
  assert_contains "$auto_doc" "$w" "automation issue-auto section mentions $w"
done
[[ "$auto_doc" != *"동시 실행 1("* ]] || fail "automation doc must not say issue-auto runs one at a time"
assert_contains "$(cat "$ROOT/docs/automation.md")" 'issue-auto/running.<n>.lock' "the per-kind run slots name the issue-auto slots"
conf_line="$(grep '^HM_ISSUE_AUTO_CONCURRENCY=' "$ROOT/docs/configuration.md")"
for w in 1~5 부하 사용량 충돌; do assert_contains "$conf_line" "$w" "configuration line mentions $w"; done
assert_contains "$(cat "$ROOT/skills/issue/SKILL.md")" "--concurrency" "the issue skill shows the configure flag"
assert_contains "$(cat "$ROOT"/changelog.d/901-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null || true)" "(#901)" "changelog fragment for #901"
pass "docs describe the issue-auto concurrency setting"

# #1118 clone 실패 진단·재시도: PATH 앞 git shim이 clone을 실패시킨다. clone-fail 파일의 숫자만큼(always면 매번) 실패하고,
# 실패할 때 대상 디렉토리를 부분 생성해 둔다 — 재시도가 부분 디렉토리를 지우지 않으면 다음 clone도 실패한다.
CLONE_SHIM="$TEST_TMP/clone-shim"
mkdir -p "$CLONE_SHIM"
cat >"$CLONE_SHIM/git" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == clone && -f "\$IA_STUB/clone-fail" ]]; then
  n="\$(cat "\$IA_STUB/clone-fail")"
  if [[ "\$n" == always || "\$n" -gt 0 ]]; then
    [[ "\$n" == always ]] || echo \$((n - 1)) >"\$IA_STUB/clone-fail"
    mkdir -p "\${*: -1}/.git"
    echo "fatal: shim clone race #1118 (\$n)" >&2
    exit 128
  fi
fi
exec "$(command -v git)" "\$@"
EOF
chmod +x "$CLONE_SHIM/git"
ia_shim() { PATH="$CLONE_SHIM:$PATH" ia "$@"; }

# AC2(#1118) clone이 계속 실패하면 worker 로그에 git stderr 원문과 '작업 디렉토리 생성 실패' 줄이 남고 reason은 clone_failed다.
# 연결 오류 재시도(#1120)를 끄고 본다 — 켜져 있으면 reason은 network_retry다(AC4).
ia_reset
ia_conf 'HM_ISSUE_AUTO_NET_RETRY_MAX=0'
ia_issue 41 alice "" "$ACC"
echo always >"$IA_STUB/clone-fail"
ia_shim run >/dev/null 2>&1
assert_eq 1 "$(ev_count finished clone_failed acme#41)" "a clone that keeps failing is recorded as clone_failed"
assert_eq 0 "$(ia_starts)" "the runner does not start without a clone"
clone_log="$(ia_rec 41 .log)"
assert_file "$clone_log"
assert_contains "$(cat "$clone_log")" "fatal: shim clone race #1118" "the worker log keeps the git error"
assert_contains "$(cat "$clone_log")" "작업 디렉토리 생성 실패" "the worker log keeps the final failure line"
assert_eq 3 "$(grep -c 'fatal: shim clone race #1118' "$clone_log")" "the worker tries the clone three times"
assert_eq 0 "$(find "$HM_AUTO_WORKTREE_DIR" -maxdepth 1 -type d -name 'issue-acme-*' 2>/dev/null | wc -l | tr -d ' ')" "a failed clone leaves no partial work dir"
pass "issue-auto worker keeps the clone error in its log"

# AC1(#1118) wait_for가 시간 초과되면 clone_failed 이슈의 worker 로그 경로와 원문을 '# ' 접두로 낸다(앞 블록의 기록을 쓴다).
rc=0
( IA_WAIT_TICKS=1; wait_for "forced timeout" false ) 2>"$TEST_TMP/wait.err" || rc=$?
assert_eq 1 "$rc" "a forced wait_for timeout fails"
wait_out="$(cat "$TEST_TMP/wait.err")"
assert_contains "$wait_out" "timed out waiting: forced timeout" "the timeout message stays"
assert_contains "$wait_out" "# --- clone_failed acme#41: $clone_log" "the timeout names the clone_failed worker log"
assert_contains "$wait_out" "# fatal: shim clone race #1118" "the timeout prints the clone error"
pass "wait_for prints clone_failed worker logs on timeout"

# AC3(#1118) 첫 clone만 실패하면 worker가 다시 clone해 러너를 시작하고 실패로 끝나지 않는다.
ia_reset
ia_issue 41 alice "" "$ACC"
echo 1 >"$IA_STUB/clone-fail"
ia_shim run >/dev/null 2>&1
assert_eq 0 "$(cat "$IA_STUB/clone-fail")" "the shim failed the first clone"
assert_eq 1 "$(ev_count started "" acme#41)" "started is recorded after a retried clone"
assert_eq 1 "$(ia_starts)" "the runner starts after a retried clone"
assert_eq 0 "$(ev_count finished clone_failed)" "a transient clone failure is not clone_failed"
assert_contains "$(cat "$(ia_rec 41 .log)")" "fatal: shim clone race #1118" "the retried clone error stays in the log"
pass "issue-auto worker retries a transient clone failure"


# AC4(#1120) 재시도 3회 뒤에도 clone이 실패하면(기본 설정) failed가 아니라 연결 오류 재시도로 queued에 되돌린다.
ia_reset
ia_issue 41 alice "" "$ACC"
echo always >"$IA_STUB/clone-fail"
ia_shim run >/dev/null 2>&1
assert_eq "queued|network_retry|clone_failed|1" "$(ia_rec 41 '| "\(.status)|\(.reason)|\(.net_cause)|\(.net_retries)"')" "a clone that keeps failing is a network retry"
assert_eq 1 "$(ev_count finished network_retry acme#41)" "finished records the network retry"
assert_eq 0 "$(find "$HM_AUTO_WORKTREE_DIR" -maxdepth 1 -type d -name 'issue-acme-*' 2>/dev/null | wc -l | tr -d ' ')" "a requeued clone failure leaves no work dir"
pass "issue-auto requeues a clone failure as a network retry"

state_is() { jq -e "$1" "$IA_ST" >/dev/null 2>&1; } # state.json에 jq 식을 적용해 true인가

# AW(#1131) 로그인 만료 대기 + 동시 2칸: 한 칸이 만료로 끝나 auth_wait가 생기면 다음 tick은 빈 칸이 있어도 skipped auth_expired 1건(칸 수와 무관)·
# 로그인 확인 1회로 끝내고 큐를 띄우지 않는다. 다른 칸이 만료가 아닌 이유로 끝나 chain_next가 불려도 큐의 다음 이슈를 띄우지 않는다.
ia_reset
ia_auth_seam
ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2'
ia_mode '{"hang":true}'
ia_issue 541 alice "" "$ACC" "2026-11-02T00:00:00Z"
IA_FOREGROUND=0 ia run >/dev/null 2>&1
wait_for "the first run holds running.lock" lock_alive running.lock
wait_for "the first run records started" started_is 1
wait_for "the claim mark is cleared after started" pending_cleared 541
runner_up() { [[ -n "$(ls "$IA_STUB/runs" 2>/dev/null)" ]]; } # 러너가 모드를 읽고 실행 디렉토리를 만들었다
wait_for "the first runner has read its mode" runner_up
first_pid="$(jq -r '.issues["acme#541"].worker_pid' "$IA_ST")"
ia_mode '{"exit":1,"status":"incomplete","auth":true}'
ia_issue 542 alice "" "$ACC" "2026-11-02T00:00:05Z"
ia_issue 543 alice "" "$ACC" "2026-11-02T00:00:09Z"
ia_issue 544 alice "" "$ACC" "2026-11-02T00:00:10Z"
IA_FOREGROUND=0 ia run >/dev/null 2>&1
wait_for "the second run ends with an expired login and is requeued" state_is '.issues["acme#542"].reason == "auth_expired" and .issues["acme#542"].status == "queued"'
checks0="$(ia_auth_calls)"
IA_FOREGROUND=0 ia run >/dev/null 2>&1
# 클레임(working 표시)은 tick 안에서 동기로 일어난다 — nohup worker의 started 이벤트를 기다리지 않고 기록으로 본다.
assert_eq 'queued|queued|queued' "$(ia_rec 542 .status)|$(ia_rec 543 .status)|$(ia_rec 544 .status)" "the expired issue and the queue stay queued during the wait"
assert_eq 2 "$(ev_count started)" "a free slot does not start the queue during the wait"
assert_eq 1 "$(ev_count skipped auth_expired)" "one skipped auth_expired for a tick with two queued issues"
assert_eq "$((checks0 + 1))" "$(ia_auth_calls)" "one login check for the tick"
# 첫 칸을 멈추면(runner exit 30 → failed, 큐로 되돌리지 않음) chain_next가 불리지만 대기 중이라 다음 이슈를 띄우지 않는다.
touch "$IA_STUB/stop-requested"
for _ in $(seq 1 300); do kill -0 "$first_pid" 2>/dev/null || break; sleep 0.1; done
kill -0 "$first_pid" 2>/dev/null && fail "the stopped worker exits"
wait_for "every run is done" idle
assert_eq 2 "$(ev_count started)" "chain_next does not start the queue during the wait"
assert_eq 'failed|queued|queued' "$(ia_rec 541 .status)|$(ia_rec 543 .status)|$(ia_rec 544 .status)" "the chain leaves the queue alone"
pass "issue-auto holds the queue across slots while the login is expired"

# 가짜 이슈 DB 유실 진단(#1179): 있어야 할 번호($@)가 issues.json에 없을 때만 사라진 번호·$TEST_TMP 프로세스·gh.log 꼬리를 stderr로 낸다.
# 일치하는 프로세스·gh.log가 없거나 DB가 깨져 있어도 set -e·pipefail로 죽지 않는다.
ia_db_diag() {
  local have="" n="" missing=""
  have="$(jq -r '.[].number' "$IA_STUB/issues.json" 2>/dev/null)" || have=""
  for n in "$@"; do
    [[ $'\n'"$have"$'\n' == *$'\n'"$n"$'\n'* ]] || missing="$missing $n"
  done
  [[ -n "$missing" ]] || return 0
  {
    printf '# lost issue numbers:%s\n' "$missing"
    printf '# --- processes under %s\n' "$TEST_TMP"
    # shellcheck disable=SC2009  # pgrep -f는 BSD·GNU 출력 형식이 달라 ps를 쓴다
    { ps -axo pid,ppid,command 2>/dev/null | grep -F "$TEST_TMP" | grep -vF 'grep -F' | sed 's/^/# /'; } || true
    printf '# --- gh.log tail\n'
    { tail -n 20 "$IA_STUB/gh.log" 2>/dev/null | sed 's/^/# /'; } || true
  } >&2
  return 0
}

# 가짜 이슈 DB(#1166): 테스트의 ia_issue(추가)와 백그라운드 worker가 부르는 가짜 gh issue edit(라벨)가 겹쳐도 이슈가 사라지지 않는다.
ia_reset
printf 'harness:working\n' >>"$IA_STUB/gh-labels"
ia_issue 900 alice "" "$ACC"
( rc=0; for _ in $(seq 1 60); do "$IA_STUB/bin/gh" issue edit 900 --repo acme/svc --add-label harness:working >/dev/null 2>&1 || rc=1; done; exit "$rc" ) &
db_edit_pid=$!
for n in $(seq 901 960); do ia_issue "$n" alice "" "$ACC"; done
db_edit_rc=0; wait "$db_edit_pid" || db_edit_rc=$? # 여기서 set -e로 멈추면 진단이 나오지 않는다
ia_db_diag 900 $(seq 901 960)
assert_eq 61 "$(jq length "$IA_STUB/issues.json")" "no issue is lost when ia_issue and a background gh issue edit overlap"
assert_eq '["harness:working"]' "$(ia_labels 900)" "the background edit is kept"
assert_eq 0 "$db_edit_rc" "every background gh issue edit succeeds"
pass "the fake issue DB serializes its writers"

# 남의 lock은 풀지 않는다: 앞 테스트에서 남은 프로세스가 끝나며 부르는 unlock이 지금 쓰는 쪽의 lock을 지우면 두 쪽이 함께 쓴다.
ia_db_lock
printf '1\n' >"$IA_STUB/issues.lock/owner"
ia_db_unlock
[[ -d "$IA_STUB/issues.lock" ]] || fail "an unlock by a process that does not own the lock leaves it"
printf '%s\n' "$IA_DB_TOKEN" >"$IA_STUB/issues.lock/owner"
ia_db_unlock
[[ ! -d "$IA_STUB/issues.lock" ]] || fail "the owner's unlock removes the lock"
pass "only the owner releases the fake issue DB lock"

# 비원자적 mkdir(uutils처럼 확인과 생성을 나눠, 경합에서 진 호출도 성공으로 끝난다, #1179): mkdir 성공만으로 lock을 잡았다고 보면 둘이 같은 DB를 읽고
# 늦은 mv가 앞선 추가를 지운다. 테스트 셸의 ia_issue와 가짜 gh issue edit가 겹쳐도 이슈·라벨이 남고 lock이 남지 않는다.
ia_reset
printf 'harness:working\n' >>"$IA_STUB/gh-labels"
ia_issue 900 alice "" "$ACC"
NA_BIN="$TEST_TMP/ia-nonatomic-mkdir-bin"
mkdir -p "$NA_BIN"
cat >"$NA_BIN/mkdir" <<'FAKE'
#!/usr/bin/env bash
for arg in "$@"; do
  [[ "$arg" == "-p" ]] && exec "$REAL_MKDIR" "$@"
done
for target in "$@"; do
  if [[ -e "$target" ]]; then
    echo "mkdir: cannot create directory '$target': File exists" >&2
    exit 1
  fi
  sleep 0.01
  "$REAL_MKDIR" -p "$target"
done
FAKE
chmod +x "$NA_BIN/mkdir"
NA_OLD_PATH="$PATH"
REAL_MKDIR="$(command -v mkdir)"
export REAL_MKDIR
PATH="$NA_BIN:$PATH"
( rc=0; for _ in $(seq 1 40); do "$IA_STUB/bin/gh" issue edit 900 --repo acme/svc --add-label harness:working >/dev/null 2>&1 || rc=1; done; exit "$rc" ) &
na_edit_pid=$!
for n in $(seq 901 940); do ia_issue "$n" alice "" "$ACC"; done
na_edit_rc=0; wait "$na_edit_pid" || na_edit_rc=$?
PATH="$NA_OLD_PATH"
ia_db_diag 900 $(seq 901 940)
assert_eq 41 "$(jq length "$IA_STUB/issues.json")" "no issue is lost when mkdir is not atomic"
assert_eq '["harness:working"]' "$(ia_labels 900)" "the background edit is kept when mkdir is not atomic"
assert_eq 0 "$na_edit_rc" "every background gh issue edit succeeds when mkdir is not atomic"
[[ ! -e "$IA_STUB/issues.lock" ]] || fail "no issues.lock is left after non-atomic mkdir writers finish"
pass "the fake issue DB lock has one owner even when mkdir is not atomic"

# 위 블록은 확률적이라 lock 사본(테스트 셸·가짜 gh) 하나만 되돌아가도 드물게 통과한다. 경합에서 진 순간을 고정해 사본마다 본다: 첫 mkdir은 남이 이미 잡은
# lock에서 성공으로 끝나고, 두 번째 mkdir 때 남이 lock을 푼다. 진 쪽은 첫 성공을 소유로 보지 않고 다시 시도해야 한다.
RACE_BIN="$TEST_TMP/ia-race-mkdir-bin"
mkdir -p "$RACE_BIN"
cat >"$RACE_BIN/mkdir" <<'FAKE'
#!/usr/bin/env bash
[[ "$1" == "$IA_STUB/issues.lock" ]] || exec "$REAL_MKDIR" "$@"
echo x >>"$IA_STUB/race.log"
if [[ "$(wc -l <"$IA_STUB/race.log" | tr -d ' ')" == 1 ]]; then
  "$REAL_MKDIR" "$1"; echo rival >"$1/owner"; exit 0
fi
if [[ "$(cat "$1/owner" 2>/dev/null)" == rival ]]; then rm -f "$1/owner"; rmdir "$1"; fi
exec "$REAL_MKDIR" "$@"
FAKE
chmod +x "$RACE_BIN/mkdir"
ia_reset
printf 'harness:working\n' >>"$IA_STUB/gh-labels"
for who in shell gh; do
  rm -f "$IA_STUB/race.log"
  PATH="$RACE_BIN:$PATH"
  if [[ "$who" == shell ]]; then ia_issue 900 alice "" "$ACC"; else "$IA_STUB/bin/gh" issue edit 900 --repo acme/svc --add-label harness:working; fi
  PATH="$NA_OLD_PATH"
  assert_eq 2 "$(wc -l <"$IA_STUB/race.log" | tr -d ' ')" "a lost mkdir race is retried, not taken as ownership ($who)"
  [[ ! -e "$IA_STUB/issues.lock" ]] || fail "the retried writer releases its own lock ($who)"
done
assert_eq '["harness:working"]' "$(ia_labels 900)" "both retried writes are kept"
pass "each fake issue DB lock copy retries after losing a mkdir race"

ia_db_break() { ia_db_lock; printf 'not json\n' >"$IA_STUB/issues.json"; ia_db_unlock; } # DB를 깨뜨린다(다음 ia_reset이 되돌린다)

# 진단(#1179): 사라진 번호가 있을 때만 번호·프로세스 구획·gh.log 꼬리를 stderr로 낸다. 프로세스가 없거나 gh.log가 없거나 DB가 깨져도 죽지 않는다.
ia_reset
ia_issue 900 alice "" "$ACC"
ia_issue 902 alice "" "$ACC"
printf 'issue edit 900 marker-line\n' >"$IA_STUB/gh.log"
diag_out="$(ia_db_diag 900 901 902 2>&1 >/dev/null)"
assert_contains "$diag_out" "lost issue numbers: 901" "the diagnostic names the lost issue"
assert_contains "$diag_out" "processes under $TEST_TMP" "the diagnostic has a process section"
assert_contains "$diag_out" "marker-line" "the diagnostic tails gh.log"
assert_eq "" "$(ia_db_diag 900 902 2>&1)" "the diagnostic is silent when nothing is lost"
rm -f "$IA_STUB/gh.log" "$TEST_TMP/ia-reached"
ia_db_break
# $(...) 안에서는 errexit가 꺼지므로 맨 서브셸에서 돌린다. TEST_TMP를 없는 경로로 바꿔 일치하는 프로세스가 없는 경우를 만든다.
set +e
( set -eo pipefail; TEST_TMP="$TEST_TMP/no-such-process" ia_db_diag 900; : >"$TEST_TMP/ia-reached" ) 2>"$TEST_TMP/diag.err"
set -e
assert_contains "$(cat "$TEST_TMP/diag.err")" "lost issue numbers: 900" "the diagnostic reports a loss for a broken DB"
assert_contains "$(cat "$TEST_TMP/diag.err")" "gh.log tail" "the diagnostic reaches its last section without a matching process"
assert_file "$TEST_TMP/ia-reached"
pass "the fake issue DB diagnostic reports a loss and survives missing inputs"

# 쓰기 실패(#1179): 깨진 DB에서 ia_issue·ia_edit_issue는 unlock의 0으로 실패를 가리지 않고 0이 아닌 값으로 끝나며 lock을 남기지 않는다(맨 호출·|| 문맥 모두).
ia_reset
ia_db_break
rc=0; ia_issue 1 alice "" "$ACC" 2>/dev/null || rc=$?
assert_eq 1 "$([[ "$rc" != 0 ]] && echo 1 || echo 0)" "ia_issue returns non-zero for a broken DB"
[[ ! -e "$IA_STUB/issues.lock" ]] || fail "ia_issue leaves no lock after a failed write"
rc=0; ia_edit_issue 1 '.state = "CLOSED"' 2>/dev/null || rc=$?
assert_eq 1 "$([[ "$rc" != 0 ]] && echo 1 || echo 0)" "ia_edit_issue returns non-zero for a broken DB"
[[ ! -e "$IA_STUB/issues.lock" ]] || fail "ia_edit_issue leaves no lock after a failed write"
# 맨 호출: 영역 파일은 set -e로 돈다. || 문맥 밖의 서브셸에서 돌려 실패가 거기서 멈추는지(뒤 줄에 닿지 않는지) 본다.
rm -f "$TEST_TMP/ia-reached"
set +e
( set -e; ia_issue 1 alice "" "$ACC" 2>/dev/null; : >"$TEST_TMP/ia-reached" )
bare_rc=$?
set -e
assert_eq 1 "$([[ "$bare_rc" != 0 ]] && echo 1 || echo 0)" "a bare failing ia_issue stops a set -e area"
assert_not_file "$TEST_TMP/ia-reached" "nothing runs after a bare failing ia_issue"
[[ ! -e "$IA_STUB/issues.lock" ]] || fail "a bare failing ia_issue leaves no lock"
set +e
( set -e; ia_edit_issue 1 '.state = "CLOSED"' 2>/dev/null; : >"$TEST_TMP/ia-reached" )
bare_rc=$?
set -e
assert_eq 1 "$([[ "$bare_rc" != 0 ]] && echo 1 || echo 0)" "a bare failing ia_edit_issue stops a set -e area"
assert_not_file "$TEST_TMP/ia-reached" "nothing runs after a bare failing ia_edit_issue"
[[ ! -e "$IA_STUB/issues.lock" ]] || fail "a bare failing ia_edit_issue leaves no lock"
pass "ia_issue and ia_edit_issue surface write failures and release the lock"

finish_tests
