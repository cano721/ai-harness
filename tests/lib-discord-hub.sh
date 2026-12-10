#!/usr/bin/env bash
# discord-hub 영역(tests/discord-hub*.sh)이 source하는 공용 준비: 선택 설치 스킬 catalog/discord-hub의 사본,
# 실제 Discord·키체인·launchctl·클립보드·사용자 데이터 폴더에 닿지 않게 하는 가짜 이음매, 가짜 Discord 서버 제어.
# 이 컴퓨터에 진짜 허브가 돌고 있을 수 있으므로 영역 머리에서 모든 이음매를 $TEST_TMP 아래로 고정한다.
# tests/lib.sh 다음에 source한다. 단독 실행하지 않는다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다
mkdir -p "$TEST_TMP/dh"
DH_T="$(cd "$TEST_TMP/dh" && pwd)" # 겹친 '/'를 없앤 경로 — 허브가 plist에 적는 절대 경로와 글자 그대로 견준다
DH_FAKE="$DH_T/fake"
DH_BIN="$DH_T/bin"
DH_SKILL="$DH_T/skill"
mkdir -p "$DH_FAKE" "$DH_BIN" "$DH_T/data/discord-hub" "$DH_T/agents"
chmod 700 "$DH_T/data/discord-hub"
# 설치 사본처럼 $TEST_TMP 아래 사본을 돌린다 — 띄운 허브의 인자에 $TEST_TMP가 들어가고 카탈로그에 __pycache__가 남지 않는다.
cp -R "$ROOT/catalog/discord-hub" "$DH_SKILL"
DH_SCRIPTS="$DH_SKILL/scripts"
# 출력·로그·plist 어디에도 나오면 안 되는 표식
DH_TOKEN="TOKEN-MARKER-abcdefghijklmnop.q.r"
DH_HOOK_MARK="HOOK-MARKER"
DH_CHAN_MARK="CHANHOOK-MARKER"
DH_HTTP_PORT="$(free_port)"
DH_GW_PORT="$(free_port)"
DH_API="http://127.0.0.1:$DH_HTTP_PORT"
DH_OUT="$DH_T/all-output.log"
: >"$DH_OUT"

cat >"$DH_BIN/security" <<'STUB'
#!/usr/bin/env bash
# 가짜 security: argv를 기록하고, -i 는 stdin 명령의 마지막 낱말(토큰)을 보관하고, find-generic-password 는 그것을 낸다.
d="${0%/*}"
printf '%s\n' "$*" >>"$d/security-argv.log"
case "${1:-}" in
  -i) read -r line; printf '%s\n' "$line" >"$d/security-stdin.log"; printf '%s' "${line##* }" >"$d/keychain.txt" ;;
  find-generic-password) [[ -s "$d/keychain.txt" ]] || exit 44; cat "$d/keychain.txt" ;;
esac
STUB
cat >"$DH_BIN/launchctl" <<'STUB'
#!/usr/bin/env bash
# 가짜 launchctl: argv를 기록한다. print gui/<uid> 는 launchctl-print.txt 를, print gui/<uid>/<라벨> 은 launchctl-job.txt 를 낸다(없으면 실패).
d="${0%/*}"
printf '%s\n' "$*" >>"$d/launchctl.log"
if [[ "${1:-}" == print ]]; then
  case "${2:-}" in
    gui/*/*) [[ -f "$d/launchctl-job.txt" ]] || exit 113; cat "$d/launchctl-job.txt" ;;
    *) cat "$d/launchctl-print.txt" 2>/dev/null || true ;;
  esac
fi
STUB
cat >"$DH_BIN/clip-read" <<'STUB'
#!/usr/bin/env bash
cat "${0%/*}/clip.txt" 2>/dev/null || true
STUB
cat >"$DH_BIN/clip-clear" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
: >"${0%/*}/clip.txt"
STUB
chmod +x "$DH_BIN/security" "$DH_BIN/launchctl" "$DH_BIN/clip-read" "$DH_BIN/clip-clear"

export HARNESS_METRICS_DIR="$DH_T/data"
export DISCORD_HUB_CONFIG="$DH_T/data/discord-hub/config.json"
export DISCORD_HUB_TOKEN="$DH_TOKEN"
export HM_DISCORD_HUB_API="$DH_API"
export HM_DISCORD_HUB_GATEWAY_URL="ws://127.0.0.1:$DH_GW_PORT/?v=10&encoding=json"
export HM_DISCORD_HUB_PLATFORM=linux
export HM_DISCORD_HUB_SECURITY="$DH_BIN/security"
export HM_DISCORD_HUB_LAUNCHCTL="$DH_BIN/launchctl"
export HM_DISCORD_HUB_CLIP_READ="$DH_BIN/clip-read"
export HM_DISCORD_HUB_CLIP_CLEAR="$DH_BIN/clip-clear"
export HM_LAUNCH_AGENTS_DIR="$DH_T/agents"
export HM_DISCORD_HUB_STATUS_SECONDS=0.3
export HM_DISCORD_HUB_BACKOFF_SECONDS=0.05
export HM_DISCORD_HUB_BACKOFF_MAX_SECONDS=0.2
DH_CONFIG="$DISCORD_HUB_CONFIG"

dh_py() { python3 -I -B "$DH_SCRIPTS/$1" "${@:2}"; }
# 명령을 돌려 stdout+stderr를 DH_RUN_OUT에, 종료 코드를 DH_RUN_RC에 담고 누출 검사용 모음($DH_OUT)에도 붙인다.
dh_run() {
  DH_RUN_RC=0
  DH_RUN_OUT="$("$@" 2>&1)" || DH_RUN_RC=$?
  printf '%s\n' "$DH_RUN_OUT" >>"$DH_OUT"
}

# 설정: 기본 설정에 jq 필터를 입혀 600으로 쓴다. 에이전트 webhook은 가짜 수신기(/hook/<이름>-표식)를 가리킨다.
dh_config() { # [jq 필터]
  jq -n --arg api "$DH_API" --arg m "$DH_HOOK_MARK" '{
    owner_id: "100", guild_ids: ["900", "950"], host: "dana-mac",
    agents: {
      "dana-bot": {bot: "bot", webhook: "\($api)/hook/bot-\($m)", allow: "owner"},
      "dana-workbot": {bot: "workbot", webhook: "\($api)/hook/work-\($m)", allow: "members"},
      "dana-downbot": {bot: "downbot", webhook: "\($api)/hook/down-\($m)"},
      "dana-deadbot": {bot: "deadbot", webhook: "http://127.0.0.1:1/hook/dead-\($m)"},
      "dana-slowbot": {bot: "slowbot", webhook: "\($api)/hook/slow-\($m)"}
    },
    channels: {"10": {name: "hub", agent: "dana-bot"}, "20": {name: "work", agent: "dana-workbot"}, "50": {name: "second", agent: "dana-bot"}}
  } | '"${1:-.}" >"$DH_CONFIG"
  chmod 600 "$DH_CONFIG"
}

# 가짜 Discord 응답 규칙: 점검이 통과하는 기본 규칙에 jq 객체를 덮어쓴다.
dh_rules() { # [jq 객체]
  local extra="${1:-}"
  [[ -n "$extra" ]] || extra='{}'
  # shellcheck disable=SC2016  # jq 변수($c·$m)를 문자 그대로 쓴다
  local base='{
    "GET /guilds/900": {body: {name: "acme"}}, "GET /guilds/950": {body: {name: "acme-two"}},
    "GET /channels/10": {body: {id: "10", name: "hub", guild_id: "900", type: 0}},
    "GET /channels/20": {body: {id: "20", name: "work", guild_id: "900", type: 0}},
    "GET /channels/50": {body: {id: "50", name: "second", guild_id: "950", type: 0}},
    "GET /channels/10/webhooks": {body: [{name: "agent-hub", id: "1", token: $c}]},
    "GET /channels/20/webhooks": {body: [{name: "agent-hub", id: "2", token: $c}]},
    "GET /channels/50/webhooks": {body: [{name: "agent-hub", id: "5", token: $c}]},
    ("POST /hook/down-" + $m): {status: 500, body: {}},
    ("POST /hook/slow-" + $m): {delay: 1.2, body: {}}
  }'
  jq -n --arg c "$DH_CHAN_MARK" --arg m "$DH_HOOK_MARK" "$base + ($extra)" >"$DH_FAKE/rules.json.tmp"
  mv "$DH_FAKE/rules.json.tmp" "$DH_FAKE/rules.json"
}

# free_port가 고른 포트를 병렬로 도는 다른 영역이 먼저 잡으면 서버가 바로 죽는다 — 새 포트로 다시 띄운다(최대 3번, 번마다 15초).
dh_fake_start() {
  local attempt
  for attempt in 1 2 3; do
    if [[ "$attempt" != 1 ]]; then
      DH_HTTP_PORT="$(free_port)"
      DH_GW_PORT="$(free_port)"
      DH_API="http://127.0.0.1:$DH_HTTP_PORT"
      export HM_DISCORD_HUB_API="$DH_API"
      export HM_DISCORD_HUB_GATEWAY_URL="ws://127.0.0.1:$DH_GW_PORT/?v=10&encoding=json"
    fi
    python3 -I -B "$ROOT/tests/fixtures/discord-hub/fake_discord.py" --dir "$TEST_TMP/dh/fake" --gateway-port "$DH_GW_PORT" --http-port "$DH_HTTP_PORT" --heartbeat-ms 200 >/dev/null 2>&1 &
    DH_FAKE_PID=$!
    for _ in $(seq 1 150); do
      if curl -s -o /dev/null "$DH_API/users/@me"; then
        : >"$DH_FAKE/http.jsonl"
        return 0
      fi
      kill -0 "$DH_FAKE_PID" 2>/dev/null || break
      sleep 0.1
    done
    kill "$DH_FAKE_PID" 2>/dev/null || true
    wait "$DH_FAKE_PID" 2>/dev/null || true
  done
  fail "the fake Discord server did not start"
}
dh_ctl() { curl -s -o /dev/null -w '%{http_code}' -X POST -d "$2" "$DH_API/_ctl/$1"; } # 동작, JSON 본문 → HTTP 코드
# 기록 파일(jsonl)에 jq -s 조건이 참이 될 때까지 기다린다(최대 8초).
dh_wait() { # 파일, jq 조건
  for _ in $(seq 1 80); do
    if [[ -f "$1" ]] && jq -es "$2" "$1" >/dev/null 2>&1; then return 0; fi
    sleep 0.1
  done
  return 1
}
dh_http() { jq -cs "$1" "$DH_FAKE/http.jsonl"; }     # 받은 REST·webhook 요청에 jq -s 필터
dh_gw() { jq -cs "$1" "$DH_FAKE/gateway.jsonl"; }    # Gateway 기록에 jq -s 필터
