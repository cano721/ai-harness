#!/usr/bin/env bash
# 회귀 테스트 — 화면 밖 동작 검증 헬퍼 scripts/behavior-probe.sh(#974): 앱 기동·Doctor·HTTP 호출·CLI 실행·정리와 증거 파일
# 실행: bash tests/run.sh behavior-probe
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BP="$ROOT/scripts/behavior-probe.sh"
BP_EV="$TEST_TMP/bp-evidence"
BP_WWW="$TEST_TMP/bp-www"
mkdir -p "$BP_WWW"
bp() { bash "$BP" "$@" >/dev/null; }
printf 'hello\n' >"$BP_WWW/hello.txt"
BP_PORT="$(free_port)"

# 테스트 앱: python3 -m http.server(HTTPServer)는 bind 뒤 listen 전에 socket.getfqdn을 불러 역방향 DNS가 느린
# GitHub macOS 러너에서 준비 URL이 내내 000이 된다(#1114). getfqdn을 부르지 않는 TCPServer로 같은 정적 응답을 낸다.
cat >"$TEST_TMP/bp-serve.py" <<'EOF'
import functools, http.server, socketserver, sys

class Server(socketserver.TCPServer):
    allow_reuse_address = True

handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[2])
with Server(("127.0.0.1", int(sys.argv[1])), handler) as httpd:
    print("serving on 127.0.0.1:%s" % sys.argv[1], flush=True)
    httpd.serve_forever()
EOF

# start: 앱을 띄우고 준비 URL이 응답할 때까지 기다린 뒤 app.pid·app.log를 남긴다. 서버 인자에 $TEST_TMP가 들어가 영역 정리가 끈다.
assert_file "$BP"
bp_rc=0
bp start --dir "$BP_EV" --ready-url "http://127.0.0.1:$BP_PORT/hello.txt" --timeout 20 \
  -- python3 "$TEST_TMP/bp-serve.py" "$BP_PORT" "$BP_WWW" || bp_rc=$?
assert_eq "0" "$bp_rc" "start waits until the ready URL answers"
assert_file "$BP_EV/app.pid"
assert_file "$BP_EV/app.log"
BP_PID="$(<"$BP_EV/app.pid")"
kill -0 "$BP_PID" 2>/dev/null || fail "the started app keeps running after start returns"
pass "start launches the app, waits for readiness, and records app.pid and app.log"

# http: 루프백 요청의 요청·응답 헤더·본문·status를 <id>/에 남긴다. 루프백이 아닌 대상은 보내지 않고 exit 2다.
bp_rc=0
bp http --dir "$BP_EV" --name hello --method GET --url "http://127.0.0.1:$BP_PORT/hello.txt" --header 'Accept: text/plain' || bp_rc=$?
assert_eq "0" "$bp_rc" "an answered loopback request ends 0"
for f in request.txt response.headers response.body status; do assert_file "$BP_EV/hello/$f"; done
assert_eq "200" "$(<"$BP_EV/hello/status")" "the HTTP status is recorded"
assert_eq "hello" "$(<"$BP_EV/hello/response.body")" "the response body is recorded"
assert_contains "$(<"$BP_EV/hello/request.txt")" "GET http://127.0.0.1:$BP_PORT/hello.txt" "the request line is recorded"
assert_contains "$(<"$BP_EV/hello/request.txt")" "Accept: text/plain" "request headers are recorded"
printf '{"a":1}' >"$TEST_TMP/bp-body.json"
bp_rc=0
bp http --dir "$BP_EV" --name post --method POST --url "http://localhost:$BP_PORT/hello.txt" --data-file "$TEST_TMP/bp-body.json" || bp_rc=$?
assert_eq "0" "$bp_rc" "a request that the server answers with an error status still ends 0"
[[ "$(<"$BP_EV/post/status")" =~ ^[45][0-9][0-9]$ ]] || fail "the error status is recorded (actual=$(<"$BP_EV/post/status"))"
assert_contains "$(<"$BP_EV/post/request.txt")" '{"a":1}' "the request body is recorded"
for url in "http://example.com/" "http://127.0.0.1@example.com/" "https://10.0.0.1:8443/x" "file:///etc/passwd"; do
  bp_rc=0
  bp http --dir "$BP_EV" --name outside --method GET --url "$url" >/dev/null 2>&1 || bp_rc=$?
  assert_eq "2" "$bp_rc" "a request to a non-loopback target is refused: $url"
done
[[ ! -e "$BP_EV/outside" ]] || fail "a refused request leaves no evidence folder"
pass "http records request, response, and status for loopback targets and refuses any other host"

# cli: 실패한 명령의 종료 코드·출력을 기록하고 헬퍼 자신은 0으로 끝난다. 저장 값 재조회는 <id>.stored로 남긴다.
bp_rc=0
bp cli --dir "$BP_EV" --name export -- sh -c 'echo out-line; echo err-line >&2; exit 3' || bp_rc=$?
assert_eq "0" "$bp_rc" "the helper ends 0 even when the command fails"
for f in command.txt stdout stderr exit_code; do assert_file "$BP_EV/export/$f"; done
assert_eq "3" "$(<"$BP_EV/export/exit_code")" "the command exit code is recorded"
assert_eq "out-line" "$(<"$BP_EV/export/stdout")" "stdout is recorded"
assert_eq "err-line" "$(<"$BP_EV/export/stderr")" "stderr is recorded"
assert_contains "$(<"$BP_EV/export/command.txt")" "sh -c" "the command line is recorded"
bp cli --dir "$BP_EV" --name export.stored -- cat "$BP_WWW/hello.txt"
assert_eq "hello:0" "$(<"$BP_EV/export.stored/stdout"):$(<"$BP_EV/export.stored/exit_code")" "a stored value read back is recorded under <id>.stored"
pass "cli records the command, output, and exit code without failing itself"

# doctor: 점검 명령의 출력과 종료 코드를 증거 폴더 맨 위에 남긴다.
bp_rc=0
bp doctor --dir "$BP_EV" -- sh -c 'echo db: local; exit 4' || bp_rc=$?
assert_eq "0" "$bp_rc" "doctor records a failing check without failing itself"
assert_eq "4" "$(<"$BP_EV/doctor.exit")" "the doctor exit code is recorded"
assert_contains "$(<"$BP_EV/doctor.out")" "db: local" "the doctor output is recorded"
pass "doctor records its output and exit code"

# stop: 앱 프로세스 그룹에 TERM(유예 뒤 KILL)을 보내고 남은 프로세스가 없음을 확인한다.
bp_rc=0
bp stop --dir "$BP_EV" || bp_rc=$?
assert_eq "0" "$bp_rc" "stop ends 0 when nothing is left"
for _ in $(seq 1 50); do kill -0 "$BP_PID" 2>/dev/null || break; sleep 0.1; done
kill -0 "$BP_PID" 2>/dev/null && fail "the app process is gone after stop"
pgrep -f "$BP_WWW" >/dev/null && fail "no process of the app is left after stop"
bp_rc=0
bp stop --dir "$BP_EV" >/dev/null 2>&1 || bp_rc=$?
assert_eq "0" "$bp_rc" "stop is safe to run again"
pass "stop ends the app process group and leaves nothing running"

# start가 준비를 기다리다 시간이 넘으면 exit 1이고, 띄운 앱을 남기지 않는다.
BP_EV2="$TEST_TMP/bp-evidence-timeout"
bp_rc=0
bp start --dir "$BP_EV2" --ready-url "http://127.0.0.1:$(free_port)/" --timeout 1 -- sleep 30 "$TEST_TMP" >/dev/null 2>&1 || bp_rc=$?
assert_eq "1" "$bp_rc" "start that never gets ready ends 1"
for _ in $(seq 1 50); do pgrep -f "sleep 30 $TEST_TMP" >/dev/null || break; sleep 0.1; done
pgrep -f "sleep 30 $TEST_TMP" >/dev/null && fail "a start that timed out leaves no app running"
pass "start times out with exit 1 and stops what it started"

# 시간 초과로 끝나면 app.log 끝부분을 stderr에 함께 내 CI 로그만으로 원인을 볼 수 있다. 빈 로그도 에러 없이 exit 1이다.
# sleep은 경로 인자를 받지 않으므로 $TEST_TMP는 sh의 $0으로 넘겨 영역 정리가 끌 수 있게 한다.
bp_group_gone() { # 증거 폴더 → app.pid의 프로세스 그룹이 사라질 때까지 기다린다
  local pgid
  pgid="$(<"$1/app.pid")"
  for _ in $(seq 1 50); do kill -0 -- "-$pgid" 2>/dev/null || return 0; sleep 0.1; done
  return 1
}
BP_EV3="$TEST_TMP/bp-evidence-tail"
bp_rc=0
bash "$BP" start --dir "$BP_EV3" --ready-url "http://127.0.0.1:$(free_port)/" --timeout 1 \
  -- sh -c 'echo bp-tail-marker; sleep 30; : "$0"' "$TEST_TMP" >/dev/null 2>"$TEST_TMP/bp-tail.err" || bp_rc=$?
assert_eq "1" "$bp_rc" "start that never gets ready ends 1 with a log tail"
assert_contains "$(<"$TEST_TMP/bp-tail.err")" "was not ready within 1s" "the timeout message is kept"
assert_contains "$(<"$TEST_TMP/bp-tail.err")" "bp-tail-marker" "the timeout message carries the app.log tail"
bp_group_gone "$BP_EV3" || fail "a start that timed out with a log tail leaves no app running"
BP_EV4="$TEST_TMP/bp-evidence-empty"
bp_rc=0
bash "$BP" start --dir "$BP_EV4" --ready-url "http://127.0.0.1:$(free_port)/" --timeout 1 \
  -- sh -c 'sleep 30; : "$0"' "$TEST_TMP" >/dev/null 2>"$TEST_TMP/bp-empty.err" || bp_rc=$?
assert_eq "1" "$bp_rc" "a timeout with an empty app.log still ends 1"
assert_contains "$(<"$TEST_TMP/bp-empty.err")" "was not ready within 1s" "an empty-log timeout is a real timeout"
assert_contains "$(<"$TEST_TMP/bp-empty.err")" "(app.log is empty)" "an empty app.log is reported"
bp_group_gone "$BP_EV4" || fail "a start that timed out with an empty log leaves no app running"
pass "start prints the app.log tail on stderr when it times out"

# 인자 오류는 사용법과 exit 2다.
for args in "" "nope" "start --dir $BP_EV" "http --dir $BP_EV --name x --method GET" "cli --dir $BP_EV --name ../x -- true" "cli --name x -- true" "doctor --dir $BP_EV" "stop"; do
  bp_rc=0
  # shellcheck disable=SC2086  # 인자 목록을 단어로 나눠 넘긴다
  bp $args >/dev/null 2>&1 || bp_rc=$?
  assert_eq "2" "$bp_rc" "argument error exits 2: '$args'"
done
pass "argument errors print usage and exit 2"

finish_tests
