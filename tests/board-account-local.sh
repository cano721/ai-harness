#!/usr/bin/env bash
# 회귀 테스트 — Orca 없이 쓰는 자체 계정 제공자(#780): 등록부·CLI(scripts/board/account_local.py), 호스트 구현
# (scripts/board/account_host_local.py: 감지·능력·사용량 추정), 설치·제거(scripts/account-local.sh: PATH shim·셸 rc 블록·
# 상태 표시줄 사용량 기록기와 runner-statusline 사슬), 자동 전환 실행기와의 연결(select·homes·busy_agents), 보드 API·개인 탭 문구.
# 가짜 HOME·~/.claude·데이터 폴더·settings·rc·셸과, 받은 CLAUDE_CONFIG_DIR을 기록하는 가짜 claude를 쓴다. 실제 셸 설정·~/.claude는 건드리지 않는다.
# 실행: bash tests/run.sh board-account-local
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AL_T="$(cd "$TEST_TMP" && pwd)/account-local"  # TMPDIR 끝의 / 때문에 생기는 //를 없앤다 — 등록부는 절대경로를 정규화해 적는다
AL_HOME="$AL_T/home"
AL_SRC="$AL_HOME/.claude"
AL_DATA="$AL_T/data"
AL_BIN="$AL_T/bin"
AL_RC="$AL_T/zshrc"
AL_SETTINGS="$AL_T/claude-settings.json"
AL_ENVLOG="$AL_T/claude-env.log"
AL_SH="$AL_T/fake-shell"
AL_SCRIPT="$ROOT/scripts/account-local.sh"
AL_PY="$ROOT/scripts/board/account_local.py"
AL_DIR="$AL_DATA/account-local"
AL_SHIM_BIN="$AL_DIR/bin"
mkdir -p "$AL_BIN" "$AL_SRC/skills/s1" "$AL_SRC/agents" "$AL_SRC/commands" "$AL_SRC/plugins" "$AL_SRC/projects/p1" "$AL_SRC/todos" "$AL_DATA" "$AL_T/agents"
printf '{"model":"x"}\n' >"$AL_SRC/settings.json"
printf '# memory\n' >"$AL_SRC/CLAUDE.md"
printf '{"token":"fake"}\n' >"$AL_SRC/.credentials.json"
: >"$AL_ENVLOG"

# 가짜 claude: 받은 CLAUDE_CONFIG_DIR(없으면 <default>)과 인자를 기록한다. `claude agents --json`은 빈 배열.
cat >"$AL_BIN/claude" <<EOF
#!/usr/bin/env bash
echo "\${CLAUDE_CONFIG_DIR:-<default>} \$*" >>"$AL_ENVLOG"
[[ "\${1:-}" != agents ]] || echo '[]'
EOF
# 가짜 셸: \`-ic 'type claude'\`를 rc를 읽은 bash로 흉내 낸다. AL_SH_EXTRA가 있으면 rc 다음에 그 줄을 실행한다(다른 shim·함수 흉내).
cat >"$AL_SH" <<EOF
#!/usr/bin/env bash
[[ ! -f "$AL_RC" ]] || . "$AL_RC"
eval "\${AL_SH_EXTRA:-}"
type claude
EOF
chmod +x "$AL_BIN/claude" "$AL_SH"

AL_BASE_PATH="$AL_BIN:$PATH"
al_env() { # 격리 환경에서 명령 실행
  env -u CLAUDE_CONFIG_DIR -u ORCA_TERMINAL_HANDLE -u HM_DATA_DIR HOME="$AL_HOME" PATH="$AL_BASE_PATH" \
    HARNESS_METRICS_DIR="$AL_DATA" HARNESS_CLAUDE_SETTINGS="$AL_SETTINGS" HARNESS_CLAUDE_JSON="$AL_T/claude.json" HM_ACCOUNT_LOCAL_RC="$AL_RC" HM_ACCOUNT_LOCAL_SHELL="$AL_SH" \
    ORCA_CLI_COMMAND="${AL_ORCA:-/nonexistent/orca}" HM_SCHEDULE_NO_LAUNCHCTL=1 HM_LAUNCH_AGENTS_DIR="$AL_T/agents" \
    HM_ACCOUNT_BG_MOVE_SPAWN_LOG="$AL_T/bg-move-spawn.log" "$@"
}
al() { al_env python3 "$AL_PY" "$@"; }
al_sh() { al_env bash "$AL_SCRIPT" "$@"; }
al_py() { al_env python3 -I -c "import sys; sys.path.insert(0, '$ROOT/scripts/board')
$1"; }
# rc를 읽은 새 셸에서 claude를 부르듯 실행하고 가짜 claude가 받은 마지막 CLAUDE_CONFIG_DIR을 낸다. 인자는 env 앞에 붙일 변수.
al_launch() {
  : >"$AL_ENVLOG"
  # shellcheck disable=SC2016  # $1은 안쪽 bash가 펼친다
  al_env "$@" bash -c '[[ ! -f "$1" ]] || . "$1"; claude --version' _ "$AL_RC" >/dev/null 2>&1 || true
  tail -n 1 "$AL_ENVLOG" | cut -d' ' -f1
}
al_home() { printf '%s/homes/%s' "$AL_DIR" "$1"; }

# L1: 빈 데이터 폴더면 자체 제공자도 감지되지 않는다 — 기존 '지원 호스트 없음' 동작이 그대로다.
assert_eq "None" "$(al_py 'import account_host; print(account_host.detect())')" "no host with an empty data folder"
assert_eq "None" "$(al_py 'import account_host_local; print(account_host_local.detect())')" "the local provider is not detected without accounts"
assert_eq "[]" "$(al_env python3 "$ROOT/scripts/board/account_switch.py" homes)" "homes is empty"
assert_eq "account_host_orca,account_host_local" "$(al_py 'import account_host; print(",".join(account_host.REGISTRY))')" "Orca comes before the local provider"
pass "L1 the local provider stays out of the way with an empty data folder"

# 설치 전 스냅숏(L6에서 바이트 비교): 끝 개행 없는 rc, jq로 쓴 settings(원래 상태 표시줄 있음), 설치 전 claude 실행 결과.
printf '# user rc\nexport FOO=1' >"$AL_RC"
jq -n '{model: "x", statusLine: {type: "command", command: "printf '"'"'line-a'"'"'", padding: 1}}' >"$AL_SETTINGS"
cp "$AL_RC" "$AL_T/rc.before"
cp "$AL_SETTINGS" "$AL_T/settings.before"
AL_BEFORE="$(al_launch)"
assert_eq "<default>" "$AL_BEFORE" "before install claude runs with the default config"

# L2: 등록은 데이터 폴더 아래에 계정 폴더를 만들고 설정·지침·확장만 원본으로 링크한다. 대화 기록·자격 증명은 공유하지 않는다.
mkdir -p "$(al_home acme-sub)"
printf '{"mine":true}\n' >"$(al_home acme-sub)/settings.json"
AL_OUT="$(al register acme-main)" || fail "register acme-main exits 0"
assert_contains "$AL_OUT" "등록함: acme-main" "register reports the account"
for item in settings.json CLAUDE.md skills agents commands plugins; do
  [[ -L "$(al_home acme-main)/$item" ]] || fail "$item is a symlink"
  assert_eq "$AL_SRC/$item" "$(readlink "$(al_home acme-main)/$item")" "$item links to the source"
done
assert_not_file "$(al_home acme-main)/projects"
assert_not_file "$(al_home acme-main)/todos"
assert_not_file "$(al_home acme-main)/.credentials.json"
assert_eq "acme-main" "$(jq -r '.id' "$AL_DIR/current.json")" "the first registered account becomes the current account"
AL_OUT="$(al register acme-sub)" || fail "register acme-sub exits 0"
assert_eq "acme-main" "$(jq -r '.id' "$AL_DIR/current.json")" "later registrations keep the current account"
assert_contains "$AL_OUT" "건너뜀(이미 있음): $(al_home acme-sub)/settings.json" "an existing file is reported as skipped"
assert_eq '{"mine":true}' "$(<"$(al_home acme-sub)/settings.json")" "an existing file is not overwritten"
[[ ! -L "$(al_home acme-sub)/settings.json" ]] || fail "the skipped file stays a regular file"
AL_RC_DUP=0; al register acme-sub >/dev/null 2>&1 || AL_RC_DUP=$?
assert_eq "1" "$AL_RC_DUP" "registering the same name twice fails"
al register acme-hist --share-history >/dev/null || fail "register --share-history exits 0"
assert_eq "$AL_SRC/projects" "$(readlink "$(al_home acme-hist)/projects")" "--share-history links projects"
assert_eq "$AL_SRC/todos" "$(readlink "$(al_home acme-hist)/todos")" "--share-history links todos"
AL_OUT="$(al unregister acme-hist)" || fail "unregister exits 0"
assert_contains "$AL_OUT" "$(al_home acme-hist)" "unregister names the folder it keeps"
[[ -d "$(al_home acme-hist)" ]] || fail "unregister keeps the folder"
assert_eq "acme-main,acme-sub" "$(al list --json | jq -r '[.accounts[].id] | join(",")')" "unregister removes the account from the list only"
assert_eq "600" "$(filemode "$AL_DIR/accounts.json")" "the account list is private"
pass "L2 register links shared settings, keeps history and credentials apart, and never overwrites"

# L2b(#1103): 등록은 계정 폴더 .claude.json에 'auto mode를 기본으로?' 권유 창 키 세 개를 넣는다. 없으면 600으로 만들고,
# 이미 있으면 다른 키를 지킨다. HM_ACCOUNT_SWITCH_AUTO_NOTICE=0이면 넣지 않고, 넣지 못해도 등록은 유지하며 stderr에 경고한다.
AL_NKEYS='[.hasSeenAutoDefaultNotice, .autoDefaultNoticeOnAccount, .hasSeenAutoDefaultNudge]'
assert_eq "[true,true,true]|600" "$(jq -c "$AL_NKEYS" "$(al_home acme-main)/.claude.json")|$(filemode "$(al_home acme-main)/.claude.json")" \
  "register creates a private .claude.json with the notice keys"
assert_eq '["hasSeenAutoDefaultNotice","autoDefaultNoticeOnAccount","hasSeenAutoDefaultNudge"]' "$(jq -c 'keys_unsorted' "$(al_home acme-main)/.claude.json")" \
  "the new .claude.json holds only the notice keys"
mkdir -p "$(al_home acme-keep)"
printf '{\n  "projects": {},\n  "userID": "x"\n}\n' >"$(al_home acme-keep)/.claude.json"; chmod 644 "$(al_home acme-keep)/.claude.json"
al register acme-keep >/dev/null || fail "register acme-keep exits 0"
assert_eq '["projects","userID","hasSeenAutoDefaultNotice","autoDefaultNoticeOnAccount","hasSeenAutoDefaultNudge"]|644' \
  "$(jq -c 'keys_unsorted' "$(al_home acme-keep)/.claude.json")|$(filemode "$(al_home acme-keep)/.claude.json")" "register keeps the other keys and the mode of an existing .claude.json"
al_env HM_ACCOUNT_SWITCH_AUTO_NOTICE=0 python3 "$AL_PY" register acme-off >/dev/null || fail "register with the notice off exits 0"
assert_not_file "$(al_home acme-off)/.claude.json"
mkdir -p "$(al_home acme-bad)"; printf '{' >"$(al_home acme-bad)/.claude.json"
AL_ERR="$(al register acme-bad 2>&1 >/dev/null)" || fail "register with a broken .claude.json still exits 0"
assert_contains "$AL_ERR" "$(al_home acme-bad)/.claude.json" "the warning names the broken file"
assert_eq "{" "$(<"$(al_home acme-bad)/.claude.json")" "a broken .claude.json is not overwritten"
assert_contains "$(al list --json | jq -r '[.accounts[].id] | join(",")')" "acme-bad" "the registration is kept"
for AL_N in acme-keep acme-off acme-bad; do al unregister "$AL_N" >/dev/null || fail "unregister $AL_N"; done
assert_eq "acme-main,acme-sub" "$(al list --json | jq -r '[.accounts[].id] | join(",")')" "the list is back to the L2 accounts"
pass "L2b register fills the auto mode notice keys"

# L3: 로그인 여부는 계정 폴더의 자격 증명·oauthAccount로 본다. 로그인은 안내만 한다.
assert_eq "true|true" "$(al list --json | jq -r '[.accounts[].needs_sign_in] | map(tostring) | join("|")')" "fresh accounts need sign-in"
AL_OUT="$(al login acme-main)"
assert_contains "$AL_OUT" "CLAUDE_CONFIG_DIR=$(al_home acme-main) claude" "login shows the command"
assert_contains "$AL_OUT" "/login" "login mentions /login"
jq -n '{oauthAccount: {emailAddress: "a@example.com"}}' >"$(al_home acme-main)/.claude.json"
printf '{}\n' >"$(al_home acme-sub)/.credentials.json"
assert_eq "false|a@example.com false|null" "$(al list --json | jq -r '[.accounts[] | "\(.needs_sign_in)|\(.email)"] | join(" ")')" "credentials or oauthAccount mean signed in"
assert_contains "$(al login acme-main)" "로그인됨: acme-main (a@example.com)" "login reports a signed-in account"
assert_eq "local|usage|a@example.com|acme-main|$(al_home acme-main)|null|false" \
  "$(al_py 'import account_host, json
h = account_host.detect(); a = h.provider.list()["accounts"][0]
print("|".join(map(str, [h.name, ",".join(h.capabilities), a["email"], a["label"], a["home"], json.dumps(a["usage"]), a["needs_sign_in"]])).replace("False", "false"))')" \
  "without the shim the local host lists accounts but cannot select"
pass "L3 sign-in state comes from the account folder and login only explains"

# L4: 설치 뒤 자동 전환이 현재 계정 파일을 보조 계정으로 바꾸고, rc를 읽은 새 셸의 claude는 그 계정 폴더로 뜬다.
AL_OUT="$(al_sh install 2>&1)" || fail "install exits 0 ($AL_OUT)"
assert_file "$AL_SHIM_BIN/claude"
assert_file "$AL_SHIM_BIN/statusline"
case "$AL_OUT" in *경고*) fail "no warning when the shim resolves first ($AL_OUT)" ;; esac
assert_eq "1" "$(grep -c '^# >>> ai-harness account-local >>>$' "$AL_RC")" "install appends one rc block"
assert_eq "local|select,usage" "$(al_py 'import account_host; h = account_host.detect(); print(h.name + "|" + ",".join(h.capabilities))')" "the shim adds select"
mv "$AL_DIR/current.json" "$AL_T/current.moved"
assert_eq "<default>" "$(al_launch)" "without a current account the shim leaves claude alone"
mv "$AL_T/current.moved" "$AL_DIR/current.json"
assert_eq "600" "$(filemode "$AL_DIR/current.json")" "the current account file is private"
assert_eq "$(al_home acme-main)" "$(al_launch)" "the shim starts claude with the current account folder"
AL_NOW="$(date +%s)"
mkdir -p "$AL_DIR/usage"
jq -n --argjson at "$AL_NOW" '{at: $at, five_hour: {used_percentage: 92, resets_at: ($at + 3600)}}' >"$AL_DIR/usage/acme-main.json"
jq -n --argjson at "$AL_NOW" '{at: $at, five_hour: {used_percentage: 10, resets_at: ($at + 3600)}}' >"$AL_DIR/usage/acme-sub.json"
jq -n '{enabled: true, primary: "acme-main", secondaries: ["acme-sub"], switch_at: 80, secondary_max: 90, return_below: 30,
  min_hold_minutes: 0, defer_when_busy: false, resume: false}' >"$AL_DATA/account-switch.json"
al_env python3 "$ROOT/scripts/board/account_switch.py" || fail "the switcher exits 0"
assert_eq "acme-sub" "$(jq -r '.id' "$AL_DIR/current.json")" "the switcher selects the secondary account"
assert_eq "$(al_home acme-sub)" "$(al_launch)" "a new claude starts with the selected account folder"
# 다른 claude shim이 rc 뒤에 앞서면 경고만 하고 그 shim은 건드리지 않는다.
mkdir -p "$AL_T/usershim"
printf '#!/bin/sh\nexec claude-real "$@"\n' >"$AL_T/usershim/claude"; chmod +x "$AL_T/usershim/claude"
cp "$AL_T/usershim/claude" "$AL_T/usershim.before"
AL_OUT="$(AL_SH_EXTRA="PATH=$AL_T/usershim:\$PATH" al_sh install 2>&1)" || fail "install again exits 0"
assert_contains "$AL_OUT" "경고" "another claude ahead of the shim is reported"
cmp -s "$AL_T/usershim/claude" "$AL_T/usershim.before" || fail "the user's shim is untouched"
AL_OUT="$(AL_SH_EXTRA='claude() { :; }' al_sh status 2>&1)"
assert_contains "$AL_OUT" "경고" "a shell function named claude is reported"
assert_eq "1" "$(grep -c '^# >>> ai-harness account-local >>>$' "$AL_RC")" "installing twice keeps one rc block"
pass "L4 auto switching changes the current account and a new claude starts with its folder"

# L5: CLAUDE_CONFIG_DIR가 이미 있거나 Orca 터미널이면 shim은 손대지 않는다.
assert_eq "/x" "$(al_launch CLAUDE_CONFIG_DIR=/x)" "an explicit CLAUDE_CONFIG_DIR passes through"
assert_eq "<default>" "$(al_launch ORCA_TERMINAL_HANDLE=term_00000000-0000-4000-8000-000000000001)" "an Orca terminal passes through"
pass "L5 the shim leaves explicit config folders and Orca terminals alone"

# L11: homes가 등록 계정 폴더를 모두 내고, busy_agents는 shim이 넣는 현재 계정 폴더를 두 번 부르지 않는다.
assert_eq "a@example.com|$(al_home acme-main);acme-sub|$(al_home acme-sub)" \
  "$(al_env python3 "$ROOT/scripts/board/account_switch.py" homes | jq -r 'map("\(.name)|\(.home)") | join(";")')" \
  "homes lists every registered account folder"
: >"$AL_ENVLOG"
AL_BASE_PATH="$AL_SHIM_BIN:$AL_BIN:$PATH" al_py 'import account_host, account_switch
h = account_host.detect(); acc = h.provider.list()["accounts"]
assert account_switch.busy_agents([a["home"] for a in acc], h.provider.default_home()) == []' || fail "busy_agents runs"
assert_eq "2" "$(wc -l <"$AL_ENVLOG" | tr -d ' ')" "busy_agents calls claude once per folder"
assert_eq "1" "$(grep -c "^$(al_home acme-sub) " "$AL_ENVLOG")" "the current account folder is called once"
pass "L11 homes and busy_agents see each local account folder once"

# L7: 기록기는 원래 상태 표시줄 출력을 바이트 그대로 흘리고, 등록 계정 폴더일 때 rate_limits만 기록한다.
AL_IN="$AL_T/statusline-in.json"
jq -n --argjson at "$AL_NOW" '{session_id: "s1", model: {id: "m"}, workspace: {current_dir: "/w"},
  rate_limits: {five_hour: {used_percentage: 33, resets_at: ($at + 100), extra: 1}, seven_day: {used_percentage: 12, resets_at: ($at + 9000)}}}' >"$AL_IN"
al_show() { al_env CLAUDE_CONFIG_DIR="${AL_CFG:-$(al_home acme-sub)}" sh -c "$1" <"$AL_IN"; }
AL_CMD="$(jq -r '.statusLine.command' "$AL_SETTINGS")"
assert_eq "$AL_SHIM_BIN/statusline" "$AL_CMD" "install points statusLine at the recorder"
for orig in "printf 'line-a'" "printf 'line-b\\n'"; do
  printf '%s' "$orig" >"$AL_DIR/statusline.orig"
  al_show "$orig" >"$AL_T/out.before"
  rm -f "$AL_DIR/usage/acme-sub.json"
  al_show "$AL_CMD" >"$AL_T/out.after"
  cmp -s "$AL_T/out.before" "$AL_T/out.after" || fail "the recorder output is byte-identical for $orig"
done
assert_eq "at,five_hour,seven_day|resets_at,used_percentage|33|12" \
  "$(jq -r '"\(keys | join(","))|\(.five_hour | keys | join(","))|\(.five_hour.used_percentage)|\(.seven_day.used_percentage)"' "$AL_DIR/usage/acme-sub.json")" \
  "only rate limit fields are recorded"
assert_eq "600" "$(filemode "$AL_DIR/usage/acme-sub.json")" "the usage record is private"
rm -f "$AL_DIR/usage/acme-sub.json"
AL_CFG="$AL_T/elsewhere" al_show "$AL_CMD" >/dev/null
assert_not_file "$AL_DIR/usage/acme-sub.json"
: >"$AL_DIR/statusline.orig"
assert_eq "" "$(al_show "$AL_CMD")" "without an original statusline the recorder prints nothing"
printf "printf 'line-a'" >"$AL_DIR/statusline.orig"
pass "L7 the recorder keeps the original statusline output and records only rate limits"

# L7b: 플러그인 업데이트로 설치 경로가 사라져도 refresh(session-start가 부름)가 shim을 지금 경로로 다시 써 기록이 이어진다.
mkdir -p "$AL_T/plugin-old/scripts"
AL_OLD="$(cd "$AL_T/plugin-old" && pwd)"
cp "$AL_SCRIPT" "$AL_OLD/scripts/"
al_env bash "$AL_OLD/scripts/account-local.sh" refresh
assert_contains "$(<"$AL_SHIM_BIN/statusline")" "$AL_OLD/scripts/account-local.sh" "the recorder shim calls the plugin copy that wrote it"
assert_contains "$(<"$AL_SHIM_BIN/claude")" "$AL_OLD/scripts/account-local.sh" "the claude shim names the plugin copy that wrote it"
rm -rf "$AL_OLD"
rm -f "$AL_DIR/usage/acme-sub.json"
assert_eq "line-a" "$(al_show "$AL_CMD")" "a missing plugin path still shows the original line"
assert_not_file "$AL_DIR/usage/acme-sub.json"
al_sh refresh
assert_contains "$(<"$AL_SHIM_BIN/statusline")" "$AL_SCRIPT" "refresh rewrites the recorder shim for the current plugin path"
assert_contains "$(<"$AL_SHIM_BIN/claude")" "$AL_SCRIPT" "refresh rewrites the claude shim for the current plugin path"
assert_eq "line-a" "$(al_show "$AL_CMD")" "the refreshed recorder keeps the original line"
assert_eq "33" "$(jq -r '.five_hour.used_percentage' "$AL_DIR/usage/acme-sub.json")" "the refreshed recorder records usage again"
assert_eq "$(al_home acme-sub)" "$(al_launch)" "the refreshed claude shim still selects the current account"
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'account-local.sh" refresh' "session start refreshes the local provider shims"
pass "L7b refresh keeps recording after a plugin update moves the install path"

# L9: 사용량 = 창별 최댓값, 지난 리셋 창은 0, 오래된 기록은 추정, 기록이 없으면 None. 리셋이 지난 계정은 옮길 곳이 된다.
AL_L9="$(al_py 'import account_host_local as L, account_switch as S
now = 1_000_000
print(L.usage_of({"at": now - 3600, "five_hour": {"used_percentage": 50, "resets_at": now + 60}}, now))
print(L.usage_of({"at": now, "five_hour": {"used_percentage": 95, "resets_at": now - 1}}, now))
print(L.usage_of(None, now))
print(L.usage_of({"at": now, "five_hour": {"used_percentage": 30, "resets_at": now + 60}, "seven_day": {"used_percentage": 70, "resets_at": "2099-01-01T00:00:00Z"}}, now))
lst = L.build_list([{"id": "m", "label": "acme-main", "home": "/h/m", "signed_in": True, "record": {"at": now, "five_hour": {"used_percentage": 92}}},
                    {"id": "s", "label": "acme-sub", "home": "/h/s", "signed_in": True, "record": {"at": now - 7200, "five_hour": {"used_percentage": 99, "resets_at": now - 5}}},
                    {"id": "n", "label": "acme-none", "home": "/h/n", "signed_in": True, "record": None}], "m", now)
print([(a["usage"], a["usage_estimated"]) for a in lst["accounts"]])
cfg = {"primary": "acme-main", "secondaries": ["acme-none", "acme-sub"], "switch_at": 80, "secondary_max": 90, "return_below": 30, "min_hold_minutes": 0}
t, why = S.decide(cfg, lst["accounts"], lst["active"], {}, now)
print(t["id"])')"
assert_eq "(50, True, '1970-01-12T12:46:40Z')
(0, False, '1970-01-12T13:46:40Z')
(None, False, None)
(70, False, '1970-01-12T13:46:40Z')
[(92, False), (0, True), (None, False)]
s" "$AL_L9" "usage takes the window maximum, zeroes passed resets and marks old records as estimated"
pass "L9 usage estimation"

# L10: Orca가 감지되면 Orca를 쓰고 자체 제공자는 현재 계정을 바꾸지 않는다.
cat >"$AL_T/orca" <<'EOF'
#!/usr/bin/env bash
echo '{"ok":true,"result":{"claude":{"accounts":[],"activeAccountId":null},"rateLimits":{}}}'
EOF
chmod +x "$AL_T/orca"
cp "$AL_DIR/current.json" "$AL_T/current.before"
assert_eq "orca|local" "$(AL_ORCA="$AL_T/orca" al_py 'import account_host, account_host_local
print(account_host.detect().name + "|" + account_host_local.detect().name)')" "Orca wins even with local accounts registered"
AL_ORCA="$AL_T/orca" al_env python3 "$ROOT/scripts/board/account_switch.py" || fail "the switcher exits 0 with Orca"
cmp -s "$AL_DIR/current.json" "$AL_T/current.before" || fail "the local current account is untouched with Orca"
pass "L10 Orca takes precedence over the local provider"

# L6: uninstall은 rc·settings를 설치 전과 바이트 동일하게 되돌리고 PATH에서 shim을 빼며, claude 실행이 설치 전과 같다.
AL_OUT="$(al_sh uninstall 2>&1)" || fail "uninstall exits 0 ($AL_OUT)"
cmp -s "$AL_RC" "$AL_T/rc.before" || fail "the rc file is byte-identical to before install"
cmp -s "$AL_SETTINGS" "$AL_T/settings.before" || fail "settings are byte-identical to before install"
# shellcheck disable=SC2016  # $1·$PATH는 안쪽 bash가 펼친다
case "$(al_env bash -c '. "$1"; printf %s "$PATH"' _ "$AL_RC")" in *"$AL_SHIM_BIN"*) fail "the shim folder is off PATH" ;; esac
assert_not_file "$AL_SHIM_BIN/claude"
assert_eq "$AL_BEFORE" "$(al_launch)" "claude runs as before install"
[[ -d "$(al_home acme-main)" ]] || fail "uninstall keeps account folders"
assert_eq "local|usage" "$(al_py 'import account_host; h = account_host.detect(); print(h.name + "|" + ",".join(h.capabilities))')" "without the shim select is gone again"
# rc·settings가 원래 없었으면 제거 뒤에도 없다(원래 없던 statusLine 키도 남지 않는다).
rm -f "$AL_RC" "$AL_SETTINGS"
al_sh install >/dev/null 2>&1 || fail "install on a fresh home exits 0"
assert_eq "$AL_SHIM_BIN/statusline" "$(jq -r '.statusLine.command' "$AL_SETTINGS")" "install adds a statusLine when there was none"
al_sh uninstall >/dev/null 2>&1 || fail "uninstall on a fresh home exits 0"
assert_not_file "$AL_RC"
assert_not_file "$AL_SETTINGS"
pass "L6 uninstall restores rc, settings and the plain claude"

# L8: 사용자가 바꾼 statusLine은 덮지 않고 경고한다. runner-statusline과 위·아래로 쌓아도 각각 해제하면 원래 값으로 돌아온다.
al_runner() { al_env HM_DATA_DIR="$AL_DATA" bash "$ROOT/scripts/runner-statusline.sh" "$@" >/dev/null 2>&1; }
al_base() { jq -n '{model: "x", statusLine: {type: "command", command: "echo base-line"}}' >"$AL_SETTINGS"; jq -S . "$AL_SETTINGS" >"$AL_T/base.sorted"; }
al_same() { jq -S . "$AL_SETTINGS" | cmp -s - "$AL_T/base.sorted"; }
al_base
al_sh install >/dev/null 2>&1
jq '.statusLine.command = "echo mine"' "$AL_SETTINGS" >"$AL_T/s.tmp" && mv "$AL_T/s.tmp" "$AL_SETTINGS"
cp "$AL_SETTINGS" "$AL_T/user.before"
AL_OUT="$(al_sh uninstall 2>&1)"
assert_contains "$AL_OUT" "경고" "uninstall warns when the user changed statusLine"
cmp -s "$AL_SETTINGS" "$AL_T/user.before" || fail "uninstall does not overwrite a user statusLine"
rm -rf "${AL_DIR:?}/bin" "$AL_DIR/statusline.orig" "$AL_DIR/statusline.disabled"
# 아래: 기록기 → runner on → 기록기 uninstall(runner 원본에서만 빠짐) → runner off.
al_base
al_sh install >/dev/null 2>&1
al_runner on
assert_eq "$AL_SHIM_BIN/statusline" "$(<"$AL_DATA/runner-statusline/statusline.orig")" "runner keeps the recorder as its original"
al_sh uninstall >/dev/null 2>&1
assert_eq "echo base-line" "$(<"$AL_DATA/runner-statusline/statusline.orig")" "the recorder leaves the runner chain"
al_runner off
al_same || fail "runner on top: both removed restores the original"
# 위: runner on → 기록기 → runner off(기록기 원본에서만 빠짐) → 기록기 uninstall.
al_base
al_runner on
al_sh install >/dev/null 2>&1
assert_eq "$AL_DATA/runner-statusline/bin/statusline" "$(<"$AL_DIR/statusline.orig")" "the recorder keeps the runner shim as its original"
al_runner off
assert_eq "echo base-line" "$(<"$AL_DIR/statusline.orig")" "runner leaves the recorder chain"
al_sh uninstall >/dev/null 2>&1
al_same || fail "recorder on top: both removed restores the original"
# handsfree 상태 표시줄과도 같다(handsfree CLI를 실제로 부른다): 아래·위 어느 쪽이든 각자 해제하면 원래 값.
al_hf() { al_env HM_DATA_DIR="$AL_DATA" HANDSFREE_CLAUDE_SETTINGS="$AL_SETTINGS" python3 "$ROOT/scripts/handsfree/handsfree" "$@" >/dev/null 2>&1; }
al_base
al_sh install >/dev/null 2>&1
al_hf statusline
assert_eq "$AL_SHIM_BIN/statusline" "$(<"$AL_DATA/handsfree/statusline.orig")" "handsfree keeps the recorder as its original"
al_sh uninstall >/dev/null 2>&1
assert_eq "echo base-line" "$(<"$AL_DATA/handsfree/statusline.orig")" "the recorder leaves the handsfree chain"
al_hf unhook
al_same || fail "handsfree on top: both removed restores the original"
al_base
al_hf statusline
al_sh install >/dev/null 2>&1
al_hf statusline
assert_eq "$AL_SHIM_BIN/statusline" "$(jq -r '.statusLine.command' "$AL_SETTINGS")" "handsfree under the recorder counts as already set"
al_hf unhook
assert_eq "echo base-line" "$(<"$AL_DIR/statusline.orig")" "handsfree leaves the recorder chain"
al_sh uninstall >/dev/null 2>&1
al_same || fail "recorder on top of handsfree: both removed restores the original"
pass "L8 the recorder never overwrites a changed statusLine and coexists with the runner summary"

# L12: 보드 — 자체 제공자 호스트·추정 키, 등록·해제 API(토큰 필수), shim 없이 저장하면 409, 템플릿 문구.
AL_PORT="$(free_port)"
al_board() {
  al_env env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= BOARD_JIRA_URL= \
    HARNESS_CLAUDE_PROJECTS_DIR="$AL_T/projects" BOARD_CLAUDE_PROFILE_GLOBS= \
    BOARD_PORT="$AL_PORT" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 bash "$ROOT/scripts/board/board.sh" "$@"
}
rm -f "$AL_DATA/account-switch.json"
AL_URL="$(al_board open | jq -r '.url')"
AL_TOKEN="${AL_URL#*t=}"
AL_B="http://127.0.0.1:$AL_PORT"
track_test_process "$(jq -r '.pid' "$AL_DATA/board/server.json")"
assert_eq "true|local|usage" "$(curl -s "$AL_B/settings?t=$AL_TOKEN" | jq -r '.account_switch | "\(.supported)|\(.host)|\(.capabilities | join(","))"')" "GET /settings reports the local host"
AL_GET="$(curl -s "$AL_B/settings/account-switch?t=$AL_TOKEN")"
assert_eq "local|true" "$(jq -r '"\(.account_switch.host)|\([.accounts[] | has("usage_estimated")] | all)"' <<<"$AL_GET")" "accounts carry the estimate flag"
assert_contains "$(jq -r '.select_unavailable' <<<"$AL_GET")" "shim" "the view explains why select is missing"
al_post() { # path body → "본문\n상태 코드"
  curl -s -w '\n%{http_code}' -X POST -H "Origin: $AL_B" -d "$2" "$AL_B$1"
}
AL_GOOD='{"enabled":true,"primary":"a@example.com","secondaries":["acme-sub"],"switch_at":80,"secondary_max":90,"return_below":30,"min_hold_minutes":0,"defer_when_busy":false,"resume":false}'
AL_RES="$(al_post /settings/account-switch "$(jq -cn --arg t "$AL_TOKEN" --argjson s "$AL_GOOD" '{t:$t, settings:$s}')")"
assert_eq "409" "$(tail -n 1 <<<"$AL_RES")" "saving without the shim is refused"
assert_contains "$(sed '$d' <<<"$AL_RES" | jq -r '.message')" "shim" "the refusal names the missing shim"
assert_not_file "$AL_DATA/account-switch.json"
assert_eq "403" "$(tail -n 1 <<<"$(al_post /settings/account-local/register '{"name":"acme-x"}')")" "register needs the token"
assert_eq "403" "$(tail -n 1 <<<"$(al_post /settings/account-local/unregister '{"name":"acme-sub"}')")" "unregister needs the token"
AL_RES="$(al_post /settings/account-local/register "$(jq -cn --arg t "$AL_TOKEN" '{t:$t, name:"  "}')")"
assert_eq "400|name" "$(tail -n 1 <<<"$AL_RES")|$(sed '$d' <<<"$AL_RES" | jq -r '.field')" "an empty name is a field error"
AL_RES="$(al_post /settings/account-local/register "$(jq -cn --arg t "$AL_TOKEN" '{t:$t, name:"acme-sub"}')")"
assert_eq "409" "$(tail -n 1 <<<"$AL_RES")" "a duplicate name is refused"
AL_CUR_BEFORE="$(jq -r '.id' "$AL_DIR/current.json")"
rm -f "$AL_DIR/current.json"
AL_RES="$(al_post /settings/account-local/register "$(jq -cn --arg t "$AL_TOKEN" '{t:$t, name:"acme-extra", share_history:false}')")"
assert_eq "200" "$(tail -n 1 <<<"$AL_RES")" "register through the board"
assert_eq "acme-extra" "$(jq -r '.id' "$AL_DIR/current.json")" "registering through the board sets a missing current account"
assert_eq "acme-extra" "$(curl -s "$AL_B/settings/account-switch?t=$AL_TOKEN" | jq -r '.accounts[] | select(.active) | .label')" "the board shows the new current account"
[[ -L "$(al_home acme-extra)/CLAUDE.md" ]] || fail "the board registration links shared files from the fake home"
AL_ST="$(curl -s "$AL_B/settings/account-local?t=$AL_TOKEN")"
assert_eq "false|true|$(al_home acme-extra)" "$(jq -r '"\(.installed.shim)|\(.install_command | test("account-local.sh install"))|\(.accounts[] | select(.id == "acme-extra") | .home)"' <<<"$AL_ST")" "GET /settings/account-local shows install state and folders"
AL_RES="$(al_post /settings/account-local/unregister "$(jq -cn --arg t "$AL_TOKEN" '{t:$t, name:"acme-extra"}')")"
assert_eq "200" "$(tail -n 1 <<<"$AL_RES")" "unregister through the board"
assert_contains "$(sed '$d' <<<"$AL_RES" | jq -r '.message')" "$(al_home acme-extra)" "unregister names the folder it keeps"
[[ -d "$(al_home acme-extra)" ]] || fail "unregister through the board keeps the folder"
assert_eq "acme-main" "$(jq -r '.id' "$AL_DIR/current.json")" "unregistering the current account moves to the first remaining account"
[[ -n "$AL_CUR_BEFORE" ]] || fail "a current account existed before the board registration"
al_board stop >/dev/null 2>&1 || true
AL_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$AL_TPL" "지원하는 세션 호스트가 없습니다. Orca를 쓰거나 아래에서 자체 계정 제공자를 설치·등록하면 켤 수 있습니다." "the template has the new unsupported notice"
assert_contains "$AL_TPL" "(추정)" "the template marks estimated usage"
assert_contains "$AL_TPL" "id = 'set-al-name'" "the template has the register name field"
assert_contains "$AL_TPL" "id = 'set-al-register'" "the template has the register button"
case "$AL_TPL" in *"이 기능은 지금 Orca에서만 동작합니다"*) fail "the old Orca-only notice is gone" ;; esac
pass "L12 board API and personal tab for the local provider"

# L14(#1047): 자체 제공자 계정 항목에는 5시간·주간 필드가 없다 — 판정은 기존 usage로 하고 주간 필터는 걸지 않는다(특성 고정).
AL_L14="$(al_py 'import account_host_local as L, account_switch as S
now = 1_000_000
lst = L.build_list([{"id": "m", "label": "acme-main", "home": "/h/m", "signed_in": True, "record": {"at": now, "five_hour": {"used_percentage": 92}}},
                    {"id": "s", "label": "acme-sub", "home": "/h/s", "signed_in": True, "record": {"at": now, "five_hour": {"used_percentage": 10}, "seven_day": {"used_percentage": 40}}}], "m", now)
cfg = {"primary": "acme-main", "secondaries": ["acme-sub"], "switch_at": 80, "secondary_max": 90, "return_below": 30, "min_hold_minutes": 0}
print([a.get("usage_5h") for a in lst["accounts"]])
t, why = S.decide(cfg, lst["accounts"], lst["active"], {}, now)
print(t["id"] if t else None, why)')"
assert_eq "[None, None]
s 기본 계정 사용량이 전환 임계값 이상" "$AL_L14" "local accounts without 5-hour fields are judged by usage"
pass "L14 local accounts fall back to usage"

# 문서: 설치·등록·공유 기본값·제거·우선순위, 기록하는 사용량, setup 안내.
AL_DOC="$(<"$ROOT/docs/configuration.md")"
assert_contains "$AL_DOC" "scripts/account-local.sh install" "configuration documents install"
assert_contains "$AL_DOC" "--share-history" "configuration documents history sharing"
assert_contains "$AL_DOC" "Orca가 감지되면" "configuration documents Orca precedence"
assert_contains "$(<"$ROOT/docs/privacy.md")" "account-local/usage/" "privacy documents the usage records"
assert_contains "$(<"$ROOT/skills/setup/SKILL.md")" "account-local.sh install" "setup mentions the local provider"
# 릴리스 준비(release-prep.sh)가 조각을 CHANGELOG.md로 합치고 지우므로 둘 중 한 곳에 있으면 된다.
assert_contains "$(cat "$ROOT"/changelog.d/780-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null || true)" "#780" "changelog records the local provider"
pass "docs describe the local provider"

AL_FRAG=""
for f in "$ROOT"/changelog.d/780-*.md; do if [[ -f "$f" ]]; then AL_FRAG="$f"; fi; done
# L13: 새로 만들거나 바꾼 파일에 조직·개인 식별자가 없다.
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/scripts/board/account_host_local.py" "$ROOT/scripts/board/account_local.py" \
  "$ROOT/scripts/account-local.sh" "$ROOT/tests/board-account-local.sh" "$ROOT/docs/configuration.md" "$ROOT/docs/privacy.md" \
  ${AL_FRAG:+"$AL_FRAG"} >/dev/null || fail "identifier scan passes"
pass "L13 identifier scan"

# L15(#1240): rc에 쓰지 못하면 bash 3.2는 `{ ...; } >>"$rc"` 실패에 set -e가 걸리지 않는다 — 성공처럼 rc.state를 쓰지 말고 실패로 끝내며 shim도 되돌린다.
al_sh uninstall >/dev/null 2>&1
: >"$AL_RC"; chmod 444 "$AL_RC"
if [[ "$(id -u)" != 0 ]]; then  # root는 읽기 전용 파일에도 써서 이 실패를 만들 수 없다
  AL_L15_RC=0
  AL_L15_OUT="$(al_env /bin/bash "$AL_SCRIPT" install 2>"$AL_T/l15.err")" || AL_L15_RC=$?
  AL_L15_ERR="$(<"$AL_T/l15.err")"
  chmod 644 "$AL_RC"
  if [[ "$AL_L15_RC" == 0 ]]; then fail "install exits non-zero when the rc cannot be written (exit=0 stdout=$AL_L15_OUT stderr=$AL_L15_ERR)"; fi
  assert_not_file "$AL_DIR/rc.state"
  assert_eq "0" "$(grep -c 'ai-harness account-local' "$AL_RC" || true)" "the rc has no account-local block"
  assert_contains "$AL_L15_ERR" "$AL_RC" "the rc write failure is reported on stderr with the rc path"
  case "$AL_L15_OUT" in *"PATH 설정 추가"*) fail "stdout must not claim the PATH setting was added ($AL_L15_OUT)" ;; esac
  assert_not_file "$AL_SHIM_BIN/claude"
  assert_not_file "$AL_SHIM_BIN/statusline"
fi
chmod 644 "$AL_RC"
al_sh uninstall >/dev/null 2>&1
pass "L15 install fails and rolls back when the rc cannot be written"

# shellcheck disable=SC2016  # shim 마지막 줄 리터럴
AL_EXEC_LINE='exec "$real" "$@"'
# L16(#1240): 동시에 도는 refresh(session-start가 여러 세션에서 동시에 부른다)가 고정 임시 이름 `.tmp`를 서로 옮겨 일부가 ENOENT로 실패하면 안 된다.
al_sh install >/dev/null 2>&1 || fail "install for concurrent refresh"
AL_L16_FAIL=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  AL_L16_PIDS=()
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    al_env /bin/bash "$AL_SCRIPT" refresh >/dev/null 2>&1 &
    AL_L16_PIDS+=("$!")
  done
  for AL_L16_PID in "${AL_L16_PIDS[@]}"; do wait "$AL_L16_PID" || AL_L16_FAIL=$((AL_L16_FAIL + 1)); done
done
assert_eq "0" "$AL_L16_FAIL" "every concurrent refresh exits 0"
sh -n "$AL_SHIM_BIN/claude" || fail "the claude shim parses after concurrent refresh"
sh -n "$AL_SHIM_BIN/statusline" || fail "the statusline shim parses after concurrent refresh"
assert_eq "$AL_EXEC_LINE" "$(tail -n 1 "$AL_SHIM_BIN/claude")" "the claude shim is complete after concurrent refresh"
assert_eq "claude
statusline" "$(ls -A "$AL_SHIM_BIN")" "no temporary file is left in the shim bin"
al_sh uninstall >/dev/null 2>&1
pass "L16 concurrent refresh keeps the shims intact"

finish_tests
