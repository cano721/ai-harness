#!/usr/bin/env bash
# 회귀 테스트 — /qa 스킬(#726, #744): 브라우저와 무관한 증거 계층(scripts/qa.py)의 curl 문자열·가림·기록·보드 빌드·이미지 좌표 가림·API 지도,
# web 대상 선택 CDP 어댑터(scripts/qa-web-cdp.js)의 고정 브라우저값 부재, 스킬 본문의 대상 선택·조작 경로·대체 경로·Jira·보안 규칙,
# 대상별 체크리스트, /web-qa 별칭, 듀얼 노출·문서·식별자
# 실행: bash tests/run.sh qa
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-skill-rules.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-skill-rules.sh"

WQ="$ROOT/scripts/qa.py"
WQ_CDP="$ROOT/scripts/qa-web-cdp.js"
WQ_SKILL="$ROOT/skills/qa/SKILL.md"
WQ_FIX="$ROOT/tests/fixtures/qa"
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
WQ_OUT="$(python3 "$WQ" curl --request "$WQ_FIX/request.json" --token-var ADMIN_TOKEN --config "$WQ_FIX/config.json")" || fail "qa.py curl exits 0"
assert_contains "$WQ_OUT" "curl -s -X POST 'https://api.example.com/v1/members'" "curl carries method and URL"
assert_contains "$WQ_OUT" "-H 'Content-Type: application/json'" "curl carries the content type"
assert_contains "$WQ_OUT" "Authorization: Bearer \$ADMIN_TOKEN" "the bearer value becomes a variable reference"
assert_contains "$WQ_OUT" "--data '" "curl carries the body"
assert_contains "$WQ_OUT" '"role":"member"' "non-sensitive body fields stay"
assert_no_raw "$WQ_OUT" "curl string has no raw secret or personal data"
WQ_RC=0; python3 "$WQ" curl >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "curl without --request is a usage error"
pass "qa curl string from a request"

# A2: 응답 가림 — 휴대폰·이메일·설정 실명·민감 키(기본 + 설정)·Bearer 값. 가림 표시는 남고 다른 필드는 그대로다.
WQ_OUT="$(python3 "$WQ" redact --config "$WQ_FIX/config.json" --input "$WQ_FIX/response.json")" || fail "qa.py redact exits 0"
assert_no_raw "$WQ_OUT" "redacted response has no raw personal data or secrets"
assert_contains "$WQ_OUT" "010-****-5678" "phone number keeps a mask marker"
assert_contains "$WQ_OUT" "ja***@example.com" "email keeps a mask marker"
assert_contains "$WQ_OUT" "(가림)" "sensitive keys keep a mask marker"
assert_contains "$WQ_OUT" '"status": "ACTIVE"' "other fields stay"
assert_contains "$WQ_OUT" '"id": "00000000-0000-4000-8000-000000000001"' "ids stay"
WQ_OUT="$(printf 'plain text Jane Doe 010-1234-5678 token=abcdefRAW0005\n' | python3 "$WQ" redact --config "$WQ_FIX/config.json")"
assert_no_raw "$WQ_OUT" "non-JSON text from stdin is redacted too"
pass "qa redact masks phone, email, names and keys"

# A3: record 두 번 → curls.json 길이 2 배열. 항목마다 curl·상태·가린 응답·캡처 경로. rv는 rv.json에 같은 형식으로.
for WQ_I in 1 2; do
  python3 "$WQ" record --dir "$WQ_RUN" --name MEMBER_CREATE --title "회원 생성 $WQ_I" --request "$WQ_FIX/request.json" \
    --status 200 --response "$WQ_FIX/response.json" --media "$WQ_FIX/media/shot.png" --config "$WQ_FIX/config.json" >/dev/null \
    || fail "qa.py record exits 0"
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
  --config "$WQ_FIX/config.json" >/dev/null || fail "qa.py rv exits 0"
assert_file "$WQ_RUN/rv.json"
assert_eq "QA01|재현|2026-12-01|200" "$(jq -r '.[0] | "\(.id)|\(.status)|\(.at)|\(.http_status)"' "$WQ_RUN/rv.json")" "rv keeps id, status, date and HTTP status"
assert_contains "$(jq -r '.[0].cmd' "$WQ_RUN/rv.json")" "curl -s -X POST" "rv keeps the curl string"
assert_no_raw "$(<"$WQ_RUN/rv.json")" "rv.json has no raw personal data or secrets"
WQ_RC=0; python3 "$WQ" rv --dir "$WQ_RUN" --id QA01 --status 몰라 --note x >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "rv rejects an unknown status"
pass "qa record and rv append redacted evidence"

# A4: 이슈 초안 + 기록 → 단일 HTML 보드. 제목·심각도·curl·캡처가 들어가고 원문 개인정보는 없다. 잘못된 인자는 exit 2.
WQ_OUT="$(python3 "$WQ" board --dir "$WQ_RUN" --issues "$WQ_FIX/issues.json" --config "$WQ_FIX/config.json" --media-dir "$WQ_FIX/media")" \
  || fail "qa.py board exits 0"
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
pass "qa board builds a single HTML file"

# next-bundles: 원본 동작(경로 목록 routes.txt + JS 청크 내려받기)을 file:// 원본으로 네트워크 없이 확인한다.
WQ_NB="$TEST_TMP/bundles"
WQ_OUT="$(python3 "$WQ" next-bundles "file://$WQ_FIX/next" BUILD1 "$WQ_NB")" || fail "qa.py next-bundles exits 0"
assert_eq "$(printf '/\n/admin/hidden')" "$(<"$WQ_NB/routes.txt")" "next-bundles writes the route list"
assert_file "$WQ_NB/static_chunks_common-123.js"
assert_file "$WQ_NB/static_chunks_pages_admin_hidden-def.js"
assert_contains "$WQ_OUT" "routes 2 files 3" "next-bundles prints counts"
WQ_RC=0; python3 "$WQ" next-bundles "file://$WQ_FIX/next" >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "next-bundles without outdir is a usage error"
pass "qa next-bundles lists routes and chunks"

# A5: 스킬·스크립트에 특정 브라우저 실행 명령·고정 CDP 포트·주소가 없다. CDP 어댑터는 주소가 없으면 안내와 exit 2.
for WQ_PAT in 9222 "connectOverCDP('http://127.0.0.1" chrome.exe Start-Process "127.0.0.1:"; do
  if grep -rqF -- "$WQ_PAT" "$ROOT/skills/qa" "$ROOT/skills/web-qa" "$WQ" "$WQ_CDP"; then fail "no fixed browser value: $WQ_PAT"; fi
done
if command -v node >/dev/null 2>&1; then
  node --check "$WQ_CDP" || fail "qa-web-cdp.js parses"
  WQ_RC=0; WQ_OUT="$(cd "$TEST_TMP" && env -u WEB_QA_CDP_URL node "$WQ_CDP" tabs 2>&1)" || WQ_RC=$?
  assert_eq 2 "$WQ_RC" "CDP adapter without an address exits 2"
  assert_contains "$WQ_OUT" "WEB_QA_CDP_URL" "CDP adapter explains where the address comes from"
fi
pass "qa has no fixed browser command or CDP port"

# --until: 글자가 보이면 고정 대기를 채우지 않고, 진행 중인 API 응답은 마저 받고, 못 찾거나 먼저 보이던 글자는 WAIT: 로 알린다.
if command -v node >/dev/null 2>&1; then
  WQ_FAKE="$TEST_TMP/cdp-until/node_modules/playwright-core"; mkdir -p "$WQ_FAKE"
  cat > "$WQ_FAKE/index.js" <<'JS'
// 5초를 넘기면 99로 끝난다. --wait 60000을 그대로 기다리면 실패한다.
setTimeout(() => process.exit(99), 9000).unref();
const on = {}; const emit = (e, v) => (on[e] || []).forEach(f => f(v));
const later = ms => new Promise(r => setTimeout(r, ms));
const api = { resourceType: () => 'fetch', url: () => 'https://api.acme.example.com/v1/late', method: () => 'GET', postData: () => null };
const act = () => { emit('request', api); later(300).then(() => emit('response', { request: () => api, url: api.url, status: () => 200, text: async () => '{"late":true}' })); };
const loc = t => ({ first() { return this; }, isVisible: async () => t === '먼저 있던 글자', click: async () => act(),
  waitFor: async ({ timeout }) => { if (t === '새 글자') return later(50); await later(timeout); throw Object.assign(new Error('t'), { name: 'TimeoutError' }); } });
const pg = { url: () => 'https://acme.example.com/', on: (e, f) => { (on[e] = on[e] || []).push(f); }, goto: async () => act(), evaluate: async () => '화면 글자', getByText: loc, locator: loc };
exports.chromium = { connectOverCDP: async () => ({ contexts: () => [{ pages: () => [pg] }], close: async () => {} }) };
JS
  wq_cdp() { (cd "$TEST_TMP" && NODE_PATH="$TEST_TMP/cdp-until/node_modules" node "$WQ_CDP" "$@" --cdp-url fake --tab 0 2>&1); }
  # --until만 보는 시험은 감시를 끈다
  WQ_RC=0; WQ_OUT="$(wq_cdp goto --url https://acme.example.com/a --wait 60000 --watch 0 --until '새 글자')" || WQ_RC=$?
  assert_eq 0 "$WQ_RC" "--until ends before the fixed wait"
  assert_contains "$WQ_OUT" '{"late":true}' "--until still collects a response already in flight"
  case "$WQ_OUT" in *WAIT:*) fail "--until prints no WAIT line when the text appears" ;; esac
  WQ_OUT="$(wq_cdp click --target 버튼 --wait 400 --watch 0 --until '없는 글자')"
  assert_contains "$WQ_OUT" "WAIT: 400ms 안에" "--until reports a text that never appears"
  assert_contains "$WQ_OUT" "화면 글자" "--until still prints the screen after the cap"
  WQ_OUT="$(wq_cdp click --target 버튼 --wait 400 --watch 0 --until '먼저 있던 글자')"
  assert_contains "$WQ_OUT" "동작 전부터 보여서 400ms" "--until falls back to the fixed wait for a text shown before the click"
  WQ_OUT="$(wq_cdp click --target 버튼 --wait 400)"
  case "$WQ_OUT" in *WAIT:*) fail "no WAIT line without --until" ;; esac
  assert_contains "$WQ_OUT" '{"late":true}' "the fixed wait keeps collecting API calls"
fi
pass "qa CDP adapter --until ends early, caps the wait, and reports misses"

# 늦은 내용 루프: 결과를 먼저 내고, 뒤늦은 글자와 API를 LATE: 로 알리고, 같은 화면은 다음부터 더 기다린다. 동작은 다시 실행하지 않는다.
if command -v node >/dev/null 2>&1; then
  WQ_LATE="$TEST_TMP/cdp-late"; mkdir -p "$WQ_LATE/node_modules/playwright-core" "$WQ_LATE/work"
  cat > "$WQ_LATE/node_modules/playwright-core/index.js" <<'JS'
const fs = require('fs'); const S = process.env.FAKE_STATE;
setTimeout(() => process.exit(99), 15000).unref();
const on = {}; const emit = (e, v) => (on[e] || []).forEach(f => f(v)); const later = ms => new Promise(r => setTimeout(r, ms));
const state = () => { try { return JSON.parse(fs.readFileSync(S, 'utf8')); } catch (e) { return { at: 0, runs: 0 }; } };
const api = { resourceType: () => 'fetch', url: () => 'https://api.acme.example.com/v1/late', method: () => 'GET', postData: () => null };
const act = async () => { fs.writeFileSync(S, JSON.stringify({ at: Date.now(), runs: state().runs + 1 }));
  later(1500).then(() => { emit('request', api); return later(100); }).then(() => emit('response', { request: () => api, url: api.url, status: () => 200, text: async () => '{"late":true}' })); };
const age = () => Date.now() - state().at;
const loc = () => ({ first() { return this; }, isVisible: async () => false, click: act, waitFor: async () => later(50) });
const pg = { url: () => 'https://acme.example.com/a', on: (e, f) => { (on[e] = on[e] || []).push(f); }, goto: act, getByText: loc, locator: loc,
  evaluate: async () => `새 글자\n남은 시간 ${age()}초${age() > 1500 ? '\n늦은 안내' : ''}` };
exports.chromium = { connectOverCDP: async () => ({ contexts: () => [{ pages: () => [pg] }], close: async () => {} }) };
JS
  wq_late() { (cd "$WQ_LATE/work" && FAKE_STATE="$WQ_LATE/state.json" NODE_PATH="$WQ_LATE/node_modules" node "$WQ_CDP" "$@" --cdp-url fake --tab 0 2>&1); }
  WQ_T0="$(node -p 'Date.now()')"; WQ_OUT="$(wq_late click --target 저장 --until '새 글자')"; WQ_T1="$(node -p 'Date.now()')"
  [ "$((WQ_T1 - WQ_T0))" -lt 1500 ] || fail "--until hands the result back while the watcher keeps running ($((WQ_T1 - WQ_T0))ms)"
  case "$WQ_OUT" in *"늦은 안내"*|*LATE:*) fail "--until returns before the late text" ;; esac
  WQ_OUT="$(wq_late late)"
  assert_contains "$WQ_OUT" "늦은 안내" "late reports the text that appeared afterwards"
  assert_contains "$WQ_OUT" '{"late":true}' "late reports the API body that arrived afterwards"
  case "$WQ_OUT" in *"남은 시간"*) fail "a changing number is not late text" ;; esac
  WQ_OUT="$(wq_late click --target 저장 --until '새 글자')"
  assert_contains "$WQ_OUT" "지난번에 늦게 나온 내용이 있어" "the same screen waits longer the next time"
  assert_contains "$WQ_OUT" "늦은 안내" "the second run already includes the late text"
  assert_contains "$WQ_OUT" '{"late":true}' "the second run already includes the late API"
  assert_contains "$(wq_late late)" "LATE: 없음" "nothing is late after learning"
  if grep -rq '"late":true' "$WQ_LATE/work"; then fail "unmasked responses stay out of the work folder"; fi
  assert_eq 2 "$(jq -r .runs "$WQ_LATE/state.json")" "the loop never repeats the action itself"
fi
pass "qa CDP adapter reports late text and API, learns the wait, and never repeats the action"

# A9: Claude·Codex 양쪽 노출 — frontmatter name, Codex 표시 정보, Codex 매니페스트의 skills 경로.
assert_file "$WQ_SKILL"
assert_contains "$(sed -n 1,4p "$WQ_SKILL")" "name: qa" "skill frontmatter names qa"
assert_file "$ROOT/skills/qa/agents/openai.yaml"
assert_contains "$(<"$ROOT/skills/qa/agents/openai.yaml")" "display_name:" "Codex display name"
assert_contains "$(<"$ROOT/skills/qa/agents/openai.yaml")" "default_prompt:" "Codex default prompt"
assert_contains "$(<"$ROOT/skills/qa/agents/openai.yaml")" "\$qa " "Codex default prompt calls \$qa"
assert_eq "./skills/" "$(jq -r '.skills' "$ROOT/.codex-plugin/plugin.json")" "Codex manifest ships every skill folder"
for WQ_REF in issue-board.html qa.config.example.json issue-board.md probe-checklist.md; do
  assert_file "$ROOT/skills/qa/references/$WQ_REF"
done
assert_contains "$(<"$ROOT/skills/qa/references/issue-board.html")" "__DATA__" "board template has the data placeholder"
jq -e '.browser | has("cdp_url")' "$ROOT/skills/qa/references/qa.config.example.json" >/dev/null || fail "example config names browser.cdp_url"
pass "qa is exposed to Claude and Codex"

# A11: 스킬·스크립트·픽스처·테스트에 회사·개인 식별자가 없다(금지어 목록이 없으면 스크립트가 건너뛴다).
WQ_SCAN=("$ROOT/skills/qa" "$ROOT/skills/web-qa" "$WQ" "$WQ_CDP" "$WQ_FIX" "$ROOT/tests/qa.sh")
for WQ_F in "$ROOT"/changelog.d/744-*.md; do [ -e "$WQ_F" ] && WQ_SCAN+=("$WQ_F"); done
if ! bash "$ROOT/scripts/identifier-scan.sh" "${WQ_SCAN[@]}" >/dev/null; then
  fail "qa files carry organization-specific values"
fi
pass "qa carries no organization identifiers"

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
pass "qa skill picks the browser and states the fallback"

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
pass "qa Jira registration rules"

# A8: 비밀번호는 세션 환경 변수로만, 보드는 Artifact로 게시.
assert_contains "$WQ_BODY" "비밀번호는 세션 환경 변수로만" "passwords only through session environment variables"
assert_contains "$WQ_BODY" "예외는 암호화된 테스트 계정 금고" "the encrypted account vault is the only exception"
assert_contains "$WQ_BODY" "로그인이 필요하면 금고부터 본다" "qa looks for the account vault before asking for a login"
assert_contains "$WQ_BODY" 'scripts/test-accounts.py" list' "qa names the vault command"
assert_contains "$WQ_BODY" "Artifact" "board is published as an Artifact"
pass "qa password and publishing rules"

# A10: README·docs/skills.md·보드 안내 카드에 노출된다(카드 coverage·run·since는 board-guide 영역이 검사).
assert_contains "$(<"$ROOT/README.md")" "| \`/qa\` |" "README lists qa"
assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/qa\` |" "docs/skills.md lists qa"
assert_eq "global" "$(jq -r '.groups[].items[] | select(.id=="skills/qa") | .run' "$ROOT/scripts/board/guide.json")" "guide card runs anywhere"
pass "qa is documented"


# B1: 대상 선택 — web(기본)·mobile-native·api·desktop, 단서로 고르고 애매하면 묻는다. 한 QA에 여러 대상이 섞일 수 있다.
for WQ_T in "\`web\`" "\`mobile-native\`" "\`api\`" "\`desktop\`" "대상(target) 고르기"; do
  assert_contains "$WQ_BODY" "$WQ_T" "skill names target $WQ_T"
done
assert_contains "$WQ_BODY" "웹 URL은 \`web\`" "a web URL picks web"
assert_contains "$WQ_BODY" "앱 번들 ID나 패키지 이름은 \`mobile-native\`" "a bundle id or package picks mobile-native"
assert_contains "$WQ_BODY" "스펙이나 엔드포인트만 있으면 \`api\`" "only a spec or endpoints picks api"
assert_contains "$WQ_BODY" "애매하면 묻는다" "ambiguous targets are asked"
assert_contains "$WQ_BODY" "여러 대상이 섞일 수 있다" "one QA can mix targets"
pass "qa skill picks the target from clues"

# B2: api 대상은 브라우저·node 없이 구조 익히기(api-map) → 검증(record) → 보드까지 끝난다.
WQ_PY="$(command -v python3)"
WQ_NONODE="$TEST_TMP/nonode-bin"; mkdir -p "$WQ_NONODE"
ln -s "$WQ_PY" "$WQ_NONODE/python3"
PATH="$WQ_NONODE" "$WQ_PY" -c 'import shutil, sys; sys.exit(shutil.which("node") is not None)' || fail "PATH without node has no node"
WQ_API="$TEST_TMP/api"; WQ_AFIX="$WQ_FIX/api"; mkdir -p "$WQ_API"
WQ_OUT="$(PATH="$WQ_NONODE" "$WQ_PY" "$WQ" api-map --spec "$WQ_AFIX/openapi.json")" || fail "qa.py api-map exits 0 without node"
assert_contains "$WQ_OUT" "| METHOD | path | summary | 응답 코드 |" "api-map prints the table header"
assert_contains "$WQ_OUT" "| GET | /v1/members |" "api-map lists GET /v1/members"
assert_contains "$WQ_OUT" "| POST | /v1/members |" "api-map lists POST /v1/members"
assert_contains "$WQ_OUT" "| DELETE | /v1/members/{id} |" "api-map lists DELETE /v1/members/{id}"
assert_contains "$WQ_OUT" "201, 400" "api-map lists response codes"
WQ_OUT="$(PATH="$WQ_NONODE" "$WQ_PY" "$WQ" api-map --spec "$WQ_AFIX/swagger2.json")" || fail "qa.py api-map reads Swagger 2"
assert_contains "$WQ_OUT" "| GET | /v1/orgs |" "api-map lists Swagger 2 paths"
for WQ_I in 1 2; do
  PATH="$WQ_NONODE" "$WQ_PY" "$WQ" record --dir "$WQ_API" --name API_CREATE --title "회원 생성 API $WQ_I" --request "$WQ_AFIX/request.json" \
    --status 201 --response "$WQ_AFIX/response.json" --token-var ADMIN_TOKEN --config "$WQ_FIX/config.json" >/dev/null \
    || fail "qa.py record exits 0 without node"
done
WQ_OUT="$(PATH="$WQ_NONODE" "$WQ_PY" "$WQ" board --dir "$WQ_API" --issues "$WQ_AFIX/issues.json" --config "$WQ_FIX/config.json")" \
  || fail "qa.py board exits 0 without node"
assert_contains "$WQ_OUT" "missing media: none" "api board needs no capture"
assert_contains "$WQ_OUT" "empty curl refs: none" "api board finds the recorded curl"
assert_file "$WQ_API/out/index.html"
WQ_HTML="$(<"$WQ_API/out/index.html")"
assert_contains "$WQ_HTML" "[API] 이름 없이 회원 생성이 201로 성공함" "api board carries the issue title"
assert_contains "$WQ_HTML" "curl -s -X POST" "api board carries the curl"
assert_contains "$WQ_HTML" "\$ADMIN_TOKEN" "api board keeps the token variable"
assert_no_raw "$WQ_HTML" "api board has no raw personal data or secrets"
printf '{"openapi":"3.0.0","info":{"title":"x"}}\n' >"$TEST_TMP/nopaths.json"
WQ_RC=0; python3 "$WQ" api-map --spec "$TEST_TMP/nopaths.json" >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "api-map without paths is a usage error"
WQ_RC=0; python3 "$WQ" api-map --spec "$TEST_TMP/missing.json" >/dev/null 2>&1 || WQ_RC=$?
assert_eq 2 "$WQ_RC" "api-map with a missing file is a usage error"
pass "qa api target runs from spec to board without a browser or node"

# B3: mobile-native·desktop은 조작 도구가 없으면 고정 문구로 알리고 사용자 캡처로 대신한다. 못 한 항목은 untested {text, tab}로 보드에 남는다.
assert_contains "$WQ_BODY" "조작 도구가 없어 앱 화면을 직접 조작하지 못했습니다. 사용자가 조작하고 넘겨 준 캡처로 대신합니다." "mobile-native fallback sentence"
assert_contains "$WQ_BODY" "GUI 조작 도구가 없어 데스크톱 앱 화면을 직접 조작하지 못했습니다. 사용자가 조작하고 넘겨 준 캡처로 대신합니다." "desktop fallback sentence"
assert_contains "$WQ_BODY" "\`untested\`에 \`{text, tab}\`" "skipped items go to untested with text and tab"
WQ_NAT="$TEST_TMP/native"; mkdir -p "$WQ_NAT"
jq '.meta.tabs += [{"key":"app","label":"앱"}] | .untested = [{"text":"실기기 푸시 수신: 사용자 캡처로 대신","tab":"app"}, "OS 업데이트 후 상태"] | .issues |= map(del(.media, .curl))' \
  "$WQ_FIX/issues.json" >"$WQ_NAT/issues.json"
python3 "$WQ" board --dir "$WQ_NAT" --issues "$WQ_NAT/issues.json" --config "$WQ_FIX/config.json" >/dev/null || fail "qa.py board with object untested"
WQ_HTML="$(<"$WQ_NAT/out/index.html")"
assert_contains "$WQ_HTML" '{"text":"실기기 푸시 수신: 사용자 캡처로 대신","tab":"app"}' "object untested keeps text and tab"
assert_contains "$WQ_HTML" '{"text":"OS 업데이트 후 상태"}' "string untested becomes text"
assert_contains "$WQ_HTML" "확인하지 못한 것" "board shows the untested heading"
pass "qa native and desktop fall back to user captures"

# B4: 이미지 좌표 가림 — 8비트 RGB·RGBA PNG(필터가 섞인 행)를 표준 라이브러리로 풀어 상자 안만 칠하고 다시 묶는다.
cat >"$TEST_TMP/png.py" <<'PY'
import struct, sys, zlib, json
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
def paeth(a, b, c):
    p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if pa <= pb and pa <= pc else (b if pb <= pc else c)
def write(path, w, h, ct, depth=8, rows=None):
    bpp = {2: 3, 6: 4, 3: 1}[ct] * (2 if depth == 16 else 1)
    rows = rows or [bytes((x * 31 + y * 17 + k * 7) % 256 for x in range(w) for k in range(bpp)) for y in range(h)]
    raw, prev = b"", bytes(w * bpp)
    for y, r in enumerate(rows):
        f = y % 5; out = bytearray()
        for i, v in enumerate(r):
            a = r[i - bpp] if i >= bpp else 0; b = prev[i]; c = prev[i - bpp] if i >= bpp else 0
            out.append((v - (0, a, b, (a + b) // 2, paeth(a, b, c))[f]) % 256)
        raw += bytes([f]) + bytes(out); prev = r
    extra = chunk(b"PLTE", bytes(range(9))) if ct == 3 else b""
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, ct, 0, 0, 0)) + extra
    open(path, "wb").write(data + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    return rows
def read(path):
    d = open(path, "rb").read(); assert d[:8] == b"\x89PNG\r\n\x1a\n"
    pos, idat = 8, b""
    while pos < len(d):
        n, = struct.unpack(">I", d[pos:pos + 4]); t = d[pos + 4:pos + 8]; body = d[pos + 8:pos + 8 + n]
        assert zlib.crc32(t + body) & 0xffffffff == struct.unpack(">I", d[pos + 8 + n:pos + 12 + n])[0]
        if t == b"IHDR": w, h, depth, ct = struct.unpack(">IIBB", body[:10])
        if t == b"IDAT": idat += body
        pos += 12 + n
    bpp = {2: 3, 6: 4}[ct]; raw = zlib.decompress(idat); rows, prev, st = [], bytes(w * bpp), w * bpp
    for y in range(h):
        f = raw[y * (st + 1)]; r = bytearray(raw[y * (st + 1) + 1:(y + 1) * (st + 1)])
        for i in range(st):
            a = r[i - bpp] if i >= bpp else 0; b = prev[i]; c = prev[i - bpp] if i >= bpp else 0
            r[i] = (r[i] + (0, a, b, (a + b) // 2, paeth(a, b, c))[f]) % 256
        rows.append(bytes(r)); prev = bytes(r)
    return w, h, ct, rows
cmd = sys.argv[1]
if cmd == "gen":
    ct = int(sys.argv[3]); depth = int(sys.argv[4]) if len(sys.argv) > 4 else 8
    write(sys.argv[2], 8, 6, ct, depth)
elif cmd == "check":
    _, _, ct, orig = read(sys.argv[2]); w, h, ct2, got = read(sys.argv[3])
    x0, y0, bw, bh = map(int, sys.argv[4].split(",")); color = bytes.fromhex(sys.argv[5])
    bpp = {2: 3, 6: 4}[ct]; fill = color + (b"\xff" if ct == 6 else b"")
    assert (w, h, ct2) == (8, 6, ct), "size or color type changed"
    for y in range(h):
        for x in range(w):
            px, op = got[y][x * bpp:(x + 1) * bpp], orig[y][x * bpp:(x + 1) * bpp]
            inside = x0 <= x < x0 + bw and y0 <= y < y0 + bh
            assert px == (fill if inside else op), (x, y, px, op)
    print("ok")
elif cmd == "px":
    w, h, ct, rows = read(sys.argv[2]); bpp = {2: 3, 6: 4}[ct]
    print("|".join(rows[int(y)][int(x) * bpp:(int(x) + 1) * bpp].hex() for x, y in (a.split(",") for a in sys.argv[3:])))
PY
for WQ_CT in 2 6; do
  python3 "$TEST_TMP/png.py" gen "$TEST_TMP/in$WQ_CT.png" "$WQ_CT"
  WQ_OUT="$(python3 "$WQ" mask-image --input "$TEST_TMP/in$WQ_CT.png" --output "$TEST_TMP/out$WQ_CT.png" --box 2,1,3,2)" \
    || fail "qa.py mask-image exits 0 for color type $WQ_CT"
  assert_eq "masked 1 box(es): $TEST_TMP/out$WQ_CT.png" "$WQ_OUT" "mask-image reports the box count"
  assert_eq ok "$(python3 "$TEST_TMP/png.py" check "$TEST_TMP/in$WQ_CT.png" "$TEST_TMP/out$WQ_CT.png" 2,1,3,2 000000 2>&1)" \
    "only the box is black and the rest is unchanged (color type $WQ_CT)"
done
python3 "$WQ" mask-image --input "$TEST_TMP/in6.png" --output "$TEST_TMP/red6.png" --box 0,0,1,1 --box 2,1,3,2 --color ff0000 >/dev/null \
  || fail "qa.py mask-image takes a color and several boxes"
assert_eq "ff0000ff|ff0000ff|ff0000ff" "$(python3 "$TEST_TMP/png.py" px "$TEST_TMP/red6.png" 0,0 2,1 4,2)" "boxes use the given color"
assert_eq "$(python3 "$TEST_TMP/png.py" px "$TEST_TMP/in6.png" 1,0 5,1)" "$(python3 "$TEST_TMP/png.py" px "$TEST_TMP/red6.png" 1,0 5,1)" "pixels between boxes stay"
printf 'not a png\n' >"$TEST_TMP/bad.png"
python3 "$TEST_TMP/png.py" gen "$TEST_TMP/in16.png" 2 16
python3 "$TEST_TMP/png.py" gen "$TEST_TMP/pal.png" 3
for WQ_CASE in "in2.png --box 7,5,4,4" "in2.png --box 1,1,0,2" "in2.png --box a,b" "bad.png --box 0,0,1,1" "in16.png --box 0,0,1,1" "pal.png --box 0,0,1,1" "in2.png"; do
  WQ_RC=0
  # shellcheck disable=SC2086  # 경우 문자열을 파일과 인자로 나눈다
  set -- $WQ_CASE
  WQ_IN="$1"; shift
  python3 "$WQ" mask-image --input "$TEST_TMP/$WQ_IN" --output "$TEST_TMP/x.png" "$@" >/dev/null 2>&1 || WQ_RC=$?
  assert_eq 2 "$WQ_RC" "mask-image rejects: $WQ_CASE"
done
assert_contains "$WQ_BODY" "원본이 전체 값이었다" "skill notes that the original was the full value"
assert_contains "$WQ_BODY" "qa.py\" mask-image" "skill names mask-image"
pass "qa mask-image paints only the boxes on PNG captures"

# B5: 체크리스트 — 공통 축 다음에 대상별 절. 네이티브·API 절의 필수 항목, 웹 전용 도구(next-bundles·Next.js)는 ## web 절에만.
WQ_CHK="$ROOT/skills/qa/references/probe-checklist.md"
WQ_BODY_CHK="$(<"$WQ_CHK")"
for WQ_T in "## web" "## mobile-native" "## api" "## desktop"; do
  assert_contains "$WQ_BODY_CHK" "
$WQ_T
" "checklist has the $WQ_T section"
done
# 입력 중 끊김(#1334): 사용성 축에서 바깥 클릭·Esc·뒤로 가기·새로 고침 뒤 입력값이 남는지 본다.
WQ_UX="$(awk '/^## 7\. /{f=1;next} /^## /{f=0} f' "$WQ_CHK")"
for WQ_T in "바깥(딤) 클릭" "새로 고침" "경고 없이 입력이 사라지면"; do
  assert_contains "$WQ_UX" "$WQ_T" "usability section checks input loss on interruption: $WQ_T"
done
WQ_SEC() { awk -v h="$1" '/^## /{on = ($0 == h)} on' "$WQ_CHK"; }
WQ_NATIVE="$(WQ_SEC "## mobile-native")"
for WQ_T in 권한 거부 "백그라운드 복귀" 딥링크 푸시 오프라인 "OS 버전" "기기 크기" "접근성 글자 크기"; do
  assert_contains "$WQ_NATIVE" "$WQ_T" "mobile-native section covers $WQ_T"
done
WQ_APIS="$(WQ_SEC "## api")"
for WQ_T in "인증 경계" "페이지네이션 끝" 멱등성 "동시 요청" 스키마 "오류 코드"; do
  assert_contains "$WQ_APIS" "$WQ_T" "api section covers $WQ_T"
done
WQ_DESK="$(WQ_SEC "## desktop")"
for WQ_T in "창 크기" "다중 창" "OS 권한" 오프라인 "업데이트 후 상태"; do
  assert_contains "$WQ_DESK" "$WQ_T" "desktop section covers $WQ_T"
done
assert_contains "$(WQ_SEC "## web")" "next-bundles" "web section keeps next-bundles"
WQ_STRAY="$(awk '/^## /{sec = $0} /next-bundles|Next\.js/ && sec != "## web" {print NR ": " $0}' "$WQ_CHK")"
assert_eq "" "$WQ_STRAY" "next-bundles and Next.js appear only in the web section"
pass "qa checklist has per-target sections"

# B6: /web-qa 별칭 — 이름은 web-qa로 남고 /qa(web)로 안내하며 v0.115.0 제거 계획을 적는다. 옛 스크립트·테스트는 없다.
WQ_ALIAS="$ROOT/skills/web-qa/SKILL.md"
assert_file "$WQ_ALIAS"
assert_contains "$(sed -n 1,4p "$WQ_ALIAS")" "name: web-qa" "alias keeps the web-qa name"
WQ_ALIAS_BODY="$(<"$WQ_ALIAS")"
assert_contains "$WQ_ALIAS_BODY" "/qa" "alias points to /qa"
assert_contains "$WQ_ALIAS_BODY" "\`web\`" "alias names the web target"
assert_contains "$WQ_ALIAS_BODY" "v0.115.0" "alias names the removal version"
[ "$(wc -l <"$WQ_ALIAS" | tr -d ' ')" -le 20 ] || fail "alias skill stays short (<= 20 lines)"
assert_file "$ROOT/skills/web-qa/agents/openai.yaml"
assert_contains "$(<"$ROOT/skills/web-qa/agents/openai.yaml")" "\$qa" "Codex alias points to \$qa"
[ ! -e "$ROOT/skills/web-qa/references" ] || fail "alias has no references folder"
for WQ_OLD in scripts/web-qa.py scripts/web-qa-cdp.js tests/web-qa.sh tests/fixtures/web-qa; do
  [ ! -e "$ROOT/$WQ_OLD" ] || fail "old path is gone: $WQ_OLD"
done
# 릴리스 준비가 조각을 CHANGELOG.md로 합치고 지우므로 조각 또는 CHANGELOG.md에서 찾는다(#697).
WQ_CL_TEXT="$(cat "$ROOT"/changelog.d/744-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null || true)"
for WQ_T in "### 새 기능" "### 동작 변경" "### 업데이트 후 해야 할 일" "/web-qa" "/qa" "v0.115.0" "#744" "WEB_QA_CDP_URL" "mask-image" "api-map"; do
  assert_contains "$WQ_CL_TEXT" "$WQ_T" "changelog entry mentions $WQ_T"
done
pass "qa keeps a thin /web-qa alias with a removal plan"

# B7: 특정 시뮬레이터·에뮬레이터·브라우저 실행 명령이나 고정 주소를 기본값으로 두지 않는다.
for WQ_PAT in "simctl boot" "emulator -avd" "adb connect" "localhost:" 9222 "connectOverCDP('http://127.0.0.1" chrome.exe Start-Process "127.0.0.1:"; do
  if grep -rqF -- "$WQ_PAT" "$ROOT/skills/qa" "$ROOT/skills/web-qa" "$WQ" "$WQ_CDP"; then fail "no fixed launch value: $WQ_PAT"; fi
done
for WQ_T in "xcrun simctl" adb Maestro Appium; do
  assert_contains "$WQ_BODY" "$WQ_T" "skill names $WQ_T as an example tool"
done
pass "qa has no fixed simulator, emulator or browser launch values"

# 페르소나 점검·qa-board 인계(#767): 4절 보드 뒤 "페르소나로도 볼까요?(기본 아니오)"로 /persona-ux-check를 잇고,
# 이슈 초안 보드는 /qa-board로 넘긴다.
WQ_S4="$(awk '/^## 4\./{f=1;next} /^## /{f=0} f' "$ROOT/skills/qa/SKILL.md")"
assert_contains "$WQ_S4" "페르소나로도 볼까요?(기본 아니오)" "qa asks about a persona pass after the board"
assert_contains "$WQ_S4" "/persona-ux-check" "qa hands the persona pass to persona-ux-check"
assert_contains "$WQ_S4" "/qa-board" "qa hands the issue draft board to qa-board"
pass "qa offers persona-ux-check (default no) and hands the board to qa-board (#767)"

# 저장소 규칙(#1224): /qa는 지금 검증하는 저장소의 규칙 문서를 읽는다.
assert_skill_rules qa ko
assert_contains "$(skill_rules_section qa)" "현재 저장소" "qa reads the current repository's rules"
assert_contains "$(skill_rules_section qa)" "사용자 확인 뒤" "qa runs repository scripts only after confirmation"
pass "qa reads the current repository's rule document with a fixed priority and limits (#1224)"

# 평소 말 트리거(#1283): "버그 있는지 확인해줘"류 표현으로도 qa가 불리게 description 예시에 넣는다. 제외 문장은 유지한다.
WQ_DESCRIPTION="$(awk '/^description:/{print; exit}' "$ROOT/skills/qa/SKILL.md")"
assert_contains "$WQ_DESCRIPTION" "버그 있는지 확인해줘" "qa description matches everyday bug-check requests"
assert_contains "$WQ_DESCRIPTION" "이 버튼 안 눌리는지 봐줘" "qa description matches everyday button-check requests"
assert_contains "$WQ_DESCRIPTION" "Not for writing unit tests or reviewing code." "qa description keeps its exclusion"
pass "qa description carries everyday bug-check phrases and keeps its exclusion (#1283)"

# Q1·Q2(#1317): board --issue-key·--run은 이슈 키 ↔ 작업 폴더 인덱스(qa/index.json)를 남기고 같은 (키, 런, 폴더)는 갈아끼운다.
# 키는 Jira 대문자·GitHub 소문자 owner/repo#N으로 맞추고, 인자가 없으면 인덱스를 만들지 않는다.
QI_DATA="$TEST_TMP/qa-index-data"
QI_WORK="$TEST_TMP/qa-index-work"
mkdir -p "$QI_WORK"
printf '{"issues":[{"title":"t","sev":"P2"}]}\n' >"$QI_WORK/issues.json"
HARNESS_METRICS_DIR="$QI_DATA" python3 "$WQ" board --dir "$QI_WORK" --issues "$QI_WORK/issues.json" >/dev/null || fail "board without index args exits 0"
assert_not_file "$QI_DATA/qa/index.json"
HARNESS_METRICS_DIR="$QI_DATA" python3 "$WQ" board --dir "$QI_WORK" --issues "$QI_WORK/issues.json" --issue-key acme-12 --run r1 >/dev/null || fail "board --issue-key exits 0"
HARNESS_METRICS_DIR="$QI_DATA" python3 "$WQ" board --dir "$QI_WORK" --issues "$QI_WORK/issues.json" --issue-key ACME-12 --run r1 >/dev/null || fail "board again exits 0"
assert_eq "1" "$(jq '.entries | length' "$QI_DATA/qa/index.json")" "the same key, run and folder is replaced"
assert_eq "ACME-12:r1" "$(jq -r '.entries[0] | "\(.key):\(.run)"' "$QI_DATA/qa/index.json")" "the entry has the upper-case key and the run"
QI_ABS="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$QI_WORK")"
assert_eq "$QI_ABS|$QI_ABS/out/index.html|$QI_ABS/issues.json" "$(jq -r '.entries[0] | "\(.dir)|\(.board)|\(.issues)"' "$QI_DATA/qa/index.json")" "the entry has absolute paths"
[[ -n "$(jq -r '.entries[0].at // ""' "$QI_DATA/qa/index.json")" ]] || fail "the entry has a time"
HARNESS_METRICS_DIR="$QI_DATA" python3 "$WQ" board --dir "$QI_WORK" --issues "$QI_WORK/issues.json" --issue-key https://github.com/Acme/Web/issues/5 >/dev/null || fail "board with a GitHub URL key exits 0"
assert_eq "acme/web#5" "$(jq -r '.entries[1].key' "$QI_DATA/qa/index.json")" "a GitHub issue URL becomes owner/repo#N"
QI_RC=0
HARNESS_METRICS_DIR="$QI_DATA" python3 "$WQ" board --dir "$QI_WORK" --issues "$QI_WORK/issues.json" --issue-key "not a key" >/dev/null 2>&1 || QI_RC=$?
assert_eq "2" "$QI_RC" "an unreadable issue key is a usage error"
pass "board --issue-key and --run keep the issue key to work folder index (#1317)"

finish_tests
