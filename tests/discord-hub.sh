#!/usr/bin/env bash
# 회귀 테스트 — 선택 설치 스킬 discord-hub(catalog/discord-hub): 라우팅·권한·본문·상태 글·설정 검증(순수 함수),
# 설정 파일 권한, 토큰·webhook 저장, 설치 명령(init·invite·guilds·channels·show·apply), say.py, 저장소 규칙·문서 (#782)
# 실제 Discord·키체인·클립보드를 쓰지 않는다: tests/lib-discord-hub.sh가 모든 이음매를 $TEST_TMP의 가짜로 돌린다.
# 리스너·점검·상주 실행 등록은 tests/discord-hub-listener.sh가 본다.
# 실행: bash tests/run.sh discord-hub
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-discord-hub.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-discord-hub.sh"

DH_SRC="$ROOT/catalog/discord-hub"

# A1–A13: 어느 글이 누구를 깨우는지, 본문·상태 글 형식, 설정 거부 목록, 글 올리기 경로. 참고 구현의 경우를 가상 이름으로 옮겼다.
DH_UNIT="$(python3 -I -B "$ROOT/tests/fixtures/discord-hub/test_hublib.py" "$DH_SCRIPTS" 2>&1)" || fail "hublib unit cases fail: $DH_UNIT"
assert_contains "$DH_UNIT" "OK" "hublib unit cases pass"
pass "discord-hub routing, permissions, webhook body, status text, chunking, config validation and posting (A1-A13)"

# C1: 설정 파일에 webhook 주소가 있으므로 그룹·기타 권한이 있으면 어느 명령도 읽지 않는다.
dh_fake_start
dh_rules
dh_config
chmod 644 "$DH_CONFIG"
DH_BEFORE="$(shasum -a 256 "$DH_CONFIG" 2>/dev/null || sha256sum "$DH_CONFIG")"
printf 'https://example.invalid/hook/%s' "$DH_HOOK_MARK" >"$DH_BIN/clip.txt"
for cmd in "hub.py check" "hub.py check --json" "hub.py run" "say.py --channel work --as dana-bot 글" "set_webhook.py dana-bot" \
  "install.py show" "install.py apply" "install.py start"; do
  # shellcheck disable=SC2086  # 명령과 인자를 낱말로 나눈다
  dh_run dh_py $cmd </dev/null
  [[ "$DH_RUN_RC" != 0 ]] || fail "$cmd reads a config others can read"
  assert_contains "$DH_RUN_OUT" "chmod 600" "$cmd says how to fix the config permissions"
done
assert_eq "$DH_BEFORE" "$(shasum -a 256 "$DH_CONFIG" 2>/dev/null || sha256sum "$DH_CONFIG")" "a config others can read is left untouched"
assert_eq "0" "$(dh_http 'length')" "no command calls Discord before the config is private"
pass "discord-hub commands refuse a config file others can read (C1)"

# C6: 설치 명령 — 데이터 폴더·예시 설정, 초대 링크, 서버·채널 목록, webhook을 가린 설정 보기, webhook을 지키는 설정 저장.
rm -rf "$DH_T/data/discord-hub"
dh_run dh_py install.py init
assert_eq "0" "$DH_RUN_RC" "init succeeds"
filemode() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
assert_eq "700 600" "$(filemode "$DH_T/data/discord-hub") $(filemode "$DH_CONFIG")" "init makes the folder 700 and the config 600"
cmp -s "$DH_SRC/config.example.json" "$DH_CONFIG" || fail "init copies the example config"
dh_config
chmod 644 "$DH_CONFIG"
DH_KEEP="$(<"$DH_CONFIG")"
dh_run dh_py install.py init
assert_eq "600 $DH_KEEP" "$(filemode "$DH_CONFIG") $(<"$DH_CONFIG")" "init keeps an existing config and makes it private"
dh_run dh_py install.py invite 123456
assert_eq "https://discord.com/oauth2/authorize?client_id=123456&scope=bot&permissions=309774584912" "$DH_RUN_OUT" "invite prints the bot invite link"
dh_run dh_py install.py invite my-app
assert_eq "2" "$DH_RUN_RC" "invite refuses an app id that is not a number"
dh_rules '{"GET /users/@me/guilds": {body: [{id: "900", name: "acme"}, {id: "950", name: "acme-two"}]},
  "GET /guilds/900/channels": {body: [{id: "10", name: "hub", type: 0}, {id: "11", name: "voice", type: 2}, {id: "20", name: "work", type: 0}]}}'
dh_run dh_py install.py guilds
assert_eq "$(printf '900\tacme\n950\tacme-two')" "$DH_RUN_OUT" "guilds lists the servers the bot is in"
dh_run dh_py install.py channels 900
assert_eq "$(printf '10\thub\n20\twork')" "$DH_RUN_OUT" "channels lists text channels only"
dh_run dh_py install.py show
assert_eq "true true" "$(jq -r '"\(.agents["dana-bot"].webhook) \(.agents["dana-bot"].bot == "bot")"' <<<"$DH_RUN_OUT")" "show replaces a webhook address with whether it is set"
dh_config '.agents["dana-bot"].webhook = ""'
assert_eq "false" "$(dh_py install.py show | jq -r '.agents["dana-bot"].webhook')" "show says false for an agent without a webhook"
dh_config
DH_NEW='{"owner_id":"100","guild_ids":["900"],"agents":{"dana-bot":{"bot":"bot","allow":"members"},"dana-newbot":{"bot":"newbot"}},"channels":{"10":{"name":"hub","agent":"dana-newbot"}}}'
dh_run dh_py install.py apply <<<"$DH_NEW"
assert_eq "0" "$DH_RUN_RC" "apply saves a valid config ($DH_RUN_OUT)"
assert_eq "$DH_API/hook/bot-$DH_HOOK_MARK members [] 600" "$(jq -r '"\(.agents["dana-bot"].webhook) \(.agents["dana-bot"].allow) [\(.agents["dana-newbot"].webhook)]"' "$DH_CONFIG") $(filemode "$DH_CONFIG")" \
  "apply keeps the webhook of an agent with the same name and leaves a new agent without one"
DH_KEEP="$(<"$DH_CONFIG")"
dh_run dh_py install.py apply <<<'{"owner_id":"me","guild_ids":["900"],"agents":{"dana-bot":{"bot":"bot"}},"channels":{"10":{}}}'
assert_eq "1 $DH_KEEP" "$DH_RUN_RC $(<"$DH_CONFIG")" "apply leaves the file alone when the config is invalid"
dh_run dh_py install.py apply <<<'{"owner_id":"100","guild_ids":["900"],"agents":{"dana-bot":{"bot":"bot","webhook":"https://example.invalid/x"}},"channels":{"10":{}}}'
assert_eq "1 $DH_KEEP" "$DH_RUN_RC $(<"$DH_CONFIG")" "apply refuses input that carries a webhook"
dh_run dh_py install.py nothing
assert_eq "2" "$DH_RUN_RC" "an unknown install command is a usage error"
pass "discord-hub install.py init, invite, guilds, channels, show and apply (C6)"

# C4: 봇 토큰 — macOS는 키체인(security -i에 stdin으로, argv에 토큰 없음), 그 외 OS는 secrets.env(600). 클립보드는 비운다.
DH_NEWTOK="NEWTOKEN-MARKER-abcdefgh.ij.kl"
printf '%s\n' "$DH_NEWTOK" >"$DH_BIN/clip.txt"
dh_run env HM_DISCORD_HUB_PLATFORM=darwin python3 -I -B "$DH_SCRIPTS/install.py" token
assert_eq "0" "$DH_RUN_RC" "token saves to the keychain on macOS ($DH_RUN_OUT)"
assert_eq "$DH_NEWTOK" "$(<"$DH_BIN/keychain.txt")" "the fake keychain holds the token"
assert_contains "$(<"$DH_BIN/security-stdin.log")" "-s ai-harness-discord-hub -a bot-token" "the keychain item uses the hub's own service and account"
if grep -q "MARKER" "$DH_BIN/security-argv.log"; then fail "the token is on the security argv"; fi
assert_not_file "$DH_T/data/secrets.env"
assert_eq "" "$(<"$DH_BIN/clip.txt")" "token clears the clipboard"
assert_eq "$DH_NEWTOK" "$(env -u DISCORD_HUB_TOKEN HM_DISCORD_HUB_PLATFORM=darwin python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import hublib; print(hublib.token())' "$DH_SCRIPTS")" "hublib.token reads the keychain on macOS"
printf "export OTHER='keep'\n" >"$DH_T/data/secrets.env"
dh_run dh_py install.py token --stdin <<<"$DH_NEWTOK"
assert_eq "0 600" "$DH_RUN_RC $(filemode "$DH_T/data/secrets.env")" "token saves to secrets.env on other systems ($DH_RUN_OUT)"
assert_eq "export OTHER='keep'|export DISCORD_HUB_TOKEN='$DH_NEWTOK'" "$(paste -sd'|' "$DH_T/data/secrets.env")" "secrets.env keeps other keys and uses the setup.sh format"
assert_eq "$DH_NEWTOK" "$(env -u DISCORD_HUB_TOKEN python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import hublib; print(hublib.token())' "$DH_SCRIPTS")" "hublib.token reads secrets.env on other systems"
assert_eq "$DH_TOKEN" "$(python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import hublib; print(hublib.token())' "$DH_SCRIPTS")" "the DISCORD_HUB_TOKEN environment variable wins"
dh_run dh_py install.py token --stdin <<<"not a token"
assert_eq "1" "$DH_RUN_RC" "token refuses a value that does not look like a token"
if grep -q "MARKER" "$DH_OUT"; then fail "a command printed a token or a webhook address"; fi
rm -f "$DH_T/data/secrets.env" "$DH_BIN/keychain.txt"
pass "discord-hub install.py token: keychain on macOS, secrets.env elsewhere, never on argv or in output (C4)"

# C5: webhook 주소는 클립보드에서 읽어 설정에만 넣는다 — 출력에는 길이만.
dh_config '.agents["dana-bot"].webhook = ""'
DH_URL="https://example.invalid/hook/$DH_HOOK_MARK"
printf '%s\n' "$DH_URL" >"$DH_BIN/clip.txt"
dh_run dh_py set_webhook.py dana-bot
assert_eq "0 @dana-bot webhook 저장 (주소 길이 ${#DH_URL})" "$DH_RUN_RC $DH_RUN_OUT" "set_webhook saves the address and prints only its length"
assert_eq "$DH_URL 600 " "$(jq -r '.agents["dana-bot"].webhook' "$DH_CONFIG") $(filemode "$DH_CONFIG") $(<"$DH_BIN/clip.txt")" "the address is in the private config and the clipboard is cleared"
printf 'http://127.0.0.1:9/hook/%s' "$DH_HOOK_MARK" >"$DH_BIN/clip.txt"
dh_run dh_py set_webhook.py @Dana-WorkBot
assert_eq "0 http://127.0.0.1:9/hook/$DH_HOOK_MARK" "$DH_RUN_RC $(jq -r '.agents["dana-workbot"].webhook' "$DH_CONFIG")" "set_webhook finds the agent with an @ and another letter case"
DH_KEEP="$(<"$DH_CONFIG")"
for clip in "http://evil.example/hook" "https://example.invalid/a b" ""; do
  printf '%s' "$clip" >"$DH_BIN/clip.txt"
  dh_run dh_py set_webhook.py dana-bot
  assert_eq "1 $DH_KEEP" "$DH_RUN_RC $(<"$DH_CONFIG")" "set_webhook refuses the clipboard value '$clip' and leaves the file alone"
done
printf '%s' "$DH_URL" >"$DH_BIN/clip.txt"
dh_run dh_py set_webhook.py lee-workbot
assert_eq "1 $DH_KEEP" "$DH_RUN_RC $(<"$DH_CONFIG")" "set_webhook refuses an agent that is not in the config"
dh_run dh_py set_webhook.py
assert_eq "2" "$DH_RUN_RC" "set_webhook without an agent is a usage error"
if grep -q "MARKER" "$DH_OUT"; then fail "set_webhook printed a webhook address"; fi
pass "discord-hub set_webhook.py reads the clipboard, validates, keeps the file private (C5)"

# C7: say.py — 스레드에는 부모 채널 webhook으로 에이전트 이름을 달아, 채널에는 바로. 인자 오류 2, Discord 오류 1.
dh_config
dh_rules '{"GET /channels/777": {body: {id: "777", type: 11, parent_id: "10"}}, "GET /channels/888": {status: 403, body: {message: "Missing Access"}}}'
: >"$DH_FAKE/http.jsonl"
dh_run dh_py say.py 777 "답" --as dana-bot
assert_eq "0 보냄: 메시지 1개" "$DH_RUN_RC $DH_RUN_OUT" "say posts into the thread"
assert_eq "/webhooks/1/$DH_CHAN_MARK?thread_id=777 dana-bot 답 [] null" "$(dh_http 'last | "\(.path) \(.body.username) \(.body.content) \(.body.allowed_mentions.parse) \(.auth)"' | jq -r .)" \
  "the answer goes through the parent channel webhook under the agent name, without the bot token"
dh_run dh_py say.py 777 --as dana-bot --file - <<<"긴 답"
assert_eq "0 긴 답" "$DH_RUN_RC $(dh_http 'last | .body.content' | jq -r .)" "say reads a long answer from stdin"
dh_run dh_py say.py --channel work --as dana-workbot "배포 끝"
assert_eq "0 /webhooks/2/$DH_CHAN_MARK 배포 끝" "$DH_RUN_RC $(dh_http 'last | "\(.path) \(.body.content)"' | jq -r .)" "say --channel posts to a configured channel by name"
dh_run dh_py say.py --channel nowhere --as dana-bot "글"
assert_eq "1" "$DH_RUN_RC" "say refuses a channel that is not in the config"
dh_run dh_py say.py thread-one "답" --as dana-bot
assert_eq "2" "$DH_RUN_RC" "a subject that is not a number is a usage error"
dh_run dh_py say.py 777 --as dana-bot
assert_eq "2" "$DH_RUN_RC" "say without a body is a usage error"
dh_run dh_py say.py 888 "답" --as dana-bot
assert_eq "1" "$DH_RUN_RC" "a Discord error is exit 1 ($DH_RUN_OUT)"
if grep -q "MARKER" "$DH_OUT"; then fail "say printed a token or a webhook address"; fi
pass "discord-hub say.py posts to threads and channels under the agent name (C7)"

# D1: 표준 라이브러리만 — import 허용 목록, 패키지 매니저 파일·바이트코드 없음.
DH_ALLOWED=" argparse base64 collections concurrent.futures copy fcntl hashlib json logging os pathlib plistlib random re select shutil socket ssl stat struct subprocess sys threading time urllib.error urllib.parse urllib.request gateway hublib hub "
DH_IMPORTS="$(grep -hE '^ *(import|from) ' "$DH_SRC"/scripts/*.py | sed -E 's/^ *(import|from) +//; s/ +(import|as) .*//; s/  +#.*//' | tr ',' '\n' | sed -E 's/^ +//; s/ .*//' | LC_ALL=C sort -u)"
for mod in $DH_IMPORTS; do
  [[ "$DH_ALLOWED" == *" $mod "* ]] || fail "catalog/discord-hub imports a module outside the standard library allow list: $mod"
done
assert_eq "" "$(find "$DH_SRC" \( -name 'requirements*.txt' -o -name pyproject.toml -o -name uv.lock -o -name Pipfile -o -name package.json -o -name __pycache__ \) -print)" "no package manager files or bytecode in the skill"
assert_eq "SKILL.md config.example.json scripts/gateway.py scripts/hub.py scripts/hublib.py scripts/install.py scripts/say.py scripts/set_webhook.py" \
  "$(cd "$DH_SRC" && find . -type f | sed 's:^\./::' | LC_ALL=C sort | paste -sd' ' -)" "the skill carries exactly its documented files"
for f in "$DH_SRC"/scripts/*.py; do
  python3 -I -B -c 'import ast, sys; assert ast.get_docstring(ast.parse(open(sys.argv[1], encoding="utf-8").read())), sys.argv[1]' "$f" || fail "$f has no module docstring"
done
if grep -rnE 'pickle|relay|notify_channel_id|discord\.py|uv run' "$DH_SRC"/scripts/*.py "$DH_SRC/config.example.json" | grep -v '외부 패키지(discord.py)'; then fail "the skill carries a removed feature or dependency"; fi
pass "discord-hub uses only the Python standard library (D1)"

# D3: 참고 구현의 사람·봇 이름·ID를 옮기지 않았다 — 금지어 목록 검사를 경로로 부르고, 참고 사본은 추적하지 않는다.
bash "$ROOT/scripts/identifier-scan.sh" "$DH_SRC" "$ROOT/docs/discord-hub.md" "$ROOT/tests/fixtures/discord-hub" "$ROOT/tests/discord-hub.sh" \
  "$ROOT/tests/discord-hub-listener.sh" "$ROOT/tests/lib-discord-hub.sh" >/dev/null || fail "discord-hub files carry organization-specific or personal values"
assert_eq "" "$(git -C "$ROOT" ls-files .reference)" "the reference copy is not tracked"
pass "discord-hub files pass the identifier scan and the reference copy stays untracked (D3)"

# D4: 안내형 설정 9단계가 순서대로 있고 사람이 하는 단계에 누르는 곳이 있다. 문서에 쓰는 법·이름 규칙·설정·권한·지켜야 할 것이 있다.
DH_SKILL_MD="$(<"$DH_SRC/SKILL.md")"
DH_LAST=0
for step in "### 1. Discord 봇 만들기" "### 2. 서버에 초대" "### 3. 토큰 저장" "### 4. 서버·채널 고르기" "### 5. 에이전트 고르기" \
  "### 6. 깨우는 자동화" "### 7. webhook 주소 저장" "### 8. 점검" "### 9. 상주 실행"; do
  DH_AT="$(grep -nF "$step" "$DH_SRC/SKILL.md" | head -1 | cut -d: -f1)"
  [[ -n "$DH_AT" && "$DH_AT" -gt "$DH_LAST" ]] || fail "SKILL.md setup step missing or out of order: $step"
  DH_LAST="$DH_AT"
done
for needle in "New Application" "Message Content Intent" "Reset Token" "install.py invite" "install.py token" "install.py init" "install.py guilds" \
  "install.py channels" "ID 복사" "install.py apply" "orca automations create" "body.source = discord-hub" "subject-from=body.subject" \
  "say.py <subject> --as" "(동료)" "URL 복사" "set_webhook.py" "hub.py check" "install.py start" "python3 -I" "/skills/discord-hub.md" \
  "채팅에 붙여넣지 않는다" "install.py show"; do
  assert_contains "$DH_SKILL_MD" "$needle" "SKILL.md guides the setup"
done
DH_DOC="$(<"$ROOT/docs/discord-hub.md")"
for needle in "## 쓰는 법" "## 이름 규칙" "## 설정" "## 누구 글을 듣나" "## 지켜야 할 것" "| \`agents.<이름>.allow\` |" "| \`channels.<ID>.shared\` |" "| 다른 멤버 |" \
  "코드·DB 값·고객 정보를 올리지 않는다" "주인 권한으로 일한다" "붙여넣지 않는다" "허브를 두 개 띄우지 않는다"; do
  assert_contains "$DH_DOC" "$needle" "docs/discord-hub.md covers usage, naming, config, permissions and rules"
done
assert_contains "$(<"$ROOT/docs/skills.md")" "| \`discord-hub\` |" "docs/skills.md lists the skill in the catalog table"
assert_contains "$(cat "$ROOT"/changelog.d/782-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#782)" "changelog entry for #782"
assert_eq "true 4 0" "$(jq -r '"\(.version >= 4) \(.skills[] | select(.name == "discord-hub") | "\(.since) \(.env | length)")"' "$ROOT/catalog/catalog.json")" "the catalog lists discord-hub since version 4 with no env keys"
assert_eq "3" "$(jq -r '.skills[] | select(.name == "discord-hub") | .profile | length' "$ROOT/catalog/catalog.json")" "the catalog asks three profile questions"
pass "discord-hub SKILL.md walks the nine setup steps and the docs carry the rules (D4)"

finish_tests
