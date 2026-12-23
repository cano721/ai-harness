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
    HOME="$AP_HOME" PATH="$AP_BASE_PATH" HARNESS_METRICS_DIR="$AP_DATA" HARNESS_CLAUDE_SETTINGS="$AP_T/claude-settings.json" HARNESS_CLAUDE_JSON="$AP_T/claude.json" \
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

# C7: 찾지 못한 계정·다시 로그인해야 하는 계정의 규칙은 캐시에서 빠지고, 그 폴더에서는 claude 실행을 거부한다(기본 계정으로 넘어가지 않는다).
ap_al register acme-c >/dev/null || fail "register acme-c"
mkdir -p "$AP_W/m" "$AP_W/n"
ap_rules true "$AP_W/m=zz@example.com" "$AP_W/n=acme-c" "$AP_W/p=a@example.com"
assert_eq "missing|needs_sign_in|ok" "$(ap_env python3 "$AP_PY" resolve | jq -r 'map(.status) | join("|")')" "resolve reports rule states"
assert_eq "" "$(ap_launch "$AP_W/m")" "a missing account refuses to run claude"
assert_eq "0" "$(wc -l <"$AP_ENVLOG" | tr -d ' ')" "the real claude is not run for a missing account"
assert_eq "" "$(ap_launch "$AP_W/n")" "an account needing sign-in refuses to run claude"
assert_eq "0" "$(wc -l <"$AP_ENVLOG" | tr -d ' ')" "the real claude is not run for an account needing sign-in"
assert_eq "1" "$(wc -l <"$AP_CACHE" | tr -d ' ')" "only resolved rules are cached"
pass "C7 unresolved rules refuse to run instead of falling back"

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

# C9b(#1322): 묶음 규칙의 home은 전환된 활성 계정이라, 그 폴더 세션은 전환으로 끊긴 세션이다 — 고정 제외 없이 재개 판정을 따른다.
AP_C9B="$(AP_P="$AP_W/p" AP_H="$AP_A" ap_py 'import account_switch as S, os, json
p = os.environ["AP_P"]; h = os.environ["AP_H"]
item = {"cwd": p, "config_dir": h}
single = [{"path": p, "account": "a@example.com", "status": "ok", "home": h}]
group = [{"path": p, "accounts": "switch", "status": "ok", "home": h}]
print(json.dumps([S.pinned_reason(item, single), S.pinned_reason(item, group)], ensure_ascii=False))')"
assert_eq '["폴더에 고정된 계정 세션", null]' "$AP_C9B" "only single-account rules exclude sessions from resume"
pass "C9b sessions under a group rule are still resumed"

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
assert_contains "$AP_TPL" "이 폴더에서는 claude를 실행하지 않습니다. 다시 로그인하거나 규칙을 고치십시오." "the template explains refused rules"
assert_contains "$AP_TPL" "계정 목록을 읽지 못해 마지막 캐시를 따릅니다." "the template explains unknown rules"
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
assert_contains "$(cat "$ROOT"/changelog.d/913-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null || true)" "#913" "changelog records folder pins"
AP_FRAG=""
for f in "$ROOT"/changelog.d/913-*.md; do if [[ -f "$f" ]]; then AP_FRAG="$f"; fi; done
bash "$ROOT/scripts/identifier-scan.sh" "$AP_PY" "$AP_SCRIPT" "$ROOT/tests/board-account-pin.sh" "$ROOT/docs/configuration.md" "$ROOT/docs/privacy.md" \
  ${AP_FRAG:+"$AP_FRAG"} >/dev/null || fail "identifier scan passes"
pass "C13 docs and identifier scan"

# ---- 계정 묶음 규칙(#1054) ----
# 계정 a(기본)·b(보조)를 묶음으로, p(acme-p)를 묶음 밖 개인 계정으로 둔다. 사용량은 자체 계정 제공자의 상태 표시줄 기록(usage/<id>.json)으로 준다.
ap_al register acme-p >/dev/null || fail "register acme-p"
ap_signin acme-p p@example.com
AP_A="$(ap_home acme-a3)"; AP_B="$(ap_home acme-b)"; AP_P="$(ap_home acme-p)"
mkdir -p "$AP_W/g/sub" "$AP_W/s" "$AP_W/one"
ap_usage() { # 계정 id, 사용량(숫자, 비우면 기록 지움)
  local f="$AP_DATA/account-local/usage/$1.json"
  mkdir -p "${f%/*}"
  if [[ -z "$2" ]]; then rm -f "$f"; return; fi
  jq -n --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson u "$2" '{at: $at, five_hour: {used_percentage: $u}}' >"$f"
}
ap_active() { jq -n --arg id "$1" '{id: $id}' >"$AP_DATA/account-local/current.json"; }
jq -n '{enabled: false, primary: "a@example.com", secondaries: ["b@example.com"], switch_at: 80, secondary_max: 90, return_below: 30,
  min_hold_minutes: 60, defer_when_busy: false, resume: false}' >"$AP_DATA/account-switch.json"
ap_group_rules() { # 목록 묶음(g)·자동 전환 묶음(s)·단일 규칙(one)을 켜고 resolve로 캐시를 쓴다
  jq -n --arg g "$AP_W/g" --arg s "$AP_W/s" --arg o "$AP_W/one" '{enabled: true, rules: [
    {path: $g, accounts: ["a@example.com", "b@example.com"]}, {path: $s, accounts: "switch"}, {path: $o, account: "a@example.com"}]}' >"$AP_DATA/account-pin.json"
  ap_env python3 "$AP_PY" resolve
}
ap_line() { awk -F'\t' -v p="$1" '$1 == p {print $2}' "$AP_CACHE"; }

# G1(A1): validate가 "switch"와 계정 목록을 받고, account+accounts 동시·빈 목록·중복·51번째 규칙은 오류다. 단일 규칙 설정은 load→save 뒤 같다.
AP_G1="$(ap_py "import account_pin as P, json
ok, err = P.validate({'enabled': True, 'rules': [{'path': '$AP_W/g', 'accounts': ['a@example.com', 'b@example.com']}, {'path': '$AP_W/s', 'accounts': 'switch'}]})
bad = [P.validate({'rules': [dict(path='$AP_W/g', **r)]})[1] for r in ({'account': 'a@example.com', 'accounts': 'switch'}, {'accounts': []}, {'accounts': ['a@example.com', 'A@example.com']}, {'accounts': 'all'})]
many = P.validate({'rules': [{'path': '$AP_W/g', 'account': 'a@example.com'}] * 51})[1]
print(json.dumps({'rules': ok['rules'], 'err': err, 'bad': [(b['field'], b['index']) for b in bad], 'many': many['field']}))")"
assert_eq "[{\"path\":\"$AP_W/g\",\"accounts\":[\"a@example.com\",\"b@example.com\"]},{\"path\":\"$AP_W/s\",\"accounts\":\"switch\"}]" "$(jq -c '.rules' <<<"$AP_G1")" "group rules are accepted as saved"
assert_eq "null" "$(jq -c '.err' <<<"$AP_G1")" "group rules have no error"
assert_eq '[["accounts",0],["accounts",0],["accounts",0],["accounts",0]]' "$(jq -c '.bad' <<<"$AP_G1")" "both keys, an empty list, duplicates and a bad value are field errors"
assert_eq "rules" "$(jq -r '.many' <<<"$AP_G1")" "a 51st rule is refused"
jq -n --arg p "$AP_W/p" '{enabled: true, rules: [{path: $p, account: "a@example.com"}]}' >"$AP_DATA/account-pin.json"
jq -S . "$AP_DATA/account-pin.json" >"$AP_T/single.before"
ap_py 'import account_pin as P; P.save(P.load())'
assert_eq "$(<"$AP_T/single.before")" "$(jq -S . "$AP_DATA/account-pin.json")" "a single-account config is unchanged by load and save"
pass "G1 group rule format and validation"

# G2(A2·A3·A4): 활성이 묶음 안이면 그 계정, 밖이면 switch_at 미만 primary → secondary_max 미만 첫 secondary, 없으면 primary + fallback.
ap_usage acme-a3 50; ap_usage acme-b 10; ap_usage acme-p 0
ap_active acme-b
AP_RES="$(ap_group_rules)"
assert_eq "ok|ok|ok" "$(jq -r 'map(.status) | join("|")' <<<"$AP_RES")" "all rules resolve"
assert_eq "$AP_B|$AP_B|$AP_A" "$(ap_line "$AP_W/g")|$(ap_line "$AP_W/s")|$(ap_line "$AP_W/one")" "an active member is kept for both group kinds (A2)"
assert_eq "b@example.com|active" "$(jq -r '.[0].chosen' <<<"$AP_RES")|$(ap_py 'import account_pin as P, account_host; l = account_host.detect().provider.list(); print(P.resolve(P.load(), l["accounts"], l["active"])[0]["pick"])')" "the chosen account is reported"
assert_eq "$AP_W/g	$AP_A
$AP_W/g	$AP_B
$AP_W/s	$AP_A
$AP_W/s	$AP_B" "$(<"$AP_DATA/account-pin/groups.tsv")" "groups.tsv lists each member folder per group rule"
assert_eq "600" "$(ap_mode "$AP_DATA/account-pin/groups.tsv")" "groups.tsv is private"
assert_not_file "$AP_DATA/account-pin/fallback.tsv"
ap_active acme-p
ap_group_rules >/dev/null
assert_eq "$AP_A|$AP_A" "$(ap_line "$AP_W/g")|$(ap_line "$AP_W/s")" "outside the group the primary under switch_at is used (A3)"
ap_usage acme-a3 85
ap_group_rules >/dev/null
assert_eq "$AP_B|$AP_B" "$(ap_line "$AP_W/g")|$(ap_line "$AP_W/s")" "a primary at switch_at gives the first usable secondary (A3)"
ap_usage acme-b 95
AP_RES="$(ap_group_rules)"
assert_eq "fallback|fallback|ok" "$(jq -r 'map(.status) | join("|")' <<<"$AP_RES")" "no usable member is a fallback (A4)"
assert_eq "$AP_A|$AP_A" "$(ap_line "$AP_W/g")|$(ap_line "$AP_W/s")" "the fallback runs the primary (A4)"
assert_eq "$AP_W/g
$AP_W/s" "$(<"$AP_DATA/account-pin/fallback.tsv")" "fallback.tsv lists the warned rules"
ap_usage acme-b ""
assert_eq "fallback" "$(ap_group_rules | jq -r '.[0].status')" "an unknown secondary usage is not picked (A4)"
jq '.primary = "zz@example.com"' "$AP_DATA/account-switch.json" >"$AP_T/sw.json" && mv "$AP_T/sw.json" "$AP_DATA/account-switch.json"
assert_eq "fallback" "$(ap_group_rules | jq -r '.[1].status')" "a switch group without its primary falls back to a signed-in secondary"
jq '.primary = "a@example.com"' "$AP_DATA/account-switch.json" >"$AP_T/sw.json" && mv "$AP_T/sw.json" "$AP_DATA/account-switch.json"
pass "G2 group rules pick the active member, then the switcher's choice, else the primary"

# G3(A4·A5·A6): shim은 python3·account_pin.py 없이(PATH에 git과 가짜 claude만) 캐시만으로 정한다. /bin/sh·/bin/bash 둘 다.
ap_sh install >/dev/null 2>&1 || fail "install for group rules"
ap_usage acme-a3 50; ap_usage acme-b 10; ap_active acme-p
ap_group_rules >/dev/null
AP_MIN="$AP_T/minbin"; mkdir -p "$AP_MIN"
ln -sf "$(command -v git)" "$AP_MIN/git"
# shellcheck disable=SC2016  # 가짜 claude가 실행 때 펼친다
printf '#!/bin/sh\necho "${CLAUDE_CONFIG_DIR:-<default>} $*" >>"%s"\n' "$AP_ENVLOG" >"$AP_MIN/claude"; chmod +x "$AP_MIN/claude"
ap_min() { # 폴더 interp [변수=값...] → 받은 CLAUDE_CONFIG_DIR, stderr는 $AP_T/shim.err
  local dir="$1" interp="$2"; shift 2
  : >"$AP_ENVLOG"
  (cd "$dir" && env -i PATH="$AP_MIN" ${GIT_EXEC_PATH:+GIT_EXEC_PATH="$GIT_EXEC_PATH"} "$@" "$interp" "$AP_SHIM" --version) >/dev/null 2>"$AP_T/shim.err" || fail "$interp runs the shim in $dir"
  tail -n 1 "$AP_ENVLOG" | cut -d' ' -f1
}
for interp in /bin/sh /bin/bash; do
  assert_eq "$AP_A" "$(ap_min "$AP_W/g/sub" "$interp")" "$interp: the cached group folder without python3"
  assert_eq "<default>" "$(ap_min "$AP_W/q" "$interp")" "$interp: outside the rules nothing changes"
  assert_eq "$AP_A" "$(ap_min "$AP_W/g" "$interp" CLAUDE_CONFIG_DIR="$AP_P")" "$interp: a non-member CLAUDE_CONFIG_DIR is replaced (A6)"
  assert_contains "$(<"$AP_T/shim.err")" "계정 묶음 밖이라 묶음 계정" "$interp: the replacement is reported on stderr"
  assert_eq "1" "$(grep -c . "$AP_T/shim.err")" "$interp: one stderr line"
  assert_eq "$AP_B" "$(ap_min "$AP_W/g" "$interp" CLAUDE_CONFIG_DIR="$AP_B")" "$interp: a member CLAUDE_CONFIG_DIR is kept (A6)"
  [[ ! -s "$AP_T/shim.err" ]] || fail "$interp: a kept member folder is silent"
  assert_eq "$AP_P" "$(ap_min "$AP_W/one" "$interp" CLAUDE_CONFIG_DIR="$AP_P")" "$interp: a single rule keeps an explicit value"
done
ap_usage acme-a3 85; ap_usage acme-b 95
ap_group_rules >/dev/null
for interp in /bin/sh /bin/bash; do
  assert_eq "$AP_A" "$(ap_min "$AP_W/g" "$interp")" "$interp: the fallback runs the primary"
  assert_contains "$(<"$AP_T/shim.err")" "사용량 기준으로 고를 계정이 없어" "$interp: the fallback warns on stderr (A4)"
done
assert_eq "$AP_A" "$(ap_launch "$AP_W/one")" "the single rule still pins through the rc block"
pass "G3 the shim resolves group rules from the cache only, under /bin/sh and bash"

# G4(A7): 규칙 폴더 밖의 무인 clone도 HM_ACCOUNT_PIN_PATH(원본 저장소)로 묶음 계정을 받는다. hm_account_pin_env가 PATH 맨 앞에 shim을 둔다.
ap_usage acme-a3 50; ap_usage acme-b 10
ap_group_rules >/dev/null
make_repo "$AP_W/g/repo"
make_repo "$AP_T/clone"
assert_eq "<default>" "$(ap_min "$AP_T/clone" /bin/sh)" "a clone outside the rules is not pinned by itself"
assert_eq "$AP_A" "$(ap_min "$AP_T/clone" /bin/sh HM_ACCOUNT_PIN_PATH="$AP_W/g/repo")" "HM_ACCOUNT_PIN_PATH pins the clone to the group"
assert_eq "$AP_A" "$(ap_min "$AP_T/clone" /bin/sh HM_ACCOUNT_PIN_PATH="$AP_W/g/repo" CLAUDE_CONFIG_DIR="$AP_P")" "an inherited non-member folder is replaced in the clone"
# shellcheck disable=SC2016  # 안쪽 bash가 펼친다
AP_ENVOUT="$(ap_env PATH="/usr/bin:/bin" bash -c '. "$1"; hm_account_pin_env "$2"; printf "%s|%s" "${PATH%%:*}" "$HM_ACCOUNT_PIN_PATH"' _ "$ROOT/scripts/lib.sh" "$AP_W/g/repo")"
assert_eq "$AP_DATA/account-pin/bin|$AP_W/g/repo" "$AP_ENVOUT" "hm_account_pin_env exports the path and puts the shim first"
# autofix는 자기 claude를 띄우지 않는다 — 실행은 이슈 감시(issue-auto) worker가 한다(#1197).
for f in issue-auto harvest-auto auto-merge; do
  assert_contains "$(<"$ROOT/scripts/$f.sh")" 'hm_account_pin_env "$' "$f runs claude through hm_account_pin_env"
done
pass "G4 unattended clones follow group rules through HM_ACCOUNT_PIN_PATH"

# G5(A9): 자동 전환기 실행 사이에 활성 계정이 묶음 밖으로 바뀌면 manual 다음에 pin_outside, outside.json이 생기고 보드·session-start가 알린다.
ap_run_switch() {
  ap_py 'import account_host, account_switch as S, os, time
cfg, err = S.validate(S.load_settings())
cfg["enabled"] = True
S._run_locked(cfg, account_host.detect(), os.environ["HARNESS_METRICS_DIR"], time.time())'
}
AP_OUTSIDE="$AP_DATA/account-pin/outside.json"
ap_active acme-b; ap_run_switch
assert_not_file "$AP_OUTSIDE"
ap_active acme-p; ap_run_switch
assert_file "$AP_OUTSIDE"
assert_eq "600" "$(ap_mode "$AP_OUTSIDE")" "outside.json is private"
assert_eq "manual|pin_outside" "$(tail -n 2 "$AP_DATA/account-switch/history.jsonl" | jq -rs 'map(.kind) | join("|")')" "the manual switch is followed by pin_outside"
assert_eq "acme-p" "$(tail -n 1 "$AP_DATA/account-switch/history.jsonl" | jq -r '.to')" "pin_outside names the account by label"
case "$(<"$AP_DATA/account-switch/history.jsonl")$(<"$AP_OUTSIDE")" in *p@example.com*) fail "the raw email is not recorded" ;; esac
assert_eq "acme-p" "$(ap_py 'import account_pin, json; print(account_pin.view()["outside"]["to"])')" "the board view carries outside"
AP_SS="$(printf '{}' | ap_env HM_UPDATE_RELEASE_URL="file://$ROOT/release.json" HM_FEATURE_RUNS_DIR="$AP_T/runs" bash "$ROOT/scripts/session-start.sh" 2>/dev/null || true)"
assert_contains "$(jq -r '.systemMessage // ""' <<<"$AP_SS")" "활성 계정이 묶음 밖(acme-p)으로 바뀌었습니다. 묶음 규칙을 건 경로(회사 경로 등)는 계속 묶음 계정으로 돕니다." "session start shows the notice"
assert_eq "$AP_A" "$(ap_line "$AP_W/g")" "the group path keeps the group account"
ap_active acme-a3; ap_run_switch
assert_not_file "$AP_OUTSIDE"
assert_eq "null" "$(ap_py 'import account_pin, json; print(json.dumps(account_pin.view()["outside"]))')" "the board notice is gone after returning"
pass "G5 a manual switch outside the group is recorded and announced"

# G6(A10): 보드 POST가 accounts를 저장하고 GET이 구성원·고른 계정·상태를 낸다. 단일 규칙 편집은 그대로다. 템플릿 문구.
AP_PORT="$(free_port)"
AP_URL="$(ap_board open | jq -r '.url')"
AP_TOKEN="${AP_URL#*t=}"
AP_B="http://127.0.0.1:$AP_PORT"
track_test_process "$(jq -r '.pid' "$AP_DATA/board/server.json")"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg g "$AP_W/g" --arg s "$AP_W/s" --arg o "$AP_W/one" '[{path: $g, accounts: ["b@example.com", "a@example.com"]}, {path: $s, accounts: "switch"}, {path: $o, account: "a@example.com"}]')")")"
assert_eq "200" "$(tail -n 1 <<<"$AP_RES")" "saving group rules through the board"
assert_eq '["b@example.com","a@example.com"]|"switch"|"a@example.com"' "$(jq -r '.rules | map(.accounts // .account | tojson) | join("|")' "$AP_DATA/account-pin.json")" "the board stores accounts and account"
AP_GET="$(ap_get)"
assert_eq "ok|b@example.com,a@example.com|a@example.com" "$(jq -r '.rules[0] | "\(.status)|\(.members | map(.name) | join(","))|\(.chosen)"' <<<"$AP_GET")" "GET shows members and the chosen account"
assert_eq "a@example.com" "$(jq -r '.rules[2].account' <<<"$AP_GET")" "a single rule keeps its shape"
AP_RES="$(ap_post "$(ap_body true "$(jq -cn --arg g "$AP_W/g" '[{path: $g, accounts: []}]')")")"
assert_eq "400|accounts|0" "$(tail -n 1 <<<"$AP_RES")|$(sed '$d' <<<"$AP_RES" | jq -r '"\(.field)|\(.index)"')" "an empty group is a field error"
ap_board stop >/dev/null 2>&1 || true
AP_TPL="$(<"$ROOT/scripts/board/template.html")"
assert_contains "$AP_TPL" "'자동 전환 묶음(기본·보조 계정)'" "the editor offers the switch group"
assert_contains "$AP_TPL" "'여러 계정 묶음'" "the editor offers the member checkboxes"
assert_contains "$AP_TPL" "const members = Array.isArray(r.accounts) ? pinMembers(" "member checkboxes show only for list rules"
assert_contains "$AP_TPL" "opts.splice(2, 0, [P_LIST, " "the select always offers the list group"
assert_contains "$AP_TPL" "'고를 계정 없음 — 대체 계정'" "the editor marks fallback rules"
assert_contains "$AP_TPL" "pin_outside: '묶음 밖 계정'" "history names pin_outside"
assert_contains "$AP_TPL" "— 지금 \${saved.chosen}로 실행합니다" "the editor shows the chosen account"
pass "G6 board API and editor for group rules"

# G7: 끄면 homes·groups·fallback·outside 파일이 모두 사라진다. 문서·조각·식별자.
ap_usage acme-a3 85; ap_usage acme-b 95; ap_group_rules >/dev/null
printf '{"to":"x"}\n' >"$AP_OUTSIDE"
ap_sh uninstall >/dev/null 2>&1
for f in homes.tsv groups.tsv fallback.tsv outside.json; do assert_not_file "$AP_DATA/account-pin/$f"; done
assert_contains "$(<"$ROOT/docs/configuration.md")" '"accounts": "switch"' "configuration documents group rules"
assert_contains "$(<"$ROOT/docs/privacy.md")" "account-pin/groups.tsv" "privacy documents groups.tsv"
assert_contains "$(<"$ROOT/docs/privacy.md")" "account-pin/outside.json" "privacy documents outside.json"
assert_contains "$(cat "$ROOT"/changelog.d/1054-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null || true)" "#1054" "changelog records group rules"
bash "$ROOT/scripts/identifier-scan.sh" "$ROOT/scripts/board/account_switch.py" "$ROOT/scripts/lib.sh" "$ROOT/scripts/session-start.sh" "$ROOT/scripts/board/template.html" \
  "$AP_PY" "$AP_SCRIPT" "$ROOT/tests/board-account-pin.sh" >/dev/null || fail "identifier scan passes"
pass "G7 turning off removes every cache file; docs"

# ---- 쓸 수 없는 고정 계정(#1236): 규칙 계정을 못 쓰면 활성 계정으로 조용히 돌지 않고 거부한다 ----
# 각 블록(# U<id>:)은 규칙·사용량·활성 계정을 스스로 만든다. 규칙 없는 폴더가 그대로 도는 것은 C2(p2)·G3(q)가 이미 본다.
ap_sh install >/dev/null 2>&1 || fail "install for unusable pins"
AP_BLOCKED="$AP_DATA/account-pin/blocked.tsv"
AP_A="$(ap_home acme-a3)"; AP_B="$(ap_home acme-b)"  # G6가 AP_B를 보드 주소로 바꿔 뒀다
mkdir -p "$AP_W/m/sub" "$AP_W/gp" "$AP_W/Cs" "$AP_W/cs/repo" "$AP_T/cfclone"
ap_rules_json() { # 규칙 JSON 배열 → 켜고 resolve로 캐시를 쓴다(resolve 출력을 낸다)
  jq -n --argjson r "$1" '{enabled: true, rules: $r}' >"$AP_DATA/account-pin.json"
  ap_env python3 "$AP_PY" resolve || fail "resolve exits 0"
}
ap_deny() { # 폴더 interp [변수=값...] → 종료 코드를 AP_DENY_RC, stderr를 $AP_T/shim.err, 가짜 claude 기록을 $AP_ENVLOG에 남긴다
  local dir="$1" interp="$2"; shift 2
  : >"$AP_ENVLOG"
  AP_DENY_RC=0
  (cd "$dir" && env -i PATH="$AP_MIN" ${GIT_EXEC_PATH:+GIT_EXEC_PATH="$GIT_EXEC_PATH"} "$@" "$interp" "$AP_SHIM" --version) >/dev/null 2>"$AP_T/shim.err" || AP_DENY_RC=$?
}
ap_assert_denied() { # 설명 규칙폴더
  assert_eq "1" "$AP_DENY_RC" "$1: the shim exits 1"
  assert_contains "$(<"$AP_T/shim.err")" "고정 계정을 쓸 수 없습니다" "$1: stderr says the pinned account is unusable"
  assert_contains "$(<"$AP_T/shim.err")" "($2)" "$1: stderr names the rule folder"
  assert_contains "$(<"$AP_T/shim.err")" "다시 로그인하거나" "$1: stderr tells to sign in again"
  assert_contains "$(<"$AP_T/shim.err")" "규칙을 고치십시오" "$1: stderr tells to fix the rule"
  assert_eq "0" "$(wc -l <"$AP_ENVLOG" | tr -d ' ')" "$1: the real claude is not run"
}
ap_stage() { ap_usage acme-a3 50; ap_usage acme-b 10; ap_active acme-p; }

# Ua: 규칙 계정을 찾지 못하면(missing) 활성 계정으로 돌지 않고 거부한다. /bin/sh·/bin/bash 둘 다.
ap_stage
ap_rules_json "$(jq -cn --arg p "$AP_W/m" '[{path: $p, account: "zz@example.com"}]')" >/dev/null
for interp in /bin/sh /bin/bash; do
  ap_deny "$AP_W/m/sub" "$interp"
  ap_assert_denied "$interp missing account" "$AP_W/m"
done
assert_eq "<default>" "$(ap_min "$AP_W/q" /bin/sh)" "a folder with no rule still runs normally beside a blocked rule"
pass "Ua a single rule whose account is missing refuses to run claude"

# Ub: 규칙 계정이 다시 로그인해야 하면(needs_sign_in) 거부한다.
ap_stage
ap_rules_json "$(jq -cn --arg p "$AP_W/n" '[{path: $p, account: "acme-c"}]')" >/dev/null
ap_deny "$AP_W/n" /bin/sh
ap_assert_denied "needs_sign_in account" "$AP_W/n"
pass "Ub a single rule whose account needs sign-in refuses to run claude"

# Uc: 캐시를 쓴 뒤 계정 폴더가 사라지면 규칙 없는 길로 빠지지 않고 거부한다(캐시는 resolve가 만들고, 그 뒤에 폴더를 지운다).
ap_stage
ap_al register acme-d >/dev/null || fail "register acme-d"
ap_signin acme-d d@example.com
mkdir -p "$AP_W/vd"
ap_rules_json "$(jq -cn --arg p "$AP_W/vd" '[{path: $p, account: "d@example.com"}]')" >/dev/null
assert_eq "$AP_W/vd	$(ap_home acme-d)" "$(<"$AP_CACHE")" "the rule is cached while the account folder exists"
rm -rf "$(ap_home acme-d)"
ap_deny "$AP_W/vd" /bin/sh
ap_assert_denied "vanished account folder" "$AP_W/vd"
ap_al unregister acme-d >/dev/null 2>&1 || true
pass "Uc a cached account folder that vanished refuses to run claude"

# Ud: 자동 전환 묶음의 primary가 비어 있고 쓸 구성원이 없으면 거부한다.
ap_stage
cp "$AP_DATA/account-switch.json" "$AP_T/sw.keep"
jq '.primary = "" | .secondaries = ["zz@example.com"]' "$AP_T/sw.keep" >"$AP_DATA/account-switch.json"
ap_rules_json "$(jq -cn --arg s "$AP_W/s" '[{path: $s, accounts: "switch"}]')" >/dev/null
ap_deny "$AP_W/s" /bin/sh
cp "$AP_T/sw.keep" "$AP_DATA/account-switch.json"
ap_assert_denied "switch group without primary" "$AP_W/s"
pass "Ud a switch group with an empty primary and no usable member refuses to run claude"

# Ue: 묶음 primary의 계정 폴더가 없어도 쓸 수 있는 secondary가 있으면 shim이 그 secondary로 실행한다.
ap_stage
ap_al register acme-e >/dev/null || fail "register acme-e"
ap_signin acme-e e@example.com
rm -rf "$(ap_home acme-e)"
ap_rules_json "$(jq -cn --arg g "$AP_W/gp" '[{path: $g, accounts: ["e@example.com", "b@example.com"]}]')" >/dev/null
assert_eq "$AP_B" "$(ap_min "$AP_W/gp" /bin/sh)" "a missing primary folder hands over to the secondary"
ap_al unregister acme-e >/dev/null 2>&1 || true
pass "Ue a group whose primary folder is gone runs with the secondary"

# Uf: 사용량을 모르는 로그인된 secondary가 다시 로그인해야 하는 primary보다 앞선다(fallback).
ap_stage
ap_usage acme-b ""
AP_UF="$(ap_rules_json "$(jq -cn --arg g "$AP_W/gp" '[{path: $g, accounts: ["acme-c", "b@example.com"]}]')")"
assert_eq "fallback|b@example.com" "$(jq -r '.[0] | "\(.status)|\(.chosen)"' <<<"$AP_UF")" "an unknown-usage signed-in secondary beats a primary needing sign-in"
assert_eq "$AP_B" "$(ap_line "$AP_W/gp")" "the cache runs the signed-in secondary"
pass "Uf a signed-in secondary without usage data is chosen over a primary needing sign-in"

# Ug: 막힌 규칙이 있으면 outside.json이 {kind: unusable, paths}이고, note_active가 지우지 않으며, 규칙이 풀리면 사라진다. 보드 view에도 실린다.
ap_stage
ap_rules_json "$(jq -cn --arg p "$AP_W/m" '[{path: $p, account: "zz@example.com"}]')" >/dev/null
assert_file "$AP_OUTSIDE"
assert_eq "unusable|$AP_W/m" "$(jq -r '"\(.kind)|\(.paths | join(","))"' "$AP_OUTSIDE" 2>/dev/null)" "outside.json records the unusable rule folders"
assert_eq "600" "$(ap_mode "$AP_OUTSIDE")" "outside.json is private"
ap_py 'import account_host, account_pin as P
l = account_host.detect().provider.list()
rows = P.resolve(P.load(), l["accounts"], l["active"])
P.note_active(rows, l["accounts"], l["active"], False)'
assert_eq "unusable" "$(jq -r '.kind' "$AP_OUTSIDE" 2>/dev/null)" "note_active keeps the unusable record"
assert_eq "true" "$(ap_py 'import account_pin as P; print(str(P.view()["outside"] is not None).lower())')" "the board view carries the unusable record"
ap_rules true "$AP_W/p=a@example.com"
assert_not_file "$AP_OUTSIDE"
pass "Ug outside.json keeps an unusable record until the rule works again"

# Uh: session-start가 고정 계정을 쓸 수 없다고 안내한다.
ap_stage
ap_rules_json "$(jq -cn --arg p "$AP_W/m" '[{path: $p, account: "zz@example.com"}]')" >/dev/null
AP_SS="$(printf '{}' | ap_env HM_UPDATE_RELEASE_URL="file://$ROOT/release.json" HM_FEATURE_RUNS_DIR="$AP_T/runs" bash "$ROOT/scripts/session-start.sh" 2>/dev/null || true)"
assert_contains "$(jq -r '.systemMessage // ""' <<<"$AP_SS")" "고정 계정을 쓸 수 없음: $AP_W/m. 그 폴더에서는 claude가 실행되지 않습니다. 다시 로그인하거나 규칙을 고치십시오." "session start announces the unusable pin"
ap_rules true "$AP_W/p=a@example.com"
pass "Uh session start announces an unusable pinned account"

# Ui: 러너의 한도 계정 재시도(homes --pin-path)는 단일 규칙이면 그 계정 하나, 막힌 규칙이면 []를 낸다(자동 전환 목록 전체가 아니다).
ap_stage
AP_SW="$ROOT/scripts/board/account_switch.py"
ap_rules_json "$(jq -cn --arg o "$AP_W/one" --arg m "$AP_W/m" '[{path: $o, account: "b@example.com"}, {path: $m, account: "zz@example.com"}]')" >/dev/null
AP_UI="$(ap_env python3 "$AP_SW" homes --pin-path "$AP_W/one")"
assert_eq "$AP_B|true" "$(jq -r '"\(map(.home) | join(","))|\(.[0].chosen)"' <<<"$AP_UI")" "a single rule gives only its account"
assert_eq "[]" "$(ap_env python3 "$AP_SW" homes --pin-path "$AP_W/m" | jq -c .)" "a blocked rule gives no account"
pass "Ui homes --pin-path follows single and blocked rules"

# Uj: 대소문자 구분 없는 파일 시스템(macOS)을 위해 HM_ACCOUNT_PIN_CASEFOLD=1이면 match·validate 중복 판정이 대소문자를 접는다. 0이면 접지 않는다.
AP_UJ="$(HM_ACCOUNT_PIN_CASEFOLD=1 ap_py "import account_pin as P, json
rows = [{'path': '$AP_W/CASE'}]
m = P.match(rows, ['$AP_W/case/repo'])
ok, err = P.validate({'rules': [dict(path='$AP_W/Cs', account='a@example.com'), dict(path='$AP_W/cs', account='b@example.com')]})
print(json.dumps({'match': m and m['path'], 'dup': err and [err['field'], err['index']]}))")"
assert_eq "$AP_W/CASE" "$(jq -r '.match' <<<"$AP_UJ")" "match folds the case of rule and candidate"
assert_eq '["path",1]' "$(jq -c '.dup' <<<"$AP_UJ")" "validate treats folders differing in case as duplicates"
AP_UJ0="$(HM_ACCOUNT_PIN_CASEFOLD=0 ap_py "import account_pin as P, json
print(json.dumps(P.match([{'path': '$AP_W/CASE'}], ['$AP_W/case/repo'])))")"
assert_eq "null" "$AP_UJ0" "CASEFOLD=0 keeps the comparison exact"
pass "Uj the Python rule match and duplicate check fold case when asked"

# Uk: shim도 HM_ACCOUNT_PIN_CASEFOLD=1이면 후보(HM_ACCOUNT_PIN_PATH)와 규칙 폴더의 대소문자를 접어 비교한다.
ap_stage
ap_rules_json "$(jq -cn --arg p "$AP_W/CS" '[{path: $p, account: "a@example.com"}]')" >/dev/null
assert_eq "$AP_A" "$(ap_min "$AP_T/cfclone" /bin/sh HM_ACCOUNT_PIN_CASEFOLD=1 HM_ACCOUNT_PIN_PATH="$AP_W/cs/repo")" "the shim matches folders differing only in case"
pass "Uk the shim folds case when HM_ACCOUNT_PIN_CASEFOLD=1"

# Ul: blocked.tsv는 missing·needs_sign_in 규칙만 `규칙폴더<TAB>상태`로 담고(600), 끄거나 uninstall하면 사라진다.
ap_stage
ap_rules_json "$(jq -cn --arg m "$AP_W/m" --arg n "$AP_W/n" --arg p "$AP_W/p" '[{path: $m, account: "zz@example.com"}, {path: $n, account: "acme-c"}, {path: $p, account: "a@example.com"}]')" >/dev/null
assert_file "$AP_BLOCKED"
assert_eq "$AP_W/m	missing
$AP_W/n	needs_sign_in" "$(cat "$AP_BLOCKED" 2>/dev/null)" "blocked.tsv lists only the blocked rules with their state"
assert_eq "600" "$(ap_mode "$AP_BLOCKED")" "blocked.tsv is private"
ap_rules false "$AP_W/m=zz@example.com"
assert_not_file "$AP_BLOCKED"
ap_rules_json "$(jq -cn --arg m "$AP_W/m" '[{path: $m, account: "zz@example.com"}]')" >/dev/null
assert_file "$AP_BLOCKED"
ap_sh uninstall >/dev/null 2>&1
assert_not_file "$AP_BLOCKED"
pass "Ul blocked.tsv holds the blocked rules and goes away with the pin"

# shellcheck disable=SC2016  # shim 마지막 줄 리터럴
AP_EXEC_LINE='exec "$real" "$@"'
# U8(#1240): 동시에 도는 refresh가 고정 임시 이름 `.tmp`를 서로 옮겨 일부가 ENOENT로 실패하면 안 된다.
ap_sh install >/dev/null 2>&1 || fail "install for concurrent refresh"
AP_SHIM_BIN="$(dirname "$AP_SHIM")"
AP_U8_FAIL=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  AP_U8_PIDS=()
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    ap_env /bin/bash "$AP_SCRIPT" refresh >/dev/null 2>&1 &
    AP_U8_PIDS+=("$!")
  done
  for AP_U8_PID in "${AP_U8_PIDS[@]}"; do wait "$AP_U8_PID" || AP_U8_FAIL=$((AP_U8_FAIL + 1)); done
done
assert_eq "0" "$AP_U8_FAIL" "every concurrent refresh exits 0"
sh -n "$AP_SHIM" || fail "the claude shim parses after concurrent refresh"
assert_eq "$AP_EXEC_LINE" "$(tail -n 1 "$AP_SHIM")" "the claude shim is complete after concurrent refresh"
assert_eq "claude" "$(ls -A "$AP_SHIM_BIN")" "no temporary file is left in the shim bin"
ap_sh uninstall >/dev/null 2>&1
pass "U8 concurrent refresh keeps the shim intact"

# Om(#1280): 묶음 규칙 폴더에서 Orca가 넣은 CLAUDE_CONFIG_DIR가 groups.tsv 구성원이면 캐시 계정으로 덮지 않는다. 비구성원·없는/쓰기 불가 폴더는 캐시, 단일 규칙은 고정.
ap_sh install >/dev/null 2>&1 || fail "install for the Orca value under group rules"
ap_usage acme-a3 50; ap_usage acme-b 10; ap_active acme-p; ap_group_rules >/dev/null
AP_A="$(ap_home acme-a3)"; AP_B="$(ap_home acme-b)"; AP_P="$(ap_home acme-p)"
assert_eq "$AP_A|$AP_A" "$(ap_line "$AP_W/s")|$(ap_line "$AP_W/one")" "the cache gives the primary for the switch and single rules"
mkdir -p "$AP_T/OrcaCase" "$AP_T/OrcaRo"
AP_OM_CASE="$(cd "$AP_T/OrcaCase" && pwd -P)"
AP_OM_FOLD="$(printf '%s' "$AP_OM_CASE" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
AP_OM_RO="$(cd "$AP_T/OrcaRo" && pwd -P)"
[[ "$AP_OM_FOLD" != "$AP_OM_CASE" ]] || fail "the folded path differs from the real path"
for interp in /bin/sh /bin/bash; do
  assert_eq "$AP_B" "$(ap_min "$AP_W/s" "$interp" CLAUDE_CONFIG_DIR="$AP_B" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_B")" "$interp: an Orca value that is a group member is kept"
  [[ ! -s "$AP_T/shim.err" ]] || fail "$interp: a kept Orca member folder is silent"
  assert_eq "$AP_A" "$(ap_min "$AP_W/s" "$interp" CLAUDE_CONFIG_DIR="$AP_P" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_P")" "$interp: a non-member Orca value is replaced"
  assert_contains "$(<"$AP_T/shim.err")" "계정 묶음 밖이라 묶음 계정" "$interp: the Orca replacement is reported on stderr"
  assert_eq "1" "$(grep -c . "$AP_T/shim.err")" "$interp: one Orca replacement line"
  assert_eq "$AP_A" "$(ap_min "$AP_W/one" "$interp" CLAUDE_CONFIG_DIR="$AP_B" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_B")" "$interp: a single rule ignores the Orca value"
  printf '%s\t%s\n' "$AP_W/s" "$AP_OM_FOLD" >>"$AP_DATA/account-pin/groups.tsv"
  assert_eq "$AP_OM_CASE" "$(ap_min "$AP_W/s" "$interp" HM_ACCOUNT_PIN_CASEFOLD=1 CLAUDE_CONFIG_DIR="$AP_OM_CASE" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_OM_CASE")" "$interp: casefold 1 matches a member that differs only in case"
  [[ ! -s "$AP_T/shim.err" ]] || fail "$interp: a casefolded Orca member is silent"
  assert_eq "$AP_A" "$(ap_min "$AP_W/s" "$interp" HM_ACCOUNT_PIN_CASEFOLD=0 CLAUDE_CONFIG_DIR="$AP_OM_CASE" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_OM_CASE")" "$interp: casefold 0 compares exactly"
  assert_contains "$(<"$AP_T/shim.err")" "계정 묶음 밖이라 묶음 계정" "$interp: the exact comparison reports the replacement"
  assert_eq "1" "$(grep -c . "$AP_T/shim.err")" "$interp: one exact-comparison line"
  ap_group_rules >/dev/null
  assert_eq "$AP_A" "$(ap_min "$AP_W/s" "$interp" CLAUDE_CONFIG_DIR="$AP_T/nope" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_T/nope")" "$interp: a missing Orca folder gives the cache account"
  [[ ! -s "$AP_T/shim.err" ]] || fail "$interp: a missing Orca folder is silent"
  if [[ "$(id -u)" != 0 ]]; then  # root는 -w가 늘 참이다
    printf '%s\t%s\n' "$AP_W/s" "$AP_OM_RO" >>"$AP_DATA/account-pin/groups.tsv"
    chmod 500 "$AP_T/OrcaRo"
    AP_OM_GOT="$(ap_min "$AP_W/s" "$interp" CLAUDE_CONFIG_DIR="$AP_OM_RO" ORCA_CLAUDE_INJECTED_CONFIG_DIR="$AP_OM_RO")"
    chmod 700 "$AP_T/OrcaRo"
    assert_eq "$AP_A" "$AP_OM_GOT" "$interp: an unwritable member Orca folder gives the cache account"
    [[ ! -s "$AP_T/shim.err" ]] || fail "$interp: an unwritable Orca folder is silent"
    ap_group_rules >/dev/null
  fi
done
ap_sh uninstall >/dev/null 2>&1
pass "Om the shim keeps an Orca-injected group member folder and replaces the rest"

finish_tests
