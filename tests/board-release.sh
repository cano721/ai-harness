#!/usr/bin/env bash
# 회귀 테스트 — Harness Board 릴리스 판정(#1327): GET /api/release-auto(설정·저장소·최근 판정), POST /api/release-auto/configure(켜기·저장소별 판정).
# 격리 데이터 폴더와 fixture 저장소·가짜 gh·claude만 쓴다. 보기는 gh·claude를 부르지 않아야 한다.
# 다루는 모듈: scripts/board/release_auto.py
# 실행: bash tests/run.sh board-release
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-board.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-board.sh"

BR_T="$BOARD_T/release"
BR_DATA="$BR_T/data"
BR_RUNS="$BR_DATA/release-auto/runs.jsonl"
bash "$ROOT/tests/fixtures/release-auto/make-repo.sh" "$BR_T/fx" 2>/dev/null
mkdir -p "$BR_DATA/events" "$BR_DATA/release-auto" "$BR_T/stub"
# 저장소 목록은 진짜 sync-auto.sh repos가 세션 기록의 cwd에서 찾는다: 태그 방식 acme와 다른 방식 lib.
git clone -q -b develop "$BR_T/fx/origin.git" "$BR_T/lib"
git -C "$BR_T/lib" config user.email test@example.com
git -C "$BR_T/lib" config user.name test
jq -c '.project_id = "lib" | .release_policy.flow = "branch"' "$BR_T/lib/.ai-harness/harness.json" >"$BR_T/m.json"
mv "$BR_T/m.json" "$BR_T/lib/.ai-harness/harness.json"
git -C "$BR_T/lib" commit -qam "chore: lib"
git -C "$BR_T/lib" update-ref refs/remotes/origin/develop HEAD
printf '{"kind":"session","cwd":"%s"}\n' "$BR_T/fx/acme" "$BR_T/lib" >"$BR_DATA/events/a.jsonl"
printf '# keep\nHM_RELEASE_AUTO="1"\nHM_RELEASE_AUTO_REPOS="acme=judge"\nOTHER=x\n' >"$BR_DATA/config"
chmod 640 "$BR_DATA/config"
{
  jq -cn '{at:"2026-12-01T00:00:00Z", project:"acme", source_sha:("a" * 40), tag:"v1.0.0", ci:"failed", verdict:"hold", reasons:[{code:"ci_failed",verdict:"hold",by:"script"}],
    commits:1, fragments:1, model:{status:"skipped",called:false}, web:"javascript:alert(1)", changes:[], excluded:[]}'
  echo 'broken line'
  jq -cn '{at:"2026-12-02T00:00:00Z", project:"acme", source_sha:("b" * 40), tag:"v1.1.0", ci:"passed", verdict:"needs_human", reasons:[{code:"major",verdict:"needs_human",by:"model"}],
    commits:1, fragments:1, model:{status:"ok",called:true,cost_usd:0.5}, web:"https://github.com/acme/svc",
    changes:[{id:"bbbbbbbbbbbb", title:"설정 형식을 바꿨다", user_visible:true, reasons:["major"], summary:"옛 설정을 읽지 않습니다.", evidence:[{kind:"pr",ref:"#7",note:"본문"}]}], excluded:[]}'
} >"$BR_RUNS"
BR_PORT="$(free_port)"
br_sh() {
  env PATH="$ROOT/tests/fixtures/release-auto/bin:$BOARD_T/bin:$PATH" RA_STUB_DIR="$BR_T/stub" ORCA_CLI_COMMAND=orca HARNESS_METRICS_DIR="$BR_DATA" \
    HARNESS_CLAUDE_PROJECTS_DIR="$BOARD_T/projects" HARNESS_CLAUDE_SETTINGS="$BR_T/no-settings.json" BOARD_PORT="$BR_PORT" BOARD_NO_BROWSER=1 \
    BOARD_JIRA_URL= JIRA_BASE_URL= bash "$ROOT/scripts/board/board.sh" "$@"
}
BR_URL="$(br_sh open | jq -r '.url')"
BR_TOKEN="${BR_URL#*t=}"
BR_BASE="http://127.0.0.1:$BR_PORT"
br_get() { curl -s "$BR_BASE/api/release-auto?t=$BR_TOKEN"; }
br_post() { # 본문 → 코드(응답은 $BR_T/resp)
  curl -s -o "$BR_T/resp" -w '%{http_code}' -X POST -H "Origin: $BR_BASE" -d "$(jq -c --arg t "$BR_TOKEN" '{t: $t} + .' <<<"$1")" "$BR_BASE/api/release-auto/configure"
}
# 보드의 다른 화면이 claude agents를 부르므로 판정 호출(-p)만 센다.
br_calls() { cat "$BR_T/stub/gh.log" "$BR_T/stub/claude.log" 2>/dev/null | grep -cE '^(run list|api graphql|-p) ' || true; }

# C11. 보기: 토큰을 보고, 설정과 최근 판정(새것부터)·근거를 주며 gh·claude를 부르지 않는다.
assert_eq 403 "$(curl -s -o /dev/null -w '%{http_code}' "$BR_BASE/api/release-auto?t=wrong")" "the endpoint checks the token"
out="$(br_get)"
assert_eq "true|true|judge|2" "$(jq -r '"\(.ok)|\(.on)|\(.repos.acme)|\(.runs | length)"' <<<"$out")" "the view carries settings and records ($out)"
assert_eq "needs_human|v1.1.0|major|#7" "$(jq -r '.runs[0] | "\(.verdict)|\(.tag)|\(.changes[0].reasons[0])|\(.changes[0].evidence[0].ref)"' <<<"$out")" "the newest record comes first with its evidence"
assert_eq "null" "$(jq -r '.runs[1].web' <<<"$out")" "a non-http link is dropped"
for _ in $(seq 1 100); do out="$(br_get)"; [[ "$(jq -r '.available | type' <<<"$out")" != array ]] || break; sleep 0.1; done
assert_eq '[{"project":"acme","tag_release":true},{"project":"lib","tag_release":false}]' "$(jq -c '.available' <<<"$out")" "repositories say whether they release by tag"
assert_eq 0 "$(br_calls)" "viewing calls neither gh nor claude"
assert_eq 3 "$(grep -c '' "$BR_RUNS")" "viewing leaves the records alone"
pass "board release view reads settings and records only"

# 한 저장소의 기록이 많아도 다른 저장소의 마지막 판정은 남는다.
cp "$BR_RUNS" "$BR_T/runs.keep"
jq -cn 'range(260) | {at:"2026-12-03T00:00:00Z", project:"busy", source_sha:("c" * 40), tag:"v1.0.0", ci:"passed", verdict:"ship", reasons:[], model:{status:"ok"}, changes:[]}' >>"$BR_RUNS"
assert_eq "50|1|needs_human" "$(br_get | jq -r '"\([.runs[] | select(.project == "busy")] | length)|\([.runs[] | select(.project == "acme")] | length)|\(.runs[-1].verdict)"')" "a busy repository does not hide another's last verdict"
mv "$BR_T/runs.keep" "$BR_RUNS"
pass "board release view keeps the last verdict of every repository"

# C11. 설정: 두 키만 바꾸고 바로 보인다. 토큰·Origin·값이 틀리면 거부하고 파일을 그대로 둔다.
assert_eq 200 "$(br_post '{"on":false,"repos":{"acme":"off"}}')" "turning off is accepted ($(cat "$BR_T/resp"))"
assert_eq "$(printf '# keep\nOTHER=x')" "$(cat "$BR_DATA/config")" "off removes only the two keys"
assert_eq "false|{}" "$(br_get | jq -r '"\(.on)|\(.repos)"')" "the saved values show at once, whatever the server started with"
assert_eq 200 "$(br_post '{"on":true,"repos":{"acme":"judge"}}')" "turning on is accepted"
assert_eq "true|저장" "$(jq -r '"\(.ok)|\(.message | if contains("저장") then "저장" else . end)"' "$BR_T/resp")" "the answer says it was saved"
assert_eq "true|judge" "$(br_get | jq -r '"\(.on)|\(.repos.acme)"')" "the switch and the repository are on"
assert_eq 640 "$(filemode "$BR_DATA/config")" "the file mode is kept"
before="$(cat "$BR_DATA/config")"
for bad in '{}' '{"on":"yes"}' '{"repos":["acme"]}' '{"repos":{"acme":"release"}}' '{"repos":{"a b":"judge"}}' '{"repos":{"--on":"judge"}}' '{"on":true,"budget":3}'; do
  assert_eq 400 "$(br_post "$bad")" "a bad setting is 400: $bad"
  assert_eq false "$(jq -r .ok "$BR_T/resp")" "a bad setting says why: $bad"
done
assert_eq 403 "$(br_post '{"t":"wrong","on":false}')" "configure checks the token"
assert_eq 403 "$(curl -s -o /dev/null -w '%{http_code}' -X POST -d "$(jq -cn --arg t "$BR_TOKEN" '{t:$t, on:false}')" "$BR_BASE/api/release-auto/configure")" "configure checks the Origin"
assert_eq "$before" "$(cat "$BR_DATA/config")" "rejected requests leave the file alone"
pass "board release settings change only the two keys"

# 화면은 내부 판정 값·설정 키 이름 대신 사람 말을 쓰고, 비용과 '시작하지 않음'을 알린다.
BR_TPL="$(<"$ROOT/scripts/board/template.html")"
for want in "'사람 확인', 'soft'" "'릴리스 가능'" "LLM 비용이 들고" "릴리스를 시작하지는 않습니다"; do assert_contains "$BR_TPL" "$want" "the screen carries: $want"; done
[[ "$BR_TPL" != *HM_RELEASE_AUTO* ]] || fail "the screen does not name the setting keys"
pass "board release screen speaks in user words"

assert_eq "true" "$(br_sh stop | jq -r '.stopped')" "release board stops"
finish_tests
