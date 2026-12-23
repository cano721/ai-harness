#!/usr/bin/env bash
# 회귀 테스트 — 이슈 감시 로그 정리(scripts/issue-auto.sh prune_logs, #1348): 실행 로그와 verify-*.log를 따로 세어 종류마다 수정 시각
# 최신 50개를 남기고, working 기록의 로그는 지우지 않는다. 블록마다 ia run을 한 번 끝내 worker의 정리 경로를 탄다.
# mtime은 touch -t로 고정한다. 공용 준비는 tests/lib-issue-auto.sh.
# 실행: bash tests/run.sh issue-auto-logs
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

LG_DIR="$IA_DATA/issue-auto/logs"
lg_reset() { ia_reset; mkdir -p "$LG_DIR"; }
lg_mk() { # $1=파일 이름 $2=touch -t 시각(YYYYMMDDhhmm)
  : >"$LG_DIR/$1"
  touch -t "$2" "$LG_DIR/$1"
}
lg_run_name() { printf '20200101T0000%02dZ-acme-%s.log' "$1" "$((1000 + $1))"; } # $1=0..59
lg_verify_name() { printf 'verify-acme-smoke-%s.log' "$((1000 + $1))"; }
lg_count() { find "$LG_DIR" -type f -name "$1" | wc -l | tr -d ' '; }
lg_run() { # 새 이슈 #1을 끝까지 돌리고 그 실행의 로그 경로를 LG_NEW에 둔다
  local rc=0
  ia_issue 1 alice "" "$ACC"
  ia run >/dev/null 2>"$TEST_TMP/lg.err" || rc=$?
  assert_eq 0 "$rc" "run exits 0"
  assert_eq 1 "$(ia_starts)" "the runner is started once"
  assert_eq pr_opened "$(ia_rec 1 .result)" "the run of the new issue finishes"
  LG_NEW="$(ia_rec 1 .log)"
  assert_file "$LG_NEW" "the log of the run that just finished is kept"
}

# L1(#1348): 지울 로그는 이름이 아니라 수정 시각으로 고른다. 이름이 가장 뒤인 로그가 가장 오래됐으면 그것만 지운다.
lg_reset
for ((i = 0; i < 49; i++)); do lg_mk "$(lg_run_name "$i")" "$(printf '2020010200%02d' "$i")"; done
LG_OLD="20990101T000000Z-acme-2000.log"
lg_mk "$LG_OLD" 201901010000
lg_run
assert_not_file "$LG_DIR/$LG_OLD" "L1: the log with the oldest mtime is deleted even though its name sorts last"
assert_file "$LG_DIR/$(lg_run_name 0)" "L1: the log whose name sorts first is kept"
assert_eq 50 "$(lg_count '*.log')" "L1: 50 run logs remain"
pass "issue-auto log pruning picks the oldest run log by mtime, not by name"

# L2(#1348): verify-*.log는 실행 로그와 따로 센다. verify가 더 새롭고 많아도 실행 로그를 밀어내지 않는다.
# 수정 시각 순서는 이름순·역순 어느 쪽과도 다르다(분 = 7i mod 60). 경계의 둘(i=10, i=27)은 시각이 같아 이름이 뒤인 27이 남는다.
lg_reset
for ((i = 0; i < 10; i++)); do lg_mk "$(lg_run_name "$i")" "$(printf '2020010100%02d' "$i")"; done
for ((i = 0; i < 60; i++)); do
  m=$((i * 7 % 60))
  (( i != 27 )) || m=10
  lg_mk "$(lg_verify_name "$i")" "$(printf '2020010200%02d' "$m")"
done
lg_run
for ((i = 0; i < 10; i++)); do
  assert_file "$LG_DIR/$(lg_run_name "$i")" "L2: run log $i is kept next to newer verify logs"
done
assert_eq 50 "$(lg_count 'verify-*.log')" "L2: 50 verify logs remain"
for ((i = 0; i < 60; i++)); do
  # 지워지는 열 개: 분 0~8(i = 0·43·26·9·52·35·18·1·44)과, 분 10 동률에서 이름이 앞인 i=10.
  case "$i" in
    0|43|26|9|52|35|18|1|44|10) assert_not_file "$LG_DIR/$(lg_verify_name "$i")" "L2: verify log $i is among the ten oldest" ;;
    *) assert_file "$LG_DIR/$(lg_verify_name "$i")" "L2: verify log $i is among the newest 50" ;;
  esac
done
assert_eq 11 "$(( $(lg_count '*.log') - $(lg_count 'verify-*.log') ))" "L2: all 11 run logs remain"
pass "issue-auto log pruning counts verify logs separately from run logs"

# L3(#1348): working 기록이 가리키는 로그는 가장 오래돼도 남고 50개 셈에서 빠진다. 같이 오래된 done 기록의 로그는 지운다.
# 기록의 .log는 폴더가 달라도 파일 이름이 같으면 같은 로그다.
lg_reset
LG_WORK="$(lg_run_name 0)" LG_DONE="$(lg_run_name 1)"
lg_mk "$LG_WORK" 201901010000
lg_mk "$LG_DONE" 201901010001
for ((i = 2; i < 57; i++)); do lg_mk "$(lg_run_name "$i")" "$(printf '2020010100%02d' "$i")"; done
sleep 60 >/dev/null 2>&1 &
LG_PID=$!
ia_issue 900 alice harness:working "$ACC" "2026-10-01T00:00:00Z"
ia_race_record 900 "$(jq -cn --arg l "$TEST_TMP/elsewhere/$LG_WORK" --argjson p "$LG_PID" '{status:"working", worker_pid:$p, log:$l}')"
ia_race_record 901 "$(jq -cn --arg l "$TEST_TMP/elsewhere/$LG_DONE" '{status:"done", log:$l}')"
lg_run
kill -0 "$LG_PID" 2>/dev/null || fail "L3: the stand-in worker is still alive after the run"
assert_eq "working:$LG_PID" "$(ia_rec 900 '| "\(.status):\(.worker_pid)"')" "L3: the working record is not reclaimed"
assert_file "$LG_DIR/$LG_WORK" "L3: the log of a working record is kept although it is the oldest"
assert_not_file "$LG_DIR/$LG_DONE" "L3: the equally old log of a done record is deleted"
assert_not_file "$LG_DIR/$(lg_run_name 7)" "L3: the oldest unprotected run logs are deleted"
assert_file "$LG_DIR/$(lg_run_name 8)" "L3: the newest 50 unprotected run logs are kept"
assert_eq 51 "$(lg_count '*.log')" "L3: 50 run logs plus the protected one remain"
kill "$LG_PID" 2>/dev/null || true
wait "$LG_PID" 2>/dev/null || true
pass "issue-auto log pruning keeps the log of a working record"

finish_tests
