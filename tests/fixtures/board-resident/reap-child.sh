#!/usr/bin/env bash
# board-resident-reap 영역이 자식 영역 셸로 띄우는 fixture(#1045): 보드 서버·상주 호스트·가짜 claude 세션을 띄운 뒤
# 부모가 정한 방식(ok·fail·wait)으로 끝난다. 영역 파일이 아니다 — tests/board-resident-reap.sh만 부른다.
# 사용: REAP_RECORD=<기록 파일> REAP_READY=<준비 표식> bash reap-child.sh ok|fail|wait
# 기록 파일(KEY=값 줄)은 모두 뜬 뒤에만 원자적으로 만들고, 준비 표식은 기록 뒤에 만든다.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
# shellcheck source=tests/lib-board-resident.sh
source "$ROOT/tests/lib-board-resident.sh"

mode="${1:-}"
[[ -n "${REAP_RECORD:-}" && -n "${REAP_READY:-}" ]] || fail "REAP_RECORD and REAP_READY are set"

br_start
BR_NEW="$(br_client new "$BR_T/cwd" "reap me" | jq -r '.id')"
BR_SID="${BR_NEW#res|}"
[[ -n "$BR_SID" ]] || fail "a resident session opens"
BR_HOST_PID=""
BR_SESS_PID=""
for _ in $(seq 1 100); do
  BR_HOST_PID="$(jq -r '.pid // empty' "$BR_HOST_JSON" 2>/dev/null || true)"
  BR_SESS_PID="$(br_launch_pid "$BR_SID" 2>/dev/null || true)"
  [[ -n "$BR_HOST_PID" && -n "$BR_SESS_PID" ]] && br_alive "$BR_HOST_PID" && br_alive "$BR_SESS_PID" && break
  sleep 0.1
done
[[ -n "$BR_HOST_PID" && -n "$BR_SESS_PID" ]] || fail "the host and the fake claude session are up"

printf 'TEST_TMP=%s\nBOARD_PID=%s\nHOST_PID=%s\nSESSION_PIDS=%s\n' "$TEST_TMP" "$BR_PID" "$BR_HOST_PID" "$BR_SESS_PID" >"$REAP_RECORD.part"
mv "$REAP_RECORD.part" "$REAP_RECORD"

case "$mode" in
  ok)
    pass "child area finishes normally"
    finish_tests
    ;;
  fail)
    fail "child area fails on purpose"
    ;;
  wait)
    : >"$REAP_READY"
    while :; do sleep 0.2; done
    ;;
  *)
    fail "unknown mode: $mode"
    ;;
esac
