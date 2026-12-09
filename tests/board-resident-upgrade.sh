#!/usr/bin/env bash
# 회귀 테스트 — Harness Board 상주 세션 호스트: 옛 플러그인 경로 호스트 교체와 board.sh host-stop
# 실행: bash tests/run.sh board-resident-upgrade
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-board-resident.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-board-resident.sh"


# 플러그인이 업데이트되면 호스트가 옛 경로의 코드로 돌 수 있다. 보드는 host.json의 proto·script를 보고 옛 호스트를 바꾼다.
# 쥔 세션이 없거나 모두 idle이면(proto가 같든 다르든) 옛 호스트를 SIGTERM으로 끄고, 새 호스트가 같은 id로 --resume해 이어 쥔다.
# busy·waiting이거나 state 기록이 없는 세션이 있으면 미루고 "업데이트 적용 대기" 안내만 남기며, 5초마다 다시 보아 조건이 맞으면 바꾼다.
br_real() { python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$1"; }
BR_NEW_SCRIPT="$(br_real "$ROOT/scripts/board/resident_host.py")"
BR_OLD="$BR_T/oldplugin/scripts/board"
mkdir -p "$BR_OLD"
cp "$ROOT/scripts/board/resident_host.py" "$ROOT/scripts/board/resident.py" "$ROOT/scripts/board/platform_compat.py" "$BR_OLD/"
br_old_host() { # 옛 경로(기본 BR_OLD, 인자로 다른 사본)에서 호스트를 띄우고 BR_OLD_PID에 남긴다
  env PATH="$ROOT/tests/fixtures/board-resident:$PATH" HARNESS_METRICS_DIR="$BR_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$BR_T/projects" \
    BOARD_STUB_LOG="$BR_LOG" BOARD_HOST_IDLE=60 python3 -I "${1:-$BR_OLD}/resident_host.py" >>"$BR_T/oldhost.log" 2>&1 &
  BR_OLD_PID=$!
  br_wait "[[ \"\$(jq -r '.pid // empty' '$BR_HOST_JSON' 2>/dev/null)\" == $BR_OLD_PID ]]" 50 || fail "an old-path host starts"
}
br_host_script() { br_real "$(jq -r '.script // empty' "$BR_HOST_JSON" 2>/dev/null)"; }
br_old_start() { # 호스트에 직접 세션을 시작시키고 id(res|<sid>)를 BR_OLD_ID에 남긴다
  BR_OLD_ID="$(python3 -I -c '
import json, socket, sys
info = json.load(open(sys.argv[1]))
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(info["sock"])
s.sendall(json.dumps({"t": info["token"], "op": "start", "cwd": sys.argv[2], "prompt": sys.argv[3], "name": None}).encode() + b"\n")
print(json.loads(s.recv(65536))["r"]["id"])
' "$BR_HOST_JSON" "$BR_T/cwd" "$1")"
  BR_OLD_SID="${BR_OLD_ID#res|}"
  br_wait "[[ -n \"\$(br_launch_pid '$BR_OLD_SID')\" ]]" 50 || fail "the old-path host starts a session"
}
br_reg_state() { jq -r --arg s "$1" '.[$s].state // empty' "$BR_DATA/board/residents.json" 2>/dev/null; }
br_meta() { curl -s "http://127.0.0.1:$BR_PORT/status.json?t=${BR_URL#*t=}" | jq -c '.resident_host'; }
br_resume_of() { # 그 세션 id를 담은 마지막 실행 인자의 "--resume|<id>"
  jq -rs --arg s "$1" '[.[] | select(.argv and (.argv | index($s)))] | last | .argv | "\(.[index("--resume")])|\(.[index("--resume") + 1])"' "$BR_LOG"
}
br_hold_old() { # N회(0.1초) 동안 옛 호스트가 그대로인지 보며 그때그때 본 안내를 BR_SEEN에 모은다
  local i
  BR_SEEN=""
  for ((i = 0; i < $1; i++)); do
    [[ "$(jq -r '.pid // empty' "$BR_HOST_JSON" 2>/dev/null)" == "$BR_OLD_PID" ]] || return 1
    BR_SEEN="$BR_SEEN$(br_meta)"$'\n'
    sleep 0.1
  done
}
br_cleanup_old() { # 세션을 끝내고 보드·호스트를 정리해 다음 블록에 상태를 넘기지 않는다
  br_client end "$BR_OLD_ID" >/dev/null
  br_stop
  kill "$BR_OLD_PID" 2>/dev/null || true
  br_wait "[[ ! -f '$BR_HOST_JSON' ]]" 150 || fail "the host exits after the block ends its session"
}
BR_WAIT_MSG="업데이트 적용 대기 — 진행 중인 작업이 끝나면 자동으로 바뀜"
# 교체가 일어나 새 호스트가 같은 sid를 --resume으로 이어 쥘 때까지 확인한다(옛 launch pid는 $1)
br_expect_resumed() {
  br_wait "[[ \"\$(br_host_script)\" == '$BR_NEW_SCRIPT' ]]" 100 || fail "the old-path host is replaced by the current one ($(br_meta))"
  assert_eq "false" "$(br_alive "$BR_OLD_PID" && echo true || echo false)" "the old-path host is stopped"
  br_wait "[[ -n \"\$(br_launch_pid '$BR_OLD_SID')\" && \"\$(br_launch_pid '$BR_OLD_SID')\" != '$1' ]]" 100 || fail "the new host relaunches the session"
  assert_eq "--resume|$BR_OLD_SID" "$(br_resume_of "$BR_OLD_SID")" "the new host resumes the same session id"
  br_wait "[[ \"\$(br_client item '$BR_OLD_ID' | jq -r '.live')\" == true ]]" 50 || fail "the board shows the resumed session as live"
  br_wait "[[ \"\$(br_meta)\" == null ]]" 100 || fail "no upgrade notice remains after the replacement ($(br_meta))"
}

# 세션이 없는 옛 경로 호스트는 보드가 끄고 새로 띄운다.
br_old_host
assert_eq "$(br_real "$BR_OLD/resident_host.py")|1" "$(br_host_script)|$(jq -r '.proto' "$BR_HOST_JSON")" "the host records its script path and protocol"
br_start
br_wait "[[ \"\$(br_host_script)\" == '$BR_NEW_SCRIPT' ]]" 100 || fail "a board replaces an old-path host that holds no session ($(tail -3 "$BR_T/server.log"))"
assert_eq "false" "$(br_alive "$BR_OLD_PID" && echo true || echo false)" "the old-path host with no session is stopped"
br_stop
br_wait "[[ ! -f '$BR_HOST_JSON' ]]" 100 || fail "the replaced host exits once the board leaves"
pass "an old-path host that holds no session is replaced"
# 같은 proto의 옛 호스트가 idle 세션을 쥐고 있어도 세션을 끝내지 않고 새 호스트로 바꾸며, 새 호스트가 같은 id를 --resume으로 이어 쥔다.
br_old_host
br_old_start "hello old"
br_wait "[[ \"\$(br_reg_state '$BR_OLD_SID')\" == idle ]]" 100 || fail "the old-path session finishes its first turn and is recorded idle"
BR_OLD_LAUNCH="$(br_launch_pid "$BR_OLD_SID")"
br_start
br_expect_resumed "$BR_OLD_LAUNCH"
assert_eq "review" "$(br_client item "$BR_OLD_ID" | jq -r '.state')" "an unread result stays unread after the replacement"
assert_eq "true" "$(br_client end "$BR_OLD_ID" | jq -r '.ok')" "a person ends the resumed session"
br_wait "[[ \"\$(br_client item '$BR_OLD_ID' | jq -r '.live')\" == false ]]" 50 || fail "the resumed session ends"
pass "a same-protocol old host holding only an idle session is replaced and the new host resumes the same session"

# board.sh host-stop: 사람이 호스트를 끈다. 세션은 닫히되 사람이 끝낸 것이 아니므로 다음 호스트가 같은 id로 이어 쥔다.
BR_C="$(br_client new "$BR_T/cwd" "hello C" | jq -r '.id')"
BR_SID_C="${BR_C#res|}"
br_wait "[[ \"\$(br_client item '$BR_C' | jq -r '.state')\" == review ]]" 50 || fail "session C finishes its first turn"
BR_C_PID="$(br_launch_pid "$BR_SID_C")"
BR_HS_HOST="$(jq -r '.pid' "$BR_HOST_JSON")"
BR_HS="$(env HARNESS_METRICS_DIR="$BR_DATA" bash "$ROOT/scripts/board/board.sh" host-stop)"
assert_eq "true|$BR_HS_HOST" "$(jq -r '"\(.stopped)|\(.pid)"' <<<"$BR_HS")" "board.sh host-stop stops the resident host"
br_wait "jq -se --argjson p $BR_C_PID 'any(.[]; .pid == \$p and .eof)' '$BR_LOG' >/dev/null" 50 || fail "host-stop closes the session's input"
br_wait "[[ \"\$(br_launch_pid '$BR_SID_C')\" != '$BR_C_PID' ]]" 100 || fail "the next host resumes the session after host-stop"
assert_eq "--resume|$BR_SID_C" "$(jq -rs --arg s "$BR_SID_C" '[.[] | select(.argv and (.argv | index($s)))] | last | .argv | "\(.[index("--resume")])|\(.[index("--resume") + 1])"' "$BR_LOG")" "after host-stop the session comes back with the same id"
assert_eq "true" "$(br_client end "$BR_C" | jq -r '.ok')" "a person ends session C"
br_wait "[[ \"\$(br_client item '$BR_C' | jq -r '.live')\" == false ]]" 50 || fail "session C ends"
br_stop
br_wait "[[ ! -f '$BR_HOST_JSON' ]]" 100 || fail "the host exits once the last session ends and the board leaves"
assert_eq "{\"host\":false,\"stopped\":false}" "$(env HARNESS_METRICS_DIR="$BR_DATA" bash "$ROOT/scripts/board/board.sh" host-stop)" "host-stop with no host says so"
pass "host-stop hands open sessions to the next host"

# proto가 다른 옛 호스트도 세션이 모두 idle이면 읽기 전용으로 남기지 않고 바꾼다.
BR_OLD0="$BR_T/oldproto0/scripts/board"
mkdir -p "$BR_OLD0"
cp "$ROOT/scripts/board/resident.py" "$ROOT/scripts/board/platform_compat.py" "$BR_OLD0/"
sed 's/^PROTO = 1/PROTO = 0/' "$ROOT/scripts/board/resident_host.py" >"$BR_OLD0/resident_host.py"
br_old_host "$BR_OLD0"
assert_eq "0" "$(jq -r '.proto' "$BR_HOST_JSON")" "the old copy runs a different protocol"
br_old_start "hello proto zero"
br_wait "[[ \"\$(br_reg_state '$BR_OLD_SID')\" == idle ]]" 100 || fail "the proto-0 session finishes its first turn and is recorded idle"
BR_OLD_LAUNCH="$(br_launch_pid "$BR_OLD_SID")"
br_start
br_expect_resumed "$BR_OLD_LAUNCH"
assert_eq "null" "$(br_meta)" "a different-protocol host is not left read-only"
br_cleanup_old
pass "a different-protocol old host holding only an idle session is replaced and its session is resumed"

# 권한 대기(waiting) 세션을 쥔 옛 호스트는 바꾸지 않고 안내만 남기다가, 사람이 허용해 턴이 끝나 idle이 되면 바꾼다.
br_old_host
br_old_start "PERM please"
br_wait "[[ \"\$(br_reg_state '$BR_OLD_SID')\" == waiting ]]" 100 || fail "the old-path session waits for a permission and is recorded waiting"
BR_OLD_LAUNCH="$(br_launch_pid "$BR_OLD_SID")"
br_start
br_wait "[[ \"\$(br_meta)\" != null ]]" 100 || fail "the board shows a notice for the deferred upgrade"
assert_eq "$BR_WAIT_MSG" "$(br_meta | jq -r '.message')" "the notice says the update waits for running work"
# 교체되지 않음을 보는 대기: 보드 재확인(_subscribe_loop)이 5초 주기에 안내 캐시도 5초라, 12초면 재확인이 한 번 이상 지난다
br_hold_old 120 || fail "an old-path host with a waiting session is replaced too early"
assert_eq "0" "$(grep -c 'host-stop' <<<"$BR_SEEN" || true)" "the deferred-upgrade notice never mentions host-stop"
assert_eq "false" "$(jq -r '.readonly' <<<"$(br_meta)")" "a deferred upgrade stays usable"
br_wait "[[ \"\$(br_client waitperm '$BR_OLD_ID' 1 | jq -r '.seconds')\" != null ]]" 50 || fail "the board shows the pending permission through the old host"
assert_eq "true" "$(br_client allow "$BR_OLD_ID" | jq -r '.ok')" "a person allows the permission request"
br_expect_resumed "$BR_OLD_LAUNCH"
assert_eq "review" "$(br_client item "$BR_OLD_ID" | jq -r '.state')" "the result of the turn a person just answered stays unread after the replacement"
br_cleanup_old
pass "an old host holding a waiting session is replaced only after the turn ends, with a notice and no host-stop hint"

# state 기록이 없는 세션은 idle인지 알 수 없으므로 교체를 미루고 안내만 남긴다.
br_old_host
br_old_start "hello no state"
br_wait "[[ \"\$(br_reg_state '$BR_OLD_SID')\" == idle ]]" 100 || fail "the old-path session is recorded idle"
# 옛 호스트는 상태가 바뀔 때만 기록을 다시 쓰므로 편집이 덮이지 않는다
jq -c 'map_values(del(.state))' "$BR_DATA/board/residents.json" >"$BR_T/residents.tmp" && mv "$BR_T/residents.tmp" "$BR_DATA/board/residents.json"
assert_eq "" "$(br_reg_state "$BR_OLD_SID")" "the live record no longer has a state"
br_start
br_wait "[[ \"\$(br_meta)\" != null ]]" 100 || fail "the board shows a notice for the deferred upgrade"
assert_eq "$BR_WAIT_MSG" "$(br_meta | jq -r '.message')" "the notice says the update waits when a session state is unknown"
# 교체되지 않음을 보는 대기: R3와 같은 근거(5초 재확인 + 5초 캐시 → 12초)
br_hold_old 120 || fail "an old-path host with a stateless session is replaced"
assert_eq "0" "$(grep -c 'host-stop' <<<"$BR_SEEN" || true)" "the deferred-upgrade notice never mentions host-stop"
br_cleanup_old
pass "an old host holding a session without a recorded state is not replaced"

# 교체가 진행되는 동안 보낸 입력은 새 호스트로 가서 한 번만 전해진다(옛 호스트 프로세스로 가거나 사라지지 않는다).
br_old_host
br_old_start "hello R5"
br_wait "[[ \"\$(br_reg_state '$BR_OLD_SID')\" == idle ]]" 100 || fail "the old-path session is recorded idle"
BR_OLD_LAUNCH="$(br_launch_pid "$BR_OLD_SID")"
br_start
BR_R5_TEXT="R5 typed during upgrade"
assert_eq "true" "$(br_client send "$BR_OLD_ID" "$BR_R5_TEXT" | jq -r '.ok')" "a send made while the host is being replaced is accepted"
br_wait "[[ \"\$(br_client item '$BR_OLD_ID' | jq -r '.detail')\" == *'echo $BR_R5_TEXT'* ]]" 150 || fail "the session answers the text sent during the replacement"
br_expect_resumed "$BR_OLD_LAUNCH"
BR_R5_SEEN="$(jq -c -s --arg t "$BR_R5_TEXT" '[.[] | select(.stdin.type == "user" and ((.stdin.message.content | tostring) | contains($t)))] | {n: length, pid: (.[0].pid // 0)}' "$BR_LOG")"
assert_eq "1" "$(jq -r '.n' <<<"$BR_R5_SEEN")" "the text reaches the session exactly once"
assert_eq "true" "$([[ "$(jq -r '.pid' <<<"$BR_R5_SEEN")" != "$BR_OLD_LAUNCH" && "$(jq -r '.pid' <<<"$BR_R5_SEEN")" != 0 ]] && echo true || echo false)" "the text went to a process launched by the new host, not the old host's launch"
br_cleanup_old
pass "input sent during the replacement reaches the new host's session exactly once"

finish_tests
