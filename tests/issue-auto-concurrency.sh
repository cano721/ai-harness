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
wait_for() { # $1=설명, 나머지=조건 명령(최대 90초 — 병렬 샤드로 붐비는 CI 러너에서 nohup worker 시작이 30초를 넘긴 적이 있다)
  local what="$1" f=""
  shift
  for _ in $(seq 1 900); do "$@" && return 0; sleep 0.1; done
  for f in "$IA_ST" "$IA_RUNS" "$IA_STUB/runner.log"; do
    printf '# --- %s\n' "$f" >&2
    sed 's/^/# /' "$f" >&2 2>/dev/null || printf '# (없음)\n' >&2
  done
  find "$IA_DATA/issue-auto" -maxdepth 2 2>/dev/null | sed 's/^/# /' >&2 || true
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
assert_contains "$(cat "$ROOT"/changelog.d/901-*.md "$ROOT/CHANGELOG.md" 2>/dev/null || true)" "(#901)" "changelog fragment for #901"
pass "docs describe the issue-auto concurrency setting"

finish_tests
