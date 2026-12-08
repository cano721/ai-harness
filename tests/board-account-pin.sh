#!/usr/bin/env bash
# 회귀 테스트 — 폴더별 Claude 계정 고정(#913): 규칙 설정·캐시(scripts/board/account_pin.py), PATH shim과 설치·제거
# (scripts/account-pin.sh: 셸 rc 블록), account-local shim과의 공존, 자동 전환 재개 제외(account_switch.resume), 보드 API·개인 탭 문구.
# 계정은 자체 계정 제공자(account_local.py)로 만든다. 가짜 HOME·데이터 폴더·rc·셸과, 받은 CLAUDE_CONFIG_DIR을 기록하는 가짜 claude를 쓴다.
# 실행: bash tests/run.sh board-account-pin
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AP_T="$(cd "$TEST_TMP" && pwd -P)/account-pin"  # 규칙 폴더는 실경로로 저장되므로 /var → /private/var 차이를 없앤다
AP_HOME="$AP_T/home"
AP_DATA="$AP_T/data"
AP_BIN="$AP_T/bin"
AP_RC="$AP_T/zshrc"
AP_ENVLOG="$AP_T/claude-env.log"
AP_SH="$AP_T/fake-shell"
AP_SCRIPT="$ROOT/scripts/account-pin.sh"
AP_PY="$ROOT/scripts/board/account_pin.py"
AP_SHIM="$AP_DATA/account-pin/bin/claude"
AP_CACHE="$AP_DATA/account-pin/homes.tsv"
AP_W="$AP_T/work"   # 규칙 폴더들
mkdir -p "$AP_BIN" "$AP_HOME/.claude" "$AP_DATA" "$AP_T/agents" "$AP_W/p/a/b" "$AP_W/p/x/y" "$AP_W/p/z" "$AP_W/p2" "$AP_W/q" "$AP_T/own"
: >"$AP_ENVLOG"

# 가짜 claude: 받은 CLAUDE_CONFIG_DIR(없으면 <default>)을 기록한다.
cat >"$AP_BIN/claude" <<EOF
#!/usr/bin/env bash
echo "\${CLAUDE_CONFIG_DIR:-<default>} \$*" >>"$AP_ENVLOG"
[[ "\${1:-}" != agents ]] || echo '[]'
EOF
# 가짜 셸: \`-ic 'type claude'\`를 rc를 읽은 bash로 흉내 낸다.
cat >"$AP_SH" <<EOF
#!/usr/bin/env bash
[[ ! -f "$AP_RC" ]] || . "$AP_RC"
type claude
EOF
chmod +x "$AP_BIN/claude" "$AP_SH"

AP_BASE_PATH="$AP_BIN:$PATH"
ap_env() {
  env -u CLAUDE_CONFIG_DIR -u ORCA_TERMINAL_HANDLE -u ORCA_CLAUDE_INJECTED_CONFIG_DIR -u HM_ACCOUNT_LOCAL_INJECTED -u HM_DATA_DIR \
    HOME="$AP_HOME" PATH="$AP_BASE_PATH" HARNESS_METRICS_DIR="$AP_DATA" HARNESS_CLAUDE_SETTINGS="$AP_T/claude-settings.json" \
    HM_ACCOUNT_LOCAL_RC="$AP_RC" HM_ACCOUNT_LOCAL_SHELL="$AP_SH" HM_ACCOUNT_PIN_RC="$AP_RC" HM_ACCOUNT_PIN_SHELL="$AP_SH" \
    ORCA_CLI_COMMAND=/nonexistent/orca HM_SCHEDULE_NO_LAUNCHCTL=1 HM_LAUNCH_AGENTS_DIR="$AP_T/agents" "$@"
}
ap_sh() { ap_env bash "$AP_SCRIPT" "$@"; }
ap_al() { ap_env python3 "$ROOT/scripts/board/account_local.py" "$@"; }
ap_py() { ap_env python3 -I -c "import sys; sys.path.insert(0, '$ROOT/scripts/board')
$1"; }
ap_home() { printf '%s/account-local/homes/%s' "$AP_DATA" "$1"; }
ap_mode() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }
# 폴더 $1에서 rc를 읽은 새 셸처럼 claude를 부르고, 가짜 claude가 받은 CLAUDE_CONFIG_DIR을 낸다. 나머지 인자는 env 앞에 붙일 변수.
ap_launch() {
  local dir="$1"; shift
  : >"$AP_ENVLOG"
  # shellcheck disable=SC2016  # $1·$2는 안쪽 bash가 펼친다
  ap_env "$@" bash -c 'cd "$2" || exit 1; [[ ! -f "$1" ]] || . "$1"; claude --version' _ "$AP_RC" "$dir" >/dev/null 2>&1 || true
  tail -n 1 "$AP_ENVLOG" | cut -d' ' -f1
}
# 규칙 설정을 직접 쓰고 resolve CLI로 캐시를 다시 쓴다. 인자: enabled, 이어서 "폴더=계정" 쌍.
ap_rules() {
  local enabled="$1" rules='[]' pair; shift
  for pair in "$@"; do rules="$(jq -c --arg p "${pair%%=*}" --arg a "${pair#*=}" '. + [{path: $p, account: $a}]' <<<"$rules")"; done
  jq -n --argjson e "$enabled" --argjson r "$rules" '{enabled: $e, rules: $r}' >"$AP_DATA/account-pin.json"
  ap_env python3 "$AP_PY" resolve >/dev/null || fail "resolve exits 0"
}
ap_signin() { jq -n --arg e "$2" '{oauthAccount: {emailAddress: $e}}' >"$(ap_home "$1")/.claude.json"; }

# 계정 A·B(로그인됨, example.com 이메일)를 자체 계정 제공자로 만든다.
ap_al register acme-a >/dev/null || fail "register acme-a"
ap_al register acme-b >/dev/null || fail "register acme-b"
ap_signin acme-a a@example.com
ap_signin acme-b b@example.com
AP_A="$(ap_home acme-a)"; AP_B="$(ap_home acme-b)"

# C1: 설치하지 않았을 때와 설치만 하고 규칙이 없을 때 claude가 받는 CLAUDE_CONFIG_DIR가 같다(비어 있거나 Orca 주입값).
printf '# user rc\nexport FOO=1' >"$AP_RC"
cp "$AP_RC" "$AP_T/rc.before"
AP_ORCA=(ORCA_TERMINAL_HANDLE=term_00000000-0000-4000-8000-000000000001 CLAUDE_CONFIG_DIR="$AP_T/orca-home" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_T/orca-home")
AP_PLAIN_BEFORE="$(ap_launch "$AP_W/p")"
AP_ORCA_BEFORE="$(ap_launch "$AP_W/p" "${AP_ORCA[@]}")"
assert_eq "<default>" "$AP_PLAIN_BEFORE" "before install claude runs with the default config"
assert_eq "$AP_T/orca-home" "$AP_ORCA_BEFORE" "before install an Orca value passes through"
AP_OUT="$(ap_sh install 2>&1)" || fail "install exits 0 ($AP_OUT)"
assert_file "$AP_SHIM"
case "$AP_OUT" in *경고*) fail "no warning when the shim resolves first ($AP_OUT)" ;; esac
assert_eq "1" "$(grep -c '^# >>> ai-harness account-pin >>>$' "$AP_RC")" "install appends one rc block"
assert_eq "true|0" "$(jq -r '"\(.enabled)|\(.rules | length)"' "$AP_DATA/account-pin.json")" "install turns the empty rule set on"
[[ ! -s "$AP_CACHE" ]] || fail "no rules leave the cache empty"
assert_eq "$AP_PLAIN_BEFORE" "$(ap_launch "$AP_W/p")" "with no rules claude runs as before install"
assert_eq "$AP_ORCA_BEFORE" "$(ap_launch "$AP_W/p" "${AP_ORCA[@]}")" "with no rules an Orca value is unchanged"
pass "C1 no rules keep the claude environment unchanged"

# C2: 규칙 폴더와 그 아래에서는 규칙 계정 폴더, 이름만 비슷한 형제 폴더는 걸리지 않는다. 캐시는 600 TSV.
ap_rules true "$AP_W/p=a@example.com"
assert_eq "$AP_W/p	$AP_A" "$(<"$AP_CACHE")" "the cache holds path<TAB>account folder"
assert_eq "600" "$(ap_mode "$AP_CACHE")" "the cache is private"
assert_eq "$AP_A" "$(ap_launch "$AP_W/p")" "the rule folder gets the pinned account"
assert_eq "$AP_A" "$(ap_launch "$AP_W/p/a/b")" "a subfolder gets the pinned account"
assert_eq "<default>" "$(ap_launch "$AP_W/p2")" "a sibling with a similar name is not pinned"
pass "C2 a rule pins its folder and everything below"

# C3: 규칙 폴더 안 저장소의 worktree(규칙 밖)와 그 하위 폴더에서도 같은 계정이 들어간다.
make_repo "$AP_W/p/repo"
git -C "$AP_W/p/repo" worktree add -q "$AP_T/wt-out" 2>/dev/null || fail "worktree add"
mkdir -p "$AP_T/wt-out/sub/dir"
assert_eq "$AP_A" "$(ap_launch "$AP_T/wt-out")" "a worktree outside the rule folder gets the pinned account"
assert_eq "$AP_A" "$(ap_launch "$AP_T/wt-out/sub/dir")" "a worktree subfolder gets the pinned account"
pass "C3 git worktrees of a pinned repository follow the rule"

# C4: 겹치는 규칙은 가장 긴 경로가 이기고, 저장 순서와 무관하다.
for order in fwd rev; do
  if [[ "$order" == fwd ]]; then ap_rules true "$AP_W/p=a@example.com" "$AP_W/p/x=b@example.com"
  else ap_rules true "$AP_W/p/x=b@example.com" "$AP_W/p=a@example.com"; fi
  assert_eq "$AP_B" "$(ap_launch "$AP_W/p/x/y")" "the longer rule wins ($order)"
  assert_eq "$AP_A" "$(ap_launch "$AP_W/p/z")" "the shorter rule covers the rest ($order)"
done
pass "C4 overlapping rules pick the longest folder"

# C5: 직접 준 CLAUDE_CONFIG_DIR는 그대로, Orca가 넣은 값(같은 ORCA_CLAUDE_INJECTED_CONFIG_DIR)은 규칙으로 덮는다.
assert_eq "$AP_T/own" "$(ap_launch "$AP_W/p" CLAUDE_CONFIG_DIR="$AP_T/own")" "an explicit CLAUDE_CONFIG_DIR is kept"
assert_eq "$AP_A" "$(ap_launch "$AP_W/p" "${AP_ORCA[@]}")" "an Orca-injected value is replaced by the rule"
assert_eq "$AP_T/orca-home" "$(ap_launch "$AP_W/q" "${AP_ORCA[@]}")" "outside the rules the Orca value stays"
assert_eq "$AP_T/own" "$(ap_launch "$AP_W/p" CLAUDE_CONFIG_DIR="$AP_T/own" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_T/orca-home")" "a value differing from the Orca one is explicit"
pass "C5 explicit config folders pass through, injected ones can be pinned"

# C6: 계정을 해제하고 같은 이메일로 다시 등록해 새 ID가 생겨도 resolve 뒤 새 계정 폴더가 들어간다.
ap_rules true "$AP_W/p=a@example.com"
ap_al unregister acme-a >/dev/null || fail "unregister acme-a"
ap_al register acme-a2 >/dev/null || fail "register acme-a2"
ap_signin acme-a2 a@example.com
ap_env python3 "$AP_PY" resolve >/dev/null || fail "resolve exits 0"
assert_eq "$(ap_home acme-a2)" "$(ap_launch "$AP_W/p")" "the re-registered account folder is used"
AP_A="$(ap_home acme-a2)"
pass "C6 rules follow the email across account re-registration"

# C7: 찾지 못한 계정·다시 로그인해야 하는 계정의 규칙은 캐시에서 빠져 기본 동작으로 실행한다.
ap_al register acme-c >/dev/null || fail "register acme-c"
mkdir -p "$AP_W/m" "$AP_W/n"
ap_rules true "$AP_W/m=zz@example.com" "$AP_W/n=acme-c" "$AP_W/p=a@example.com"
assert_eq "missing|needs_sign_in|ok" "$(ap_env python3 "$AP_PY" resolve | jq -r 'map(.status) | join("|")')" "resolve reports rule states"
assert_eq "<default>" "$(ap_launch "$AP_W/m")" "a missing account falls back to the default"
assert_eq "<default>" "$(ap_launch "$AP_W/n")" "an account needing sign-in falls back to the default"
assert_eq "1" "$(wc -l <"$AP_CACHE" | tr -d ' ')" "only resolved rules are cached"
pass "C7 unresolved rules fall back to the default behaviour"

# C9: 재개 제외 — 규칙 폴더 cwd에 고정 계정 config_dir인 세션은 '폴더에 고정된 계정 세션'으로 건너뛰고, 규칙 밖 같은 계정 세션은 재개한다.
jq -n --arg in "$AP_W/p/a" --arg out "$AP_W/q" --arg h "$AP_A" '[
  {kind: "agent", live: true, status: "idle", state: "idle", host_ref: "term_in", cwd: $in, config_dir: $h},
  {kind: "agent", live: true, status: "idle", state: "idle", host_ref: "term_out", cwd: $out, config_dir: $h}]' >"$AP_T/sessions.json"
AP_C9="$(HM_ACCOUNT_SWITCH_SESSIONS_FILE="$AP_T/sessions.json" ap_py 'import account_host, account_switch as S, json, os, time
h = account_host.detect(); acc = h.provider.list()["accounts"]
sent = []
class C:
    def valid_ref(self, r): return True
    def draft(self, r): return ""
    def send_resume(self, r, t): sent.append(r); return True
    def account_dialog(self, r): return False
    def dialog_after_send(self, r): return False
now = time.time()
st = {"switch_id": "x", "last_switch_at": now, "resume": {"switch_id": "x", "targets": ["term_in", "term_out"]}}
cfg = {"primary": "a@example.com", "secondaries": ["b@example.com"]}
S.resume(cfg, st, C(), acc, S.collect_sessions(None), os.environ["HARNESS_METRICS_DIR"], now)
print(json.dumps({"sent": sent, "skipped": st["resume"]["skipped"]}, ensure_ascii=False, sort_keys=True))')"
assert_eq '{"sent": ["term_out"], "skipped": {"term_in": "폴더에 고정된 계정 세션"}}' "$AP_C9" "pinned sessions are not resumed"
pass "C9 auto switching does not resume sessions pinned by folder"

# C10: shim을 /bin/sh·/bin/bash로 직접 실행해도 C2·C4와 같고, sh -n을 통과하며 rc 블록은 bash --norc로 source된다.
sh -n "$AP_SHIM" || fail "the shim passes sh -n"
ap_rules true "$AP_W/p=a@example.com" "$AP_W/p/x=b@example.com"
for interp in /bin/sh /bin/bash; do
  for pair in "p/a/b=$AP_A" "p/x/y=$AP_B" "p/z=$AP_A" "p2=<default>"; do
    : >"$AP_ENVLOG"
    # shellcheck disable=SC2016  # 안쪽 셸이 펼친다
    ap_env bash -c 'cd "$1" && "$2" "$3" --version' _ "$AP_W/${pair%%=*}" "$interp" "$AP_SHIM" >/dev/null 2>&1 || fail "$interp runs the shim"
    assert_eq "${pair#*=}" "$(tail -n 1 "$AP_ENVLOG" | cut -d' ' -f1)" "$interp in ${pair%%=*}"
  done
done
# shellcheck disable=SC2016  # $1·$PATH는 안쪽 bash가 펼친다
assert_contains "$(ap_env /bin/bash --norc -c '. "$1" && printf %s "$PATH"' _ "$AP_RC")" "$AP_DATA/account-pin/bin" "the rc block sources under bash --norc"
pass "C10 the shim runs under /bin/sh and bash 3.2"

# C11: account-local과 함께 설치하면 규칙이 안 걸리는 폴더는 account-local 현재 계정, 걸리면 규칙 계정이다. rc 블록 순서와 무관하다.
for order in pin-first local-first; do
  ap_sh uninstall >/dev/null 2>&1; ap_env bash "$ROOT/scripts/account-local.sh" uninstall >/dev/null 2>&1
  cp "$AP_T/rc.before" "$AP_RC"  # 앞 순서의 블록을 넣은 순서와 다르게 지운 구분 개행을 되돌린다(C8이 지우는 순서를 따로 본다)
  if [[ "$order" == pin-first ]]; then ap_sh install >/dev/null 2>&1; ap_env bash "$ROOT/scripts/account-local.sh" install >/dev/null 2>&1
  else ap_env bash "$ROOT/scripts/account-local.sh" install >/dev/null 2>&1; ap_sh install >/dev/null 2>&1; fi
  ap_rules true "$AP_W/p=b@example.com"
  ap_al select acme-a2 >/dev/null || fail "select acme-a2"
  assert_eq "$AP_A" "$(ap_launch "$AP_W/q")" "unpinned folders use the account-local current account ($order)"
  assert_eq "$AP_B" "$(ap_launch "$AP_W/p")" "pinned folders use the rule account ($order)"
  assert_eq "$AP_B" "$(ap_launch "$AP_W/p" ORCA_TERMINAL_HANDLE=term_x)" "an Orca terminal without a value is pinned ($order)"
  # 직접 실행한 account-local shim도 pin 판정을 먼저 거친다(서로 부르며 도는 루프 없음).
  : >"$AP_ENVLOG"
  # shellcheck disable=SC2016  # 안쪽 셸이 펼친다
  ap_env bash -c 'cd "$1" && "$2" --version' _ "$AP_W/p" "$AP_DATA/account-local/bin/claude" >/dev/null 2>&1 || fail "the account-local shim runs"
  assert_eq "$AP_B" "$(tail -n 1 "$AP_ENVLOG" | cut -d' ' -f1)" "the account-local shim hands over to the pin shim ($order)"
  assert_eq "1" "$(wc -l <"$AP_ENVLOG" | tr -d ' ')" "the real claude runs exactly once ($order)"
done
pass "C11 the pin shim coexists with the account-local shim"

# C8: 끄면 shim·블록이 사라지고 rc가 바이트 단위로 같다. account-local 블록은 남는다. 새로 만든 rc는 지워지고, 링크 rc는 링크로 남는다.
# 마지막 C11 순서는 account-local → pin이다. 나중에 넣은 블록부터 지우면 구분 개행까지 바이트 그대로 돌아온다.
ap_sh uninstall >/dev/null 2>&1
ap_env bash "$ROOT/scripts/account-local.sh" uninstall >/dev/null 2>&1
cmp -s "$AP_RC" "$AP_T/rc.before" || fail "both removed restore the rc byte for byte"
ap_env bash "$ROOT/scripts/account-local.sh" install >/dev/null 2>&1
cp "$AP_RC" "$AP_T/rc.with-local"
ap_sh install >/dev/null 2>&1
AP_OUT="$(ap_sh uninstall 2>&1)" || fail "uninstall exits 0 ($AP_OUT)"
cmp -s "$AP_RC" "$AP_T/rc.with-local" || fail "uninstall leaves the account-local block alone"
assert_not_file "$AP_SHIM"
assert_not_file "$AP_CACHE"
assert_eq "false|1" "$(jq -r '"\(.enabled)|\(.rules | length)"' "$AP_DATA/account-pin.json")" "uninstall keeps the rules turned off"
ap_env bash "$ROOT/scripts/account-local.sh" uninstall >/dev/null 2>&1
cmp -s "$AP_RC" "$AP_T/rc.before" || fail "the rc is back to the original"
printf 'export A=1\n' >"$AP_T/dotfile-rc"
cp "$AP_T/dotfile-rc" "$AP_T/dotfile-rc.before"
ln -s "$AP_T/dotfile-rc" "$AP_T/linked-rc"
HM_ACCOUNT_PIN_RC_SAVE="$AP_RC"; AP_RC="$AP_T/linked-rc"
ap_sh install >/dev/null 2>&1; ap_sh uninstall >/dev/null 2>&1
[[ -L "$AP_RC" ]] || fail "a linked rc stays a link"
cmp -s "$AP_T/dotfile-rc" "$AP_T/dotfile-rc.before" || fail "the linked rc target is byte-identical"
AP_RC="$AP_T/fresh-rc"
ap_sh install >/dev/null 2>&1; ap_sh uninstall >/dev/null 2>&1
assert_not_file "$AP_RC"
AP_RC="$AP_T/readonly-rc"
printf 'export A=1\n' >"$AP_RC"; chmod 444 "$AP_RC"
if AP_OUT="$(ap_sh install 2>&1)"; then fail "install fails when the rc is read-only ($AP_OUT)"; fi
assert_contains "$AP_OUT" "쓰지 못했습니다" "a read-only rc is reported"
assert_not_file "$AP_SHIM"
assert_eq "export A=1" "$(<"$AP_RC")" "a read-only rc is untouched"
assert_eq "false" "$(jq -r '.enabled' "$AP_DATA/account-pin.json")" "a failed install does not turn the rules on"
chmod 644 "$AP_RC"
AP_RC="$HM_ACCOUNT_PIN_RC_SAVE"
assert_eq "$AP_PLAIN_BEFORE" "$(ap_launch "$AP_W/p")" "after uninstall claude runs as before"
pass "C8 turning off removes the shim and rc block exactly"

# 보드: GET 상태(missing·needs_sign_in·셸 경고), POST 검사·켜기·끄기, 토큰, 템플릿 문구.
AP_PORT="$(free_port)"
ap_board() {
  ap_env env -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN JIRA_BASE_URL= BOARD_JIRA_URL= \
    HARNESS_CLAUDE_PROJECTS_DIR="$AP_T/projects" BOARD_CLAUDE_PROFILE_GLOBS= \
    BOARD_PORT="$AP_PORT" BOARD_NO_BROWSER=1 BOARD_IDLE_EXIT=0 bash "$ROOT/scripts/board/board.sh" "$@"
}
AP_URL="$(ap_board open | jq -r '.url')"
AP_TOKEN="${AP_URL#*t=}"
AP_B="http://127.0.0.1:$AP_PORT"
track_test_process "$(jq -r '.pid' "$AP_DATA/board/server.json")"
ap_post() { curl -s -w '\n%{http_code}' -X POST -H "Origin: $AP_B" -d "$1" "$AP_B/settings/account-pin"; }
ap_get() { curl -s "$AP_B/settings/account-pin?t=$AP_TOKEN"; }
ap_body() { jq -cn --arg t "$AP_TOKEN" --argjson e "$1" --argjson r "$2" '{t: $t, enabled: $e, rules: $r}'; }

# C7(보드): 규칙별 상태와 고를 계정 목록.
ap_rules false "$AP_W/m=zz@example.com" "$AP_W/n=acme-c" "$AP_W/p=a@example.com"
AP_GET="$(ap_get)"
assert_eq "true|false|false|missing,needs_sign_in,ok" "$(jq -r '"\(.supported)|\(.enabled)|\(.installed)|\(.rules | map(.status) | join(","))"' <<<"$AP_GET")" "GET reports support and rule states"
assert_contains "$(jq -r '.accounts | map(.name) | join(",")' <<<"$AP_GET")" "a@example.com" "GET lists accounts to pick"
assert_eq "403" "$(tail -n 1 <<<"$(curl -s -w '\n%{http_code}' -X POST -H "Origin: $AP_B" -d '{"enabled":true,"rules":[]}' "$AP_B/settings/account-pin")")" "POST needs the token"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg p "$AP_W/nope" '[{path: $p, account: "a@example.com"}]')")")"
assert_eq "400|path|0" "$(tail -n 1 <<<"$AP_RES")|$(sed '$d' <<<"$AP_RES" | jq -r '"\(.field)|\(.index)"')" "a missing folder is a field error"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg p "$AP_W/p" '[{path: $p, account: "a@example.com"}, {path: ($p + "/"), account: "b@example.com"}]')")")"
assert_eq "400|path|1" "$(tail -n 1 <<<"$AP_RES")|$(sed '$d' <<<"$AP_RES" | jq -r '"\(.field)|\(.index)"')" "a duplicate folder is a field error"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg p "$AP_W/p" '[{path: "relative/x", account: "a@example.com"}]')")")"
assert_eq "400" "$(tail -n 1 <<<"$AP_RES")" "a relative path is refused"
assert_eq "false" "$(jq -r '.enabled' "$AP_DATA/account-pin.json")" "refused saves write nothing"
# 읽기 전용 rc면 켜기가 실패로 보이고 켜짐으로 남지 않는다.
chmod 444 "$AP_RC"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg p "$AP_W/p" '[{path: $p, account: "a@example.com"}]')")")"
chmod 644 "$AP_RC"
assert_eq "500|false" "$(tail -n 1 <<<"$AP_RES")|$(sed '$d' <<<"$AP_RES" | jq -r '.ok')" "a read-only rc fails the board install"
assert_contains "$(sed '$d' <<<"$AP_RES" | jq -r '.install.output')" "쓰지 못했습니다" "the install output names the rc failure"
# 화면은 실패면 원인('오류:' 줄)까지 보이고, 성공이면 마지막 줄만 보인다.
if command -v node >/dev/null 2>&1; then
  AP_FN="$(sed -n '/function pinMsgLines(/,/^  }$/p' "$ROOT/scripts/board/template.html")"
  assert_contains "$AP_FN" "function pinMsgLines(" "the template has pinMsgLines"
  AP_OUT="$(AP_JS="$AP_FN" AP_MSG="$(sed '$d' <<<"$AP_RES" | jq -r '.install.output')" node -e 'eval(process.env.AP_JS + `
    console.log(JSON.stringify([pinMsgLines(process.env.AP_MSG, false), pinMsgLines("a\\nb\\n", true)]));`)')"
  assert_contains "$(jq -r '.[0] | join("|")' <<<"$AP_OUT")" "오류: 셸 설정 파일에 PATH 설정을 쓰지 못했습니다" "a failed install shows the cause line"
  assert_contains "$(jq -r '.[0] | join("|")' <<<"$AP_OUT")" "설치를 되돌렸습니다" "a failed install still shows the rollback line"
  assert_eq "b" "$(jq -r '.[1] | join("|")' <<<"$AP_OUT")" "a successful install shows only the last line"
fi
assert_not_file "$AP_SHIM"
assert_eq "false" "$(jq -r '.enabled' "$AP_DATA/account-pin.json")" "a failed board install stays off"
cmp -s "$AP_RC" "$AP_T/rc.before" || fail "a failed board install leaves the rc alone"
# 켜기: shim·rc 설치, 규칙 실경로 저장, 캐시.
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg p "$AP_W/p/../p" '[{path: $p, account: "a@example.com"}]')")")"
assert_eq "200" "$(tail -n 1 <<<"$AP_RES")" "enabling through the board"
assert_contains "$(sed '$d' <<<"$AP_RES" | jq -r '.message')" "새 터미널부터" "enabling explains when it applies"
assert_file "$AP_SHIM"
assert_eq "1" "$(grep -c '^# >>> ai-harness account-pin >>>$' "$AP_RC")" "enabling adds the rc block"
assert_eq "$AP_W/p" "$(jq -r '.rules[0].path' "$AP_DATA/account-pin.json")" "paths are stored as real paths"
assert_eq "600" "$(ap_mode "$AP_DATA/account-pin.json")" "the settings file is private"
assert_eq "$AP_A" "$(ap_launch "$AP_W/p/a")" "a board-saved rule pins claude"
# C6(보드): ID가 바뀌면 GET이 캐시를 다시 쓴다.
ap_al unregister acme-a2 >/dev/null; ap_al register acme-a3 >/dev/null; ap_signin acme-a3 a@example.com
assert_eq "ok" "$(ap_get | jq -r '.rules[0].status')" "GET resolves the re-registered account"
assert_eq "$(ap_home acme-a3)" "$(ap_launch "$AP_W/p/a")" "GET rewrites the cache after an ID change"
# C12: rc의 claude 함수가 shim보다 먼저 불리면 GET이 경고한다.
assert_eq "null" "$(ap_get | jq -r '.shell_warning')" "no shell warning when the shim resolves"
cp "$AP_RC" "$AP_T/rc.pre-func"
printf 'claude() { command claude "$@"; }\n' >>"$AP_RC"
assert_contains "$(ap_get | jq -r '.shell_warning')" "function" "a claude shell function is reported"
cp "$AP_T/rc.pre-func" "$AP_RC"
# 끄기: shim·rc 블록 제거, 규칙은 남음.
AP_RES="$(ap_post "$(ap_body false "$(jq -c '.rules' "$AP_DATA/account-pin.json")")")"
assert_eq "200" "$(tail -n 1 <<<"$AP_RES")" "disabling through the board"
assert_not_file "$AP_SHIM"
assert_not_file "$AP_CACHE"
cmp -s "$AP_RC" "$AP_T/rc.before" || fail "disabling restores the rc"
assert_eq "false|1" "$(ap_get | jq -r '"\(.enabled)|\(.rules | length)"')" "disabling keeps the rules"
ap_board stop >/dev/null 2>&1 || true
AP_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$AP_TPL" "'폴더별 계정 고정'" "the template has the section"
assert_contains "$AP_TPL" "이 규칙은 건너뛰고 기본 계정으로 실행합니다." "the template explains skipped rules"
assert_contains "$AP_TPL" "'계정을 찾지 못함'" "the template marks missing accounts"
assert_contains "$AP_TPL" "'다시 로그인 필요'" "the template marks accounts needing sign-in"
assert_contains "$AP_TPL" "셸 함수·alias가 앞서 있으면 고정이 반영되지 않습니다." "the template shows the shell warning"
assert_contains "$AP_TPL" "계정 제공자가 없어 쓸 수 없습니다." "the template has the unsupported notice"
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'account-pin.sh" refresh' "session start refreshes the pin shim"
pass "C7 C12 board API and personal tab for folder pins"

# 계정 제공자가 없으면 GET은 지원 안 함, POST는 409.
AP_EMPTY="$AP_T/empty-data"; mkdir -p "$AP_EMPTY"
AP_NOPROV="$(ap_env HARNESS_METRICS_DIR="$AP_EMPTY" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import account_pin
print(str(account_pin.view()["supported"]).lower(), account_pin.save_request(dict(enabled=True, rules=[]))[0])' "$ROOT/scripts/board")"
assert_eq "false 409" "$AP_NOPROV" "no provider means unsupported and saving is refused"
assert_not_file "$AP_EMPTY/account-pin.json"
pass "no account provider means the section is unsupported"

# 문서와 식별자.
AP_DOC="$(<"$ROOT/docs/configuration.md")"
assert_contains "$AP_DOC" '<a id="account-pin"></a>' "configuration has the account-pin section"
assert_contains "$AP_DOC" "scripts/account-pin.sh uninstall" "configuration documents removal"
assert_contains "$(<"$ROOT/docs/privacy.md")" "account-pin/homes.tsv" "privacy documents the cache"
assert_contains "$(cat "$ROOT"/changelog.d/913-*.md "$ROOT/CHANGELOG.md" 2>/dev/null || true)" "#913" "changelog records folder pins"
AP_FRAG=""
for f in "$ROOT"/changelog.d/913-*.md; do if [[ -f "$f" ]]; then AP_FRAG="$f"; fi; done
bash "$ROOT/scripts/identifier-scan.sh" "$AP_PY" "$AP_SCRIPT" "$ROOT/tests/board-account-pin.sh" "$ROOT/docs/configuration.md" "$ROOT/docs/privacy.md" \
  ${AP_FRAG:+"$AP_FRAG"} >/dev/null || fail "identifier scan passes"
pass "C13 docs and identifier scan"

finish_tests
