#!/usr/bin/env bash
# 회귀 테스트 — 조율 세션 상태 표시줄 러너 요약(#810): scripts/runner-statusline.sh on|off|status|render|refresh,
# 원래 상태 표시줄 보존, handsfree 상태 표시줄과 공존(handsfree CLI를 실제로 부른다), refreshInterval, session-start의 shim 갱신.
# 실행: bash tests/run.sh runner-statusline
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RS="$ROOT/scripts/runner-statusline.sh"
RS_DATA="$TEST_TMP/data"
RS_SETTINGS="$TEST_TMP/claude-settings.json"
RS_RUNS="$TEST_TMP/runs"
SHIM="$RS_DATA/runner-statusline/bin/statusline"
ORIG="$RS_DATA/runner-statusline/statusline.orig"
HF_SHIM="$RS_DATA/handsfree/bin/statusline"
HF_ORIG="$RS_DATA/handsfree/statusline.orig"
mkdir -p "$RS_DATA"

rs() { # [args...] → RS_RC, RS_OUT, RS_ERR (스크립트 경로는 RS_SCRIPT로 바꿀 수 있다)
  RS_RC=0
  RS_OUT="$(HM_DATA_DIR="$RS_DATA" HARNESS_CLAUDE_SETTINGS="$RS_SETTINGS" bash "${RS_SCRIPT:-$RS}" "$@" 2>"$TEST_TMP/rs.err")" || RS_RC=$?
  RS_ERR="$(<"$TEST_TMP/rs.err")"
}
hf() { HM_DATA_DIR="$RS_DATA" HANDSFREE_CLAUDE_SETTINGS="$RS_SETTINGS" python3 "$ROOT/scripts/handsfree/handsfree" "$@" >/dev/null; }
show() { # command → Claude Code가 상태 표시줄 명령을 부르듯 stdin JSON을 넘겨 실행한 출력
  printf '{}' | HM_DATA_DIR="$RS_DATA" HM_FEATURE_RUNS_DIR="$RS_RUNS" sh -c "$1"
}
cmd_now() { jq -r '.statusLine.command // ""' "$RS_SETTINGS"; }
base_settings() { jq -n '{model:"x", statusLine:{type:"command", command:"echo base-line", padding:1}}' >"$RS_SETTINGS"; }
add_run() { # 승인 대기 런 하나를 runs 루트에 만든다
  mkdir -p "$RS_RUNS/repo-00000000/r7"
  jq -n --arg repo "$TEST_TMP/wt/repo" '{repo:$repo, run_id:"r7", node:"approval", status:"waiting_approval", issue:{ref:"7"}}' >"$RS_RUNS/repo-00000000/r7/state.json"
  # 마지막 활동을 2분 전으로 둔다 — 초 단위 경과는 요약을 두 번 구하는 사이에 바뀐다.
  printf '12:00:00 step\n' >"$RS_RUNS/repo-00000000/r7/progress.log"
  python3 -I -c 'import os, sys, time; t = time.time() - 120; os.utime(sys.argv[1], (t, t))' "$RS_RUNS/repo-00000000/r7/progress.log"
}
summary() { HM_FEATURE_RUNS_DIR="$RS_RUNS" bash "$ROOT/templates/workflow-driver/workflow-driver.sh" ps --line; }

# S1(A9·A15). on은 원래 명령을 보관하고 shim으로 바꾸며 다른 키를 지킨다. 런이 없으면 원래 줄만, 있으면 요약 | 원래 줄.
base_settings
rs on
assert_eq "0" "$RS_RC" "on exits 0 ($RS_ERR)"
assert_eq "$SHIM" "$(cmd_now)" "on points statusLine at the shim"
assert_eq "echo base-line" "$(<"$ORIG")" "on keeps the original command"
assert_eq "x:1:command" "$(jq -r '"\(.model):\(.statusLine.padding):\(.statusLine.type)"' "$RS_SETTINGS")" "on keeps the other settings"
assert_eq "30" "$(jq -r '.statusLine.refreshInterval' "$RS_SETTINGS")" "on adds a 30 second refreshInterval"
assert_eq "base-line" "$(show "$(cmd_now)")" "without runs the shim prints only the original line"
add_run
RS_SUMMARY="$(summary)"
assert_contains "$RS_SUMMARY" "⏸ #7 approval" "the summary names the waiting run"
assert_eq "$RS_SUMMARY | base-line" "$(show "$(cmd_now)")" "with a run the shim prints the summary before the original line"
rs on
assert_eq "0:echo base-line" "$RS_RC:$(<"$ORIG")" "on twice keeps the original command"
rs status
assert_contains "$RS_OUT" "켜짐" "status says on"
rs off
assert_eq "0" "$RS_RC" "off exits 0 ($RS_ERR)"
assert_eq "echo base-line" "$(cmd_now)" "off restores the original command"
assert_eq "x:1:null" "$(jq -r '"\(.model):\(.statusLine.padding):\(.statusLine.refreshInterval)"' "$RS_SETTINGS")" "off keeps other settings and removes the refreshInterval it added"
assert_not_file "$SHIM" "off removes the shim"
assert_not_file "$ORIG" "off removes the kept original"
rs status
assert_contains "$RS_OUT" "꺼짐" "status says off"
pass "on wraps the original statusline with the runner summary and off restores it"

# S2(A9·A15). 원래 상태 표시줄이 없으면 요약만 내고 off는 statusLine 키를 지운다. 사용자가 둔 refreshInterval은 건드리지 않는다.
jq -n '{model:"x"}' >"$RS_SETTINGS"
rs on
assert_eq "0:$SHIM" "$RS_RC:$(cmd_now)" "on without a statusline installs the shim"
assert_eq "$RS_SUMMARY" "$(show "$(cmd_now)")" "without an original line the shim prints only the summary"
rm -rf "$RS_RUNS"
assert_eq "" "$(show "$(cmd_now)")" "without runs and without an original line the shim prints nothing"
rs off
assert_eq "false:x" "$(jq -r '"\(has("statusLine")):\(.model)"' "$RS_SETTINGS")" "off removes statusLine when there was none"
jq -n '{statusLine:{type:"command", command:"echo base-line", refreshInterval:5}}' >"$RS_SETTINGS"
rs on
assert_eq "5" "$(jq -r '.statusLine.refreshInterval' "$RS_SETTINGS")" "on keeps a refreshInterval the user set"
rs off
assert_eq "echo base-line:5" "$(jq -r '"\(.statusLine.command):\(.statusLine.refreshInterval)"' "$RS_SETTINGS")" "off keeps a refreshInterval it did not add"
pass "on and off handle a missing statusline and a user refreshInterval"

# S3(A14). settings가 JSON 객체가 아니면 on은 실패하고 파일을 그대로 둔다. 인자 오류는 2.
for bad in '[1]' '{'; do
  printf '%s' "$bad" >"$RS_SETTINGS"
  rs on
  [[ "$RS_RC" != 0 ]] || fail "on fails on settings '$bad'"
  assert_eq "$bad" "$(<"$RS_SETTINGS")" "on leaves settings '$bad' as it was"
  assert_not_file "$SHIM" "on writes no shim for settings '$bad'"
done
rs bogus
assert_eq "2" "$RS_RC" "an unknown command is a usage error"
pass "on refuses settings that are not a JSON object"

# S4(A10). handsfree statusline → runner on → runner off → handsfree unhook: 사슬이 원래 줄로 돌아온다.
base_settings
add_run
hf statusline
rs on
assert_eq "$SHIM" "$(cmd_now)" "runner on wraps the handsfree shim"
assert_eq "$HF_SHIM" "$(<"$ORIG")" "the runner keeps the handsfree shim as its original"
assert_eq "echo base-line" "$(<"$HF_ORIG")" "the handsfree original stays"
assert_eq "$RS_SUMMARY | base-line" "$(show "$(cmd_now)")" "the chain ends with the original line"
rs off
assert_eq "$HF_SHIM" "$(cmd_now)" "runner off hands the statusline back to handsfree"
assert_eq "echo base-line" "$(<"$HF_ORIG")" "the handsfree original is untouched"
hf unhook
assert_eq "echo base-line:null" "$(jq -r '"\(.statusLine.command):\(.statusLine.refreshInterval)"' "$RS_SETTINGS")" "handsfree unhook then restores the original line"
pass "runner on over handsfree comes back in order"

# S5(A11). runner on → handsfree statusline → runner off: runner가 handsfree 원본에서 빠지고, unhook이 원래 줄로 돌린다.
base_settings
rs on
hf statusline
assert_eq "$HF_SHIM:$SHIM" "$(cmd_now):$(<"$HF_ORIG")" "handsfree wraps the runner shim"
assert_eq "$RS_SUMMARY | base-line" "$(show "$(cmd_now)")" "the handsfree chain shows the summary and the original line"
rs on
assert_eq "$HF_SHIM:echo base-line" "$(cmd_now):$(<"$ORIG")" "on under handsfree is already on and keeps both originals"
rs off
assert_eq "0:$HF_SHIM" "$RS_RC:$(cmd_now)" "runner off leaves the handsfree shim in settings"
assert_eq "echo base-line" "$(<"$HF_ORIG")" "runner off takes itself out of the handsfree original"
assert_eq "null" "$(jq -r '.statusLine.refreshInterval' "$RS_SETTINGS")" "runner off removes the refreshInterval it added"
assert_not_file "$SHIM" "runner off removes its shim"
hf unhook
assert_eq "echo base-line" "$(cmd_now)" "handsfree unhook then restores the original line"
pass "runner off under handsfree leaves the chain without losing the original"

# S6(A12). 정체를 모르는 래퍼 위에서 off는 settings를 바꾸지 않고 안내만 하며, shim은 요약 없는 통과 모드가 된다.
base_settings
rs on
jq '.statusLine.command = "echo other-wrapper"' "$RS_SETTINGS" >"$RS_SETTINGS.tmp" && mv "$RS_SETTINGS.tmp" "$RS_SETTINGS"
cp "$RS_SETTINGS" "$TEST_TMP/settings.before"
rs off
assert_eq "0" "$RS_RC" "off over an unknown wrapper exits 0"
cmp -s "$RS_SETTINGS" "$TEST_TMP/settings.before" || fail "off over an unknown wrapper leaves settings alone"
[[ -n "$RS_OUT$RS_ERR" ]] || fail "off over an unknown wrapper explains what happened"
assert_eq "base-line" "$(show "$SHIM")" "the shim passes the original line through without the summary"
rs status
assert_contains "$RS_OUT" "통과" "status says pass-through"
pass "off over an unknown wrapper switches the shim to pass-through"

# S7(A13). 플러그인 경로가 사라지면 shim은 보관된 원래 명령을 직접 실행한다. refresh가 지금 경로로 shim을 다시 쓴다.
rm -rf "$RS_DATA/runner-statusline"
base_settings
mkdir -p "$TEST_TMP/plugin-old/scripts" "$TEST_TMP/plugin-old/templates/workflow-driver"
PLUG="$(cd "$TEST_TMP/plugin-old" && pwd)"
cp "$RS" "$PLUG/scripts/"
cp "$ROOT/templates/workflow-driver/workflow-driver.sh" "$PLUG/templates/workflow-driver/"
RS_SCRIPT="$PLUG/scripts/runner-statusline.sh" rs on
assert_contains "$(<"$SHIM")" "$PLUG/scripts/runner-statusline.sh" "the shim calls the plugin copy that installed it"
rm -rf "$PLUG"
assert_eq "base-line" "$(show "$(cmd_now)")" "a missing plugin path falls back to the original line"
rs refresh
assert_contains "$(<"$SHIM")" "$RS" "refresh rewrites the shim for the current plugin path"
assert_eq "$RS_SUMMARY | base-line" "$(show "$(cmd_now)")" "the refreshed shim shows the summary again"
rs off
rs refresh
assert_not_file "$SHIM" "refresh writes no shim when the summary is off"
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'runner-statusline.sh" refresh' "session start refreshes an existing shim"
pass "the shim survives a missing plugin path and refresh follows the current path"

finish_tests
