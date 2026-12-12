#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 검사 명령 자체의 오류(#1020): usage·없는 파일·없는 명령·셸 문법 오류는 repair 횟수를 쓰지 않고 Brief로 돌아가 명령을 고친다
# 실행: bash tests/run.sh workflow-feature-check-command-error
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

# 필수 인자 없이 부르면 usage를 내고 exit 2인 검사 스크립트. 저장소 밖에 둬 러너가 만든 변경으로 세지 않는다.
CE_TOOL="$DRIVER_TMP/check-paths.sh"
printf '%s\n' '#!/usr/bin/env bash' 'if (($# == 0)); then printf "usage: check-paths.sh --all | <file>...\n" >&2; exit 2; fi' >"$CE_TOOL"
CE_BAD="bash $CE_TOOL"
CE_GOOD="bash $CE_TOOL --all"
CE_EDGE="repair --check_command_error--> brief"
ce_auto() { new_driver_repo "$1"; printf 'HM_APPROVAL=auto\n' >"$DRIVER_TMP/data/config"; }
ce_result() { printf '%s:%s:%s' "$DRIVER_RC" "$(run_state .status)" "$(run_state .attempts)"; }
ce_sessions() { grep -c "^$1 " "$FAKE_LOG" || true; }

# B1. auto: usage 오류면 repair 세션 없이 Brief로 돌아가 명령을 고치고, 다시 돈 deliver가 파일을 바꾸지 않아도 끝까지 간다.
ce_auto ce_usage
FAKE_CHECK="$CE_BAD" FAKE_CHECK_REWRITE="$CE_GOOD" driver start --runtime codex --request "add feature"
assert_eq "0:done:0" "$(ce_result)" "a usage error is fixed in the brief without a repair attempt ($DRIVER_OUT)"
assert_contains "$(brief_history)" "$CE_EDGE" "the run returns to the brief through check_command_error"
assert_eq "0:2:1" "$(ce_sessions repair):$(ce_sessions deliver):$(run_state .brief_rewrites)" "no repair session, deliver runs again, one brief rewrite"
assert_eq "$(jq -cn --arg c "$CE_GOOD" '[$c]')" "$(run_state '.checks | tojson')" "the fixed command is the approved check"
CE_FEEDBACK="$(<"$FAKE_LOG.revise")"
assert_contains "$CE_FEEDBACK" "Changes already made in this run" "the brief is told about the changes already made"
CE_FEEDBACK="${CE_FEEDBACK#*Revise it with this feedback}"
assert_contains "$CE_FEEDBACK" "$CE_BAD (exit 2)" "the feedback names the command and its exit code"
assert_contains "$CE_FEEDBACK" "usage error" "the feedback gives the reason"
assert_contains "$CE_FEEDBACK" "usage: check-paths.sh --all" "the feedback carries the output"
assert_contains "$CE_FEEDBACK" "do not change the scope" "the feedback keeps the scope"
assert_eq "null:null:[]:[]" "$(run_state '"\(.check_command_error):\(.command_fix):\(.findings | tojson):\(.repair_checks | tojson)"')" "the command error leaves no repair state behind"
pass "a usage error goes back to the brief without using a repair attempt (#1020)"

# B2. human: 바뀐 명령은 다시 승인을 받아야 한다.
FAKE_CHECK="$CE_BAD" FAKE_CHECK_REWRITE="$CE_GOOD" start_and_approve ce_human
assert_eq "10:waiting_approval:0" "$(ce_result)" "the fixed command waits for a person ($DRIVER_OUT)"
assert_eq "$(jq -cn --arg c "$CE_GOOD" '[$c]')" "$(run_state '.checks | tojson')" "the waiting brief has the fixed command"
FAKE_CHECK="$CE_GOOD" driver_tty_approve
[[ "$(run_state .status)" == "done" ]] || driver resume
assert_eq "done:0:0" "$(run_state .status):$(run_state .attempts):$(ce_sessions repair)" "after the approval the run ends done ($DRIVER_OUT)"
pass "a fixed check command needs approval again (#1020)"

# B3. 계속 usage 오류면 재작성 한도 뒤 사람에게 넘긴다. 사유에 고칠 명령이 나온다.
ce_auto ce_keep
FAKE_CHECK="$CE_BAD" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:0" "$(ce_result)" "a command that stays wrong goes to a person ($DRIVER_OUT)"
assert_eq "0:$(jq -r '.limits.max_brief_rewrites' "$FEATURE_GRAPH")" "$(ce_sessions repair):$(run_state .brief_rewrites)" "the rewrite limit is used up without a repair session"
assert_contains "$(run_state .message)" "$CE_BAD" "the reason names the command to fix"
pass "a check command that stays wrong goes to a person after the rewrite limit (#1020)"

# B4. 없는 파일·없는 명령·셸 문법 오류도 같다. exit 127의 hint와 command 기록은 그대로다.
ce_rewritten() { # scenario check 판정이유
  ce_auto "$1"
  FAKE_CHECK="$2" FAKE_CHECK_REWRITE=true driver start --runtime codex --request "add feature"
  assert_eq "0:done:0" "$(ce_result)" "$1 is fixed in the brief ($DRIVER_OUT)"
  assert_contains "$(brief_history)" "$CE_EDGE" "$1 returns to the brief"
  assert_contains "$(<"$FAKE_LOG.revise")" "$3" "$1: the feedback gives the reason"
}
ce_rewritten ce_file "grep -q x 'docs/없는 파일.md'" "missing file: docs/없는 파일.md"
assert_contains "$(<"$FAKE_LOG.revise")" "keep the command" "a file this change creates keeps its command"
ce_rewritten ce_script "bash scripts/none.sh --all" "missing file: scripts/none.sh"
# GNU 도구는 경로를 따옴표로 감싸고(UTF-8 로캘은 ‘ ’), 한국어 스크립트는 사용법:으로 시작한다.
printf "ls: cannot access 'docs/none.md': No such file or directory\n" >"$DRIVER_TMP/gnu-quote.txt"
printf 'ls: cannot access \342\200\230docs/none.md\342\200\231: No such file or directory\n' >"$DRIVER_TMP/gnu-quote-utf8.txt"
printf '\n  사용법: check.sh <파일>...\n' >"$DRIVER_TMP/usage-ko.txt"
ce_rewritten ce_gnu_quote "cat $DRIVER_TMP/gnu-quote.txt; test -f docs/none.md" "missing file: docs/none.md"
ce_rewritten ce_gnu_quote_utf8 "cat $DRIVER_TMP/gnu-quote-utf8.txt; test -f docs/none.md" "missing file: docs/none.md"
ce_rewritten ce_usage_ko "cat $DRIVER_TMP/usage-ko.txt; exit 64" "usage error"
ce_rewritten ce_syntax "if true; then echo" "shell syntax error"
ce_rewritten ce_127 "no-such-command-1020 --all" "command not found: no-such-command-1020"
assert_eq "no-such-command-1020 --all" "$(jq -s -r '[.[][] | select(.exit == 127 and ((.hint // "") | contains("검사 명령 형식 확인"))) | .command] | unique | join(",")' "$(run_dir)"/*.checks.json)" "checks.json keeps the command and the 127 hint"
CE_KEPT_LOG="$(jq -r '.[0].log' "$(run_dir)/review-0.command-error-1.checks.json")"
assert_contains "$(<"$CE_KEPT_LOG")" "command not found" "the kept record points at the kept log of the wrong command"
pass "missing files, missing commands, and shell syntax errors go back to the brief (#1020)"

# B5. 사람이 --check로 준 명령은 Brief 재작성으로 고칠 수 없다.
ce_auto ce_cli
driver start --runtime codex --request "add feature" --check "$CE_BAD"
assert_eq "20:user_decision:0" "$(ce_result)" "a wrong --check goes to a person ($DRIVER_OUT)"
assert_eq "0:0" "$(run_state '.brief_rewrites // 0'):$(ce_sessions repair)" "a wrong --check uses no rewrite and no repair"
assert_contains "$(run_state .message)" "--check" "the reason says the command came from --check"
assert_contains "$(run_state .message)" "$CE_BAD" "the reason names the command"
pass "a wrong --check command goes to a person without a brief rewrite (#1020)"

# B6. 전이가 없는 그래프(동기화 전 feature, bug-fix)는 repair 없이 사람에게 넘긴다.
ce_auto ce_old_graph
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq 'del(.transitions[] | select(.when == "check_command_error"))' "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -qm graph
FAKE_CHECK="$CE_BAD" FAKE_CHECK_REWRITE="$CE_GOOD" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:0:0" "$(ce_result):$(ce_sessions repair)" "a graph without the edge hands the command to a person ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "$CE_BAD" "the old-graph reason names the command"
ce_auto ce_bugfix
FAKE_CHECK="$CE_BAD" driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "20:user_decision:0:0" "$(ce_result):$(ce_sessions repair)" "bug-fix hands the command to a person ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "$CE_BAD" "the bug-fix reason names the command"
pass "graphs without the edge hand a wrong command to a person without a repair (#1020)"

# B7. 명령 오류와 진짜 실패가 섞이면 명령부터 고치고, 진짜 실패만 repair 한 번을 쓴다.
ce_auto ce_mixed
FAKE_CHECK="$CE_BAD" FAKE_CHECK_REWRITE="$CE_GOOD" FAKE_EXTRA_CHECK="grep -q fixed feature.txt" driver start --runtime codex --request "add feature"
assert_eq "0:done:1:1" "$(ce_result):$(ce_sessions repair)" "only the real failure uses a repair ($DRIVER_OUT)"
assert_eq "$CE_EDGE" "$(brief_history | tr ';' '\n' | grep '^repair' | head -n 1)" "the command is fixed before the repair"
pass "a wrong command is fixed before a real failure is repaired (#1020)"

# B8. 로컬 final_checks의 명령 오류도 같은 길로 간다.
ce_auto ce_final
FAKE_FINAL_CHECK="$CE_BAD" FAKE_FINAL_CHECK_REWRITE="$CE_GOOD" driver start --runtime codex --request "add feature"
assert_eq "0:done:0:0" "$(ce_result):$(ce_sessions repair)" "a usage error in final_checks is fixed in the brief ($DRIVER_OUT)"
assert_contains "$(brief_history)" "$CE_EDGE" "the final check failure returns to the brief"
assert_eq "$(jq -cn --arg c "$CE_GOOD" '[$c]')" "$(run_state '.final_checks | tojson')" "the fixed final check is approved"
pass "a usage error in local final_checks goes back to the brief (#1020)"

# C1. 명령이 멀쩡한 실패는 지금처럼 repair로 간다: usage 없는 exit 2, 출력 중간의 usage:(exit 1), 실패 표식이 있는 usage(exit 2),
# 스크립트 안의 command not found, 명령에 없는 파일의 No such file.
ce_repaired() { # scenario check
  ce_auto "$1"
  FAKE_CHECK="grep -q fixed feature.txt || { $2; }" driver start --runtime codex --request "add feature"
  assert_eq "0:done:1" "$(ce_result)" "$1 is repaired ($DRIVER_OUT)"
  [[ "$(brief_history)" != *check_command_error* ]] || fail "$1 is not a command error: $(brief_history)"
}
CE_OUT="$DRIVER_TMP/ce-out"
mkdir -p "$CE_OUT"
printf 'src/a.ts(1,2): error TS2322: wrong type\n' >"$CE_OUT/tsc.txt"
printf 'running\nusage: printed by a passing test\nassertion failed\n' >"$CE_OUT/middle.txt"
printf 'usage: printed by the product\nFAIL: total\n' >"$CE_OUT/marker.txt"
printf '%s\n' '#!/usr/bin/env bash' 'true' 'no-such-tool-1020' >"$CE_OUT/inner.sh"
printf '%s\n' '#!/usr/bin/env bash' 'cat inner-missing.txt' >"$CE_OUT/inner-file.sh"
ce_repaired ce_tsc "cat $CE_OUT/tsc.txt; exit 2"
ce_repaired ce_middle "cat $CE_OUT/middle.txt; exit 1"
ce_repaired ce_marker "cat $CE_OUT/marker.txt; exit 2"
ce_repaired ce_inner "bash $CE_OUT/inner.sh"
ce_repaired ce_inner_file "bash $CE_OUT/inner-file.sh"
pass "real failures still go to repair (#1020)"

# C2. 명령을 고치는 길이 아닌 deliver는 바뀐 것이 없으면 지금처럼 끝난다. 명령을 고친 뒤의 허용도 만든 변경이 있을 때만이다.
ce_auto noop
driver start --runtime codex --request "add feature"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a plain deliver that changes nothing ends incomplete ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "deliver changed nothing" "the reason is unchanged"
pass "a plain deliver that changes nothing still ends incomplete (#1020)"

finish_tests
