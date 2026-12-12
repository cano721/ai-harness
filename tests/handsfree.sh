#!/usr/bin/env bash
# 회귀 테스트 — 음성 입력 스킬 handsfree(scripts/handsfree)와 상태 화면 handsfree-ui
# 실행: bash tests/run.sh handsfree
# 마이크·whisper·Orca 없이 돈다. 분류·판단 흐름·설정 검증은 tests/handsfree/test_*.py(표준 unittest, 가짜 Orca)가 맡고,
# 여기서는 그것을 임시 데이터 폴더로 돌린 뒤 settings.json 을 고치는 CLI(hooks·statusline·unhook)를 실제로 실행해 본다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

HF="$ROOT/scripts/handsfree"
HF_DATA="$TEST_TMP/handsfree-data"
mkdir -p "$HF_DATA"

# 분류(호출어·명령·숫자·별명), 판단 흐름(입력 칸 확인·승인 창·위험 명령·긴 말 모드), 설정 검증과 잠금
for unit in test_router test_listener test_settings test_ai; do
  if ! out="$(HM_DATA_DIR="$HF_DATA" TEST_TMP="$TEST_TMP" python3 "$ROOT/tests/handsfree/$unit.py" 2>&1)"; then
    printf '%s\n' "$out" >&2
    fail "handsfree $unit"
  fi
done
pass "handsfree routing, listener decisions, and settings validation"

# 훅·상태 표시줄은 고정 경로의 연결 스크립트로 넣는다. 플러그인 업데이트로 설치 경로가 바뀌어도 끊기지 않게.
HF_SETTINGS="$TEST_TMP/claude-settings.json"
jq -n '{hooks:{Stop:[{hooks:[{type:"command",command:"other-tool"}]}]}, statusLine:{type:"command",command:"echo base-line"}}' >"$HF_SETTINGS"
hf() { HM_DATA_DIR="$HF_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_SETTINGS" python3 "$HF/handsfree" "$@"; }

hf hooks >/dev/null
SHIM="$HF_DATA/handsfree/bin/speak"
[[ -x "$SHIM" ]] || fail "handsfree hooks writes an executable speak shim"
for event in Stop PermissionRequest Notification UserPromptSubmit; do
  assert_eq "1" "$(jq --arg e "$event" --arg c "$SHIM" '[.hooks[$e][]?.hooks[]? | select(.command == $c)] | length' "$HF_SETTINGS")" "hook for $event is added once"
done
hf hooks >/dev/null
assert_eq "1" "$(jq --arg c "$SHIM" '[.hooks.Stop[]?.hooks[]? | select(.command == $c)] | length' "$HF_SETTINGS")" "hooks is idempotent"
assert_eq "other-tool" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$HF_SETTINGS")" "other hooks are kept"
# 듣기가 꺼져 있으면 훅은 아무것도 출력하지 않고 끝난다 — 권한 결정으로 읽히면 안 된다.
assert_eq "" "$(printf '{"hook_event_name":"Stop"}' | HM_DATA_DIR="$HF_DATA" "$SHIM")" "speak hook is silent when the listener is off"
pass "handsfree hooks install through a stable shim, once, and stay silent"

hf statusline >/dev/null
assert_eq "$HF_DATA/handsfree/bin/statusline" "$(jq -r '.statusLine.command' "$HF_SETTINGS")" "statusline points at the shim"
assert_eq "echo base-line" "$(<"$HF_DATA/handsfree/statusline.orig")" "original statusline command is kept"
assert_eq "base-line" "$(printf '{}' | HM_DATA_DIR="$HF_DATA" "$HF_DATA/handsfree/bin/statusline")" "statusline shows the original line when not listening"
hf unhook >/dev/null
assert_eq "echo base-line" "$(jq -r '.statusLine.command' "$HF_SETTINGS")" "unhook restores the original statusline"
assert_eq "0" "$(jq --arg c "$SHIM" '[.hooks[]?[]?.hooks[]? | select(.command == $c)] | length' "$HF_SETTINGS")" "unhook removes handsfree hooks"
assert_eq "other-tool" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$HF_SETTINGS")" "unhook keeps other hooks"
pass "handsfree statusline wraps the original and unhook restores settings"

# CLAUDE_CONFIG_DIR 로 설정 폴더를 바꿔 쓰는 세션은 그 폴더의 settings.json 을 읽는다. 훅도 거기에 넣어야 붙는다.
HF_PROFILE="$TEST_TMP/claude-profile"
mkdir -p "$HF_PROFILE"
printf '{}\n' >"$HF_PROFILE/settings.json"
hf_profile() { env -u HANDSFREE_CLAUDE_SETTINGS HOME="$TEST_TMP/home" HM_DATA_DIR="$HF_DATA" CLAUDE_CONFIG_DIR="$HF_PROFILE" python3 "$HF/handsfree" "$@"; }
out="$(hf_profile hooks)"
assert_eq "1" "$(jq --arg c "$SHIM" '[.hooks.Stop[]?.hooks[]? | select(.command == $c)] | length' "$HF_PROFILE/settings.json")" "hooks follow CLAUDE_CONFIG_DIR"
assert_contains "$out" "$HF_PROFILE/settings.json" "hooks names the settings file it changed"
assert_not_file "$TEST_TMP/home/.claude/settings.json"
hf_profile unhook >/dev/null
assert_eq "0" "$(jq --arg c "$SHIM" '[.hooks[]?[]?.hooks[]? | select(.command == $c)] | length' "$HF_PROFILE/settings.json")" "unhook follows CLAUDE_CONFIG_DIR"
pass "handsfree hooks edit the settings file the session actually reads"

# 스킬 두 개가 Claude·Codex 양쪽에 노출되고, 안내 화면·README에 실린다.
for skill in handsfree handsfree-ui; do
  assert_file "$ROOT/skills/$skill/SKILL.md"
  assert_file "$ROOT/skills/$skill/agents/openai.yaml"
  assert_contains "$(<"$ROOT/README.md")" "| \`/$skill\` |" "README lists $skill"
  assert_contains "$(<"$ROOT/scripts/board/guide.json")" "\"skills/$skill\"" "board guide lists $skill"
done
pass "handsfree skills are published for both hosts and documented"

# statusline.sh 는 CI shellcheck glob(scripts/*.sh) 밖에 있다. 여기서 같은 수준으로 검사한다(run.sh lint_changed 와 같은 방식).
bash -n "$HF/statusline.sh" || fail "statusline.sh passes bash -n"
# PATH에 없으면 npx가 바이너리를 내려받는데, 다운로드 거부(403 rate limit 등)는 지적 사항이 아니다. --version으로 먼저 가려
# 그때만 건너뛴다. shellcheck를 apt로 설치하는 CI shard 잡은 늘 실제로 검사한다.
sc=(shellcheck)
sc_ready=1
if ! command -v shellcheck >/dev/null 2>&1; then
  sc=(npx --yes shellcheck)
  if ! out="$("${sc[@]}" --version 2>&1)"; then
    sc_ready=0
    printf '%s\n' "$out" >&2
  fi
fi
if [ "$sc_ready" = 1 ]; then
  if ! out="$("${sc[@]}" -S style -x "$HF/statusline.sh" 2>&1)"; then
    printf '%s\n' "$out" >&2
    fail "statusline.sh passes shellcheck"
  fi
  pass "handsfree statusline.sh passes bash -n and shellcheck"
else
  pass "handsfree statusline.sh passes bash -n (shellcheck skipped: binary unavailable)"
fi

# 플러그인 경로에 따옴표·$·백틱이 있어도 연결 스크립트가 깨지거나 셸에 해석되지 않는다(#511).
HF_ODD_ROOT="$TEST_TMP/hf-src"
# shellcheck disable=SC2016  # $·백틱을 경로 글자 그대로 쓴다
HF_ODD="$HF_ODD_ROOT/"'pl"u$g`touch pwned`x'"/handsfree"
mkdir -p "$HF_ODD"
cp -R "$HF/." "$HF_ODD/"
printf '#!/usr/bin/env python3\nimport sys\nsys.stdin.read()\nprint("speak-ran")\n' >"$HF_ODD/speak.py"
HF_ODD_DATA="$TEST_TMP/handsfree-odd-data"
HF_ODD_SETTINGS="$TEST_TMP/claude-settings-odd.json"
mkdir -p "$HF_ODD_DATA"
jq -n '{statusLine:{type:"command",command:"echo base-line"}}' >"$HF_ODD_SETTINGS"
HM_DATA_DIR="$HF_ODD_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_ODD_SETTINGS" python3 "$HF_ODD/handsfree" hooks >/dev/null
HM_DATA_DIR="$HF_ODD_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_ODD_SETTINGS" python3 "$HF_ODD/handsfree" statusline >/dev/null
HF_ODD_CWD="$TEST_TMP/hf-odd-cwd"
mkdir -p "$HF_ODD_CWD"
out="$(cd "$HF_ODD_CWD" && printf '{}' | HM_DATA_DIR="$HF_ODD_DATA" "$HF_ODD_DATA/handsfree/bin/speak")" || fail "speak shim exits 0 under an odd plugin path"
assert_eq "speak-ran" "$out" "speak shim execs the copied speak.py"
out="$(cd "$HF_ODD_CWD" && printf '{}' | HM_DATA_DIR="$HF_ODD_DATA" "$HF_ODD_DATA/handsfree/bin/statusline")"
assert_eq "base-line" "$out" "statusline shim reaches the copied statusline.sh"
assert_not_file "$HF_ODD_CWD/pwned"
assert_not_file "$TEST_TMP/pwned"
for shim in speak statusline; do
  sh -n "$HF_ODD_DATA/handsfree/bin/$shim" || fail "$shim shim parses with sh -n"
done
pass "handsfree shims quote plugin paths with quotes, dollar signs, and backticks"

# 연결 스크립트 폴더·파일과 statusline.orig 는 umask 와 무관하게 소유자 전용이다(#511).
hf_mode() { python3 -c 'import os,sys;print(oct(os.stat(sys.argv[1]).st_mode&0o777))' "$1"; }
HF_PRIV_DATA="$TEST_TMP/handsfree-private-data"
HF_PRIV_SETTINGS="$TEST_TMP/claude-settings-private.json"
mkdir -p "$HF_PRIV_DATA/handsfree/bin"
chmod 755 "$HF_PRIV_DATA/handsfree/bin"
jq -n '{statusLine:{type:"command",command:"echo base-line"}}' >"$HF_PRIV_SETTINGS"
(
  umask 022
  HM_DATA_DIR="$HF_PRIV_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_PRIV_SETTINGS" python3 "$HF/handsfree" hooks >/dev/null
  HM_DATA_DIR="$HF_PRIV_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_PRIV_SETTINGS" python3 "$HF/handsfree" statusline >/dev/null
)
assert_eq "0o700" "$(hf_mode "$HF_PRIV_DATA/handsfree/bin")" "existing bin/ becomes 0700"
assert_eq "0o700" "$(hf_mode "$HF_PRIV_DATA/handsfree/bin/speak")" "speak shim is 0700"
assert_eq "0o700" "$(hf_mode "$HF_PRIV_DATA/handsfree/bin/statusline")" "statusline shim is 0700"
assert_eq "0o600" "$(hf_mode "$HF_PRIV_DATA/handsfree/statusline.orig")" "statusline.orig is 0600"
HF_NEW_DATA="$TEST_TMP/handsfree-new-data"
(
  umask 022
  HM_DATA_DIR="$HF_NEW_DATA" HANDSFREE_CLAUDE_SETTINGS="$HF_PRIV_SETTINGS" python3 "$HF/handsfree" hooks >/dev/null
)
assert_eq "0o700" "$(hf_mode "$HF_NEW_DATA/handsfree/bin")" "new bin/ is 0700"
pass "handsfree shim folder, shims, and statusline.orig are owner-only"

finish_tests
