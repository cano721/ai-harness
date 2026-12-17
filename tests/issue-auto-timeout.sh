#!/usr/bin/env bash
# 이슈 감시 큐의 시간 제한 처리(scripts/issue-auto.sh command_worker, #1230): 제한 시간(HM_ISSUE_AUTO_TIMEOUT_SECONDS 테스트 이음매, 없으면
# HM_ISSUE_AUTO_TIMEOUT_MIN*60)에 러너가 TERM을 받으면 실제 러너는 TERM을 잡아 state를 running으로 둔 채 exit 30(on_stop_signal)으로 끝난다.
# 이 종료를 timeout으로 판정해 stop --run을 부르고, 한 번은 같은 clone·런으로 이어 가며(queued), 상한이면 clone을 남긴 채 failed로 둔다.
# 제한 전의 exit 30은 state가 running이면 runner_signaled(같은 경로), 그 밖은 기존대로 runner_exit_30 failed다.
# 가짜 러너의 term_wait 모드(catch·nocatch·proceed)를 쓴다. 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

# clone 경로의 홈 줄이기(~) 단언을 위해 worktree 폴더를 가짜 HOME 아래로 둔다(lib.sh 기본은 $TEST_TMP/auto-worktrees).
export HM_AUTO_WORKTREE_DIR="$IA_HOME/worktrees"
T_PR="https://github.com/acme/svc/pull/7"
T_DONE="{\"exit\":0,\"status\":\"done\",\"pr\":\"$T_PR\"}"

t_reset() { ia_reset; rm -rf "$HM_AUTO_WORKTREE_DIR"; ia_conf 'HM_ISSUE_AUTO_TIMEOUT_MIN=7'; }
t_ev() { # $1=event $2=jq 식 — runs.jsonl에서 그 이벤트의 마지막 줄에 식을 적용
  jq -Rnr --arg e "$1" "[inputs | fromjson? | objects | select(.event == \$e)] | last | $2" "$IA_DATA/issue-auto/runs.jsonl"
}
t_comments() { cat "$IA_STUB/comments-full.log"; }
t_last_comment() { awk '/^=== /{b=""; next} {b=b $0 "\n"} END{printf "%s", b}' "$IA_STUB/comments-full.log"; } # 마지막 코멘트 본문만
t_comment_count() { awk -F'\t' -v n="$1" '$1 == n' "$IA_STUB/comments.log" | wc -l | tr -d ' '; }
t_runner_lines() { wc -l <"$IA_STUB/runner.log" | tr -d ' '; }
t_term_round() { # $1=catch|nocatch — 제한 3초를 넘겨 TERM을 받는 러너 한 회차(노드 behavior_review)
  ia_mode "$(jq -cn --arg t "$1" '{term_wait:$t, node:"behavior_review", exit:0, status:"done"}')"
  IA_TIMEOUT_SECONDS=3 ia run >/dev/null 2>&1
}
# shellcheck disable=SC2016  # jq 식이다
t_retry_label() { ia_db_write --argjson n "$1" '(.[] | select(.number == $n)) |= (.labels += [{name:"harness:retry"}] | .updatedAt = "2099-01-01T00:00:00Z")'; }

# T1. 제한을 넘겨 TERM을 받은 러너가 TERM을 잡아 state를 running으로 둔 채 exit 30으로 끝나면 timeout이다: stop --run을 부르고 같은 clone·런을 남겨
# queued로 되돌리며, 코멘트는 한 번(제한 분·멈춘 노드·런 ID)이다.
t_reset
ia_issue 901 alice "" "$ACC"
t_term_round catch
assert_eq "queued|timeout" "$(ia_rec 901 '| "\(.status)|\(.reason)"')" "T1 the timed-out run is requeued with reason timeout"
assert_eq "timeout|true|30" "$(t_ev finished '"\(.reason)|\(.requeued)|\(.exit_code)"')" "T1 the finished event is timeout and requeued"
t1_id="$(ia_rec 901 .run_id)"
t1_clone="$(ia_rec 901 .clone)"
[[ -n "$t1_id" && "$t1_id" != null ]] || fail "T1 record keeps the run id (got $t1_id)"
assert_eq 1 "$(grep -c "^stop --run $t1_id " "$IA_STUB/runner.log" || true)" "T1 stop --run is called once for the run"
assert_file "$t1_clone/.ai-harness/workflows/workflow-driver.sh"
assert_eq "true|1" "$(ia_rec 901 '| "\(.requeue_resume)|\(.timeout_resumes)"')" "T1 the record is resumable and counts one timeout resume"
assert_eq 1 "$(t_comment_count 901)" "T1 exactly one comment"
t1_text="$(t_comments)"
assert_contains "$t1_text" "7분" "T1 the comment names the limit in minutes"
assert_contains "$t1_text" "behavior_review" "T1 the comment names the node the run stopped at"
assert_contains "$t1_text" "$t1_id" "T1 the comment carries the run id"
pass "issue-auto requeues a timed-out run that caught TERM (exit 30, state running)"

# T2. T1 다음 tick은 새 start가 아니라 남긴 clone에서 같은 런을 resume하고(resumed 이벤트 requeued), PR이 나오면 needs-review다.
ia_mode "$T_DONE"
ia run >/dev/null 2>&1
assert_eq 1 "$(grep -c "^resume --run $t1_id --repo $t1_clone\$" "$IA_STUB/runner.log" || true)" "T2 the next tick resumes the same run in the same clone"
assert_eq 1 "$(ia_starts)" "T2 no new start"
assert_eq true "$(t_ev resumed '.requeued')" "T2 the resumed event marks the requeue resume"
assert_eq needs-review "$(ia_rec 901 .status)" "T2 the resumed run reaches needs-review"
assert_eq '["harness:needs-review"]' "$(ia_labels 901)" "T2 needs-review label"
pass "issue-auto resumes the timed-out run in the same clone on the next tick"

# T3. 이어 간 런이 또 제한을 넘기면 상한이라 failed(timeout)다: clone을 남기고, 코멘트에 clone(홈은 ~)에서 resume하는 명령과 retry 안내를 담고, 다음 tick은 러너를 부르지 않는다.
t_reset
ia_issue 903 alice "" "$ACC"
t_term_round catch
t3_id="$(ia_rec 903 .run_id)"
t3_clone="$(ia_rec 903 .clone)"
t_term_round catch
assert_eq "failed" "$(ia_rec 903 .status)" "T3 the second timeout is failed"
assert_eq "timeout|false" "$(t_ev finished '"\(.reason)|\(.requeued // false)"')" "T3 the finished event is timeout and not requeued"
assert_eq 2 "$(grep -c "^stop --run $t3_id " "$IA_STUB/runner.log" || true)" "T3 stop --run is called for each timeout"
assert_eq "$t3_clone" "$(ia_rec 903 .clone)" "T3 the record keeps the clone"
assert_file "$t3_clone/.ai-harness/workflows/workflow-driver.sh"
assert_eq 1 "$(ia_rec 903 .timeout_resumes)" "T3 the record keeps the timeout resume count"
[[ "$t3_clone" == "$IA_HOME"/* ]] || fail "T3 setup: the clone should live under the fake HOME (got $t3_clone, home $IA_HOME)"
t3_tilde='~'"${t3_clone#"$IA_HOME"}"
t3_text="$(t_last_comment)"
assert_eq 2 "$(t_comment_count 903)" "T3 one comment for the requeue and one for the failure"
assert_contains "$t3_text" "7분" "T3 the failure comment names the limit in minutes"
assert_contains "$t3_text" "behavior_review" "T3 the failure comment names the node the run stopped at"
assert_contains "$t3_text" "cd $t3_tilde && bash .ai-harness/workflows/workflow-driver.sh resume --run $t3_id" "T3 the comment gives the resume command with ~ for the home"
assert_contains "$t3_text" "harness:retry" "T3 the comment mentions the retry label"
[[ "$t3_text" != *"$IA_HOME"* ]] || fail "T3 the comment must not expose the home path"
t3_lines="$(t_runner_lines)"
ia run >/dev/null 2>&1
assert_eq "$t3_lines" "$(t_runner_lines)" "T3 the next tick does not call the runner again"
pass "issue-auto fails a second timeout, keeps the clone and explains how to resume"

# T4. T3 뒤 retry 라벨은 같은 clone에서 resume하고 timeout_resumes를 비운다.
t_retry_label 903
ia_mode "$T_DONE"
ia run >/dev/null 2>&1
assert_eq 2 "$(grep -c "^resume --run $t3_id --repo $t3_clone\$" "$IA_STUB/runner.log" || true)" "T4 retry resumes the same run in the same clone"
assert_eq 1 "$(ia_starts)" "T4 retry does not start a new run"
assert_eq needs-review "$(ia_rec 903 .status)" "T4 the retried run reaches needs-review"
assert_eq null "$(ia_rec 903 .timeout_resumes)" "T4 retry clears the timeout resume count"
pass "issue-auto retry resumes a timed-out run in its clone"

# T4b. 런 state가 abandoned라 이어 갈 수 없으면 retry는 옛 clone을 지우고 새 start다.
t_reset
ia_issue 904 alice "" "$ACC"
t_term_round catch
t4_id="$(ia_rec 904 .run_id)"
t4_clone="$(ia_rec 904 .clone)"
t_term_round catch
assert_eq failed "$(ia_rec 904 .status)" "T4b setup: failed after the second timeout"
[[ -n "$t4_clone" && "$t4_clone" != null ]] || fail "T4b setup: the first timeout keeps its clone (got $t4_clone)"
assert_file "$t4_clone/.ai-harness/workflows/workflow-driver.sh"
jq '.status = "abandoned"' "$IA_STUB/runs/$t4_id/state.json" >"$IA_STUB/runs/$t4_id/state.json.x" && mv "$IA_STUB/runs/$t4_id/state.json.x" "$IA_STUB/runs/$t4_id/state.json"
t_retry_label 904
ia_mode "$T_DONE"
ia run >/dev/null 2>&1
assert_eq 2 "$(ia_starts)" "T4b an abandoned run is started anew"
assert_eq 1 "$(grep -c "^resume --run $t4_id --repo $t4_clone\$" "$IA_STUB/runner.log" || true)" "T4b retry does not resume the abandoned run (only the earlier timeout requeue did)"
[[ ! -d "$t4_clone" ]] || fail "T4b the old clone should be removed ($t4_clone)"
assert_eq needs-review "$(ia_rec 904 .status)" "T4b the new run reaches needs-review"
pass "issue-auto retry starts anew and removes the old clone when the run is abandoned"

# T5. 제한 전의 exit 30이 state incomplete면 기존대로 runner_exit_30 failed고 clone은 남지 않는다(기존 동작 고정).
t_reset
ia_mode '{"exit":30,"status":"incomplete"}'
ia_issue 905 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "failed|runner_exit_30" "$(ia_rec 905 '| "\(.status)|\(.reason)"')" "T5 exit 30 with state incomplete is failed"
assert_eq runner_exit_30 "$(t_ev finished .reason)" "T5 the finished event is runner_exit_30"
assert_eq 0 "$(find "$HM_AUTO_WORKTREE_DIR" -maxdepth 1 -name 'issue-*' 2>/dev/null | wc -l | tr -d ' ')" "T5 no clone is left"
assert_eq 0 "$(grep -c '^stop --run' "$IA_STUB/runner.log" || true)" "T5 stop --run is not called"
pass "issue-auto keeps failing an incomplete exit 30 before the limit"

# T6. 제한 전의 exit 30이어도 state가 running이면 신호로 멈춘 것이다: runner_signaled로 같은 경로(stop --run, queued, 다음 tick resume). 코멘트에는 제한 값이 없다.
# 이어 간 런이 또 신호로 멈추면 failed(runner_signaled)고 코멘트에 resume 명령이 있다.
t_reset
ia_mode "$(jq -cn '{exit:30, status:"running", state:{node:"behavior_review"}}')"
ia_issue 906 alice "" "$ACC"
ia run >/dev/null 2>&1
t6_id="$(ia_rec 906 .run_id)"
t6_clone="$(ia_rec 906 .clone)"
assert_eq "queued|runner_signaled" "$(ia_rec 906 '| "\(.status)|\(.reason)"')" "T6 a signaled runner is requeued with reason runner_signaled"
assert_eq "runner_signaled|true" "$(t_ev finished '"\(.reason)|\(.requeued)"')" "T6 the finished event is runner_signaled and requeued"
assert_eq 1 "$(grep -c "^stop --run $t6_id " "$IA_STUB/runner.log" || true)" "T6 stop --run is called"
assert_file "$t6_clone/.ai-harness/workflows/workflow-driver.sh"
assert_eq 1 "$(t_comment_count 906)" "T6 exactly one comment"
[[ "$(t_comments)" != *"7분"* ]] || fail "T6 the comment must not name the time limit for a signal stop"
ia_mode "$T_DONE"
ia run >/dev/null 2>&1
assert_eq 1 "$(grep -c "^resume --run $t6_id --repo $t6_clone\$" "$IA_STUB/runner.log" || true)" "T6 the next tick resumes the same run"
assert_eq needs-review "$(ia_rec 906 .status)" "T6 the resumed run reaches needs-review"
t_reset
ia_mode "$(jq -cn '{exit:30, status:"running", state:{node:"behavior_review"}}')"
ia_issue 916 alice "" "$ACC"
ia run >/dev/null 2>&1
ia run >/dev/null 2>&1
t6b_id="$(ia_rec 916 .run_id)"
assert_eq "failed" "$(ia_rec 916 .status)" "T6 a second signal stop is failed"
assert_eq "runner_signaled" "$(t_ev finished .reason)" "T6 the second finished event is runner_signaled"
assert_contains "$(t_comments)" "workflow-driver.sh resume --run $t6b_id" "T6 the failure comment gives the resume command"
[[ "$(t_comments)" != *"7분"* ]] || fail "T6 the failure comment must not name the time limit for a signal stop"
pass "issue-auto treats an exit 30 with state running before the limit as runner_signaled"

# T7. TERM을 잡지 않는 러너(rc 143)도 T1과 같은 결과다.
t_reset
ia_issue 907 alice "" "$ACC"
t_term_round nocatch
t7_id="$(ia_rec 907 .run_id)"
assert_eq "queued|timeout" "$(ia_rec 907 '| "\(.status)|\(.reason)"')" "T7 a runner killed by TERM (rc 143) is requeued with reason timeout"
assert_eq "timeout|true|143" "$(t_ev finished '"\(.reason)|\(.requeued)|\(.exit_code)"')" "T7 the finished event is timeout, requeued, exit 143"
assert_eq 1 "$(grep -c "^stop --run $t7_id " "$IA_STUB/runner.log" || true)" "T7 stop --run is called"
assert_file "$(ia_rec 907 .clone)/.ai-harness/workflows/workflow-driver.sh"
assert_eq 1 "$(t_comment_count 907)" "T7 exactly one comment"
assert_contains "$(t_comments)" "7분" "T7 the comment names the limit"
pass "issue-auto requeues a runner that was killed by TERM at the limit"

# T8. 제한을 넘겨 TERM을 받았어도 러너가 PR을 내고 exit 0으로 끝나면 timeout이 아니라 평소 결과(needs-review)다. 실제로 TERM을 받았는지도 본다.
t_reset
ia_issue 908 alice "" "$ACC"
ia_mode "$(jq -cn --arg pr "$T_PR" '{term_wait:"proceed", node:"behavior_review", exit:0, status:"done", pr:$pr}')"
IA_TIMEOUT_SECONDS=3 ia run >/dev/null 2>&1
assert_eq needs-review "$(ia_rec 908 .status)" "T8 a run that opened its PR after TERM is needs-review"
assert_eq "pr_opened" "$(t_ev finished .reason)" "T8 the finished event is pr_opened"
[[ -f "$IA_STUB/term-received" ]] || fail "T8 the runner never received TERM at the limit (term-received missing)"
pass "issue-auto keeps the normal result when the runner finishes after TERM"

finish_tests
