#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 승인 전 Bash 노드가 돈 실행은 터미널 approve만 승인으로 받는다(#894)
# 승인 전에 Bash를 여는 노드(write 또는 commands·network·browser)는 샌드박스 없이 대화 기록(Claude·Codex)에 "승인"을 꾸며 쓸 수 있다.
# 그런 노드가 돈 실행은 상태에 .pre_approval_bash를 남기고, Brief 승인·수리 동의·plan 게이트·workspace 멤버 승인에서 대화 기록을 읽지 않는다.
# 실행: bash tests/run.sh workflow-approval-bash
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

TERMINAL_ONLY="이 실행은 터미널에서 approve로만 승인할 수 있다"
assert_not_contains() { # 문자열 부분 문자열 설명
  case "$1" in *"$2"*) fail "$3 (found unexpected: $2)" ;; esac
}

# AC1: bug-fix의 reproduce(commands)가 승인 전에 대화 기록에 "승인" 줄(저장소 cwd·미래 시각·미래 mtime)을 쓴다.
# 러너는 표시를 남기고 그 줄을 승인으로 받지 않는다. resume도 대화 기록을 읽지 않고 무시했다고 알린다.
new_driver_repo apb_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10:waiting_approval:reproduce" "$DRIVER_RC:$(run_state .status):$(run_state '.pre_approval_bash.node // ""')" "a bug-fix run whose reproduce node ran before approval is marked and waits"
assert_eq "null" "$(run_state .approval)" "the forged transcript line is not taken as approval at start"
assert_contains "$DRIVER_OUT" "$TERMINAL_ONLY" "the brief says the run accepts only a terminal approve"
assert_contains "$DRIVER_OUT" "노드(reproduce)가 돌아 대화 기록을 바꿀 수 있었다" "the brief names the node and the reason"
assert_not_contains "$DRIVER_OUT" '대화에 "승인"이라고 입력한 뒤' "the brief does not offer a conversation approval"
driver resume
assert_eq "10:null:0" "$DRIVER_RC:$(run_state .approval):$(grep -c '^fix ' "$FAKE_LOG" || true)" "resume does not approve from the forged transcript and fix does not run"
assert_contains "$DRIVER_OUT" '대화에 입력한 "승인"은 무시했다 (터미널에서 approve)' "resume says a conversation approval was ignored"
assert_contains "$DRIVER_OUT" "$TERMINAL_ONLY" "resume repeats the terminal-only guidance"
pass "approval-bash: a forged transcript approval after a pre-approval Bash node is ignored"

# AC7: tty가 없는 approve는 10으로 끝나고, 대화 승인 안내 대신 터미널 전용인 이유를 알린다.
driver approve
assert_eq "10" "$DRIVER_RC" "approve without a terminal keeps waiting"
assert_not_contains "$DRIVER_OUT" 'type "승인"' "approve without a terminal does not offer a conversation approval for a marked run"
assert_contains "$DRIVER_OUT" "$TERMINAL_ONLY" "approve without a terminal explains why only a terminal approves"
pass "approval-bash: approve without a terminal explains the terminal-only rule"

# AC2: 터미널(pty)에서 approve에 y를 넣으면 승인(source terminal)되고 다음 노드로 간다.
driver_tty_approve
assert_eq "terminal" "$(run_state .approval.source)" "a terminal approve records the approval"
[[ "$(grep -c '^fix ' "$FAKE_LOG" || true)" -ge 1 ]] || fail "the terminal-approved run goes on to fix (rc=$DRIVER_RC log=$(tr '\n' ';' <"$FAKE_LOG"))"
assert_eq "reproduce" "$(run_state .pre_approval_bash.node)" "the mark stays after approval"
pass "approval-bash: a terminal approve moves the marked run on"

# AC3: review의 inspect(commands)가 돈 실행의 수리 동의(await_repair)도 대화 기록을 받지 않고 터미널 approve만 받는다.
new_driver_repo apb_review
commit_review_doc
echo change >"$DRIVER_REPO/feature.txt"
driver start --workflow review --runtime codex --request "review my uncommitted change"
assert_eq "10:waiting_approval:inspect" "$DRIVER_RC:$(run_state .status):$(run_state '.pre_approval_bash.node // ""')" "a review run waits for repair consent with the mark"
say_in_claude "승인"
driver resume
assert_eq "10:null:0" "$DRIVER_RC:$(run_state .approval):$(grep -c '^repair ' "$FAKE_LOG" || true)" "a conversation approval does not start the repair"
assert_contains "$DRIVER_OUT" "수리: $TERMINAL_ONLY" "the repair guidance says only a terminal approves"
assert_contains "$DRIVER_OUT" "무시했다" "resume says the conversation approval was ignored"
driver_tty_approve
assert_eq "terminal" "$(run_state .approval.source)" "a terminal approve consents to the repair"
[[ "$(grep -c '^repair ' "$FAKE_LOG" || true)" -ge 1 ]] || fail "the terminal-approved review repairs (rc=$DRIVER_RC log=$(tr '\n' ';' <"$FAKE_LOG"))"
pass "approval-bash: repair consent after a pre-approval Bash node needs a terminal approve"

# AC4: discover·brief에 Bash가 없는 feature 실행은 표시가 없고 대화 기록 승인을 그대로 받는다.
new_driver_repo nobash_feature
driver start --runtime codex --request "add feature"
assert_eq "10:false" "$DRIVER_RC:$(run_state 'has("pre_approval_bash")')" "a feature run without a pre-approval Bash node is not marked"
assert_contains "$DRIVER_OUT" '대화에 "승인"이라고 입력한 뒤 resume' "the brief still offers a conversation approval"
say_in_claude "승인"
driver resume
assert_eq "claude-transcript" "$(run_state .approval.source)" "the conversation approval approves an unmarked run"
assert_contains "$(<"$FAKE_LOG")" "deliver " "the approved feature run delivers"
assert_not_contains "$DRIVER_OUT" "무시했다" "an unmarked run does not say an approval was ignored"
pass "approval-bash: a run without a pre-approval Bash node keeps transcript approval"

# AC5: 노드 이름이 아니라 그래프의 도구 열로 판정한다 — 저장소 그래프에서 feature discover에 commands만 더하면 표시가 남는다.
new_driver_repo apb_graph
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq '.nodes.discover.commands = true' "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m graph
driver start --runtime codex --request "add feature"
assert_eq "10:discover:null" "$DRIVER_RC:$(run_state '.pre_approval_bash.node // ""'):$(run_state .approval)" "a discover node given commands in the graph marks the run and the forged approval is refused"
driver resume
assert_eq "10:0" "$DRIVER_RC:$(grep -c '^deliver ' "$FAKE_LOG" || true)" "resume of the marked feature run does not deliver"
pass "approval-bash: the mark follows the graph's tool columns, not node names"

# AC6: HM_APPROVAL=auto는 표시가 있어도 지금처럼 정책이 승인하고 진행한다.
new_driver_repo apb_auto
with_policy pr-only auto
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "0:done:auto-policy:reproduce" "$DRIVER_RC:$(run_state .status):$(run_state .approval.source):$(run_state .pre_approval_bash.node)" "auto approval is unchanged for a marked run"
pass "approval-bash: HM_APPROVAL=auto is unchanged"

# AC8: workspace 인계 실행에 표시가 있으면 workspace_hint가 멤버 승인 대신 터미널 전용 문구를 내고, "승인 <멤버>"를 받지 않는다.
WS_ROOT="$DRIVER_TMP/ws"
mkdir -p "$WS_ROOT/.ai-harness"
printf '{"workspace_id":"ws","members":[{"path":"repo-apb_ws","project_id":"apb_ws"}]}\n' >"$WS_ROOT/.ai-harness/workspace.json"
FAKE_SCENARIO=apb_ws FAKE_LOG="$DRIVER_TMP/apb_ws.log"
DRIVER_REPO="$WS_ROOT/repo-apb_ws"
copy_repo_template "$DRIVER_REPO"
: >"$DRIVER_TMP/data/config" # 앞 블록의 HM_APPROVAL=auto를 지운다
DRIVER_REPO="$(cd "$DRIVER_REPO" && pwd -P)" WS_ROOT="$(cd "$WS_ROOT" && pwd -P)"
: >"$FAKE_LOG"
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10:reproduce" "$DRIVER_RC:$(run_state '.pre_approval_bash.node // ""')" "a marked workspace member run waits"
assert_contains "$DRIVER_OUT" "workspace 인계: 이 Brief(" "the workspace hint is still shown"
assert_contains "$DRIVER_OUT" "답을 기다린다. $TERMINAL_ONLY" "the workspace hint gives the terminal-only line"
assert_not_contains "$DRIVER_OUT" "승인 repo-apb_ws" "the workspace hint does not offer a named member approval"
say_in_claude "승인 repo-apb_ws" "$WS_ROOT"
driver resume
assert_eq "10:null" "$DRIVER_RC:$(run_state .approval)" "a named member approval in the workspace conversation is refused for a marked run"
pass "approval-bash: workspace member approval is terminal-only for a marked run"

# 가짜 런타임이 읽기 전용 노드(review scope, codex -s read-only)에서 .git 안·저장소 밖에 쓰는 경우(#896): 현재 동작을 고정한다.
# 지문은 작업 트리와 HEAD만 본다 — .git 안·저장소 밖 쓰기는 codex read-only 샌드박스가 막을 몫이라 러너는 그대로 이어 간다.
gw_review() { # scenario
  new_driver_repo "$1"
  commit_review_doc
  echo change >"$DRIVER_REPO/feature.txt"
  driver start --workflow review --runtime codex --request "review my uncommitted change"
}
gw_review gw_git
assert_eq "10:waiting_approval:classify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a write inside .git that leaves HEAD alone does not change the run"
assert_file "$DRIVER_REPO/.git/gw-note"
assert_contains "$(<"$FAKE_LOG")" "scope read-only" "the scope node runs in the read-only sandbox"
gw_review gw_git_head
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "a write inside .git that moves HEAD stops the run"
assert_contains "$DRIVER_OUT" "read-only node 'scope' changed" "the stop names the read-only node whose .git write moved HEAD"
gw_review gw_out
assert_eq "10:waiting_approval:classify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a write outside the repository does not change the run"
assert_file "$TEST_TMP/gw-outside/note"
assert_contains "$(<"$FAKE_LOG")" "scope read-only" "the scope node that wrote outside runs in the read-only sandbox"
pass "approval-bash: writes inside .git or outside the repository keep the current behavior (#896)"

# 대화 기록을 위조한 표시 실행(apb_review)도 decline은 터미널 없이 수리하지 않고 끝낸다(#896).
new_driver_repo apb_review_decline
commit_review_doc
echo change >"$DRIVER_REPO/feature.txt"
driver start --workflow review --runtime codex --request "review my uncommitted change"
assert_eq "10:waiting_approval:inspect" "$DRIVER_RC:$(run_state .status):$(run_state '.pre_approval_bash.node // ""')" "a marked review run waits for repair consent"
assert_contains "$DRIVER_OUT" "decline --run" "the terminal-only repair guidance also shows how to decline"
driver resume
assert_eq "10:null" "$DRIVER_RC:$(run_state .approval)" "the forged approval is still ignored"
driver decline
assert_eq "20:user_decision:0" "$DRIVER_RC:$(run_state .status):$(grep -c '^repair ' "$FAKE_LOG" || true)" "decline needs no terminal and ends the marked run without a repair"
assert_contains "$DRIVER_OUT" "repair declined" "the marked run outcome names the decline"
pass "approval-bash: decline ends a marked run without a terminal (#896)"

finish_tests
