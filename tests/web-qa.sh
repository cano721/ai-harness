#!/usr/bin/env bash
# 회귀 테스트 — /web-qa 스킬(#726): 브라우저와 무관한 증거 계층(scripts/web-qa.py)의 curl 문자열·가림·기록·보드 빌드,
# 선택 CDP 어댑터(scripts/web-qa-cdp.js)의 고정 브라우저값 부재, 스킬 본문의 브라우저 선택·대체 경로·Jira·보안 규칙, 듀얼 노출·문서·식별자
# 실행: bash tests/run.sh web-qa
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

WQ="$ROOT/scripts/web-qa.py"
WQ_CDP="$ROOT/scripts/web-qa-cdp.js"
WQ_SKILL="$ROOT/skills/web-qa/SKILL.md"
WQ_FIX="$ROOT/tests/fixtures/web-qa"
WQ_RUN="$TEST_TMP/run"
mkdir -p "$WQ_RUN"

assert_not_contains() { # 문자열 부분 문자열 설명
  case "$1" in *"$2"*) fail "$3 (found unexpected: $2)" ;; esac
}
# 픽스처에 든 원문 개인정보·비밀값. 결과물 어디에도 남으면 안 된다.
assert_no_raw() { # 문자열 설명
  local raw
  for raw in "Jane Doe" "010-1234-5678" "01098765432" "jane@example.com" "RAWTOKEN0001" "RAWKEY0002" "RAW0003" "RAWTOKEN0004" "RAW0005"; do
    assert_not_contains "$1" "$raw" "$2"
  done
}

# A1: 요청 JSON → curl 문자열. 인증 헤더는 변수 참조로, 본문은 --data로, 원문 토큰·비밀번호는 남기지 않는다.
WQ_OUT="$(python3 "$WQ" curl --request "$WQ_FIX/request.json" --token-var ADMIN_TOKEN --config "$WQ_FIX/config.json")" || fail "web-qa.py curl exits 0"
assert_contains "$WQ_OUT" "curl -s -X POST 'https://api.example.com/v1/members'" "curl carries method and URL"
assert_contains "$WQ_OUT" "-H 'Content-Type: application/json'" "curl carries the content type"
assert_contains "$WQ_OUT" "Authorization: Bearer \$ADMIN_TOKEN" "the bearer value becomes a variable reference"
assert_contains "$WQ_OUT" "--data '" "curl carries the body"
assert_contains "$WQ_OUT" '"role":"member"' "non-sensitive body fields stay"
assert_no_raw "$WQ_OUT" "curl string has no raw secret or personal data"
WQ_RC=0; python3 "$WQ" curl >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "curl without --request is a usage error"
pass "web-qa curl string from a request"

# A2: 응답 가림 — 휴대폰·이메일·설정 실명·민감 키(기본 + 설정)·Bearer 값. 가림 표시는 남고 다른 필드는 그대로다.
WQ_OUT="$(python3 "$WQ" redact --config "$WQ_FIX/config.json" --input "$WQ_FIX/response.json")" || fail "web-qa.py redact exits 0"
assert_no_raw "$WQ_OUT" "redacted response has no raw personal data or secrets"
assert_contains "$WQ_OUT" "010-****-5678" "phone number keeps a mask marker"
assert_contains "$WQ_OUT" "ja***@example.com" "email keeps a mask marker"
assert_contains "$WQ_OUT" "(가림)" "sensitive keys keep a mask marker"
assert_contains "$WQ_OUT" '"status": "ACTIVE"' "other fields stay"
assert_contains "$WQ_OUT" '"id": "00000000-0000-4000-8000-000000000001"' "ids stay"
WQ_OUT="$(printf 'plain text Jane Doe 010-1234-5678 token=abcdefRAW0005\n' | python3 "$WQ" redact --config "$WQ_FIX/config.json")"
assert_no_raw "$WQ_OUT" "non-JSON text from stdin is redacted too"
pass "web-qa redact masks phone, email, names and keys"

# A3: record 두 번 → curls.json 길이 2 배열. 항목마다 curl·상태·가린 응답·캡처 경로. rv는 rv.json에 같은 형식으로.
for WQ_I in 1 2; do
  python3 "$WQ" record --dir "$WQ_RUN" --name MEMBER_CREATE --title "회원 생성 $WQ_I" --request "$WQ_FIX/request.json" \
    --status 200 --response "$WQ_FIX/response.json" --media "$WQ_FIX/media/shot.png" --config "$WQ_FIX/config.json" >/dev/null \
    || fail "web-qa.py record exits 0"
done
assert_file "$WQ_RUN/curls.json"
assert_eq 2 "$(jq 'length' "$WQ_RUN/curls.json")" "two records make a two-item array"
assert_eq "MEMBER_CREATE|200|회원 생성 2" "$(jq -r '.[1] | "\(.name)|\(.status)|\(.title)"' "$WQ_RUN/curls.json")" "record keeps name, status and title"
assert_contains "$(jq -r '.[0].cmd' "$WQ_RUN/curls.json")" "curl -s -X POST" "record keeps the curl string"
assert_contains "$(jq -r '.[0].resp' "$WQ_RUN/curls.json")" "HTTP 200" "record keeps the status line in the response"
assert_contains "$(jq -r '.[0].media[0]' "$WQ_RUN/curls.json")" "shot.png" "record keeps the capture path"
assert_no_raw "$(<"$WQ_RUN/curls.json")" "curls.json has no raw personal data or secrets"
python3 "$WQ" rv --dir "$WQ_RUN" --id QA01 --status 재현 --note "Jane Doe 번호가 그대로 보여요." --date 2026-12-01 \
  --request "$WQ_FIX/request.json" --http-status 200 --response "$WQ_FIX/response.json" --media "$WQ_FIX/media/shot.png" \
  --config "$WQ_FIX/config.json" >/dev/null || fail "web-qa.py rv exits 0"
assert_file "$WQ_RUN/rv.json"
assert_eq "QA01|재현|2026-12-01|200" "$(jq -r '.[0] | "\(.id)|\(.status)|\(.at)|\(.http_status)"' "$WQ_RUN/rv.json")" "rv keeps id, status, date and HTTP status"
assert_contains "$(jq -r '.[0].cmd' "$WQ_RUN/rv.json")" "curl -s -X POST" "rv keeps the curl string"
assert_no_raw "$(<"$WQ_RUN/rv.json")" "rv.json has no raw personal data or secrets"
WQ_RC=0; python3 "$WQ" rv --dir "$WQ_RUN" --id QA01 --status 몰라 --note x >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "rv rejects an unknown status"
pass "web-qa record and rv append redacted evidence"

# A4: 이슈 초안 + 기록 → 단일 HTML 보드. 제목·심각도·curl·캡처가 들어가고 원문 개인정보는 없다. 잘못된 인자는 exit 2.
WQ_OUT="$(python3 "$WQ" board --dir "$WQ_RUN" --issues "$WQ_FIX/issues.json" --config "$WQ_FIX/config.json" --media-dir "$WQ_FIX/media")" \
  || fail "web-qa.py board exits 0"
assert_file "$WQ_RUN/out/index.html"
assert_file "$WQ_RUN/out/media/shot.png"
assert_file "$WQ_RUN/out/files.json"
assert_contains "$WQ_OUT" "issues 2" "board prints the issue count"
assert_contains "$WQ_OUT" "missing media: none" "board found every capture"
WQ_HTML="$(<"$WQ_RUN/out/index.html")"
assert_contains "$WQ_HTML" "<title>Acme 회원 가입 Jira 이슈</title>" "board title is filled"
assert_contains "$WQ_HTML" "[관리자] 회원 목록에 휴대폰 번호가 가려지지 않음" "board carries the issue title"
assert_contains "$WQ_HTML" '"sev":"P1"' "board carries the severity"
assert_contains "$WQ_HTML" '"id":"QA01"' "issue ids follow the array order"
assert_contains "$WQ_HTML" "curl -s -X POST" "board carries the curl"
assert_contains "$WQ_HTML" '"shot.png"' "board carries the capture path"
assert_contains "$WQ_HTML" '"status":"재현"' "board carries the re-verification"
assert_not_contains "$WQ_HTML" "__DATA__" "data placeholder is replaced"
assert_no_raw "$WQ_HTML" "board has no raw personal data or secrets"
WQ_RC=0; python3 "$WQ" board --dir "$WQ_RUN" >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "board without --issues is a usage error"
WQ_RC=0; python3 "$WQ" nope >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "unknown subcommand is a usage error"
pass "web-qa board builds a single HTML file"

# next-bundles: 원본 동작(경로 목록 routes.txt + JS 청크 내려받기)을 file:// 원본으로 네트워크 없이 확인한다.
WQ_NB="$TEST_TMP/bundles"
WQ_OUT="$(python3 "$WQ" next-bundles "file://$WQ_FIX/next" BUILD1 "$WQ_NB")" || fail "web-qa.py next-bundles exits 0"
assert_eq "$(printf '/\n/admin/hidden')" "$(<"$WQ_NB/routes.txt")" "next-bundles writes the route list"
assert_file "$WQ_NB/static_chunks_common-123.js"
assert_file "$WQ_NB/static_chunks_pages_admin_hidden-def.js"
assert_contains "$WQ_OUT" "routes 2 files 3" "next-bundles prints counts"
WQ_RC=0; python3 "$WQ" next-bundles "file://$WQ_FIX/next" >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "next-bundles without outdir is a usage error"
pass "web-qa next-bundles lists routes and chunks"

# A5: 스킬·스크립트에 특정 브라우저 실행 명령·고정 CDP 포트·주소가 없다. CDP 어댑터는 주소가 없으면 안내와 exit 2.
for WQ_PAT in 9222 "connectOverCDP('http://127.0.0.1" chrome.exe Start-Process "127.0.0.1:"; do
  if grep -rqF -- "$WQ_PAT" "$ROOT/skills/web-qa" "$WQ" "$WQ_CDP"; then fail "no fixed browser value: $WQ_PAT"; fi
done
if command -v node >/dev/null 2>&1; then
  node --check "$WQ_CDP" || fail "web-qa-cdp.js parses"
  WQ_RC=0; WQ_OUT="$(cd "$TEST_TMP" && env -u WEB_QA_CDP_URL node "$WQ_CDP" tabs 2>&1)" || WQ_RC=$?
  assert_eq 2 "$WQ_RC" "CDP adapter without an address exits 2"
  assert_contains "$WQ_OUT" "WEB_QA_CDP_URL" "CDP adapter explains where the address comes from"
fi
pass "web-qa has no fixed browser command or CDP port"

# A9: Claude·Codex 양쪽 노출 — frontmatter name, Codex 표시 정보, Codex 매니페스트의 skills 경로.
assert_file "$WQ_SKILL"
assert_contains "$(sed -n 1,4p "$WQ_SKILL")" "name: web-qa" "skill frontmatter names web-qa"
assert_file "$ROOT/skills/web-qa/agents/openai.yaml"
assert_contains "$(<"$ROOT/skills/web-qa/agents/openai.yaml")" "display_name:" "Codex display name"
assert_contains "$(<"$ROOT/skills/web-qa/agents/openai.yaml")" "default_prompt:" "Codex default prompt"
assert_eq "./skills/" "$(jq -r '.skills' "$ROOT/.codex-plugin/plugin.json")" "Codex manifest ships every skill folder"
for WQ_REF in issue-board.html qa.config.example.json issue-board.md probe-checklist.md; do
  assert_file "$ROOT/skills/web-qa/references/$WQ_REF"
done
assert_contains "$(<"$ROOT/skills/web-qa/references/issue-board.html")" "__DATA__" "board template has the data placeholder"
jq -e '.browser | has("cdp_url")' "$ROOT/skills/web-qa/references/qa.config.example.json" >/dev/null || fail "example config names browser.cdp_url"
pass "web-qa is exposed to Claude and Codex"

# A11: 스킬·스크립트·픽스처·테스트에 회사·개인 식별자가 없다(금지어 목록이 없으면 스크립트가 건너뛴다).
if ! bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/skills/web-qa" "$WQ" "$WQ_CDP" "$WQ_FIX" "$ROOT/tests/web-qa.sh" >/dev/null; then
  fail "web-qa files carry organization-specific values"
fi
pass "web-qa carries no organization identifiers"

# A6: 브라우저 선택과 대체 경로 — 사용자 브라우저 스킬 우선, 없으면 Playwright 헤드드 + 직접 로그인,
# 네트워크 기록·페이지 안 스크립트 실행을 못 받으면 정해진 문구로 알리고 토큰 변수 직접 호출로 대신한다. 원본 흐름 단계도 유지한다.
WQ_BODY="$(<"$WQ_SKILL")"
assert_contains "$WQ_BODY" "사용자 브라우저 스킬" "skill delegates the screen to the user's browser skill"
assert_contains "$WQ_BODY" "Playwright 헤드드" "skill falls back to headed Playwright"
assert_contains "$WQ_BODY" "로그인은 사용자가 직접" "the user logs in"
assert_contains "$WQ_BODY" "페이지 안 스크립트 실행" "api() needs in-page script execution"
assert_contains "$WQ_BODY" "네트워크 기록" "inspect needs network records"
assert_contains "$WQ_BODY" "네트워크 기록을 내주지 않아 화면이 부른 API를 수집하지 못했습니다. 토큰 변수로 직접 호출한 결과로 대신합니다." "fallback report sentence"
assert_contains "$WQ_BODY" "WEB_QA_CDP_URL" "CDP address comes from settings only"
for WQ_STEP in "구조 익히기" "체크리스트 기반 검증" "증거 붙은 이슈 초안 보드" "재검증과 개발 답변 검토" "Jira 등록"; do
  assert_contains "$WQ_BODY" "$WQ_STEP" "skill keeps the original flow: $WQ_STEP"
done
pass "web-qa skill picks the browser and states the fallback"

# A7: Jira 등록 — 명시 요청일 때만, 등록 대상이고 버그 아님이 아닌 이슈만, jira 카탈로그 스킬·Jira MCP 경로,
# 생성 전 개인 규칙 파일 Read, 도구가 없으면 초안 내용을 보여 준다.
assert_contains "$WQ_BODY" "\`jira\` 카탈로그 스킬" "Jira goes through the catalog skill"
assert_contains "$WQ_BODY" "Jira MCP" "or a connected Jira MCP"
assert_contains "$WQ_BODY" 'skills/jira.md' "the user's Jira rule file"
assert_contains "$WQ_BODY" "생성 전에 Read" "the rule file is read before creating"
assert_contains "$WQ_BODY" "명시적으로 요청할 때만" "no registration without an explicit request"
assert_contains "$WQ_BODY" "등록 대상" "only issues marked for registration"
assert_contains "$WQ_BODY" "버그 아님" "issues marked not-a-bug are skipped"
assert_contains "$WQ_BODY" "제목·필드·본문" "without a Jira tool the draft is shown"
pass "web-qa Jira registration rules"

# A8: 비밀번호는 세션 환경 변수로만, 보드는 Artifact로 게시.
assert_contains "$WQ_BODY" "비밀번호는 세션 환경 변수로만" "passwords only through session environment variables"
assert_contains "$WQ_BODY" "Artifact" "board is published as an Artifact"
pass "web-qa password and publishing rules"

# A10: README·docs/skills.md·보드 안내 카드에 노출된다(카드 coverage·run·since는 board-guide 영역이 검사).
assert_contains "$(<"$ROOT/README.md")" "| \`/web-qa\` |" "README lists web-qa"
assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/web-qa\` |" "docs/skills.md lists web-qa"
assert_eq "global" "$(jq -r '.groups[].items[] | select(.id=="skills/web-qa") | .run' "$ROOT/scripts/board/guide.json")" "guide card runs anywhere"
pass "web-qa is documented"

finish_tests
