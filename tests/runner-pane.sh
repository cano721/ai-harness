#!/usr/bin/env bash
# 회귀 테스트 — 러너 옆 패널(#1242): workflow-driver.sh ps --json(패널의 데이터), 러너를 띄운 세션 기록(.process.session),
# 계정 전환 기록이 마지막 활동을 바꾸지 않는지, 패널 판정 함수(mods/runner-pane/model.js), 모듈 등록 위치.
# 실행: bash tests/run.sh runner-pane
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

RP_ROOT="$TEST_TMP/rp-runs"
RP_LSTART="$(LC_ALL=C TZ=UTC ps -o lstart= -p $$)"
rp_run() { # id status pid age-seconds extra-json → 런 하나를 만든다
  local d="$RP_ROOT/repo-00000000/$1"
  mkdir -p "$d"
  jq -n --arg id "$1" --arg st "$2" --arg pid "$3" --arg ls "$RP_LSTART" --argjson x "$5" \
    '{repo:"/nowhere/wt/repo-x", run_id:$id, workflow:"feature", node:"deliver", status:$st, started_at:"2026-01-01T00:00:00Z", history:[]}
     + (if $pid == "" then {} else {process:{pid:($pid | tonumber), lstart:$ls}} end) * $x' >"$d/state.json"
  printf '12:00:00 step\n' >"$d/progress.log"
  python3 -I -c 'import os, sys, time; t = time.time() - int(sys.argv[2]); os.utime(sys.argv[1], (t, t))' "$d/progress.log" "$4"
}
rp_json() { # [cwd] → RP_RC, RP_OUT
  RP_RC=0
  RP_OUT="$(cd "${1:-$TEST_TMP}" && HM_FEATURE_RUNS_DIR="$RP_ROOT" bash "$DRIVER" ps --json 2>"$TEST_TMP/rp.err")" || RP_RC=$?
}
rp_of() { jq -r --arg id "$1" ".runs[] | select(.id == \$id) | $2" <<<"$RP_OUT"; } # run-id filter

# J1. 런이 없거나 루트가 없어도 빈 목록과 0.
rp_json
assert_eq "0:0" "$RP_RC:$(jq '.runs | length' <<<"$RP_OUT")" "ps --json without a runs root prints an empty list ($(<"$TEST_TMP/rp.err"))"
pass "ps --json prints an empty list without runs"

# J2. 상태마다 판정(kind)이 다르고, 끝난 런은 빠지며, 오래된 런은 old로 표시한다. 깨진 state.json은 그 런만 빠진다.
rp_run a-live running $$ 60 '{"issue":{"ref":"7","title":"fix: the title"},"request":"이슈 #7: 다른 줄\n둘째 줄"}'
mkdir -p "$RP_ROOT/repo-00000000/b-broken"
printf '{"status":"running",' >"$RP_ROOT/repo-00000000/b-broken/state.json"
rp_run b-odd running $$ 60 '{"history":"not a list"}' # 읽히지만 모양이 다른 런도 그 런만 빠진다
rp_run c-quiet running $$ 1200 '{"request":"첫 줄 제목\n둘째 줄"}'
rp_run d-gone running $$ 60 '{"process":{"lstart":"Thu Jan  1 00:00:00 1970"}}'
rp_run e-nopid running "" 60 '{}'
rp_run f-approval waiting_approval "" 60 '{}'
rp_run g-decision waiting_decision "" 60 '{}'
rp_run h-old waiting_approval "" 200000 '{}'
rp_run i-done 'done' $$ 60 '{"history":[{"status":"running","at":"2026-01-01T00:00:00Z"}]}'
rp_json
assert_eq "0" "$RP_RC" "ps --json exits 0 ($(<"$TEST_TMP/rp.err"))"
assert_eq "a-live:active c-quiet:quiet d-gone:gone e-nopid:unknown f-approval:approval g-decision:decision h-old:approval" \
  "$(jq -r '[.runs | sort_by(.id)[] | "\(.id):\(.kind)"] | join(" ")' <<<"$RP_OUT")" "each run has its kind; finished and broken runs are left out"
assert_eq "h-old" "$(jq -r '[.runs[] | select(.old) | .id] | join(" ")' <<<"$RP_OUT")" "only the run without activity for a day is old"
assert_eq "7:fix: the title" "$(rp_of a-live '"\(.ref):\(.title)"')" "the issue title wins over the request"
assert_eq "첫 줄 제목" "$(rp_of c-quiet .title)" "without an issue the title is the first line of the request"
assert_eq "null" "$(rp_of e-nopid '.pid | tostring')" "a run without a pid has a null pid"
pass "ps --json judges every active run and survives a broken state file"

# J3. ps --line은 같은 판정으로 같은 런을 센다.
RP_LINE="$(cd "$TEST_TMP" && HM_FEATURE_RUNS_DIR="$RP_ROOT" HM_RUN_LINE_MAX=9 bash "$DRIVER" ps --line)"
assert_contains "$RP_LINE" "▶ #7 deliver" "ps --line shows the live run"
assert_contains "$RP_LINE" "… repo-x" "ps --line shows the quiet run"
assert_contains "$RP_LINE" "+1 낡음" "ps --line counts the old run"
pass "ps --line and ps --json agree"

# J4. 프로젝트 이름은 origin 주소에서 읽는다: 원래 저장소·worktree·하위 폴더가 같은 이름이다.
make_repo "$TEST_TMP/proj-main"
git -C "$TEST_TMP/proj-main" remote add origin https://example.com/acme/widget.git
git -C "$TEST_TMP/proj-main" worktree add -q "$TEST_TMP/other-name" -b wt
mkdir -p "$TEST_TMP/other-name/sub"
rp_run j-proj running $$ 60 "$(jq -n --arg r "$TEST_TMP/proj-main" '{repo:$r}')"
rp_json "$TEST_TMP/other-name/sub"
assert_eq "widget:widget:repo-x" "$(jq -r .project <<<"$RP_OUT"):$(rp_of j-proj .project):$(rp_of a-live .project)" "a worktree subdirectory, its main repository, and a vanished repository get their project names"
pass "ps --json names projects by their origin without calling git"

# J5. 옵션 조합은 사용법 오류.
for bad in "ps --json --all" "ps --json --line" "status --json"; do
  RC=0
  # shellcheck disable=SC2086  # 낱말로 나눠 인자로 넘긴다
  (cd "$TEST_TMP" && bash "$DRIVER" $bad >/dev/null 2>&1) || RC=$?
  assert_eq "2" "$RC" "$bad is a usage error"
done
pass "ps --json rejects options it does not go with"

# O1. 러너는 자기를 띄운 세션을 .process.session에 남기고, 이어 가는 세션이 바뀌면 바꾼다. 무인 실행은 남기지 않는다.
new_driver_repo rpowner
RP_ACCT="$DRIVER_TMP/claude" # lib-driver의 driver()가 넘기는 CLAUDE_CONFIG_DIR
export CLAUDE_CODE_SESSION_ID=11111111-1111-4111-8111-111111111111 ORCA_TERMINAL_HANDLE=term_a
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval ($DRIVER_OUT)"
assert_eq "11111111-1111-4111-8111-111111111111|$RP_ACCT|term_a" "$(run_state '.process.session | "\(.id)|\(.config_dir)|\(.terminal)"')" "start records the session, its account folder, and its terminal"
export CLAUDE_CODE_SESSION_ID=22222222-2222-4222-8222-222222222222
unset ORCA_TERMINAL_HANDLE
driver_tty_approve
assert_eq "22222222-2222-4222-8222-222222222222|$RP_ACCT|" "$(run_state '.process.session | "\(.id)|\(.config_dir)|\(.terminal)"')" "the session that continues the run replaces the record"
assert_eq "11111111-1111-4111-8111-111111111111" "$(run_state .launched_by.session_id)" "launched_by keeps the first session"
unset CLAUDE_CODE_SESSION_ID
new_driver_repo rpnoowner
HM_INTERNAL_SESSION=1 CLAUDE_CODE_SESSION_ID=33333333-3333-4333-8333-333333333333 driver start --runtime codex --request "add feature"
assert_eq "false" "$(run_state '.process | has("session")')" "an unattended run records no session"
pass "the runner records the session that holds it"

# B1. 계정 전환 기록 한 줄은 progress.log의 마지막 활동 시각을 바꾸지 않는다.
RP_D="$RP_ROOT/repo-00000000/c-quiet"
RP_BEFORE="$(python3 -I -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$RP_D/progress.log")"
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import account_bg_move as m; m._progress({"dir": sys.argv[2]}, "account switch: note")' "$ROOT/scripts/board" "$RP_D"
assert_contains "$(tail -n 1 "$RP_D/progress.log")" "account switch: note" "the note is written"
assert_eq "$RP_BEFORE" "$(python3 -I -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$RP_D/progress.log")" "the note keeps the last activity time"
pass "an account switch note is not runner activity"

# M1. 모듈은 Claude 매니페스트가 가리키는 파일에만 등록한다. Codex는 hooks/hooks.json에 모르는 키가 있으면 hook을 모두 버린다.
assert_eq "hooks" "$(jq -r 'keys | join(" ")' "$ROOT/hooks/hooks.json")" "hooks/hooks.json has only the hooks key"
RP_MODS="$(jq -r .hooks "$ROOT/.claude-plugin/plugin.json")"
assert_eq "./mods/runner-pane/hooks.json" "$RP_MODS" "the Claude manifest names the module file"
assert_file "$ROOT/mods/runner-pane/$(jq -r '.modules[0]' "$ROOT/$RP_MODS")"
assert_file "$ROOT/$(jq -r .types "$ROOT/.claude-plugin/plugin.json")"
assert_eq "null" "$(jq -r '.hooks' "$ROOT/.codex-plugin/plugin.json")" "the Codex manifest does not name it"
pass "the panel module is registered for Claude Code only"

# M2. 패널 판정 함수(제목·이름표·세션 짝짓기·셸 인용).
if command -v node >/dev/null; then
  node "$ROOT/tests/fixtures/runner-pane-model.test.mjs" "$ROOT/mods/runner-pane/model.js" || fail "panel model functions"
  pass "panel model functions"
fi

finish_tests
