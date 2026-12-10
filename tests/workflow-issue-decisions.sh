#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 결정 묻기(#716): Brief의 ask 목록 → 런 상태 $RUN/decisions.json, approval 앞 waiting_decision(exit 10),
# 질문 코멘트(번호·옵션·추천·/harness 안내)와 harness:needs-decision, resume --decide(부분 답·의존 round·all=recommended·자유 서술·재답),
# 거부(exit 2, 파일 불변), 모두 답하면 working·Brief 재작성·결정 기록·기존 승인 게이트, 새 round, 5건 이상 분할 제안, PR 본문 지시.
# 실제 GitHub는 부르지 않는다: 가짜 gh(이슈 명령만, 나머지는 tests/fixtures/driver/gh)를 쓴다.
# 실행: bash tests/run.sh workflow-issue-decisions
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

ID_FIX="$ROOT/tests/fixtures/issue-source"
ID_BIN="$TEST_TMP/id-bin"
ID_GH_LOG="$TEST_TMP/id-gh.log"
ID_COMMENTS="$TEST_TMP/id-comments"
mkdir -p "$ID_BIN" "$ID_COMMENTS"
cat >"$ID_BIN/gh" <<EOF
#!/usr/bin/env bash
case "\$1" in
  issue|label) ;;
  *) exec '$ROOT/tests/fixtures/driver/gh' "\$@" ;;
esac
printf '%s\n' "\$*" >>'$ID_GH_LOG'
case "\$1 \$2" in
  "issue view") cat '$ID_FIX/gh-issue-runner.json' ;;
  "issue edit") : ;;
  "label list") echo '[]' ;;
  "label create") : ;;
  "issue comment")
    n="\$(ls '$ID_COMMENTS' | wc -l | tr -d ' ')"
    cp "\$5" '$ID_COMMENTS'/"\$((n + 1)).md"
    echo "https://github.com/acme/svc/issues/42#issuecomment-1" ;;
  *) echo "unexpected gh \$*" >&2; exit 9 ;;
esac
EOF
chmod +x "$ID_BIN/gh"

dec_driver() { # args... → DRIVER_RC, DRIVER_OUT
  DRIVER_RC=0
  DRIVER_OUT="$(HM_APPROVAL='' HM_APPROVAL_REPOS='' HM_RUNTIME='' HM_RUNTIME_REPOS='' HM_TARGET_CI='' HM_TARGET_CI_REPOS='' HARNESS_METRICS_DIR="$DRIVER_TMP/data" HM_FEATURE_RUNS_DIR="$DRIVER_TMP/runs" CLAUDE_CONFIG_DIR="$DRIVER_TMP/claude" CODEX_HOME="$DRIVER_TMP/codex" \
    FAKE_LOG="$FAKE_LOG" FAKE_SCENARIO="$FAKE_SCENARIO" FAKE_DRIVER="$DRIVER" FAKE_CHECK="${FAKE_CHECK:-true}" PATH="$ID_BIN:$ROOT/tests/fixtures/driver:$PATH" \
    HM_PLUGIN_ROOT="$ROOT" HM_INTERNAL_SESSION='' HARNESS_CLAUDE_SETTINGS="$TEST_TMP/none.json" \
    ATLASSIAN_USER='' ATLASSIAN_API_TOKEN='' JIRA_BASE_URL='' GH_HOST='' HM_ISSUE_RE='' \
    bash "$DRIVER" "$@" --repo "$DRIVER_REPO" 2>&1 </dev/null)" || DRIVER_RC=$?
}
dec_repo() { # scenario [approval] → pr-only 저장소와 GitHub 이슈 소스 설정
  new_driver_repo "$1"
  with_policy pr-only "${2:-}"
  mkdir -p "$DRIVER_TMP/data/issues"
  printf '{"source":"github","repo":"acme/svc"}\n' >"$DRIVER_TMP/data/issues/$(basename "$DRIVER_REPO").json"
  : >"$ID_GH_LOG"
  rm -f "$ID_COMMENTS"/*.md
}
dec_run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
dec() { jq -r "$1" "$(dec_run_dir)/decisions.json"; } # jq-filter → decisions.json 값
dec_item() { dec ".[] | select(.id == \"$1\") | $2"; }
comments_n() { find "$ID_COMMENTS" -name '*.md' | wc -l | tr -d ' '; }
last_comment() { cat "$ID_COMMENTS/$(comments_n).md"; }
ISO_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'

# A1: Brief가 결정 3건(D1·D2 독립, D3은 D1에 의존)을 내면 승인 노드 앞에서 waiting_decision(exit 10)으로 멈추고,
# decisions.json(11개 필드), 질문 코멘트 1건, needs-decision 라벨을 남긴다. 쓰기 노드는 돌지 않는다.
dec_repo is_decide
dec_driver start --runtime claude --issue 42
assert_eq 10 "$DRIVER_RC" "open decisions stop the run with exit 10 ($DRIVER_OUT)"
assert_eq waiting_decision "$(run_state .status)" "status is waiting_decision"
assert_eq approval "$(run_state .node)" "the run waits at the approval node"
RUN_DIR="$(dec_run_dir)"
assert_file "$RUN_DIR/decisions.json"
assert_eq true "$(dec 'all(.[]; has("id") and has("question") and has("options") and has("recommended") and has("rationale") and has("depends_on")
  and has("round") and has("status") and has("answer") and has("answered_by") and has("answered_at"))')" "every decision has all eleven fields"
assert_eq "open|1" "$(dec_item D1 '"\(.status)|\(.round)"')" "D1 opens in round 1"
assert_eq "open|1" "$(dec_item D2 '"\(.status)|\(.round)"')" "D2 opens in round 1"
assert_eq "deferred|null" "$(dec_item D3 '"\(.status)|\(.round)"')" "D3 waits for D1"
assert_eq 1 "$(grep -c '^issue comment 42 --body-file' "$ID_GH_LOG")" "one question comment"
C1="$(last_comment)"
for s in "D1" "D2" "CSV" "XLSX" "★" "가장 단순" "/harness D1 A" "/harness all recommended" "시간이 지나도 기본값으로 확정하지 않음" "나중에 물음"; do
  assert_contains "$C1" "$s" "the question comment has $s"
done
assert_contains "$(cat "$ID_GH_LOG")" "issue edit 42 --add-label harness:needs-decision" "the issue is marked needs-decision"
[[ "$(cat "$FAKE_LOG")" != *deliver* ]] || fail "no write node runs while decisions are open"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "the work tree is untouched"
assert_contains "$DRIVER_OUT" "resume --decide" "the output says how to answer"
dec_driver status
assert_contains "$DRIVER_OUT" "D1" "status shows the decision table"
assert_contains "$DRIVER_OUT" "resume --decide" "status says how to answer"
dec_driver wait
assert_eq 10 "$DRIVER_RC" "wait reports waiting_decision as 10"
assert_contains "$DRIVER_OUT" "waiting_decision" "wait names the state"
assert_contains "$DRIVER_OUT" "resume --decide" "wait says how to answer"
pass "brief decisions stop before approval with one question comment"

# A4·A5: 형식 오류·알 수 없는 id·아직 묻지 않은 결정·다른 명령의 --decide는 exit 2이고 decisions.json을 바꾸지 않는다.
# --decide 없는 resume은 아무것도 바꾸지 않고 다시 10으로 끝난다(시간이 지나도 확정하지 않음).
cp "$RUN_DIR/decisions.json" "$TEST_TMP/dec-before.json"
dec_driver resume --decide D9=A
assert_eq 2 "$DRIVER_RC" "unknown id is refused"
assert_contains "$DRIVER_OUT" "D1, D2, D3" "the refusal lists the ids"
dec_driver resume --decide D3=A
assert_eq 2 "$DRIVER_RC" "a deferred decision is refused"
assert_contains "$DRIVER_OUT" "D1" "the refusal names what D3 waits for"
dec_driver resume --decide D1
assert_eq 2 "$DRIVER_RC" "--decide without = is refused"
dec_driver revise --feedback x --decide D1=A
assert_eq 2 "$DRIVER_RC" "revise does not take --decide"
dec_driver resume --decided-by board
assert_eq 2 "$DRIVER_RC" "--decided-by needs --decide"
cmp -s "$TEST_TMP/dec-before.json" "$RUN_DIR/decisions.json" || fail "refused answers leave decisions.json as it was"
dec_driver resume
assert_eq 10 "$DRIVER_RC" "resume without answers waits again"
assert_eq waiting_decision "$(run_state .status)" "still waiting_decision"
cmp -s "$TEST_TMP/dec-before.json" "$RUN_DIR/decisions.json" || fail "resume without answers changes nothing"
assert_eq 1 "$(grep -c '^issue comment 42 --body-file' "$ID_GH_LOG")" "resume without answers posts no comment"
pass "decide refusals and plain resume change nothing"

# A2: 일부만 답하면 그 항목만 확정되고 의존이 풀린 D3이 round 2로 열린다. 상태 표 코멘트를 새로 단다.
dec_driver resume --decide D1=a
assert_eq 10 "$DRIVER_RC" "a partial answer waits again ($DRIVER_OUT)"
assert_eq "answered|A|terminal" "$(dec_item D1 '"\(.status)|\(.answer)|\(.answered_by)"')" "D1 is answered with the option key"
[[ "$(dec_item D1 .answered_at)" =~ $ISO_RE ]] || fail "answered_at is an ISO time ($(dec_item D1 .answered_at))"
assert_eq "open|1" "$(dec_item D2 '"\(.status)|\(.round)"')" "D2 stays open"
assert_eq "open|2" "$(dec_item D3 '"\(.status)|\(.round)"')" "D3 opens in round 2"
assert_eq 2 "$(grep -c '^issue comment 42 --body-file' "$ID_GH_LOG")" "a new comment with the status table"
C2="$(last_comment)"
assert_contains "$C2" "확정" "the table shows the answered decision"
assert_contains "$C2" "대기" "the table shows waiting decisions"
assert_contains "$(grep 'D1' <<<"$C2" | grep '확정')" "D1" "D1 is listed as answered"
assert_eq waiting_decision "$(run_state .status)" "still waiting for D2 and D3"
pass "partial answers open the next round"

# A8(반영 전): 같은 항목에 다시 답하면 나중 답이 이긴다.
dec_driver resume --decide D1=B
assert_eq "10|B" "$DRIVER_RC|$(dec_item D1 .answer)" "a later answer replaces an unapplied one"
pass "an unapplied answer can be replaced"

# A3(human): 모두 답하면 working, 답 요약을 피드백으로 Brief를 다시 쓰고 결정 기록을 남긴 뒤 승인 게이트(human은 대기)로 간다.
# 명시한 ID가 all=recommended보다 앞선다.
dec_driver resume --decide D2='자유 서술 답' --decide all=recommended
assert_eq 10 "$DRIVER_RC" "human approval waits after the rewrite ($DRIVER_OUT)"
assert_eq waiting_approval "$(run_state .status)" "the rewritten brief waits for approval"
assert_eq "answered|자유 서술 답" "$(dec_item D2 '"\(.status)|\(.answer)"')" "D2 keeps the free-form answer over all=recommended"
assert_eq "answered|A" "$(dec_item D3 '"\(.status)|\(.answer)"')" "D3 takes the recommended option"
assert_contains "$(cat "$ID_GH_LOG")" "issue edit 42 --add-label harness:working" "the issue goes back to working"
assert_eq 2 "$(find "$RUN_DIR" -name 'brief-*.out' | wc -l | tr -d ' ')" "the brief was written again"
assert_contains "$(cat "$FAKE_LOG.revise")" "자유 서술 답" "the rewrite gets the answers as feedback"
BMD="$(<"$RUN_DIR/brief.md")"
assert_contains "$BMD" "## 결정 기록" "brief.md has the decision record"
assert_contains "$(grep '^- D1' <<<"$BMD")" "XLSX" "D1 record shows the option text"
assert_contains "$(grep '^- D2' <<<"$BMD")" "자유 서술 답" "D2 record shows the free-form answer"
assert_contains "$(grep '^- D3' <<<"$BMD")" "terminal" "the record names who answered"
pass "all answers rewrite the brief and return to the approval gate"

# A8(반영 후)·A9: 승인으로 반영된 답은 다시 받지 않고 revise를 안내한다. publish는 결정 기록을 PR 본문으로 옮기라는 지시를 받는다.
say_in_claude "승인"
dec_driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the approved run finishes ($DRIVER_OUT)"
assert_eq true "$(dec 'all(.[]; .applied == true)')" "approval marks the answers applied"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "결정 기록" "publish is told to carry the decision record into the PR body"
# 러너 publish(#309, runtime claude): PR 본문에 brief의 결정 기록 절을 원문 그대로 붙이고, 이슈 참조는 본문 Closes·커밋 제목 (#N)으로 남는다.
DEC_RECORD="$(awk '$0 == "## 결정 기록" { on = 1; print; next } on && /^## / { exit } on { print }' "$RUN_DIR/brief.md")"
assert_contains "$(<"$FAKE_LOG.pr-body")" "$DEC_RECORD" "the runner copies the decision record unchanged into the PR body"
assert_contains "$(<"$FAKE_LOG.pr-body")" "Closes #42" "the PR body closes the issue"
assert_eq "Closes #42" "$(head -n 1 "$FAKE_LOG.pr-body")" "Closes #42 is the first line of the PR body (#1023)"
assert_contains "$(tail -n +2 "$FAKE_LOG.pr-body")" "$(jq -r '.body' "$RUN_DIR/publish.out" | grep -v '^[[:space:]]*Closes #42[[:space:]]*$' | grep -m 1 .)" "the model body follows the Closes line"
assert_eq "feat: add feature (#42)" "$(git -C "$DRIVER_REPO" log -1 --format=%s)" "the commit subject ends with the issue reference"
assert_eq "false:feat/add-feature:https://example.test/pr/7" "$(run_state '"\(.issue.reference_missing):\(.publish.branch):\(.publish.pr_url)"')" "the issue reference, branch, and PR are recorded"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(git -C "$DRIVER_REPO" rev-parse '@{upstream}')" "the work branch is pushed"
cp "$RUN_DIR/decisions.json" "$TEST_TMP/dec-applied.json"
dec_driver resume --decide D1=A
assert_eq 2 "$DRIVER_RC" "an applied answer is not replaced"
assert_contains "$DRIVER_OUT" "revise --feedback" "the refusal points at revise"
cmp -s "$TEST_TMP/dec-applied.json" "$RUN_DIR/decisions.json" || fail "the refusal keeps decisions.json"
pass "applied answers need revise; publish carries the decision record"

# A3(auto)·A6: auto도 결정이 승인보다 먼저다. 다시 쓴 Brief에 새 결정 D4가 생기면 round 3으로 열고 확정된 결정은 다시 묻지 않는다.
# 모두 확정되면 정책 승인으로 끝까지 간다.
dec_repo is_decide_new auto
dec_driver start --runtime codex --issue 42
assert_eq "10:waiting_decision" "$DRIVER_RC:$(run_state .status)" "auto approval waits for decisions too"
dec_driver resume --decide all=recommended
assert_eq "10|A|B|open|2" "$DRIVER_RC|$(dec_item D1 .answer)|$(dec_item D2 .answer)|$(dec_item D3 .status)|$(dec_item D3 .round)" "all=recommended answers only the open ones"
dec_driver resume --decide D3=B
assert_eq "10:waiting_decision" "$DRIVER_RC:$(run_state .status)" "a new decision in the rewritten brief waits again ($DRIVER_OUT)"
assert_eq "open|3" "$(dec_item D4 '"\(.status)|\(.round)"')" "D4 opens in a new round"
assert_eq "answered|A" "$(dec_item D1 '"\(.status)|\(.answer)"')" "D1 keeps its answer"
C4="$(last_comment)"
Q4="${C4%%### 상태*}"
assert_contains "$Q4" "D4" "D4 is asked"
[[ "$Q4" != *"D1"* ]] || fail "answered D1 is not asked again ($Q4)"
assert_contains "$(grep 'D1' <<<"${C4#*### 상태}" | head -n 1)" "확정" "D1 appears only as answered in the table"
dec_driver resume --decide D4=A
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "auto approval continues once every decision is answered ($DRIVER_OUT)"
assert_contains "$(<"$(dec_run_dir)/brief.md")" "## 결정 기록" "the auto brief has the decision record"
pass "new decisions open a new round and auto continues after the answers"

# A7: 답이 안 된 결정이 5건 이상이면 질문 대신 하위 이슈 분할 제안을 단다. --decide는 그대로 받는다.
dec_repo is_many
dec_driver start --runtime codex --issue 42
assert_eq "10:waiting_decision" "$DRIVER_RC:$(run_state .status)" "five decisions wait too"
assert_eq 1 "$(grep -c '^issue comment 42 --body-file' "$ID_GH_LOG")" "one comment"
assert_contains "$(last_comment)" "하위 이슈 분할 제안" "the comment proposes splitting the issue"
assert_contains "$(last_comment)" "/harness all recommended" "the proposal still says how to answer"
assert_contains "$(cat "$ID_GH_LOG")" "--add-label harness:needs-decision" "needs-decision"
dec_driver resume --decide all=recommended
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "all=recommended answers the split proposal ($DRIVER_OUT)"
pass "five or more decisions propose a split"

# A14: 결정이 없는 런은 decisions.json을 만들지 않는다.
dec_repo is_plain
dec_driver start --runtime codex --issue 42
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a brief without decisions waits for approval as before"
assert_not_file "$(dec_run_dir)/decisions.json"
pass "runs without decisions do not create decisions.json"

# A15: 보드 경로 — issue-auto.sh answer가 이슈 감시 기록의 런에 답을 넘기면 worker가 같은 lock으로 driver resume --decide ... --decided-by board를
# 부르고, driver가 이슈 코멘트 결정 표를 갱신한다(답한 곳 board). 모두 답하면 이슈가 working으로 돌아간다.
dec_repo is_decide_board
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
# 작업 clone의 러너 자리에는 원본 러너로 넘기는 껍데기를 둔다(원본 옆 그래프 파일을 그대로 쓰게).
printf '#!/usr/bin/env bash\nexec bash %q "$@"\n' "$DRIVER" >"$DRIVER_REPO/.ai-harness/workflows/workflow-driver.sh"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m runner
dec_driver start --runtime codex --issue 42
assert_eq 10 "$DRIVER_RC" "the issue run waits for decisions ($DRIVER_OUT)"
BA_RUN="$(run_state .run_id)"
BA_PROJ="$(basename "$DRIVER_REPO")"
mkdir -p "$DRIVER_TMP/data/issue-auto"
jq -n --arg k "$BA_PROJ#42" --arg p "$BA_PROJ" --arg r "$BA_RUN" --arg d "$(dec_run_dir)" --arg c "$DRIVER_REPO" \
  '{cursors:{}, issues:{($k):{project:$p, id:"42", status:"needs-decision", run_id:$r, runner_dir:$d, clone:$c, title:"내보내기"}}}' >"$DRIVER_TMP/data/issue-auto/state.json"
printf 'HM_ISSUE_AUTO_REPOS=%s\n' "$BA_PROJ" >>"$DRIVER_TMP/data/config"
cat >"$TEST_TMP/ba-repos" <<EOF
#!/usr/bin/env bash
jq -cn --arg r "$DRIVER_REPO" --arg p "$BA_PROJ" '{repo:\$r, project:\$p, base:"HEAD", manifest:{project_id:\$p}}'
EOF
chmod +x "$TEST_TMP/ba-repos"
ba_answer() { # args... → BA_RC, BA_OUT
  BA_RC=0
  BA_OUT="$(env -u HM_INTERNAL_SESSION -u HM_HARVEST_RUNNING HM_APPROVAL='' HM_APPROVAL_REPOS='' HM_RUNTIME='' HM_RUNTIME_REPOS='' HM_TARGET_CI='' \
    HARNESS_METRICS_DIR="$DRIVER_TMP/data" HM_FEATURE_RUNS_DIR="$DRIVER_TMP/runs" CLAUDE_CONFIG_DIR="$DRIVER_TMP/claude" CODEX_HOME="$DRIVER_TMP/codex" \
    FAKE_LOG="$FAKE_LOG" FAKE_SCENARIO="$FAKE_SCENARIO" FAKE_DRIVER="$DRIVER" FAKE_CHECK=true PATH="$ID_BIN:$ROOT/tests/fixtures/driver:$PATH" \
    HARNESS_CLAUDE_SETTINGS="$TEST_TMP/none.json" ATLASSIAN_USER='' ATLASSIAN_API_TOKEN='' JIRA_BASE_URL='' GH_HOST='' HM_ISSUE_RE='' \
    HM_ISSUE_AUTO_REPOS_CMD="$TEST_TMP/ba-repos" HM_ISSUE_AUTO_FOREGROUND=1 HM_ISSUE_AUTO_POLL_SECONDS=0.05 \
    "$ROOT/scripts/issue-auto.sh" answer --run "$BA_RUN" "$@" --decided-by board 2>&1 </dev/null)" || BA_RC=$?
}
ba_answer --decide D1=A
assert_eq 0 "$BA_RC" "issue-auto answer accepts the board answer ($BA_OUT)"
assert_eq "answered|A|board" "$(dec_item D1 '"\(.status)|\(.answer)|\(.answered_by)"')" "the driver records the answer as from the board"
assert_contains "$(grep '| D1 |' <<<"$(last_comment)")" "확정" "the issue comment table shows D1 answered"
assert_eq waiting_decision "$(run_state .status)" "the run waits for the rest"
assert_eq needs-decision "$(jq -r --arg k "$BA_PROJ#42" '.issues[$k].status' "$DRIVER_TMP/data/issue-auto/state.json")" "the queue record waits again"
ba_answer --decide D2=B --decide all=recommended
assert_eq 0 "$BA_RC" "the rest of the answers are accepted ($BA_OUT)"
assert_eq true "$(dec 'all(.[]; .status == "answered")')" "every decision is answered"
assert_contains "$(cat "$ID_GH_LOG")" "issue edit 42 --add-label harness:working" "the issue goes back to working once every decision is answered"
pass "board answers go through issue-auto to the driver and update the issue comment"

finish_tests
