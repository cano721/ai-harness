#!/usr/bin/env bash
# 회귀 테스트 — Harness Board 자동 종료(보는 사람이 없을 때)
# 실행: bash tests/run.sh board-idle
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-board.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-board.sh"

# 보드 자동 종료(#355): 런처로 켜고 잊어도 서버가 남지 않게 BOARD_IDLE_EXIT분 동안 보는 사람이 없으면 스스로 꺼진다.
# 붙잡은 권한 요청이 있으면 끄지 않는다(끄면 그 터미널 세션이 답을 잃는다). 0이면 끄지 않는다.
board_alive() { [[ "$(board_sh status | jq -r '.running')" == true ]]; }
# 시작 확인은 open 결과로 한다: open은 server.json의 pid·port·url을 확인한 뒤에만 running:true로 exit 0 한다.
# status를 다시 부르면 부하가 클 때 그 호출이 자동 종료 창보다 늦게 끝나 시작 단언이 실패한다(#982).
board_started() { [[ -n "$1" ]] && echo "$1" | jq -e '.running == true' >/dev/null; }
# 0.02분 = 1.2초. 서버는 max(0.5, IDLE_EXIT/4)초마다 확인하므로 2초 안팎이면 꺼진다.
BI_OPEN="$(BOARD_IDLE_EXIT=0.02 board_sh open)" || BI_OPEN=''
board_started "$BI_OPEN" || fail "board with idle exit starts"
for _ in $(seq 100); do board_alive || break; sleep 0.1; done
board_alive && fail "board exits after BOARD_IDLE_EXIT minutes with nobody watching"
assert_not_file "$BOARD_DATA/board/server.json"
BOARD_IDLE_EXIT=0 board_sh open >/dev/null
sleep 2  # 일어나지 않음 확인: 자동 종료 창(0.02분 기준 약 1.7초)보다 길게 지켜봐도 꺼지지 않음
board_alive || fail "BOARD_IDLE_EXIT=0 keeps the board running"
board_sh stop >/dev/null
# 서버가 요청을 붙잡은 것(actions.jsonl의 held 기록)을 본 뒤에 창을 연다 — curl이 늦게 도착해 창이 붙잡는 시간을 넘지 않게(#585).
BI_LOG="$BOARD_DATA/board/actions.jsonl"
BI_LOG_LINES="$(wc -l <"$BI_LOG" 2>/dev/null || echo 0)"
# 0.05분 = 3초: 띄운 직후 curl이 부하로 늦어도 서버가 요청을 붙잡기 전에 꺼지지 않게 idle 창을 넓힌다.
BOARD_IDLE_EXIT=0.05 BOARD_PERMISSION_WAIT=10 board_sh open >/dev/null
BI_TOKEN="$(jq -r '.token' "$BOARD_DATA/board/server.json")"
curl -s -m 15 -X POST -H "X-Board-Hook: $BI_TOKEN" -d '{"tool_name":"Bash","session_id":"s-idle"}' "http://127.0.0.1:$BOARD_PORT_T/hook/permission" >/dev/null &
BI_HOLD=$!
bi_held() { tail -n "+$((BI_LOG_LINES + 1))" "$BI_LOG" 2>/dev/null | grep -q '"held": true'; }
for _ in $(seq 1 100); do bi_held && break; sleep 0.1; done
bi_held || fail "the board holds the permission request"
sleep 4  # 일어나지 않음 확인: 권한 요청이 없으면 꺼졌을 시간(3초 + 확인 간격 0.75초)보다 길게. 붙잡는 시간(10초)은 이 창보다 넉넉히 길다
board_alive || fail "board does not exit while it holds a permission request"
wait "$BI_HOLD" 2>/dev/null || true
for _ in $(seq 100); do board_alive || break; sleep 0.1; done
board_alive && fail "board exits once the held request is released"
pass "harness board exits when nobody watches"

# ---- 개인 설정(HM_BOARD_IDLE_EXIT) 경유 (#783) ----
# 개인 설정으로 idle exit를 쓰면 환경변수 없이도 적용된다.
# board_sh에 BOARD_IDLE_EXIT= (빈 값)를 줘서 환경변수가 개입하지 않게 한다.
printf 'HM_BOARD_IDLE_EXIT="0.02"\n' >>"$BOARD_DATA/config"
BI_OPEN="$(BOARD_IDLE_EXIT='' board_sh open)" || BI_OPEN=''
board_started "$BI_OPEN" || fail "board with personal idle exit starts"
for _ in $(seq 100); do board_alive || break; sleep 0.1; done
board_alive && fail "board exits after HM_BOARD_IDLE_EXIT minutes with nobody watching"
pass "personal config HM_BOARD_IDLE_EXIT drives idle exit"

# 환경변수가 개인 설정보다 우선한다: BOARD_IDLE_EXIT=0(끄지 않음) + HM_BOARD_IDLE_EXIT=0.02 → 끄지 않는다.
BOARD_IDLE_EXIT=0 board_sh open >/dev/null
sleep 2  # 일어나지 않음 확인: 개인 설정 0.02분이 적용됐다면 꺼졌을 시간(약 1.7초)보다 길게 지켜봐도 꺼지지 않음
board_alive || fail "env BOARD_IDLE_EXIT=0 overrides personal config"
board_sh stop >/dev/null
pass "env BOARD_IDLE_EXIT overrides personal config HM_BOARD_IDLE_EXIT"

# ---- 설정 API (#783) ----
# 개인 설정을 지우고 서버를 다시 띄운다.
sed '/HM_BOARD_IDLE_EXIT/d' "$BOARD_DATA/config" >"$BOARD_DATA/config.tmp" && mv "$BOARD_DATA/config.tmp" "$BOARD_DATA/config"
BOARD_IDLE_EXIT=0 board_sh open >/dev/null
BI_API_URL="$(jq -r '.url' "$BOARD_DATA/board/server.json")"
BI_TOKEN="${BI_API_URL#*t=}"
BI_URL="http://127.0.0.1:$BOARD_PORT_T"

# GET /settings에 idle_exit가 있다.
BI_SETTINGS="$(curl -s "$BI_URL/settings?t=$BI_TOKEN")"
echo "$BI_SETTINGS" | jq -e '.idle_exit.minutes != null' >/dev/null || fail "GET /settings includes idle_exit.minutes"
echo "$BI_SETTINGS" | jq -e '.idle_exit.source' >/dev/null || fail "GET /settings includes idle_exit.source"
pass "GET /settings includes idle_exit"

# POST /settings/idle-exit 정상 저장.
BI_RES="$(curl -s -X POST -H "Content-Type: application/json" -H "Origin: http://127.0.0.1:$BOARD_PORT_T" -d "{\"t\":\"$BI_TOKEN\",\"minutes\":10}" "$BI_URL/settings/idle-exit")"
echo "$BI_RES" | jq -e '.ok' >/dev/null || fail "POST /settings/idle-exit saves minutes=10"
grep -q 'HM_BOARD_IDLE_EXIT="10"' "$BOARD_DATA/config" || fail "config file has HM_BOARD_IDLE_EXIT=10"
pass "POST /settings/idle-exit saves valid value"

# 저장 뒤 다시 읽으면 저장값(minutes)과 지금 적용 값(active)·덮는 환경변수(env)를 나눠 돌려준다.
BI_SETTINGS="$(curl -s "$BI_URL/settings?t=$BI_TOKEN")"
echo "$BI_SETTINGS" | jq -e '.idle_exit.minutes == 10' >/dev/null || fail "GET /settings returns saved minutes after save: $BI_SETTINGS"
echo "$BI_SETTINGS" | jq -e '.idle_exit.active == 0 and .idle_exit.env == "0" and .idle_exit.source == "env"' >/dev/null || fail "GET /settings keeps running value apart: $BI_SETTINGS"
pass "GET /settings shows saved value apart from running value"

# 0은 허용(끄지 않음).
BI_RES="$(curl -s -X POST -H "Content-Type: application/json" -H "Origin: http://127.0.0.1:$BOARD_PORT_T" -d "{\"t\":\"$BI_TOKEN\",\"minutes\":0}" "$BI_URL/settings/idle-exit")"
echo "$BI_RES" | jq -e '.ok' >/dev/null || fail "POST /settings/idle-exit accepts minutes=0"
pass "POST /settings/idle-exit accepts 0 (disable)"

# 음수는 거부.
BI_RES="$(curl -s -X POST -H "Content-Type: application/json" -H "Origin: http://127.0.0.1:$BOARD_PORT_T" -d "{\"t\":\"$BI_TOKEN\",\"minutes\":-5}" "$BI_URL/settings/idle-exit")"
echo "$BI_RES" | jq -e '.ok == false' >/dev/null || fail "POST /settings/idle-exit rejects negative"
pass "POST /settings/idle-exit rejects negative"

# 비숫자는 거부.
BI_RES="$(curl -s -X POST -H "Content-Type: application/json" -H "Origin: http://127.0.0.1:$BOARD_PORT_T" -d "{\"t\":\"$BI_TOKEN\",\"minutes\":\"abc\"}" "$BI_URL/settings/idle-exit")"
echo "$BI_RES" | jq -e '.ok == false' >/dev/null || fail "POST /settings/idle-exit rejects non-numeric"
pass "POST /settings/idle-exit rejects non-numeric"

board_sh stop >/dev/null

finish_tests
