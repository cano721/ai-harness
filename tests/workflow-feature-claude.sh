#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — Claude 스트림 진행 줄·읽기 전용 위반·검사 실패 수리(feature)
# 실행: bash tests/run.sh workflow-feature-claude
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# Claude 세션은 stream-json으로 돌려 도구 호출을 실시간 진행 줄로 보인다. 원본 스트림(파일 내용·명령 인자·모델 문장)은 디스크에 남기지 않는다.
new_driver_repo claude_stream
driver start --runtime claude --request "add feature"
assert_eq "10" "$DRIVER_RC" "a claude run stops at approval like codex"
say_in_claude "승인"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "claude results come from the stream's result event"
RUN_DIR="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
assert_contains "$DRIVER_OUT" "deliver · Read src/app.ts" "tool calls show live on stderr with repo-relative paths"
assert_contains "$(<"$RUN_DIR/progress.log")" "review-0 · Bash: call the api" "progress.log keeps one line per tool call; Bash shows its description"
assert_contains "$(<"$RUN_DIR/progress.log")" "brief --next--> approval" "progress.log also keeps node transitions"
assert_contains "$(<"$RUN_DIR/progress.log")" "review-0 · Bash: curl" "Bash without a description shows the program name, skipping VAR= assignments"
assert_contains "$(<"$RUN_DIR/progress.log")" "review-0 · Grep useAuth in src" "Grep shows its pattern and repo-relative path"
assert_contains "$DRIVER_OUT" "progress: $RUN_DIR/progress.log" "resume also announces the progress file"
! grep -rq 'SECRET' "$RUN_DIR" || fail "tool inputs, tool results, and model text never reach the run directory: $(grep -rl 'SECRET' "$RUN_DIR")"
assert_eq "1" "$(find "$(dirname "$RUN_DIR")" -maxdepth 0 -perm 700 | wc -l | tr -d ' ')" "run directories are readable only by their owner"
HM_FEATURE_RUNS_DIR="$DRIVER_TMP/runs" bash "$DRIVER" watch --repo "$DRIVER_REPO" >"$DRIVER_TMP/watch.out" 2>&1 &
WATCH_PID=$!
for _ in $(seq 50); do grep -q 'Bash: call the api' "$DRIVER_TMP/watch.out" 2>/dev/null && break; sleep 0.2; done
kill "$WATCH_PID" 2>/dev/null || true
wait "$WATCH_PID" 2>/dev/null || true
assert_contains "$(<"$DRIVER_TMP/watch.out")" "review-0 · Bash: call the api" "watch follows the latest run's progress"
new_driver_repo claude_fail
FAKE_CLAUDE_FAIL=1 driver start --runtime claude --request "add feature"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a failed claude session is incomplete even though the progress filter succeeds"

if ! (exec 3<>/dev/tty) 2>/dev/null; then
  new_driver_repo no_tty
  driver start --runtime codex --request "add feature"
  driver approve
  assert_eq "10" "$DRIVER_RC" "terminal approval needs a real terminal"
fi

start_and_approve brief_writes
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "a write during a read-only node stops the run"
assert_eq "discover read-only schema=;" "$(tr '\n' ';' <"$FAKE_LOG")" "nothing runs after a violation"
start_and_approve nocheck
assert_eq "30:brief" "$DRIVER_RC:$(run_state .node)" "a brief without a verification command cannot be approved"
FAKE_CHECK="grep -q fixed feature.txt" start_and_approve fixcheck
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a failing driver-run check goes to repair, then review"
assert_eq "deliver;repair;review" "$(tail -n 3 "$FAKE_LOG" | cut -d' ' -f1 | paste -sd ';' -)" "check failure skips the reviewer and repairs first"
pass "feature runner: claude stream, read-only violations, and check-failure repair"

# 리뷰 계열 노드는 테스트·재현을 직접 돌려야 하므로 그래프에 commands:true가 있다(쓰기는 작업 트리 지문 비교가 막는다, #834). 원본 템플릿 그래프를 본다.
BUGFIX_GRAPH="$ROOT/templates/fix-bug/references/bug-fix-graph.json"
POLISH_GRAPH="$ROOT/templates/design-polish/references/design-polish-graph.json"
REVIEW_GRAPH="$ROOT/templates/review/references/review-graph.json"
assert_eq "true" "$(jq -r '.nodes.review.commands' "$FEATURE_GRAPH")" "feature review node may run commands"
assert_eq "true" "$(jq -r '.nodes.review.commands' "$BUGFIX_GRAPH")" "bug-fix review node may run commands"
assert_eq "true" "$(jq -r '.nodes.review.commands' "$POLISH_GRAPH")" "design-polish review node may run commands"
assert_eq "true" "$(jq -r '.nodes.inspect.commands' "$REVIEW_GRAPH")" "review graph inspect node may run commands"
assert_eq "true" "$(jq -r '.nodes.re_review.commands' "$REVIEW_GRAPH")" "review graph re_review node may run commands"
assert_eq "driver:true" "$(jq -r '.nodes.verify | "\(.actor):\(.commands)"' "$REVIEW_GRAPH")" "review graph verify stays a driver node that may run commands"
pass "review-family graph nodes declare commands:true"

# Claude 리뷰 세션은 Bash까지 받아 테스트·재현을 돌리고, 산출물은 증거 디렉터리(--add-dir)에만 둔다(#834).
new_driver_repo claude_review_tools
export FAKE_CLAUDE_ARGS_LOG="$DRIVER_TMP/claude-args.jsonl"
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --runtime claude --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the claude review run finishes"
RV_RUN_DIR="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
RV_CALL="$(jq -c 'select(.node == "review")' "$FAKE_CLAUDE_ARGS_LOG" | head -n 1)"
rv_after() { jq -r --arg f "$1" '.args as $a | ($a | index($f)) as $i | if $i == null then "" else $a[$i + 1] end' <<<"$RV_CALL"; }
assert_eq "Read,Grep,Glob,Bash" "$(rv_after --tools)" "a claude review session may run Bash besides the read tools"
assert_eq "$RV_RUN_DIR/review-0" "$(rv_after --add-dir)" "a claude review session writes only under its evidence directory"
# 지문 비교는 끝난 뒤에야 알아차린다. git 상태·원격을 바꾸는 명령은 세션에서 미리 거부한다(#834 리뷰).
RV_DENY="$(jq -r '.args as $a | ($a | index("--disallowedTools")) as $i | if $i == null then "" else $a[$i + 1:] | join(" ") end' <<<"$RV_CALL")"
for pat in "Bash(git stash*)" "Bash(git checkout*)" "Bash(git reset*)" "Bash(git commit*)" "Bash(git push*)" "Bash(gh pr merge*)" "Bash(gh pr comment*)" "Bash(gh api*-X*)" "Bash(gh api*--method*)"; do
  assert_contains "$RV_DENY" "$pat" "a claude review session refuses $pat"
done
pass "claude review session: Bash tool and evidence directory"

# 리뷰 프롬프트: diff 직접 확인, 관련 테스트·재현 직접 실행, 못 돌린 것과 이유 기록, 바뀐 동작을 설명하는 skills·docs 갱신 확인(#834). 키워드: git diff / run the relevant tests / reproduction / could not run / skills or docs.
RV_PROMPT="$(<"$RV_RUN_DIR/review-0.prompt")"
assert_contains "$RV_PROMPT" "git diff" "the review reads the diff itself"
assert_contains "$RV_PROMPT" "run the relevant tests" "the review runs the tests that cover the changed behavior itself"
assert_contains "$RV_PROMPT" "reproduction" "the review re-runs the reproduction itself"
assert_contains "$RV_PROMPT" "could not run" "the review records what it could not run and why"
assert_contains "$RV_PROMPT" "skills" "the review checks that skills describing the changed behavior were updated"
assert_contains "$RV_PROMPT" "skills or docs" "the review checks that skills or docs describing the changed behavior were updated"
assert_contains "$RV_PROMPT" "Do not change git state" "the review is told not to change git state"
assert_contains "$RV_PROMPT" "do not run the full suite" "the review runs only the tests for the changed areas"
pass "review prompt: run tests, record what could not run, check skills and docs"

# 리뷰 세션이 Bash를 받아도 작업 트리는 지문 비교가 지킨다 — claude 런에서도 exit 40으로 멈춘다(회귀 방지 안전망, 수정 전에도 통과할 수 있다).
new_driver_repo fp_review_edits
echo orig >"$DRIVER_REPO/scratch.txt"
driver start --runtime claude --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "a claude review that rewrites the working tree stops the run"
assert_contains "$DRIVER_OUT" "changed the working tree" "the stop names the read-only write"
pass "claude review: working-tree fingerprint stops writes"

finish_tests
