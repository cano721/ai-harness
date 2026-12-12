#!/usr/bin/env bash
# 회귀 테스트 — 영역 셸이 어떻게 끝나든(정상·실패·TERM·그룹 TERM 뒤 KILL) 보드 서버·상주 호스트·가짜 claude 세션이 고아로 남지 않는다(#1045)
# 실행: bash tests/run.sh board-resident-reap
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

REAP_FIXTURE="$ROOT/tests/fixtures/board-resident/reap-child.sh"
chmod +x "$REAP_FIXTURE"

# 자식 영역의 $TEST_TMP를 HARNESS_METRICS_DIR 환경에 가진 resident_host.py 수. 호스트 명령줄에는 $TEST_TMP가 없어 환경으로만 찾는다.
count_hosts_under() { # tmp
  local tmp="$1" pid n=0
  if [[ -d /proc/self ]]; then
    for pid in $(pgrep -f resident_host.py 2>/dev/null || true); do
      tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | grep -q "^HARNESS_METRICS_DIR=$tmp/" && n=$((n + 1))
    done
  else
    # shellcheck disable=SC2009  # pgrep은 환경을 보여 주지 않는다
    n="$(ps eww -ax -o pid=,command= 2>/dev/null | grep 'resident_host.py' | grep -c "HARNESS_METRICS_DIR=$tmp/" || true)"
  fi
  echo "$n"
}

rec_get() { sed -n "s/^$2=//p" "$1" | head -1; }

alive_of() { # pid... — 살아 있는 pid만 공백으로 낸다
  local p out=""
  for p in "$@"; do
    [[ "$p" =~ ^[0-9]+$ ]] && kill -0 "$p" 2>/dev/null && out="$out $p"
  done
  echo "${out# }"
}

# 단언이 실패해도 고아를 남기지 않는다: 기록한 pid와 자식 $TEST_TMP를 먼저 정리한 뒤 호출한 쪽이 fail한다.
force_reap() { # record child_tmp
  local rec="$1" tmp="$2" p
  if [[ -f "$rec" ]]; then
    for p in $(rec_get "$rec" HOST_PID) $(rec_get "$rec" SESSION_PIDS) $(rec_get "$rec" BOARD_PID); do
      [[ "$p" =~ ^[0-9]+$ ]] || continue
      kill -KILL -- "-$p" 2>/dev/null || true
      kill -KILL "$p" 2>/dev/null || true
    done
  fi
  case "$tmp" in
    */ai-harness-tests.*)
      pkill -f "$tmp" 2>/dev/null || true
      find "$tmp" -depth -delete 2>/dev/null || true
      ;;
  esac
}

# 자식을 띄워 record·ready를 기다린다. 전역 REAP_CHILD_PID·REAP_REC·REAP_RDY·REAP_OUT를 정한다.
start_reap_child() { # name mode
  local name="$1" mode="$2" i
  REAP_REC="$TEST_TMP/$name.record"
  REAP_RDY="$TEST_TMP/$name.ready"
  REAP_OUT="$TEST_TMP/$name.out"
  REAP_ERR="$TEST_TMP/$name.err"
  REAP_RECORD="$REAP_REC" REAP_READY="$REAP_RDY" bash "$REAP_FIXTURE" "$mode" >"$REAP_OUT" 2>"$REAP_ERR" &
  REAP_CHILD_PID=$!
  # 부모 셸이 set -m이라 백그라운드 job의 pgid는 자기 pid다
  track_test_process "$REAP_CHILD_PID" "$REAP_CHILD_PID"
  for i in $(seq 1 150); do
    [[ -f "$REAP_REC" ]] && break
    kill -0 "$REAP_CHILD_PID" 2>/dev/null || break
    sleep 0.1
  done
  [[ -f "$REAP_REC" ]] || { kill -KILL -- "-$REAP_CHILD_PID" 2>/dev/null || true; fail "$name: child records its processes ($(tail -3 "$REAP_ERR" 2>/dev/null))"; }
  if [[ "$mode" == wait ]]; then
    for i in $(seq 1 50); do [[ -f "$REAP_RDY" ]] && break; sleep 0.1; done
    [[ -f "$REAP_RDY" ]] || { force_reap "$REAP_REC" "$(rec_get "$REAP_REC" TEST_TMP)"; fail "$name: child is ready"; }
  fi
}

# 자식이 끝난(또는 죽은) 뒤 기록한 pid·호스트 수·자식 $TEST_TMP가 15초 안에 모두 사라지는지 본다. 남으면 정리한 뒤 fail한다.
assert_reaped() { # name
  local name="$1" rec="$TEST_TMP/$1.record" tmp pids alive hosts i
  tmp="$(rec_get "$rec" TEST_TMP)"
  pids="$(rec_get "$rec" BOARD_PID) $(rec_get "$rec" HOST_PID) $(rec_get "$rec" SESSION_PIDS)"
  alive="" hosts=""
  for i in $(seq 1 150); do
    # shellcheck disable=SC2086
    alive="$(alive_of $pids)"
    [[ -z "$alive" && ! -e "$tmp" ]] && break
    sleep 0.1
  done
  # ps eww는 느려 대기 반복 안에서 부르지 않고 대기가 끝난 뒤 한 번 센다
  hosts="$(count_hosts_under "$tmp")"
  if [[ -n "$alive" || "$hosts" != 0 || -e "$tmp" ]]; then
    local tmp_left=no
    [[ -e "$tmp" ]] && tmp_left=yes
    force_reap "$rec" "$tmp"
    fail "$name: nothing is left after the area shell ends (still alive pids=[$alive] resident hosts=$hosts temp dir left=$tmp_left; host/fake claude orphaned)"
  fi
}

# 정상 종료(finish_tests): 영역이 끝나면 보드·호스트·가짜 claude와 임시 폴더가 모두 사라져야 한다.
start_reap_child ok ok
wait "$REAP_CHILD_PID" 2>/dev/null || fail "ok exit: child area exits 0 ($(tail -3 "$REAP_ERR"))"
assert_reaped ok
pass "a normally finished area leaves no board, host, session or temp dir"

# 실패 종료(fail → exit 1): 첫 실패에서 멈춰도 띄운 프로세스와 임시 폴더가 남지 않아야 한다.
start_reap_child failexit fail
rc=0
wait "$REAP_CHILD_PID" 2>/dev/null || rc=$?
assert_eq 1 "$rc" "failing child area exits 1"
assert_reaped failexit
pass "a failed area leaves no board, host, session or temp dir"

# 영역 셸에 TERM(run.sh stop_parallel이 Ctrl+C 때 보내는 신호): EXIT trap이 돌아 모두 치워야 한다.
start_reap_child term wait
kill -TERM "$REAP_CHILD_PID"
wait "$REAP_CHILD_PID" 2>/dev/null || true
assert_reaped term
pass "an area shell that gets TERM leaves no board, host, session or temp dir"

# 그룹 TERM 뒤 곧바로 KILL(watchdog이 TERM 5초 뒤 KILL하는 상황을 줄인 것): 영역 셸 안의 cleanup이 끝나기 전에 죽어도
# 영역 셸의 프로세스 그룹 밖에 있는 보드·호스트(setsid)·가짜 claude가 고아로 남지 않아야 한다.
start_reap_child kill wait
kill -TERM -- "-$REAP_CHILD_PID"
kill -KILL -- "-$REAP_CHILD_PID" 2>/dev/null || true
wait "$REAP_CHILD_PID" 2>/dev/null || true
assert_reaped kill
pass "an area shell killed after a group TERM leaves no board, host, session or temp dir"

finish_tests
