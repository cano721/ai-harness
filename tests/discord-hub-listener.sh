#!/usr/bin/env bash
# 회귀 테스트 — 선택 설치 스킬 discord-hub(catalog/discord-hub)의 리스너: 가짜 Gateway·REST·webhook 수신기에 실제 hub.py run을 붙여
# 스레드·반응·webhook 호출, Gateway 세션(IDENTIFY·heartbeat·RESUME·재연결), 상태 글, 중복 실행 차단을 본다.
# 점검(check)·누출 없음·상주 실행 등록(가짜 launchctl)·setup.sh check 분기도 여기서 본다 (#782)
# 실제 Discord·키체인·launchctl을 쓰지 않는다: tests/lib-discord-hub.sh가 모든 이음매를 $TEST_TMP의 가짜로 돌린다.
# 실행: bash tests/run.sh discord-hub-listener
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-setup.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-setup.sh"
# shellcheck source=tests/lib-discord-hub.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-discord-hub.sh"

DH_HTTP="$DH_FAKE/http.jsonl"
DH_GW="$DH_FAKE/gateway.jsonl"
DH_EYES="%F0%9F%91%80"
DH_LOCK="%F0%9F%94%92"
DH_WARN="%E2%9A%A0%EF%B8%8F"
# 가짜 Gateway로 MESSAGE_CREATE 하나를 보낸다. 연결이 바뀌는 중이면(409) 잠깐 다시 시도한다.
dh_msg() { # 글 id, 채널 id, 글쓴이 id, 글, [서버 id], [d에 입힐 jq 필터]
  local body
  body="$(jq -cn --arg id "$1" --arg c "$2" --arg a "$3" --arg t "$4" --arg g "${5:-900}" \
    '{t: "MESSAGE_CREATE", d: ({id: $id, channel_id: $c, guild_id: $g, content: $t, attachments: [], author: {id: $a, username: "u\($a)"}} | '"${6:-.}"')}')"
  for _ in $(seq 1 30); do
    [[ "$(dh_ctl "${DH_MSG_VIA:-dispatch}" "$body")" == 200 ]] && return 0
    sleep 0.1
  done
  fail "the fake gateway has no connection to send message $1"
}
dh_hub_start() {
  python3 -I -B "$DH_SCRIPTS/hub.py" run >>"$DH_T/hub.log" 2>&1 &
  DH_HUB_PID=$!
}
dh_hub_stop() {
  kill "$DH_HUB_PID" 2>/dev/null || true
  wait "$DH_HUB_PID" 2>/dev/null || true
}
dh_hooks() { dh_http "[.[] | select(.path | startswith(\"/hook/\"))] | $1"; }        # 에이전트 webhook 수신 기록
dh_paths() { dh_http "[.[] | select(.path | contains(\"$1\")) | \"\\(.method) \\(.path)\"] | join(\" \")" | jq -r .; }  # 경로에 낱말이 든 요청

dh_fake_start
dh_config
dh_rules '{
  "GET /channels/2001": {body: {id: "2001", type: 11, parent_id: "20", guild_id: "900"}},
  "GET /channels/20/messages/2001": {body: {id: "2001", channel_id: "20", content: "@dana-bot 시작", author: {id: "100", username: "u100"}}},
  "GET /channels/2001/messages": {body: [
    {id: "3", content: "둘째", author: {id: "100", username: "u100", global_name: "Dana"}}, {id: "2", content: "", author: {id: "100", username: "u100"}},
    {id: "1", content: "첫째", author: {id: "1", username: "hubbot", bot: true}}]},
  "GET /channels/2101": {body: {id: "2101", type: 11, parent_id: "20", guild_id: "900"}},
  "GET /channels/20/messages/2101": {body: {id: "2101", channel_id: "20", content: "내 봇에게", author: {id: "101", username: "u101"}}},
  "POST /channels/20/messages/1012/threads": {status: 403, body: {message: "Missing Permissions"}},
  "POST /channels/20/messages/1030/threads": [{status: 429, headers: {"Retry-After": "0.1"}, body: {retry_after: 0.1}}, {body: {id: "1030"}}]
}'
dh_hub_start
dh_wait "$DH_GW" 'any(.[]; .event == "frame" and .op == 2)' || fail "the hub did not identify with the gateway ($(tail -5 "$DH_T/hub.log"))"

# B1: 주인이 이름으로 부른 글 → 스레드를 열고 그 에이전트 webhook을 부른 뒤 👀. 주인 글이라 스레드에 주인을 넣지 않는다.
dh_msg 1001 20 100 "@dana-bot 일정 알려줘"
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/20/messages/1001/reactions/$DH_EYES/@me\")" || fail "the owner's named message is not acknowledged ($(dh_paths 1001))"
assert_eq "/hook/bot-$DH_HOOK_MARK discord-hub request 1001 dana-bot bot work 일정 알려줘 u100 true https://discord.com/channels/900/20/1001" \
  "$(dh_hooks 'last | "\(.path) \(.body.source) \(.body.kind) \(.body.subject) \(.body.agent) \(.body.bot) \(.body.channel) \(.body.text) \(.body.author) \(.body.from_owner) \(.body.link)"' | jq -r .)" \
  "the agent webhook gets the request without the name"
assert_eq "일정 알려줘" "$(dh_http '.[] | select(.path == "/channels/20/messages/1001/threads") | .body.name' | jq -r .)" "the thread is named after the request"
assert_eq "" "$(dh_paths thread-members)" "the owner is not added to their own thread"
assert_eq "Bot $DH_TOKEN" "$(dh_http '.[] | select(.path == "/channels/20/messages/1001/threads") | .auth' | jq -r .)" "REST calls carry the bot token"
pass "discord-hub listener: an owner's named message opens a thread and wakes the agent (B1)"

# B2: 다른 멤버가 members 에이전트를 부르면 author에 (동료)가 붙고 스레드에 주인을 넣는다.
dh_msg 1002 20 101 "@dana-workbot 배포 확인" 900 '.member = {nick: "Lee"}'
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/20/messages/1002/reactions/$DH_EYES/@me\")" || fail "a member's allowed message is not acknowledged"
assert_eq "/hook/work-$DH_HOOK_MARK Lee (동료) false" "$(dh_hooks 'last | "\(.path) \(.body.author) \(.body.from_owner)"' | jq -r .)" "a member's request is marked as a colleague"
assert_eq "PUT /channels/1002/thread-members/100" "$(dh_paths thread-members)" "the owner is added to a thread someone else started"
pass "discord-hub listener: a member's request is marked and the owner joins the thread (B2)"

# B3: 권한 없는 @이름 → 🔒만. 스레드도 webhook도 없다.
dh_msg 1003 20 101 "@dana-bot 일정 알려줘"
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/20/messages/1003/reactions/$DH_LOCK/@me\")" || fail "a member who may not call the agent gets no lock"
assert_eq "PUT /channels/20/messages/1003/reactions/$DH_LOCK/@me" "$(dh_paths 1003)" "a denied message gets a lock and nothing else"
assert_eq "2" "$(dh_hooks 'length')" "a denied message wakes nobody"
pass "discord-hub listener: a member who may not call an agent gets a lock and no thread (B3)"

# B4·B7: 다른 멤버의 이름 없는 글, 다른 허브의 이름, 봇 글, 목록 밖 서버 글은 그대로 둔다. 두 번째 서버의 글은 처리한다.
dh_msg 1004 20 101 "배포 확인"
dh_msg 1005 20 100 "@lee-workbot 배포 확인"
dh_msg 1006 7777 100 "@dana-bot 봇이 쓴 글" 900 '.author.bot = true'
dh_msg 1007 7778 100 "@dana-bot webhook이 쓴 글" 900 '.webhook_id = "5"'
dh_msg 1021 10 100 "@dana-bot 다른 서버" 901
dh_msg 1020 50 100 "둘째 서버의 글" 950
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/50/messages/1020/reactions/$DH_EYES/@me\")" || fail "a message in the second listed server is not handled"
assert_eq "request 1020 dana-bot second" "$(dh_hooks 'last | "\(.body.kind) \(.body.subject) \(.body.agent) \(.body.channel)"' | jq -r .)" "every listed server is heard"
for id in 1004 1005 1006 7777 1007 7778 1021; do
  assert_eq "" "$(dh_paths "$id")" "message $id causes no Discord call"
done
assert_eq "3" "$(dh_hooks 'length')" "ignored messages wake nobody"
pass "discord-hub listener: plain member messages, other hubs' names, bots and unlisted servers are left alone (B4, B7)"

# B5: 스레드 글 → 첫 글을 REST로 읽어 그 에이전트에게 followup으로, 앞선 대화와 함께. 다른 멤버가 연 스레드의 주인 글은 그대로 둔다.
dh_msg 2102 2101 100 "이어서"
dh_msg 2002 2001 100 "이어서"
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/2001/messages/2002/reactions/$DH_EYES/@me\")" || fail "a thread message is not handled ($(dh_paths 2001))"
assert_eq "/hook/bot-$DH_HOOK_MARK followup 2001 이어서 hubbot:첫째,Dana:둘째" \
  "$(dh_hooks 'last | "\(.path) \(.body.kind) \(.body.subject) \(.body.text) \([.body.history[] | "\(.who):\(.text)"] | join(","))"' | jq -r .)" \
  "a thread message goes to the agent its first message woke, with the talk so far"
assert_contains "$(dh_paths /channels/2001/messages)" "GET /channels/2001/messages?limit=12&before=2002" "the history is read before the message"
assert_eq "0" "$(dh_hooks '[.[] | select(.body.subject == "2101")] | length')" "a thread another member started is left alone"
assert_eq "" "$(dh_paths 2102)" "the owner's message in another hub's thread gets no reaction"
pass "discord-hub listener: thread messages follow the first message's agent (B5)"

# B6: 깨우지 못하면 ⚠️와 스레드에 사유 한 줄(주소 없음). 스레드를 열지 못하면 ⚠️만, webhook은 부르지 않는다.
dh_msg 1010 20 100 "@dana-downbot 깨워 봐"
dh_msg 1011 20 100 "@dana-deadbot 깨워 봐"
dh_msg 1012 20 100 "@dana-bot 스레드 실패"
dh_wait "$DH_HTTP" 'any(.[]; .path == "/channels/1010/messages") and any(.[]; .path == "/channels/1011/messages")' || fail "a failed wake leaves no reason in the thread"
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/20/messages/1012/reactions/$DH_WARN/@me\")" || fail "a failed thread gets no warning"
assert_eq "dana-downbot 을(를) 깨우지 못했어요: HTTP 500" "$(dh_http '.[] | select(.path == "/channels/1010/messages") | .body.content' | jq -r .)" "the thread says why the agent did not wake"
assert_eq "dana-deadbot 을(를) 깨우지 못했어요: URLError" "$(dh_http '.[] | select(.path == "/channels/1011/messages") | .body.content' | jq -r .)" "a connection failure is named by its kind"
assert_contains "$(dh_paths 1010/reactions) $(dh_paths 1011/reactions)" "$DH_WARN" "a failed wake is marked with a warning"
if dh_http '[.[] | select(.path | startswith("/channels/")) | .body | tostring] | join(" ")' | grep -qE "MARKER|127\.0\.0\.1"; then fail "a message to Discord carries a webhook address"; fi
assert_eq "0" "$(dh_hooks '[.[] | select(.body.subject == "1012")] | length')" "no agent is woken when the thread cannot be opened"
pass "discord-hub listener: failures are marked and explained without the address (B6)"

# B11: REST 429는 Retry-After 뒤 다시 시도한다.
dh_msg 1030 20 100 "@dana-bot 한도"
dh_wait "$DH_HTTP" 'any(.[]; .path | startswith("/hook/")) and any(.[]; (.path | startswith("/hook/")) and .body.subject == "1030")' || fail "a rate limited call is not retried"
assert_eq "2" "$(dh_http '[.[] | select(.path == "/channels/20/messages/1030/threads")] | length')" "the thread call is made again after Retry-After"
pass "discord-hub listener: a rate limited REST call is retried (B11)"

# B10: 같은 데이터 폴더로 허브를 또 띄우면 안내와 비0, 첫 허브는 계속 돈다.
dh_run dh_py hub.py run
[[ "$DH_RUN_RC" != 0 ]] || fail "a second hub starts"
assert_contains "$DH_RUN_OUT" "이미 돌고 있음" "the second hub says one is already running"
kill -0 "$DH_HUB_PID" 2>/dev/null || fail "the first hub stopped when a second one was started"
assert_eq "1" "$(dh_gw '[.[] | select(.event == "open")] | length')" "the second hub never connects"
pass "discord-hub listener: only one hub runs per data folder (B10)"

# B9(없음): status_channel_id가 없으면 상태 글을 올리지 않는다.
assert_eq "" "$(dh_paths /channels/30)" "no status message without a status channel"

# B8: Gateway 세션 — IDENTIFY, heartbeat, 마스킹, 조각 프레임·ping, 느린 webhook 중 heartbeat, RESUME, 새 IDENTIFY, 재시도 없는 종료.
assert_eq "33281 $DH_TOKEN /?v=10&encoding=json" "$(dh_gw '(.[] | select(.event == "frame" and .op == 2) | "\(.d.intents) \(.d.token)") + " " + (.[0].target)' | jq -r .)" "IDENTIFY carries the intents and the token"
dh_wait "$DH_GW" '[.[] | select(.event == "frame" and .op == 1)] | length >= 2' || fail "the hub sends no heartbeat"
DH_MSG_VIA=fragment dh_msg 1040 20 100 "@dana-bot 조각"
dh_wait "$DH_HTTP" 'any(.[]; (.path | startswith("/hook/")) and .body.subject == "1040")' || fail "a fragmented frame is not put together"
dh_wait "$DH_GW" 'any(.[]; .event == "control" and .opcode == 10 and .text == "ping-mid")' || fail "a ping is not answered with a pong"
DH_BEATS="$(dh_gw '[.[] | select(.event == "frame" and .op == 1)] | length')"
dh_msg 1041 20 100 "@dana-slowbot 느린 webhook"
dh_wait "$DH_HTTP" "any(.[]; .path == \"/channels/20/messages/1041/reactions/$DH_EYES/@me\")" || fail "the slow webhook never returned"
[[ "$(dh_gw '[.[] | select(.event == "frame" and .op == 1)] | length')" -ge $((DH_BEATS + 3)) ]] || fail "heartbeats stop while a webhook is slow"
DH_SEQ="$(dh_gw '[.[] | select(.event == "frame" and .op == 1)] | last | .d')"
assert_eq "200" "$(dh_ctl send '{"op":7,"d":null}')" "the fake gateway asks for a reconnect"
dh_wait "$DH_GW" 'any(.[]; .conn == 2 and .event == "frame" and .op == 6)' || fail "op 7 is not followed by RESUME"
assert_eq "sess-1 $DH_TOKEN true /resume?v=10&encoding=json" \
  "$(dh_gw '(.[] | select(.conn == 2 and .event == "frame" and .op == 6) | "\(.d.session_id) \(.d.token) \(.d.seq >= '"$DH_SEQ"')") + " " + (.[] | select(.conn == 2 and .event == "open") | .target)' | jq -r .)" \
  "RESUME goes to the resume url with the session id and the last sequence"
assert_eq "4000" "$(dh_gw '.[] | select(.conn == 1 and .event == "close") | .code')" "the old connection is closed with a code that keeps the session"
assert_eq "200" "$(dh_ctl drop '{}')" "the fake gateway drops the connection"
dh_wait "$DH_GW" 'any(.[]; .conn == 3 and .event == "frame" and .op == 6)' || fail "a dropped connection is not resumed"
assert_eq "200" "$(dh_ctl ack '{"on":false}')" "the fake gateway stops acknowledging heartbeats"
dh_wait "$DH_GW" 'any(.[]; .conn == 4 and .event == "open")' || fail "a missing heartbeat ACK does not reconnect"
assert_eq "200" "$(dh_ctl ack '{"on":true}')" "the fake gateway acknowledges heartbeats again"
dh_wait "$DH_GW" 'any(.[]; .conn >= 4 and .event == "frame" and .op == 6)' || fail "the hub does not resume after a missing ACK"
dh_msg 1042 20 100 "@dana-bot 이어 붙은 뒤"
dh_wait "$DH_HTTP" 'any(.[]; (.path | startswith("/hook/")) and .body.subject == "1042")' || fail "messages are not handled after a resume"
DH_CONNS="$(dh_gw '[.[] | select(.event == "open")] | length')"
for _ in $(seq 1 30); do [[ "$(dh_ctl send '{"op":9,"d":false}')" == 200 ]] && break; sleep 0.1; done
dh_wait "$DH_GW" "any(.[]; .conn > $DH_CONNS and .event == \"frame\" and .op == 2)" || fail "an invalid session is not followed by a new IDENTIFY"
assert_eq "true" "$(dh_gw '[.[] | select(.event == "frame" or .event == "close" or .event == "control") | .masked] | all')" "every client frame is masked"
DH_CONNS="$(dh_gw '[.[] | select(.event == "open")] | length')"
for _ in $(seq 1 30); do [[ "$(dh_ctl close '{"code":4004}')" == 200 ]] && break; sleep 0.1; done
DH_HUB_RC=0
for _ in $(seq 1 50); do kill -0 "$DH_HUB_PID" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$DH_HUB_PID" 2>/dev/null; then fail "the hub keeps running after close 4004"; fi
wait "$DH_HUB_PID" || DH_HUB_RC=$?
[[ "$DH_HUB_RC" != 0 ]] || fail "the hub exits 0 after close 4004"
assert_contains "$(<"$DH_T/hub.log")" "재시도하지 않음" "the log says why the hub gave up"
assert_eq "$DH_CONNS" "$(dh_gw '[.[] | select(.event == "open")] | length')" "the hub does not reconnect after close 4004"
pass "discord-hub gateway: identify, heartbeat, masking, fragments, resume, re-identify and fatal close (B8)"

# B9·B5(재시작): 상태 채널이 있으면 첫 주기에 글을 올리고, 다음 주기에 같은 글을 고치고, 지워졌으면(404) 다시 올린다.
# 허브를 다시 띄운 뒤에도 스레드 글은 첫 글의 에이전트에게 간다(기억이 아니라 REST로 읽는다).
dh_config '.status_channel_id = "30"'
dh_rules '{
  "GET /channels/2001": {body: {id: "2001", type: 11, parent_id: "20", guild_id: "900"}},
  "GET /channels/20/messages/2001": {body: {id: "2001", channel_id: "20", content: "@dana-bot 시작", author: {id: "100", username: "u100"}}},
  "GET /channels/2001/messages": {body: []},
  "POST /channels/30/messages": [{body: {id: "7001"}}, {body: {id: "7002"}}],
  "PATCH /channels/30/messages/7001": [{body: {id: "7001"}}, {status: 404, body: {message: "Unknown Message"}}]
}'
: >"$DH_HTTP"
: >"$DH_GW"
dh_hub_start
dh_wait "$DH_HTTP" 'any(.[]; .method == "PATCH" and .path == "/channels/30/messages/7002")' || fail "the status message is not kept fresh ($(dh_paths /channels/30))"
assert_eq "POST PATCH PATCH POST PATCH" "$(dh_http '[.[] | select(.path | startswith("/channels/30/messages")) | .method][0:5] | join(" ")' | jq -r .)" \
  "the status message is posted once, edited, and posted again only after it was deleted"
assert_eq "30 7002" "$(jq -r '"\(.channel) \(.message)"' "$DH_T/data/discord-hub/status-message.json")" "the status message id is remembered"
DH_STATUS="$(dh_http '[.[] | select(.path == "/channels/30/messages")][0].body.content' | jq -r .)"
assert_contains "$DH_STATUS" "**dana-mac** · 주인 <@100> · 살아 있음 확인 <t:" "the status message names the host and the owner"
assert_contains "$DH_STATUS" "- \`@dana-workbot\` — 누구나 · 기본 채널 #work" "the status message lists each agent"
dh_msg 2003 2001 100 "다시 띄운 뒤"
dh_wait "$DH_HTTP" 'any(.[]; (.path | startswith("/hook/")) and .body.text == "다시 띄운 뒤")' || fail "a thread message is not handled after a restart"
assert_eq "/hook/bot-$DH_HOOK_MARK followup 2001" "$(dh_hooks 'last | "\(.path) \(.body.kind) \(.body.subject)"' | jq -r .)" "the thread still belongs to the first message's agent after a restart"
dh_hub_stop
pass "discord-hub listener: the status message is edited in place and threads survive a restart (B9, B5)"

# C2: 점검 — 모두 준비됐을 때만 exit 0. 설정·토큰 오류는 2, 나머지 문제는 1. webhook 관리 권한 없음은 경고다.
dh_config '.agents |= with_entries(select(.key == "dana-bot" or .key == "dana-workbot")) | .status_channel_id = "30"'
dh_rules '{"GET /channels/30": {body: {id: "30", name: "status", guild_id: "900", type: 0}}}'
dh_run dh_py hub.py check
assert_eq "0" "$DH_RUN_RC" "check passes when everything is ready ($DH_RUN_OUT)"
assert_eq "봇 계정: hubbot|서버: acme|서버: acme-two|#hub (기본 dana-bot): 준비됨|#work (기본 dana-workbot): 준비됨|#second (기본 dana-bot): 준비됨|@dana-bot: 준비됨|@dana-workbot: 준비됨" \
  "$(paste -sd'|' - <<<"$DH_RUN_OUT")" "check lists the bot, servers, channels and agents"
dh_run dh_py hub.py check --json
assert_eq "0 1 true hubbot 8" "$DH_RUN_RC $(wc -l <<<"$DH_RUN_OUT" | tr -d ' ') $(jq -r '"\(.ok) \(.as) \(.items | length)"' <<<"$DH_RUN_OUT")" "check --json is one line of JSON that agrees with the exit code"
dh_run env -u DISCORD_HUB_TOKEN python3 -I -B "$DH_SCRIPTS/hub.py" check
assert_eq "2" "$DH_RUN_RC" "check without a token is exit 2"
assert_contains "$DH_RUN_OUT" "봇 토큰 없음" "check says the token is missing"
dh_check_fails() { # 설명, 기대 문구, 기대 종료 코드 — 설정·규칙은 부르는 쪽이 바꿔 둔다
  dh_run dh_py hub.py check
  assert_eq "$3" "$DH_RUN_RC" "check: $1 ($DH_RUN_OUT)"
  assert_contains "$DH_RUN_OUT" "$2" "check: $1"
  dh_run dh_py hub.py check --json
  assert_eq "$3 false" "$DH_RUN_RC $(jq -r '.ok' <<<"$(head -1 <<<"$DH_RUN_OUT")")" "check --json: $1"
}
dh_rules '{"GET /guilds/950": {status: 403, body: {message: "Missing Access"}}}'
dh_check_fails "a server without the bot" "서버 950 에 봇이 없음 (403) — 초대 필요" 1
dh_run dh_py hub.py check
if grep -q '^#' <<<"$DH_RUN_OUT"; then fail "check goes on to channels after a server without the bot"; fi
dh_rules '{"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}, "GET /channels/20": {status: 403, body: {message: "Missing Access"}}}'
dh_check_fails "a channel the bot cannot see" "#work (기본 dana-workbot): 채널을 볼 수 없음 (403)" 1
dh_rules '{"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}, "GET /channels/20": {body: {id: "20", name: "work", guild_id: "999", type: 0}}}'
dh_check_fails "a channel of another server" "#work (기본 dana-workbot): 다른 서버의 채널" 1
dh_rules '{"GET /channels/30": {status: 404, body: {message: "Unknown Channel"}}}'
dh_check_fails "a status channel the bot cannot see" "상태 채널을 볼 수 없음 (404)" 1
dh_rules '{"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}, "GET /users/@me": {status: 401, body: {message: "401: Unauthorized"}}}'
dh_check_fails "a token Discord refuses" "봇 계정 확인 실패 (401)" 1
dh_rules '{"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}}'
dh_config '.agents |= with_entries(select(.key == "dana-bot" or .key == "dana-workbot")) | .status_channel_id = "30" | .agents["dana-workbot"].webhook = "" | .channels["20"].shared = true'
dh_check_fails "an agent without a webhook" "@dana-workbot: Orca webhook 주소 미설정" 1
assert_contains "$DH_RUN_OUT" "다른 사람 글도 받음" "check --json keeps the shared channel note"
dh_config '.agents |= with_entries(select(.key == "dana-bot" or .key == "dana-workbot")) | .status_channel_id = "30" | .owner_id = "me"'
dh_check_fails "a config with a bad value" "owner_id" 2
dh_config '.agents |= with_entries(select(.key == "dana-bot" or .key == "dana-workbot")) | .status_channel_id = "30"'
dh_rules '{"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}, "GET /channels/20/webhooks": {status: 403, body: {message: "Missing Permissions"}}}'
dh_run dh_py hub.py check
assert_eq "0" "$DH_RUN_RC" "missing webhook permission is a warning, not a failure ($DH_RUN_OUT)"
assert_contains "$DH_RUN_OUT" "#work (기본 dana-workbot): webhook 관리 권한 없음(봇 이름으로 답하지 못하고 접두어로 답함)" "check warns that answers will carry a prefix"
assert_eq "true true" "$(dh_py hub.py check --json | jq -r '"\(.ok) \(.items[] | select(.name == "20") | .warn)"')" "check --json carries the warning"
pass "discord-hub check: exit 0 only when ready, 2 for config or token, 1 for the rest, a warning for webhook permission (C2)"

# C8: 상주 실행 — macOS는 LaunchAgent 등록·해제(가짜 launchctl), 다른 허브가 떠 있거나 점검이 실패하면 등록하지 않는다. 그 외 OS는 명령만 낸다.
DH_PLIST="$DH_T/agents/com.ai-harness.discord-hub.plist"
DH_STATUS_RULE='"GET /channels/30": {body: {id: "30", guild_id: "900", type: 0}}'
dh_rules "{$DH_STATUS_RULE}"
dh_mac() { dh_run env HM_DISCORD_HUB_PLATFORM=darwin python3 -I -B "$DH_SCRIPTS/install.py" "$@"; }
printf 'services = {\n\t0\t-\tcom.example.discord-hub-notify\n\t0\t-\tcom.ai-harness.discord-hub\n}\n' >"$DH_BIN/launchctl-print.txt"
: >"$DH_BIN/launchctl.log"
dh_mac start
assert_eq "0" "$DH_RUN_RC" "start registers the hub on macOS ($DH_RUN_OUT)"
assert_file "$DH_PLIST"
assert_eq "com.ai-harness.discord-hub|-I $DH_SCRIPTS/hub.py run|True True 30|$DH_T/data/discord-hub/hub.log $DH_T/data/discord-hub/hub.log|$DH_CONFIG|True" \
  "$(python3 -I -B -c '
import os, plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
a = p["ProgramArguments"]
print("|".join([p["Label"], " ".join(a[1:]), "%s %s %s" % (p["RunAtLoad"], p["KeepAlive"], p["ThrottleInterval"]),
                p["StandardOutPath"] + " " + p["StandardErrorPath"], p["EnvironmentVariables"]["DISCORD_HUB_CONFIG"], str(os.path.isabs(a[0]))]))
' "$DH_PLIST")" "the LaunchAgent runs this copy's hub.py with an absolute python, keeps it alive and logs to hub.log"
assert_eq "print bootout bootstrap" "$(cut -d' ' -f1 "$DH_BIN/launchctl.log" | paste -sd' ' -)" "start checks for another hub, then boots out and bootstraps"
assert_contains "$(tail -1 "$DH_BIN/launchctl.log")" "$DH_PLIST" "bootstrap loads the plist"
printf 'state = running\n' >"$DH_BIN/launchctl-job.txt"
dh_mac status
assert_eq "0" "$DH_RUN_RC" "status reports a running hub ($DH_RUN_OUT)"
assert_contains "$DH_RUN_OUT" "실행 중" "status says the hub is running"
dh_mac stop
assert_eq "0" "$DH_RUN_RC" "stop succeeds"
assert_not_file "$DH_PLIST"
assert_contains "$(tail -1 "$DH_BIN/launchctl.log")" "bootout gui/" "stop boots the hub out"
rm -f "$DH_BIN/launchctl-job.txt"
dh_mac status
assert_eq "1" "$DH_RUN_RC" "status reports a hub that is not registered"
printf 'services = {\n\t123\t-\tcom.example.discord-hub.listener\n}\n' >"$DH_BIN/launchctl-print.txt"
: >"$DH_BIN/launchctl.log"
dh_mac start
assert_eq "1" "$DH_RUN_RC" "start refuses while another hub is registered"
assert_contains "$DH_RUN_OUT" "다른 이름으로 등록된 허브가 이미 돌고 있음" "start says another hub is running"
assert_not_file "$DH_PLIST"
assert_eq "print" "$(cut -d' ' -f1 "$DH_BIN/launchctl.log" | paste -sd' ' -)" "nothing is registered next to another hub"
: >"$DH_BIN/launchctl-print.txt"
: >"$DH_BIN/launchctl.log"
dh_rules "{$DH_STATUS_RULE, \"GET /guilds/900\": {status: 403, body: {message: \"Missing Access\"}}}"
dh_mac start
assert_eq "1" "$DH_RUN_RC" "start refuses when the check fails"
assert_contains "$DH_RUN_OUT" "점검 실패" "start says the check failed"
assert_not_file "$DH_PLIST"
assert_eq "print" "$(cut -d' ' -f1 "$DH_BIN/launchctl.log" | paste -sd' ' -)" "a failing check registers nothing"
dh_rules "{$DH_STATUS_RULE}"
: >"$DH_BIN/launchctl.log"
dh_run dh_py install.py start
assert_eq "0" "$DH_RUN_RC" "start on another system only prints"
assert_contains "$DH_RUN_OUT" "-I $DH_SCRIPTS/hub.py run" "the command to register is printed"
assert_contains "$DH_RUN_OUT" "systemd" "a systemd user unit example is printed"
assert_eq " 0" "$(<"$DH_BIN/launchctl.log") $(find "$DH_T/agents" -type f | wc -l | tr -d ' ')" "nothing is written or registered on another system"
pass "discord-hub install.py start, stop, status: LaunchAgent on macOS, a printed command elsewhere (C8)"

# C3: 어느 명령의 출력·로그·plist·명령 인자에도 토큰과 webhook 주소가 없다.
dh_mac start
for cmd in "install.py show" "install.py guilds" "install.py channels 900" "install.py status" "say.py 20 --as dana-bot 글" "hub.py check --json"; do
  # shellcheck disable=SC2086  # 명령과 인자를 낱말로 나눈다
  dh_run dh_py $cmd
done
cat "$DH_T/hub.log" "$DH_PLIST" "$DH_BIN/launchctl.log" "$DH_BIN/security-argv.log" >>"$DH_OUT" 2>/dev/null || true
grep -q "Gateway 연결됨" "$DH_OUT" || fail "the hub log is not part of the leak check"
if grep -n "MARKER" "$DH_OUT" | head -3 | grep .; then fail "a token or a webhook address leaked into output, the log or the plist"; fi
pass "discord-hub: no command, log or plist carries the token or a webhook address (C3)"

# C9: /setup — setup.sh가 스킬을 디렉터리째 깔고, check는 허브의 check --json에 맡긴다(토큰이 키체인에 있어 env로는 알 수 없다).
SETUP_T="$TEST_TMP/setup-dh"
SETUP_CATALOG="$ROOT/catalog"
mkdir -p "$SETUP_T"
printf '{}\n' >"$SETUP_T/settings.json"
assert_eq "installed" "$(setup_cmd install --tool claude discord-hub | jq -r '.action')" "setup installs discord-hub"
assert_eq "./SKILL.md ./config.example.json ./scripts/gateway.py ./scripts/hub.py ./scripts/hublib.py ./scripts/install.py ./scripts/say.py ./scripts/set_webhook.py" \
  "$(cd "$SETUP_T/claude/discord-hub" && find . -type f | LC_ALL=C sort | paste -sd' ' -)" "the installed copy carries its scripts"
cat >"$SETUP_T/dh.sh" <<'STUB'
#!/usr/bin/env bash
# setup.sh check discord-hub가 부르는 hub.py check --json 대역.
printf '%s\n' "$*" >"${0%/*}/dh-argv.log"
cat "${0%/*}/dh-reply.json"
STUB
chmod +x "$SETUP_T/dh.sh"
SETUP_ENV=(HM_SETUP_DISCORD_HUB="$SETUP_T/dh.sh")
printf '{"ok":true,"as":"hubbot","items":[]}\n' >"$SETUP_T/dh-reply.json"
assert_eq '{"name":"discord-hub","ok":true,"as":"hubbot"}' "$(setup_cmd check discord-hub)" "setup check passes on the hub's word"
assert_eq "check --json" "$(<"$SETUP_T/dh-argv.log")" "setup check asks the hub for JSON"
printf '{"ok":false,"error":"@dana-workbot: Orca webhook 주소 미설정","items":[]}\n' >"$SETUP_T/dh-reply.json"
DH_SETUP="$(setup_cmd check discord-hub)"
assert_eq "false @dana-workbot: Orca webhook 주소 미설정" "$(jq -r '"\(.ok) \(.error)"' <<<"$DH_SETUP")" "setup check carries the hub's first problem"
assert_contains "$(jq -r '.hint' <<<"$DH_SETUP")" "hub.py check" "setup check points at the hub's own check"
: >"$SETUP_T/dh-reply.json"
assert_eq "false hub.py failed" "$(setup_cmd check discord-hub | jq -r '"\(.ok) \(.error)"')" "setup check fails when the hub says nothing"
SETUP_ENV=()
assert_eq "true hubbot" "$(setup_cmd check discord-hub | jq -r '"\(.ok) \(.as)"')" "without the stand-in, setup check runs the catalog hub.py"
[[ ! -e "$ROOT/catalog/discord-hub/scripts/__pycache__" ]] || fail "tests leave no bytecode in the catalog"
pass "discord-hub setup: installs with its scripts and checks through hub.py check --json (C9)"

# 설치 사본을 -B 없이 돌려도(SKILL.md·plist가 부르는 방식) 바이트코드가 남지 않아야 한다 — __pycache__가 생기면
# setup.sh가 사본을 "사용자가 고침"으로 보고 다음 플러그인 업데이트를 반영하지 않는다.
DH_INST="$SETUP_T/claude/discord-hub/scripts"
assert_eq "current" "$(setup_status discord-hub claude)" "a fresh install is current"
for cmd in "hub.py check --json" "install.py show" "say.py" "set_webhook.py"; do
  # shellcheck disable=SC2086  # 명령과 인자를 낱말로 나눈다
  dh_run python3 -I "$DH_INST"/$cmd </dev/null
done
assert_eq "" "$(find "$SETUP_T/claude/discord-hub" -name __pycache__ -print)" "running the installed copy without -B leaves no bytecode"
assert_eq "current" "$(setup_status discord-hub claude)" "the installed copy stays current after its scripts run"
assert_eq "updated" "$(SETUP_CATALOG="$SETUP_T/catalog-next" && cp -R "$ROOT/catalog" "$SETUP_CATALOG" && printf '\n' >>"$SETUP_CATALOG/discord-hub/SKILL.md" && setup_cmd install --tool claude discord-hub | jq -r '.action')" \
  "a used copy still takes the next plugin update"
pass "discord-hub setup: a used copy stays current and updatable (no bytecode without -B)"

finish_tests
