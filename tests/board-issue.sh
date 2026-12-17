#!/usr/bin/env bash
# 회귀 테스트 — Harness Board 이슈 감시: GET /api/issue-auto(상태·큐·처리 이력·하루 상한), POST /api/issue-auto/decide(결정 답 검증 →
# issue-auto.sh answer 또는 일반 이슈 런의 driver resume), POST /api/issue-auto/configure(감시 설정·무인 병합, 다른 줄·권한 보존).
# 실제 GitHub·러너는 부르지 않는다: 격리 HARNESS_METRICS_DIR에 issue-auto 상태·기록을 두고, answer와 driver는 인자만 남기는 가짜다.
# 다루는 모듈: scripts/board/issue_auto.py
# 실행: bash tests/run.sh board-issue
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-board.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-board.sh"

BI_T="$BOARD_T/issue"
BI_DATA="$BI_T/data"
BI_TODAY="$(date -u +%Y-%m-%d)"
BI_IA_RUN="20261101T000000Z-9"
BI_GEN_RUN="20261101T000000Z-3"
BI_IA_DIR="$BI_DATA/runs/acme-11111111/$BI_IA_RUN"
BI_GEN_DIR="$BI_DATA/runs/svc-22222222/$BI_GEN_RUN"
BI_CLONE="$BI_T/clone-svc"
mkdir -p "$BI_T/bin" "$BI_DATA/issue-auto" "$BI_IA_DIR" "$BI_GEN_DIR" "$BI_CLONE/.ai-harness/workflows" "$BI_T/ia-clone"
printf '# keep this comment\nHM_ISSUE_AUTO="1"\nHM_ISSUE_AUTO_REPOS="acme"\nHM_ISSUE_AUTO_DAILY_MAX="4"\nOTHER_TOOL_SETTING=x\n' >"$BI_DATA/config"
chmod 600 "$BI_DATA/config"
jq -n --arg d "$BI_TODAY" --arg rd "$BI_IA_DIR" --arg c "$BI_T/ia-clone" '{last_tick:($d + "T01:02:03Z"), cursors:{acme:"2026-11-01T00:00:00Z"}, issues:{
  "acme#7":{project:"acme", id:"7", status:"queued", reason:"new", title:"로그인 버튼 고치기", url:"https://github.com/acme/svc/issues/7", queued_at:($d + "T01:00:00Z")},
  "acme#8":{project:"acme", id:"8", status:"queued", reason:"retry", url:"javascript:alert(1)", queued_at:($d + "T01:01:00Z")},
  "acme#9":{project:"acme", id:"9", status:"needs-decision", title:"내보내기", url:"https://github.com/acme/svc/issues/9", run_id:"20261101T000000Z-9", runner_dir:$rd, clone:$c}}}' \
  >"$BI_DATA/issue-auto/state.json"
{
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:00:00Z"), event:"started", project:"acme", issue:"acme#5", action:"pr"}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:20:00Z"), event:"finished", project:"acme", issue:"acme#5", title:"검색 개선", url:"https://github.com/acme/svc/issues/5",
    outcome:"pr_opened", pr:"https://github.com/acme/svc/pull/50", duration_s:1200, cost_usd:1.5}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:30:00Z"), event:"needs_info", project:"acme", issue:"acme#6"}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:40:00Z"), event:"started", project:"acme", issue:"acme#9", action:"pr"}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:50:00Z"), event:"finished", project:"acme", issue:"acme#9", outcome:"needs_decision", duration_s:600, cost_usd:0.5}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:55:00Z"), event:"finished", project:"acme", issue:"acme#4", title:"나쁜 링크", url:"javascript:alert(2)", outcome:"failed", reason:"runner_exit_1", duration_s:30}'
  jq -cn --arg d "$BI_TODAY" '{at:($d + "T00:56:00Z"), event:"cursor_stalled", project:"acme", cursor:"2026-11-01T00:00:00Z"}'
} >"$BI_DATA/issue-auto/runs.jsonl"
BI_DEC='[{"id":"D1","question":"형식?","options":[{"key":"A","text":"CSV"},{"key":"B","text":"XLSX"}],"recommended":"A","rationale":"단순","depends_on":[],"round":1,"status":"open"},
  {"id":"D2","question":"이름?","options":[{"key":"A","text":"날짜"}],"recommended":"","rationale":"","depends_on":[],"round":1,"status":"answered","answer":"A"},
  {"id":"D3","question":"범위?","options":[{"key":"A","text":"전체"}],"recommended":"A","rationale":"","depends_on":["D1"],"round":null,"status":"deferred"}]'
printf '%s\n' "$BI_DEC" >"$BI_IA_DIR/decisions.json"
printf '%s\n' "$BI_DEC" >"$BI_GEN_DIR/decisions.json"
jq -cn --arg repo "$BI_T/ia-clone" --arg id "$BI_IA_RUN" '{run_id:$id, status:"waiting_decision", node:"approval", repo:$repo, request:"이슈", started_at:"2026-11-01T00:00:00Z"}' >"$BI_IA_DIR/state.json"
jq -cn --arg repo "$BI_CLONE" --arg id "$BI_GEN_RUN" '{run_id:$id, status:"waiting_decision", node:"approval", repo:$repo, request:"이슈", started_at:"2026-11-01T00:00:00Z",
  issue:{ref:"42", source:"github", id:"42", url:"https://github.com/acme/svc/issues/42", title:"CSV 내보내기"}}' >"$BI_GEN_DIR/state.json"
# 가짜 issue-auto: answer만 인자를 남기고 나머지는 진짜 스크립트로 넘긴다. 가짜 driver: 받은 인자를 한 줄에 하나씩 남긴다.
# retry는 받은 인자를 남기고 retry.rc(기본 0)·retry.out·retry.err를 낸다.
cat >"$BI_T/issue-auto.sh" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == retry ]]; then
  printf '%s\n' "\$@" >"$BI_T/retry.args"
  printf '%s\n' "\${HM_RETRY_BY:-}" >"$BI_T/retry.by"
  cat "$BI_T/retry.out" 2>/dev/null; cat "$BI_T/retry.err" >&2 2>/dev/null
  exit "\$(cat "$BI_T/retry.rc" 2>/dev/null || echo 0)"
fi
if [[ "\$1" == answer ]]; then
  shift
  printf '%s\n' "\$@" >"$BI_T/answer.args"
  echo '{"ok":true,"launched":true}'
  exit 0
fi
exec "$ROOT/scripts/issue-auto.sh" "\$@"
EOF
cat >"$BI_CLONE/.ai-harness/workflows/workflow-driver.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$BI_T/driver.args.tmp" && mv "$BI_T/driver.args.tmp" "$BI_T/driver.args"
EOF
chmod +x "$BI_T/issue-auto.sh" "$BI_CLONE/.ai-harness/workflows/workflow-driver.sh"
BI_PORT="$(free_port)"
bi_sh() {
  env PATH="$BOARD_T/bin:$PATH" ORCA_CLI_COMMAND=orca HARNESS_METRICS_DIR="$BI_DATA" HARNESS_CLAUDE_PROJECTS_DIR="$BOARD_T/projects" \
    HARNESS_CLAUDE_SETTINGS="$BI_T/no-settings.json" BOARD_PORT="$BI_PORT" BOARD_NO_BROWSER=1 BOARD_ISSUE_AUTO_SH="$BI_T/issue-auto.sh" \
    BOARD_JIRA_URL= JIRA_BASE_URL= bash "$ROOT/scripts/board/board.sh" "$@"
}
BI_URL="$(bi_sh open | jq -r '.url')"
BI_TOKEN="${BI_URL#*t=}"
BI_BASE="http://127.0.0.1:$BI_PORT"
bi_get() { curl -s "$BI_BASE/api/issue-auto?t=$BI_TOKEN"; }
bi_post() { # $1=경로 $2=본문 → "코드 본문"
  curl -s -o "$BI_T/resp" -w '%{http_code}' -X POST -H "Origin: $BI_BASE" -d "$(jq -c --arg t "$BI_TOKEN" '. + {t: $t}' <<<"$2")" "$BI_BASE/api/issue-auto/$1"
}

# C1. GET /api/issue-auto: 켜짐·마지막 확인·커서(멈춤 표시)·큐(제목·url)·처리 이력(이슈·결과·PR·소요·seq)·하루 상한 사용량.
# http(s)가 아닌 url은 링크로 쓰이지 않게 비운다.
assert_eq "403" "$(curl -s -o /dev/null -w '%{http_code}' "$BI_BASE/api/issue-auto?t=wrong")" "issue-auto endpoint checks the token"
BI_GET="$(bi_get)"
assert_eq "true|true|${BI_TODAY}T01:02:03Z" "$(jq -r '"\(.ok)|\(.on)|\(.last_tick)"' <<<"$BI_GET")" "the board shows on and the last check ($BI_GET)"
assert_eq "2026-11-01T00:00:00Z|true" "$(jq -r '.cursors.acme | "\(.cursor)|\(.stalled)"' <<<"$BI_GET")" "cursors carry the stalled warning"
assert_eq "로그인 버튼 고치기|https://github.com/acme/svc/issues/7" "$(jq -r '.queue[0] | "\(.title)|\(.url)"' <<<"$BI_GET")" "the queue carries the issue title and url"
assert_eq "acme#8|" "$(jq -r '.queue[1] | "\(.key)|\(.url // "")"' <<<"$BI_GET")" "a non-http url is not handed to the screen"
h5="$(jq -c '[.history[] | select(.key == "acme#5")][0]' <<<"$BI_GET")"
assert_eq "검색 개선|https://github.com/acme/svc/issues/5|pr_opened|https://github.com/acme/svc/pull/50|1200" \
  "$(jq -r '"\(.title)|\(.url)|\(.result)|\(.pr)|\(.duration_s)"' <<<"$h5")" "a history row has the issue, result, PR and duration"
[[ "$(jq -r '.seq' <<<"$h5")" =~ ^[0-9]+$ ]] || fail "a history row carries its line number ($h5)"
assert_eq "내보내기|https://github.com/acme/svc/issues/9|needs_decision" "$(jq -r '[.history[] | select(.key == "acme#9")][0] | "\(.title)|\(.url)|\(.result)"' <<<"$BI_GET")" "a history row falls back to the record title and url"
assert_eq "needs_info" "$(jq -r '[.history[] | select(.key == "acme#6")][0].result' <<<"$BI_GET")" "needs_info events are history rows"
assert_eq "" "$(jq -r '[.history[] | select(.key == "acme#4")][0].url // ""' <<<"$BI_GET")" "a javascript url in the history is dropped"
assert_eq "2|4|false|2" "$(jq -r '"\(.started_today)|\(.daily_max)|\(.daily_unlimited)|\(.cost_today_usd)"' <<<"$BI_GET")" "today's runs against the daily cap and today's cost"
pass "board issue-auto view reads status and runs"

# C2. POST /api/issue-auto/decide: 서버가 먼저 런·열린 결정·옵션 key·자유 서술 제약을 검사하고, issue-auto 런은 answer에,
# 일반 이슈 런은 driver resume에 인자 배열로만 넘긴다. 셸 문자열을 만들지 않는다.
bi_decide() { bi_post decide "$1"; }
code="$(curl -s -o /dev/null -w '%{http_code}' -X POST -d "$(jq -cn --arg t "$BI_TOKEN" --arg r "$BI_IA_RUN" '{t:$t, run:$r, decides:[{id:"D1", answer:"A"}]}')" "$BI_BASE/api/issue-auto/decide")"
assert_eq 403 "$code" "decide checks the Origin"
code="$(bi_decide "$(jq -cn --arg r "$BI_IA_RUN" '{run:$r, decides:[{id:"D1", answer:"A"}]}')")"
assert_eq 200 "$code" "a valid answer is accepted ($(cat "$BI_T/resp"))"
assert_eq "true" "$(jq -r .ok "$BI_T/resp")" "the answer says ok"
assert_eq "$(printf '%s\n' --run "$BI_IA_RUN" --decide D1=A --decided-by board)" "$(cat "$BI_T/answer.args")" "issue-auto answer gets exactly the argument array"
code="$(bi_decide "$(jq -cn --arg r "$BI_IA_RUN" '{run:$r, all_recommended:true}')")"
assert_eq 200 "$code" "all recommended is accepted"
assert_eq "$(printf '%s\n' --run "$BI_IA_RUN" --decide all=recommended --decided-by board)" "$(cat "$BI_T/answer.args")" "all recommended becomes all=recommended"
code="$(bi_decide "$(jq -cn --arg r "$BI_IA_RUN" '{run:$r, decides:[{id:"D1", text:"자유 서술 답"}]}')")"
assert_eq 200 "$code" "a free-form answer is accepted"
assert_eq "$(printf '%s\n' --run "$BI_IA_RUN" --decide 'D1=자유 서술 답' --decided-by board)" "$(cat "$BI_T/answer.args")" "a free-form answer stays one argument"
rm -f "$BI_T/answer.args"
assert_eq 404 "$(bi_decide '{"run":"20990101T000000Z-1","decides":[{"id":"D1","answer":"A"}]}')" "an unknown run is 404"
assert_eq 400 "$(bi_decide '{"run":"../x","decides":[{"id":"D1","answer":"A"}]}')" "a run id outside the pattern is 400"
for bad in '{"id":"D9","answer":"A"}' '{"id":"D1","answer":"Z"}' "{\"id\":\"D1\",\"answer\":\"\$(touch $TEST_TMP/pwned)\"}" '{"id":"D1","answer":";rm -rf /"}' \
  '{"id":"D1","text":"a\nb"}' '{"id":"D3","answer":"A"}' '{"id":"D1"}'; do
  code="$(bi_decide "$(jq -cn --arg r "$BI_IA_RUN" --argjson d "$bad" '{run:$r, decides:[$d]}')")"
  assert_eq 400 "$code" "a bad answer is 400: $bad"
  [[ -n "$(jq -r '.message // empty' "$BI_T/resp")" ]] || fail "a bad answer says why: $bad"
done
assert_eq 409 "$(bi_decide "$(jq -cn --arg r "$BI_IA_RUN" '{run:$r, decides:[{id:"D2", answer:"A"}]}')")" "an answered decision is 409"
assert_not_file "$BI_T/answer.args"
assert_not_file "$TEST_TMP/pwned"
# 일반 이슈 런(issue-auto 기록 없음): driver resume을 런의 저장소(--repo)와 함께 detached로 띄운다.
code="$(bi_decide "$(jq -cn --arg r "$BI_GEN_RUN" '{run:$r, decides:[{id:"D1", answer:"b"}]}')")"
assert_eq 200 "$code" "a plain issue run is answered through the driver ($(cat "$BI_T/resp"))"
assert_eq "true" "$(jq -r .launched "$BI_T/resp")" "the driver resume is launched"
for _ in $(seq 1 50); do [[ -s "$BI_T/driver.args" ]] && break; sleep 0.1; done
assert_eq "$(printf '%s\n' resume --run "$BI_GEN_RUN" --repo "$BI_CLONE" --decide D1=B --decided-by board)" "$(cat "$BI_T/driver.args" 2>/dev/null)" "driver resume gets the repo and the answer"
jq '.status = "running"' "$BI_GEN_DIR/state.json" >"$BI_T/st" && mv "$BI_T/st" "$BI_GEN_DIR/state.json"
assert_eq 409 "$(bi_decide "$(jq -cn --arg r "$BI_GEN_RUN" '{run:$r, decides:[{id:"D1", answer:"A"}]}')")" "a run that no longer waits for decisions is 409"
assert_not_file "$TEST_TMP/pwned"
pass "board decide validates answers and hands them over as argument arrays"

# C3. POST /api/issue-auto/configure: 감시 설정은 issue-auto.sh configure, 무인 병합은 개인 설정 쓰기로. 다른 줄·주석·권한은 그대로,
# 잘못된 값은 400이고 파일이 바뀌지 않는다.
cp "$BI_DATA/config" "$BI_T/config.before"
assert_eq 400 "$(bi_post configure '{"daily_max":-1}')" "a negative daily cap is 400"
[[ -n "$(jq -r '.message // empty' "$BI_T/resp")" ]] || fail "a bad value says why"
assert_eq 400 "$(bi_post configure '{"daily_max":3,"merge":"yes"}')" "a non-boolean merge switch is 400"
assert_eq 400 "$(bi_post configure '{"actions":{"acme":"deploy"}}')" "an unknown action level is 400"
cmp -s "$BI_T/config.before" "$BI_DATA/config" || fail "rejected values leave the config as it was"
code="$(bi_post configure '{"on":true,"actions":{"acme-app":"merge"},"daily_max":3,"budget":"unlimited","authors":["alice","bob"],"merge":true}')"
assert_eq 200 "$code" "configure accepts valid values ($(cat "$BI_T/resp"))"
cfg="$(cat "$BI_DATA/config")"
for kv in 'HM_ISSUE_AUTO="1"' 'HM_ISSUE_ACTION_REPOS="acme-app=merge"' 'HM_ISSUE_AUTO_DAILY_MAX="3"' 'HM_ISSUE_AUTO_BUDGET_USD="unlimited"' \
  'HM_ISSUE_AUTO_AUTHORS="alice,bob"' 'HM_ISSUE_AUTO_MERGE="1"'; do
  assert_contains "$cfg" "$kv" "configure writes $kv"
done
assert_eq "# keep this comment" "$(sed -n '1p' "$BI_DATA/config")" "the comment line is kept byte for byte"
assert_contains "$cfg" $'\nOTHER_TOOL_SETTING=x\n' "another tool's line is kept byte for byte"
assert_eq 600 "$(filemode "$BI_DATA/config")" "the config keeps mode 600"
BI_GET="$(bi_get)"
assert_eq "true|3|unlimited|merge|alice,bob" "$(jq -r '"\(.merge)|\(.daily_max)|\(.budget_usd)|\(.actions["acme-app"])|\(.authors | join(","))"' <<<"$BI_GET")" "the next read shows the new values"
assert_eq 200 "$(bi_post configure '{"on":false,"merge":false}')" "turning off goes through the same path"
assert_eq "false|false" "$(jq -r '"\(.on)|\(.merge)"' <<<"$(bi_get)")" "off and merge off show on the next read"
[[ "$(cat "$BI_DATA/config")" != *HM_ISSUE_AUTO_MERGE* ]] || fail "merge off removes the line"
pass "board configure writes issue-auto settings and keeps other lines and the mode"

# A6(#901) 동시 실행 수: configure는 1~5 정수만 받아 --concurrency로 넘기고(bool·문자열·범위 밖은 400), GET이 concurrency·runner_slots_busy를 싣는다.
cp "$BI_DATA/config" "$BI_T/config.before"
for bad in '{"concurrency":6}' '{"concurrency":0}' '{"concurrency":true}' '{"concurrency":"2"}' '{"concurrency":1.5}'; do
  assert_eq 400 "$(bi_post configure "$bad")" "concurrency $bad is 400"
done
cmp -s "$BI_T/config.before" "$BI_DATA/config" || fail "a rejected concurrency leaves the config as it was"
assert_eq 1 "$(jq -r '.concurrency' <<<"$(bi_get)")" "GET shows the default concurrency"
assert_eq 200 "$(bi_post configure '{"concurrency":2}')" "configure accepts concurrency 2 ($(cat "$BI_T/resp"))"
assert_contains "$(cat "$BI_DATA/config")" 'HM_ISSUE_AUTO_CONCURRENCY="2"' "concurrency goes through issue-auto.sh configure --concurrency"
assert_eq 200 "$(bi_post configure '{"concurrency":5}')" "configure accepts concurrency 5 ($(cat "$BI_T/resp"))"
assert_contains "$(cat "$BI_DATA/config")" 'HM_ISSUE_AUTO_CONCURRENCY="5"' "concurrency 5 is written"
assert_eq 200 "$(bi_post configure '{"concurrency":2}')" "configure sets concurrency back to 2 ($(cat "$BI_T/resp"))"
BI_GET="$(bi_get)"
assert_eq "2|0" "$(jq -r '"\(.concurrency)|\(.runner_slots_busy)"' <<<"$BI_GET")" "GET shows concurrency and busy slots ($BI_GET)"
pass "board configure sets the issue-auto concurrency"

# T13(#777) GET /api/issue-auto: status의 sources(저장소별 적용 중인 라벨 설정·설정 오류)와 대기열 항목의 우선순위·선행 대기 사유를 싣는다.
# 화면은 읽기 전용 '라벨 설정'(iaLabelSettings)만 그리고 편집 컨트롤·쓰기 요청이 없다.
BI_SRC_OK="$BI_T/src-ok"; BI_SRC_BAD="$BI_T/src-bad"
make_repo "$BI_SRC_OK"; make_repo "$BI_SRC_BAD"
mkdir -p "$BI_SRC_OK/.ai-harness" "$BI_SRC_BAD/.ai-harness"
printf '%s\n' '{"project_id":"acme","issue_source":{"source":"github","repo":"acme/svc","state_labels":{"working":"in-progress"}}}' >"$BI_SRC_OK/.ai-harness/harness.json"
printf '%s\n' '{"project_id":"bad","issue_source":{"source":"github","repo":"acme/bad","exclude_labels":"blocked"}}' >"$BI_SRC_BAD/.ai-harness/harness.json"
{
  printf '#!/usr/bin/env bash\n'
  printf 'jq -cn --arg r %q %s\n' "$BI_SRC_OK" "'{repo:\$r, project:\"acme\"}'"
  printf 'jq -cn --arg r %q %s\n' "$BI_SRC_BAD" "'{repo:\$r, project:\"bad\"}'"
} >"$BI_T/repos"
chmod +x "$BI_T/repos"
# 보드는 자식 환경에서 HM_ISSUE_*를 빼므로 가짜 issue-auto 래퍼가 저장소 목록 명령을 넘긴다.
{ sed -n '1p' "$BI_T/issue-auto.sh"; printf 'export HM_ISSUE_AUTO_REPOS_CMD=%q\n' "$BI_T/repos"; sed '1d' "$BI_T/issue-auto.sh"; } >"$BI_T/issue-auto.sh.new"
mv "$BI_T/issue-auto.sh.new" "$BI_T/issue-auto.sh"; chmod +x "$BI_T/issue-auto.sh"
grep -v '^HM_ISSUE_AUTO_REPOS=' "$BI_DATA/config" >"$BI_T/config.new"; printf 'HM_ISSUE_AUTO_REPOS="acme,bad"\n' >>"$BI_T/config.new"
cat "$BI_T/config.new" >"$BI_DATA/config"
jq '.issues["acme#7"] += {priority_label:"priority:high", priority_rank:0, waiting_on:["#5"], wait_reason:"waiting_on:#5"}
  | .issues["acme#8"] += {waiting_on:["#99"], wait_reason:"dependency_unreadable:#99"}' "$BI_DATA/issue-auto/state.json" >"$BI_T/st" \
  && mv "$BI_T/st" "$BI_DATA/issue-auto/state.json"
BI_GET="$(bi_get)"
assert_eq 'priority:high|["#5"]|waiting_on:#5' "$(jq -r '.queue[] | select(.key == "acme#7") | "\(.priority_label)|\(.waiting_on | tojson)|\(.wait_reason)"' <<<"$BI_GET")" "queue rows carry priority and wait ($BI_GET)"
assert_eq 'dependency_unreadable:#99' "$(jq -r '.queue[] | select(.key == "acme#8") | .wait_reason' <<<"$BI_GET")" "an unreadable dependency reaches the screen"
assert_eq 'manifest|["in-progress","in-review","blocked","needs-human"]|["priority:high"]|in-progress|harness:queued' \
  "$(jq -r '.sources[] | select(.project == "acme") | "\(.from)|\(.exclude_labels | tojson)|\(.priority_labels | tojson)|\(.state_labels.working)|\(.state_labels.queued)"' <<<"$BI_GET")" "sources show the label settings in use"
assert_eq invalid_config "$(jq -r '.sources[] | select(.project == "bad") | .error' <<<"$BI_GET")" "a malformed setting shows as an error"
assert_contains "$(jq -r '.sources[] | select(.project == "bad") | .message' <<<"$BI_GET")" "exclude_labels" "the error carries the reason"
fn="$(sed -n '/function iaLabelSettings(/,/^  }$/p' "$ROOT/scripts/board/template.html")"
assert_contains "$fn" "라벨 설정" "the template renders the label settings"
for bad in "'input'" "'select'" "'textarea'" "btn(" "post(" "iaConfigure("; do
  [[ "$fn" != *"$bad"* ]] || fail "label settings stay read-only (found $bad)"
done
pass "board issue-auto view shows label settings and queue waits read-only"

# BI-829. 이슈 감시 설정을 바꾸면(#829) 서버 응답을 기다리지 않고 화면 값이 바뀌고, 저장 전에 시작한 읽기 응답만 버린다.
# 그리기 경로의 강제 호출은 진행 중 읽기를 함께 기다린다(첫 로드 응답을 버리면 로딩이 끝나지 않는다).
# 템플릿의 loadIssueAuto·iaConfigure를 그대로 꺼내 가짜 fetch(해제 시점을 테스트가 쥔다)·post로 돌린다.
if command -v node >/dev/null 2>&1; then
  BI_JS="$(sed -n '/^  const IA_SEEN = /,/^  }$/p;/^  async function iaConfigure(/,/^  }$/p' "$ROOT/scripts/board/template.html")"
  assert_contains "$BI_JS" "async function iaConfigure(" "the template has iaConfigure"
  assert_contains "$BI_JS" "async function loadIssueAuto(" "the template has loadIssueAuto"
  BI_OUT="$(BI_JS="$BI_JS" node -e 'eval(process.env.BI_JS + `
    const SERVER = true, TOKEN = "t"; let view = "settings", tab = "harness", stab = "harness";
    let toastThrow = false; const store = () => null, issueToasts = () => { if (toastThrow) throw new Error("toast"); }, renderBoard = () => {};
    let renders = 0, toasts = [], serverVal, fetches = [], postRes = { ok: true, message: "저장했습니다" };
    const renderAll = () => { renders++; };
    const toast = (m, ok) => { toasts.push([m, ok]); };
    const post = async () => postRes;
    const fetch = () => { const snap = JSON.parse(JSON.stringify(serverVal)); return new Promise((res) => { fetches.push(() => res({ ok: true, json: async () => snap })); }); };
    const flush = async () => { for (let i = 0; i < 20; i++) await new Promise((r) => setImmediate(r)); };
    const base = () => ({ ok: true, on: false, daily_max: 5, daily_unlimited: false, budget_usd: 10, merge: false, authors: ["alice"], actions: { acme: "pr", beta: "triage" }, history: [] });
    const out = [];
    (async () => {
    const settle = async () => { await flush(); while (fetches.length) { fetches.shift()(); await flush(); } };

    // (a) 읽는 중 그리기 경로의 강제 호출: 진행 중 응답을 버리지 않고 함께 기다린다(다시 읽지 않는다)
    serverVal = base(); iaData = null;
    const p1 = loadIssueAuto(true);
    let forceDone = false; const p2 = loadIssueAuto(true).then(() => { forceDone = true; });
    fetches.shift()(); await flush(); await p1; await p2;
    out.push("a.refetch=" + fetches.length);
    out.push("a.doneAfter=" + forceDone);
    out.push("a.value=" + (iaData && iaData.daily_max));
    await settle();

    // (a1) 첫 응답보다 짧은 간격으로 그리기 경로가 강제 호출을 거듭해도 첫 응답이 iaData가 된다
    serverVal = base(); iaData = null; let calls = 0;
    const pa = loadIssueAuto(true);
    for (let i = 0; i < 5; i++) { loadIssueAuto(true); calls++; await flush(); }
    fetches.shift()(); await flush(); await pa;
    out.push("a1.filled=" + (iaData !== null && iaData.daily_max === 5));
    out.push("a1.fetches=" + fetches.length);
    await settle();

    // (a3) 응답 처리 중 예외가 나도 busy가 풀려 다음 읽기가 나간다
    serverVal = base(); iaData = base(); toastThrow = true;
    const pe = loadIssueAuto(true).catch(() => {});
    fetches.shift()(); await flush(); await pe; toastThrow = false;
    out.push("a3.busy=" + iaBusy);
    serverVal = base(); const pn = loadIssueAuto(true); await flush();
    out.push("a3.next=" + fetches.length);
    await settle(); await pn;

    // (a2) 읽는 중 설정 성공: 진행 중 읽기(저장 전 값)가 끝나도 화면 값은 새 값을 지킨다
    serverVal = base(); iaData = base();
    const pr = loadIssueAuto(true);
    serverVal = Object.assign(base(), { daily_max: 10 });
    const pr2 = iaConfigure({ daily_max: 10 }); await flush();
    out.push("a2.optimistic=" + iaData.daily_max);
    fetches.shift()(); await flush();
    out.push("a2.afterStale=" + iaData.daily_max);
    out.push("a2.reread=" + fetches.length);
    await settle(); await pr; await pr2;
    out.push("a2.final=" + iaData.daily_max);

    // (b) 설정 성공: GET이 끝나기 전에 화면 값이 바뀐다
    const cases = [
      ["daily10", { daily_max: 10 }, (d) => d.daily_max === 10 && d.daily_unlimited === false],
      ["dailyUnl", { daily_max: "unlimited" }, (d) => d.daily_unlimited === true],
      ["budget", { budget: 5 }, (d) => d.budget_usd === 5],
      ["budgetUnl", { budget: "unlimited" }, (d) => d.budget_usd === "unlimited"],
      ["actions", { actions: { acme: "merge" } }, (d) => d.actions.acme === "merge" && d.actions.beta === "triage"],
      ["merge", { merge: true }, (d) => d.merge === true],
      ["concurrency", { concurrency: 3 }, (d) => d.concurrency === 3],
      ["on", { on: true }, (d) => d.on === true],
      ["authors", { authors: ["bob", "carol"] }, (d) => JSON.stringify(d.authors) === "[\\"bob\\",\\"carol\\"]"],
    ];
    for (const [name, body, ok] of cases) {
      serverVal = base(); iaData = base(); renders = 0; postRes = { ok: true, message: "저장했습니다" };
      const pc = iaConfigure(body); await flush();
      out.push("b." + name + "=" + (fetches.length === 1 && ok(iaData) && renders > 0));
      await settle(); await pc;
    }

    // (c) 설정 실패: 화면 값은 그대로, 칸 오류만 남는다
    serverVal = base(); iaData = base(); postRes = { ok: false, message: "허용하지 않는 값입니다" };
    const pf = iaConfigure({ daily_max: 99 }, "set-ia-daily-in"); await flush();
    out.push("c.unchanged=" + (iaData.daily_max === 5 && iaData.daily_unlimited === false));
    await settle(); await pf;
    out.push("c.fieldErr=" + iaFieldErr["set-ia-daily-in"]);
    out.push("c.toastFail=" + (toasts.length > 0 && toasts[toasts.length - 1][1] === false));
    console.log(out.join("\\n"));
    })().catch((e) => { console.log("harness error: " + e.stack); });`)' 2>&1 || true)"
  assert_contains "$BI_OUT" "a.value=" "the iaData harness ran ($BI_OUT)"
  assert_contains "$BI_OUT" "a.refetch=0" "a render-path forced load during an in-flight fetch does not read again ($BI_OUT)"
  assert_contains "$BI_OUT" "a.doneAfter=true" "the forced load resolves with the in-flight read ($BI_OUT)"
  assert_contains "$BI_OUT" "a.value=5" "the in-flight response is kept ($BI_OUT)"
  assert_contains "$BI_OUT" "a1.filled=true" "repeated render-path forced loads keep the first response ($BI_OUT)"
  assert_contains "$BI_OUT" "a1.fetches=0" "repeated render-path forced loads start no extra GET ($BI_OUT)"
  assert_contains "$BI_OUT" "a3.busy=false" "an exception while applying a response releases iaBusy ($BI_OUT)"
  assert_contains "$BI_OUT" "a3.next=1" "the next load after an exception starts a GET ($BI_OUT)"
  assert_contains "$BI_OUT" "a2.optimistic=10" "configure during an in-flight read shows the new value at once ($BI_OUT)"
  assert_contains "$BI_OUT" "a2.afterStale=10" "the stale in-flight response does not revert the new value ($BI_OUT)"
  assert_contains "$BI_OUT" "a2.reread=1" "the stale response is dropped and read again ($BI_OUT)"
  assert_contains "$BI_OUT" "a2.final=10" "the re-read matches the new server value ($BI_OUT)"
  for k in daily10 dailyUnl budget budgetUnl actions merge concurrency on authors; do
    assert_contains "$BI_OUT" "b.$k=true" "iaConfigure($k) applies the value before the GET returns ($BI_OUT)"
  done
  assert_contains "$BI_OUT" "c.unchanged=true" "a failed configure leaves iaData untouched ($BI_OUT)"
  assert_contains "$BI_OUT" "c.fieldErr=허용하지 않는 값입니다" "a failed configure fills iaFieldErr ($BI_OUT)"
  assert_contains "$BI_OUT" "c.toastFail=true" "a failed configure toasts the failure ($BI_OUT)"
else
  BI_TPL="$(<"$ROOT/scripts/board/template.html")"
  assert_contains "$BI_TPL" "iaConfigure(" "static: the template configures issue-auto"
  assert_contains "$BI_TPL" "iaGen" "static: loadIssueAuto drops only responses older than a saved change"
fi
pass "board issue-auto settings apply optimistically and drop only stale responses"

# A6(#901) 설정 > 이슈 감시 묶음: '하루 상한' 바로 뒤 '동시 실행' 행(set-ia-concurrency)이 1~5 segment로 그려진다.
# 기본 1이면 강조·경고가 없고, 2 이상이면 기본값이 아니라는 강조와 부하·사용량·PR 충돌 attention 설명이 붙는다. 고르면 {concurrency:n}을 저장한다.
BI_SET="$(sed -n '/^  function issueAutoSettings() {/,/^  }$/p' "$ROOT/scripts/board/template.html")"
assert_contains "$BI_SET" "set-ia-concurrency" "the issue-auto settings have a concurrency row"
if command -v node >/dev/null 2>&1; then
  BI_OUT="$(BI_JS="$BI_SET" node -e 'eval(process.env.BI_JS + `
    const node = () => ({ children: [], append(...xs) { this.children.push(...xs); }, setAttribute() {} });
    const el = () => node(), icon = () => null, notice = () => node(), errorBox = () => node(), skeleton = () => node();
    let rows = [], saved = [];
    const settingRow = (id, name, descs, control, changed) => { rows.push({ id, name, descs, control, changed }); return node(); };
    const segment = (id, options, cur, onPick) => ({ seg: id, options, cur, onPick });
    const descLine = (text, tone) => ({ text, tone });
    const sameVal = (a, b) => String(a) === String(b);
    const withCur = (o) => o, customField = () => node(), fieldError = () => null, iaCheck = () => true;
    const IA_ACTIONS = [], IA_ACTION_DESC = {}, loadIssueAuto = () => {}, iaConfigure = (b) => { saved.push(b); };
    let iaErr = null, iaFieldErr = {}, iaData;
    const base = { on: true, repos: [], actions: {}, default_action: "pr", daily_max: 5, daily_unlimited: false, budget_usd: 10, authors: [], merge: false };
    const out = [];
    for (const c of [undefined, 1, 2, 4, 5]) {
      rows = []; iaData = Object.assign({}, base, c === undefined ? {} : { concurrency: c });
      issueAutoSettings();
      const i = rows.findIndex((r) => r.id === "set-ia-concurrency"), r = rows[i];
      if (!r) { out.push("missing"); continue; }
      const warn = r.descs.some((d) => d && d.tone === "attention");
      out.push(c + ":after=" + rows[i - 1].id + ",opts=" + r.control.options.map((o) => o[0]).join("") + ",cur=" + r.control.cur + ",changed=" + r.changed + ",warn=" + warn
        + ",defaultText=" + r.descs.some((d) => typeof d === "string" && d.includes("기본값 1")));
      if (warn) out.push(c + ":warnText=" + r.descs.find((d) => d && d.tone === "attention").text);
      if (c === 2) r.control.onPick(3);
    }
    out.push("saved=" + JSON.stringify(saved));
    console.log(out.join("\\n"));`)' 2>&1 || true)"
  assert_contains "$BI_OUT" "undefined:after=set-ia-daily,opts=12345,cur=1,changed=false,warn=false,defaultText=true" "no setting shows 1 without highlight ($BI_OUT)"
  assert_contains "$BI_OUT" "1:after=set-ia-daily,opts=12345,cur=1,changed=false,warn=false" "1 has no highlight or warning ($BI_OUT)"
  assert_contains "$BI_OUT" "2:after=set-ia-daily,opts=12345,cur=2,changed=true,warn=true" "2 is highlighted with a warning ($BI_OUT)"
  assert_contains "$BI_OUT" "4:after=set-ia-daily,opts=12345,cur=4,changed=true,warn=true" "4 is highlighted with a warning ($BI_OUT)"
  assert_contains "$BI_OUT" "5:after=set-ia-daily,opts=12345,cur=5,changed=true,warn=true" "5 is highlighted with a warning ($BI_OUT)"
  for w in 부하 사용량 충돌; do
    assert_contains "$(grep '^2:warnText=' <<<"$BI_OUT")" "$w" "the warning names $w ($BI_OUT)"
  done
  assert_contains "$BI_OUT" 'saved=[{"concurrency":3}]' "picking a segment saves the concurrency ($BI_OUT)"
fi
pass "board settings show the issue-auto concurrency row"

# DUP(#1132) 같은 이슈에 이슈 감시가 연 열린 PR이 둘 이상이면(duplicate_prs 이벤트) GET /api/issue-auto가 duplicates로 싣고, 이후 duplicate_prs_cleared가
# 오면 걷는다. 화면은 cursor_stalled 옆에 attention 알림으로 그린다.
BI_DUP7="https://github.com/acme/svc/pull/7"
BI_DUP8="https://github.com/acme/svc/pull/8"
jq -cn --arg d "$BI_TODAY" --arg a "$BI_DUP7" --arg b "$BI_DUP8" '{at:($d + "T01:10:00Z"), event:"duplicate_prs", project:"acme", issue:"acme#51", prs:[$a, $b]}' >>"$BI_DATA/issue-auto/runs.jsonl"
BI_GET="$(bi_get)"
assert_eq "1|acme#51|$BI_DUP7,$BI_DUP8" "$(jq -r '.duplicates | if type == "array" then "\(length)|\(.[0].key)|\(.[0].prs | join(","))" else "none" end' <<<"$BI_GET")" "the board lists the issue with duplicate open PRs ($BI_GET)"
jq -cn --arg d "$BI_TODAY" '{at:($d + "T01:20:00Z"), event:"duplicate_prs_cleared", project:"acme", issue:"acme#51"}' >>"$BI_DATA/issue-auto/runs.jsonl"
assert_eq "0" "$(bi_get | jq -r '.duplicates | if type == "array" then length else -1 end')" "a cleared event removes the duplicate notice"
BI_TPL_DUP="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$BI_TPL_DUP" "이슈 감시가 연 열린 PR이" "the screen words the duplicate PR notice"
assert_contains "$BI_TPL_DUP" "하나만 남기고 닫으십시오" "the notice tells what to do"
pass "board issue-auto view reports duplicate open PRs until they are cleared"

# #1223 AC4. POST /api/issue-auto/retry {key}: 모니터링 기록 키만 받아 issue-auto.sh retry <key>를 인자 배열로 부른다.
# 성공은 200, no-op·거부(rc 3 등)는 409와 안내. 잘못된 키는 400이고 가짜가 불리지 않는다. 토큰·Origin이 틀리면 403.
BI_RKEY="acme#monitor:sentry:4f2a9c"
rm -f "$BI_T/retry.args" "$BI_T/retry.rc" "$BI_T/retry.err"
printf '%s\n' "{\"ok\":true,\"changed\":true,\"key\":\"$BI_RKEY\",\"status\":\"queued\"}" >"$BI_T/retry.out"
code="$(bi_post retry "$(jq -cn --arg k "$BI_RKEY" '{key:$k}')")"
assert_eq 200 "$code" "retry accepts a monitor record key ($(cat "$BI_T/resp"))"
assert_eq "$(printf '%s\n' retry "$BI_RKEY")" "$(cat "$BI_T/retry.args")" "retry calls issue-auto.sh retry with exactly the key"
assert_eq board "$(cat "$BI_T/retry.by")" "the board marks the retry as its own"
assert_eq "true|다시 큐에 넣었습니다. 다음 확인 때 새로 시작합니다." "$(jq -r '"\(.ok)|\(.message)"' "$BI_T/resp")" "retry reports the requeue"
printf '%s\n' '{"ok":true,"changed":false,"status":"working"}' >"$BI_T/retry.out"
assert_eq 409 "$(bi_post retry "$(jq -cn --arg k "$BI_RKEY" '{key:$k}')")" "a no-op retry is 409"
assert_contains "$(jq -r .message "$BI_T/resp")" "working" "the no-op names the state"
: >"$BI_T/retry.out"; printf '3\n' >"$BI_T/retry.rc"
printf '%s\n' '열린 결정 질문이 있어 다시 실행하지 않습니다. 답을 넘기세요: issue-auto.sh answer --run r1 --decide <ID>=<답>' >"$BI_T/retry.err"
assert_eq 409 "$(bi_post retry "$(jq -cn --arg k "$BI_RKEY" '{key:$k}')")" "a refused retry is 409"
assert_contains "$(jq -r .message "$BI_T/resp")" "issue-auto.sh answer --run r1" "the refusal carries the answer hint"
rm -f "$BI_T/retry.args" "$BI_T/retry.rc" "$BI_T/retry.err"
# shellcheck disable=SC2016  # 셸 메타 문자를 문자 그대로 보낸다
BI_META='acme#monitor:sentry:$(id)'
for bad in 'acme#7' "$BI_META" 'acme#monitor:sentry:a;b' '' 7; do
  assert_eq 400 "$(bi_post retry "$(jq -cn --arg k "$bad" '{key:(if $k == "7" then 7 else $k end)}')")" "a bad retry key is 400 ($bad)"
done
assert_not_file "$BI_T/retry.args"
assert_eq 403 "$(curl -s -o /dev/null -w '%{http_code}' -X POST -d "$(jq -cn --arg t "$BI_TOKEN" --arg k "$BI_RKEY" '{t:$t, key:$k}')" "$BI_BASE/api/issue-auto/retry")" "retry checks the Origin"
assert_eq 403 "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Origin: $BI_BASE" -d "$(jq -cn --arg k "$BI_RKEY" '{t:"wrong", key:$k}')" "$BI_BASE/api/issue-auto/retry")" "retry checks the token"
assert_not_file "$BI_T/retry.args"
pass "#1223 AC4: board retry hands a monitor record key to issue-auto.sh retry"

assert_eq "true" "$(bi_sh stop | jq -r '.stopped')" "issue board stops"
finish_tests
