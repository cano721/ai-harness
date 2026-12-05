#!/usr/bin/env bash
# 회귀 테스트 — Harness Board 설정 세션이 상주 세션으로 뜬다(#750): 하네스 설정 스킬 [설치]·[설정하기]·[제거],
# 내 일정 소스 [설정하기](POST /settings/skills/session), 저장소 사실 변경(POST /settings).
# 예전에는 claude --bg로 띄워 질문이 보드 질문 카드로 오지 않고 /answer가 거부됐다. 지금은 RESIDENTS.start(보드 상주 세션)로 띄우고
# 가짜 claude(tests/fixtures/board-resident)가 stream-json 인자·stdin으로 그것을 확인한다. 상한(MAX_LIVE) 초과는 board-resident가 다루므로 여기선 생략.
# 실행: bash tests/run.sh board-setup-resident
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-board-resident.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-board-resident.sh"

# 스킬 상태는 격리 폴더·빈 설정으로 읽고, 작업 목록·스킬 캐시는 바로 다시 읽게 한다(br_start가 이 환경을 물려받는다).
# BOARD_STUB_HOLD 파일이 있는 동안 가짜 claude가 턴을 미룬다(진행 중 상태 확인용, 평소엔 파일 없음).
export HARNESS_CLAUDE_SETTINGS="$BR_T/settings.json" BOARD_SKILLS_TTL=0 BOARD_STALE_SYNC_SECONDS=1 BOARD_STUB_HOLD="$BR_T/hold"
for BSR_K in DATADOG_API_KEY DD_API_KEY DATADOG_APP_KEY DD_APP_KEY SENTRY_AUTH_TOKEN ATLASSIAN_USER ATLASSIAN_API_TOKEN CONFLUENCE_BASE_URL LANGFUSE_PUBLIC_KEY LANGFUSE_SECRET_KEY GA_KEY_FILE; do
  unset "$BSR_K"
done
printf '{}\n' >"$HARNESS_CLAUDE_SETTINGS"
printf '[]\n' >"$BR_T/agents.json"
br_start
BSR_TOKEN="${BR_URL#*t=}"
BSR_BASE="http://127.0.0.1:$BR_PORT"
BSR_SESS="$BR_DATA/board/skill-sessions.json"
BSR_CHANGES="$BR_DATA/board/settings-changes.json"
bsr_post() { # 경로 본문(JSON) → 응답 본문
  curl -s -X POST -H "Origin: $BSR_BASE" -d "$(jq -c --arg t "$BSR_TOKEN" '. + {t: $t}' <<<"$2")" "$BSR_BASE$1"
}
bsr_get() { curl -s "$BSR_BASE$1?t=$BSR_TOKEN"; }
bsr_item() { bsr_get /status.json | jq -c --arg id "res|$1" '[.items[] | select(.id == $id)] | first // empty'; }
bsr_argv() { # 그 세션 id로 띄운 가짜 claude의 실행 인자(jq 식으로 고른다)
  jq -sc --arg s "$1" "[.[] | select(.argv and (.argv | index(\$s)))] | last | .argv | $2" "$BR_LOG"
}
bsr_stdin() { # 그 세션 id로 띄운 프로세스가 stdin으로 받은 줄 전체(문자열)
  jq -rs --arg s "$1" '([.[] | select(.argv and (.argv | index($s)))] | last | .pid) as $p | [.[] | select(.pid == $p and .stdin) | .stdin | tostring] | join("\n")' "$BR_LOG"
}

bsr_wait_stdin() { # 가짜 claude가 떠서 첫 지시를 stdin으로 받을 때까지(프로세스가 비동기로 뜬다)
  br_wait "[[ -n \"\$(bsr_stdin '$1')\" ]]" 100 || fail "the fake claude for session $1 receives its first prompt"
}

# 스킬 [설치]·[설정하기]: 서버가 만든 지시문으로 홈에서 상주 세션을 띄우고 sid를 기록한다(--bg 아님, 질문이 보드 질문 카드로 옴).
bash "$ROOT/scripts/setup.sh" install --tool claude jira >/dev/null
BSR_RES="$(bsr_post /settings/skills/session '{"kind":"catalog","name":"jira","action":"setup","prompt":"INJECTED-BY-BROWSER"}')"
assert_eq "true" "$(jq -r '.ok' <<<"$BSR_RES")" "a setup session starts ($BSR_RES)"
BSR_SID="$(jq -r '.id // empty' <<<"$BSR_RES")"
BSR_SID="${BSR_SID#res|}"
[[ -n "$BSR_SID" ]] || fail "the response carries the resident id res|<sid> ($BSR_RES)"
assert_contains "$BSR_RES" "질문 카드" "the message points to the question card"
case "$BSR_RES" in *"작업 화면에서 답하세요"*) fail "the old 'answer on the work screen' message is gone" ;; esac
assert_eq "$BSR_SID" "$(jq -r '.["catalog:jira"].sid' "$BSR_SESS")" "skill-sessions.json records the resident session id"
bsr_wait_stdin "$BSR_SID"
assert_eq "false" "$(bsr_argv "$BSR_SID" 'index("--bg") != null')" "the session is not started with --bg"
assert_eq "하네스 설정: 스킬 설정 jira" "$(bsr_argv "$BSR_SID" '.[index("--name") + 1]' | jq -r '.')" "the resident session carries the setup name"
BSR_IN="$(bsr_stdin "$BSR_SID")"
assert_contains "$BSR_IN" "/ai-harness:setup" "the server prompt reaches the session on stdin"
assert_contains "$BSR_IN" "setup.sh check jira" "the prompt checks the connection of that skill"
case "$BSR_IN" in *INJECTED-BY-BROWSER*) fail "browser text never reaches the session prompt" ;; esac
BSR_ITEM="$(bsr_item "$BSR_SID")"
[[ -n "$BSR_ITEM" ]] || fail "the board lists the resident session res|$BSR_SID"
assert_eq "true|$HOME" "$(jq -r '[.resident, .cwd] | map(tostring) | join("|")' <<<"$BSR_ITEM")" "the listed item is resident and runs in the home folder"
# 설치도 같은 경로
BSR_RES2="$(bsr_post /settings/skills/session '{"kind":"catalog","name":"datadog","action":"install"}')"
BSR_SID2="$(jq -r '.id // empty' <<<"$BSR_RES2")"
BSR_SID2="${BSR_SID2#res|}"
[[ -n "$BSR_SID2" ]] || fail "an install session also returns a resident id ($BSR_RES2)"
assert_eq "$BSR_SID2" "$(jq -r '.["catalog:datadog"].sid' "$BSR_SESS")" "the install session id is recorded too"
bsr_wait_stdin "$BSR_SID2"
assert_contains "$(bsr_stdin "$BSR_SID2")" "setup.sh install --tool <도구> datadog" "the install prompt runs setup.sh install"
assert_eq "false" "$(bsr_argv "$BSR_SID2" 'index("--bg") != null')" "an install session is not started with --bg"
pass "skill setup and install sessions start as resident sessions in the home folder and are recorded by resident id"

# 질문 카드: 내 일정 소스 [설정하기]의 지시문에 ASK를 넣어(가짜 claude가 AskUserQuestion을 묻는다) 질문이 보드 질문 카드로 오고 /answer가 받는다.
# 진행 중(running·needs_human)엔 소스 줄에 세션이 붙고, 턴이 끝나면 기록을 지우고 줄을 다시 읽는다.
mkdir -p "$HM_CLAUDE_SKILLS_DIR/needsetup"
jq -n '{id: "needsetup", name: "설정 세션 소스", fetch: ["true"], requires: ["$HM_DATA_DIR/needsetup-missing"], setup_prompt: "ASK SLOW 색을 고르세요"}' >"$HM_CLAUDE_SKILLS_DIR/needsetup/agenda.json"
bsr_src() { bsr_get /agenda | jq -c '[.sources[] | select(.id == "needsetup")] | first'; }
touch "$BOARD_STUB_HOLD"
BSR_AG="$(bsr_post /settings/skills/session '{"kind":"agenda","name":"needsetup","action":"setup"}')"
assert_eq "true" "$(jq -r '.ok' <<<"$BSR_AG")" "an agenda source setup session starts ($BSR_AG)"
BSR_AG_RID="$(jq -r '.id // empty' <<<"$BSR_AG")"
BSR_AG_SID="${BSR_AG_RID#res|}"
[[ -n "$BSR_AG_SID" ]] || fail "the agenda session returns a resident id ($BSR_AG)"
assert_contains "$BSR_AG" "질문 카드" "the agenda message points to the question card"
assert_eq "$BSR_AG_SID" "$(jq -r '.["agenda:needsetup"].sid' "$BSR_SESS")" "skill-sessions.json records the agenda session by resident id"
bsr_wait_stdin "$BSR_AG_SID"
assert_eq "false|$HOME" "$(bsr_argv "$BSR_AG_SID" 'index("--bg") != null' | tr -d '\n')|$(bsr_item "$BSR_AG_SID" | jq -r '.cwd')" "the agenda session is resident, not --bg, and runs in the home folder"
assert_eq "내 일정: 소스 설정 needsetup" "$(bsr_argv "$BSR_AG_SID" '.[index("--name") + 1]' | jq -r '.')" "the agenda session is named for the source id"
# 진행 중: 질문을 하기 전(hold 파일이 있는 동안)엔 running, 지우면 묻고 needs_human — 부하로 느려도 running을 놓치지 않는다
BSR_STATE=""
for _ in $(seq 1 100); do
  BSR_STATE="$(bsr_src | jq -r '.session.state // empty')"
  [[ "$BSR_STATE" == running ]] && break
  sleep 0.1
done
assert_eq "running" "$BSR_STATE" "a running agenda setup session shows on the source row"
rm -f "$BOARD_STUB_HOLD"
br_wait "[[ \"\$(bsr_src | jq -r '.session.state // empty')\" == needs_human ]]" 100 || fail "a waiting question shows needs_human on the source row ($(bsr_src))"
BSR_Q="$(bsr_item "$BSR_AG_SID")"
BSR_PID="$(jq -r '.question.pid // empty' <<<"$BSR_Q")"
[[ -n "$BSR_PID" ]] || fail "the question reaches the board as a question card with a pid ($BSR_Q)"
assert_eq "Pick a color" "$(jq -r '.question.questions[0].question' <<<"$BSR_Q")" "the card carries the question text"
BSR_ANS="$(bsr_post /answer "$(jq -cn --arg id "$BSR_AG_RID" --arg pid "$BSR_PID" '{id: $id, pid: $pid, answers: {"Pick a color": "red"}}')")"
assert_eq "true" "$(jq -r '.ok' <<<"$BSR_ANS")" "the board accepts the answer to the setup session question ($BSR_ANS)"
br_wait "[[ \"\$(bsr_stdin '$BSR_AG_SID')\" == *red* ]]" 50 || fail "the session receives the answer on stdin"
assert_contains "$(bsr_stdin "$BSR_AG_SID")" "control_response" "the answer goes back as the control response"
# 끝: 턴이 끝나(idle·review) 기록이 지워지고 줄의 세션이 사라진다
BSR_GONE=""
for _ in $(seq 1 50); do
  BSR_GONE="$(bsr_src | jq -r '.session // "none"')"
  [[ "$BSR_GONE" == none ]] && break
  sleep 0.2
done
assert_eq "none" "$BSR_GONE" "a finished resident setup session leaves the source row"
assert_eq "null" "$(jq -c '.["agenda:needsetup"]' "$BSR_SESS")" "a finished session record is dropped"
rm -rf "$HM_CLAUDE_SKILLS_DIR/needsetup"
pass "an agenda setup question arrives as a board question card, the answer reaches the session, and a finished turn clears the record"

# 저장소 사실 변경: 그 저장소 cwd의 상주 세션으로 띄우고 변경 기록의 sid와 상태가 상주 세션을 따른다.
BSR_REPO_RAW="$BR_T/repos/acme"
mkdir -p "$BR_T/repos"
make_repo "$BSR_REPO_RAW"
mkdir -p "$BSR_REPO_RAW/.ai-harness"
printf '{"git_policy":"pr-only"}\n' >"$BSR_REPO_RAW/.ai-harness/harness.json"
BSR_REPO="$(cd -P "$BSR_REPO_RAW" && pwd -P)"
mkdir -p "$BR_DATA/harvest-auto"
jq -cn --arg r "$BSR_REPO" '{repo: $r}' >"$BR_DATA/harvest-auto/runs.jsonl"
BSR_SET="$(bsr_post /settings "$(jq -cn --arg r "$BSR_REPO" '{repo: $r, base: "develop", deploy_check_cmd: "", smoke_cmd: ""}')")"
assert_eq "true" "$(jq -r '.ok' <<<"$BSR_SET")" "a facts change session starts ($BSR_SET)"
assert_contains "$BSR_SET" "질문 카드" "the facts message points to the question card"
assert_contains "$BSR_SET" "draft PR을 병합해야 반영됨" "the facts message keeps the merge reminder"
BSR_F_SID="$(jq -r '.id // empty' <<<"$BSR_SET")"
BSR_F_SID="${BSR_F_SID#res|}"
[[ -n "$BSR_F_SID" ]] || fail "the facts change returns a resident id ($BSR_SET)"
assert_eq "$BSR_F_SID" "$(jq -r --arg r "$BSR_REPO" '.[$r].sid' "$BSR_CHANGES")" "settings-changes.json records the resident session id"
bsr_wait_stdin "$BSR_F_SID"
assert_eq "false" "$(bsr_argv "$BSR_F_SID" 'index("--bg") != null')" "the facts session is not started with --bg"
assert_eq "하네스 설정: acme 저장소 사실" "$(bsr_argv "$BSR_F_SID" '.[index("--name") + 1]' | jq -r '.')" "the facts session carries its name"
assert_contains "$(bsr_stdin "$BSR_F_SID")" "/ai-harness:harness-init" "the facts prompt reaches the session on stdin"
assert_eq "true|$BSR_REPO" "$(bsr_item "$BSR_F_SID" | jq -r '[.resident, .cwd] | map(tostring) | join("|")')" "the facts session is resident and runs in that repository"
BSR_CHANGE="$(bsr_get /settings | jq -c --arg r "$BSR_REPO" '[.repos[] | select(.repo == $r)] | first | .change')"
assert_eq "$BSR_F_SID" "$(jq -r '.sid' <<<"$BSR_CHANGE")" "the settings view carries the change with its session id"
assert_eq "res|$BSR_F_SID" "$(jq -r '.item_id' <<<"$BSR_CHANGE")" "the change points to the resident item"
assert_eq "false" "$(jq -r '.state == "gone"' <<<"$BSR_CHANGE")" "the change state follows the resident session, not gone ($(jq -r '.state' <<<"$BSR_CHANGE"))"
pass "a repository facts change starts a resident session in that repository and settings follow it"

# 사실 변경 세션이 만든 draft PR 링크가 설정 화면에 남아야 한다. 상주 항목에는 작업 목록의 refs가 없으므로
# 보드가 상주 세션 대화 기록에서 PR을 찾는다(상주 쪽이 이기며 PR 링크가 사라지던 회귀).
BSR_PR="https://github.com/acme/acme/pull/42"
mkdir -p "$BR_T/projects/acme"
jq -cn --arg pr "$BSR_PR" '{type: "user", message: {role: "user", content: [{type: "tool_result", content: ("draft PR: " + $pr)}]}}' \
  >"$BR_T/projects/acme/$BSR_F_SID.jsonl"
bsr_change_prs() { bsr_get /settings | jq -c --arg r "$BSR_REPO" '[.repos[] | select(.repo == $r)] | first | .change.prs'; }
br_wait "[[ \"\$(bsr_change_prs)\" == *pull/42* ]]" 100 || fail "the settings change lists the draft PR of the resident facts session ($(bsr_change_prs))"
assert_eq "[\"$BSR_PR\"]" "$(bsr_change_prs)" "the change carries exactly the session's draft PR"
pass "a resident facts change session keeps its draft PR link on the settings view"

# 세션을 모두 끝내 호스트가 스스로 끝나게 한다(가짜 claude가 남지 않게).
bsr_end() { [[ "$(bsr_post /action "$(jq -cn --arg id "$1" '{id: $id, action: "end"}')" | jq -r '.ok' 2>/dev/null)" == true ]]; }
# 띄운 세션 id로 직접 끝낸다 — /status.json 목록은 부하 중 수집이 늦거나 비면 상주 세션을 빠뜨릴 수 있다.
# 끝내기 요청이 호스트에 닿지 못하면(ok 아님) 다시 보내고, 각 가짜 claude가 실제로 끝날 때까지 기다린다.
for BSR_ID in "res|$BSR_SID" "res|$BSR_SID2" "$BSR_AG_RID" "res|$BSR_F_SID" \
  $(bsr_get /status.json | jq -r '(.items // [])[] | select(.resident == true) | .id' 2>/dev/null || true); do
  br_wait "bsr_end '$BSR_ID'" 20 || fail "the board ends resident session $BSR_ID"
done
for BSR_ID in "$BSR_SID" "$BSR_SID2" "$BSR_AG_SID" "$BSR_F_SID"; do
  BSR_CPID="$(br_launch_pid "$BSR_ID")"
  [[ -z "$BSR_CPID" ]] || br_wait "! br_alive $BSR_CPID" 100 || fail "the fake claude of session $BSR_ID exits once ended"
done
BSR_HOST_PID="$(jq -r '.pid // empty' "$BR_HOST_JSON" 2>/dev/null || true)"
br_stop
[[ -z "$BSR_HOST_PID" ]] || br_wait "! br_alive $BSR_HOST_PID" 100 || fail "the host exits once its sessions are ended"
finish_tests
