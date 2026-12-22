#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — bug-fix 러너(verify 반복·무변경·화면)
# 실행: bash tests/run.sh workflow-runs-bugfix-verify
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 반복 실패·의존 산출물 실패 출력(workflow-feature의 것과 같은 모양)과 기본 병합 정책.
STALL_OUT="$DRIVER_TMP/stall-output"
mkdir -p "$STALL_OUT"
printf 'src/app.ts:42: error E12 at 2026-11-19T12:34:56 took 123ms\n' >"$STALL_OUT/same.txt"
printf "node_modules/antd/lib/input/Input.d.ts(3,5): error TS1005: ',' expected.\n" >"$STALL_OUT/tsc-dependency.txt"

# 버그 수정·변경 검토도 같은 러너가 실행한다. (#154)
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
bug_run() { # scenario [start args...] → 터미널 approve(승인 전 reproduce가 Bash를 써서 대화 승인은 받지 않는다, #894)까지
  new_driver_repo "$1"
  shift
  driver start --workflow bug-fix --runtime codex --request "total ignores tax" "$@"
  [[ "$DRIVER_RC" == 10 ]] || return 0
  driver_tty_approve
}
FAKE_CHECK="grep -q fixed feature.txt" bug_run bug_fixcheck
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a failing verify goes to repair, then verify and review again"
assert_eq "fix;repair;review" "$(grep -E '^(fix|repair|review) ' "$FAKE_LOG" | cut -d' ' -f1 | paste -sd ';' -)" "the failed check is repaired before review"
# bug-fix review도 재현 증거·계약 대조·바깥 스크립트 출력 계약·미증명 우려를 요구한다(#968).
for BF_T in "file:line" "(priority, order, state names, output format)" "external script" "output contract" "unproven_concerns"; do
  assert_contains "$(<"$FAKE_LOG.review.prompt")" "$BF_T" "the bug-fix review prompt has: $BF_T"
done
# 결함 수정 리뷰는 조건 없이 원인 커밋의 diff와 다른 입력 경로의 재발을 본다(#1325).
for BF_T in "Cause commit: for each line the fix changes" "git blame $(run_state .start_head) -- <file>" "git show <commit>" "another input path" "a path this fix adds"; do
  assert_contains "$(<"$FAKE_LOG.review.prompt")" "$BF_T" "the bug-fix review prompt has: $BF_T"
done
case "$(<"$FAKE_LOG.review.prompt")" in *"only when the change under review fixes a defect"*) fail "the bug-fix review has no condition on the cause commit" ;; esac
# verify 노드의 첫 실패(attempts 0)는 환경 오류로 확정되지 않으면 repair를 먼저 받는다. 같은 실패가 repair 뒤에도 반복될 때만 멈춘다.
FAKE_CHECK="cat '$STALL_OUT/same.txt'; false" bug_run bug_verify_stall
assert_eq "20:user_decision:2" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a non-environment verify failure is repaired before the repeat stops it"
assert_eq "2" "$(grep -c '^repair ' "$FAKE_LOG")" "the first verify failure is not escalated without a repair"
FAKE_CHECK="cat '$STALL_OUT/tsc-dependency.txt'; false" bug_run bug_verify_dependency
assert_eq "20:user_decision:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a confirmed dependency failure at verify goes to a person without a repair"
assert_eq "repair>user_decision" "$(run_state '.history | last | .from + ">" + .to')" "the environment decision follows the bug-fix graph's escalation edge"
bug_run bug_noop
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a bug fix without a change is not done"
bug_run bug_fix_noop
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a regression test alone does not count as a fix"
bug_run ui_bug
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "a bug fix that changes a screen goes through ui_review"
assert_file "$(run_state .ui_review.evidence_dir)/default.png"
pass "resume compares the saved baseline before any agent runs (bug-fix verify, no-op, and screen)"

# #699: 원인이 테스트 단언 자체면 regression 노드가 이미 고쳤으므로 fix가 아무것도 바꾸지 않아도 verify로 간다.
# Brief가 cause_location을 tests로 적고 regression 변경이 모두 tests/** 안일 때만 허용한다(우회로 방지).
FAKE_BUG_BRIEF='{"cause_location":"tests"}' bug_run bug_tests_cause
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a test-caused bug whose fix changes nothing still finishes"
assert_eq "cause fixed in regression" "$(run_state '.fix_skipped // ""')" "the state says why fix was skipped"
assert_contains "$(<"$(run_dir)/progress.log")" "fix skipped: cause fixed in regression" "progress.log says why fix was skipped"
assert_contains "$(run_state '[.history[] | .from + ">" + .to] | join(",")')" "fix>verify" "the skipped fix still goes to verify"
grep -q '^review ' "$FAKE_LOG" || fail "the skipped fix goes through review"
assert_eq '["tests/total.test"]' "$(run_state '.regression_paths | tojson')" "the regression node's changed paths are recorded"
assert_contains "$(<"$(run_dir)/brief.md")" "## 원인 위치" "brief.md shows the cause location for approval"
assert_contains "$(<"$(run_dir)/brief.md")" "테스트(tests/**) — 제품 코드 변경 없음" "brief.md names the test cause"
# Brief가 원인을 제품 코드로 두면(기본값) regression이 tests만 바꿨어도 지금처럼 incomplete다.
bug_run bug_fix_noop
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a production-caused bug without a fix change is not done"
assert_contains "$(run_state .message)" "fix changed nothing" "the stop keeps the no-change reason"
assert_eq "" "$(run_state '.fix_skipped // ""')" "a production-caused bug does not skip fix"
# regression이 tests/** 밖도 바꿨으면 원인이 테스트라고 적었어도 incomplete다.
FAKE_BUG_BRIEF='{"cause_location":"tests"}' bug_run bug_tests_outside
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a regression change outside tests/** does not skip fix"
assert_contains "$(run_state .message)" "fix changed nothing" "the stop keeps the no-change reason"
assert_contains "$(run_state .message)" "feature.txt" "the stop names the path outside tests/**"
# enum 밖의 원인 위치는 승인 전에 거부하고 다시 요청한다.
new_driver_repo bug_tests_badloc
FAKE_BUG_BRIEF='{"cause_location":"elsewhere"}' FAKE_BUG_BRIEF_ONCE=1 driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a rewritten brief with a valid cause location waits for approval"
assert_contains "$(<"$FAKE_LOG.revise")" "cause_location is not production or tests" "the request again says why"
pass "#699: fix may change nothing only when the brief puts the cause in tests and regression changed only tests/**"

# 이미 해결된 이슈(#850): fix가 아무것도 바꾸지 않고 구조화된 판정을 내면 상태에 남긴다. 종료는 그대로 incomplete(30)다.
bug_run bug_resolved
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "an already-resolved bug fix still ends incomplete"
assert_contains "$(run_state .message)" "fix changed nothing" "the stop message keeps the no-change reason"
assert_eq "true:fix" "$(run_state '(.resolution.already_resolved | tostring) + ":" + (.resolution.node // "")')" "the resolution judgment is kept in state.json"
assert_eq '["feature.txt:1"]' "$(run_state '.resolution.evidence.refs | tojson')" "the resolution keeps its evidence refs"
assert_contains "$(<"$FAKE_LOG.fix.prompt")" "already_resolved" "the fix prompt states the already_resolved rule"
assert_contains "$(<"$FAKE_LOG.fix.prompt")" "resolution_evidence" "the fix prompt names resolution_evidence"
assert_contains "$(grep '^fix ' "$FAKE_LOG")" "schema=yes" "the fix node receives an output schema"
bug_run bug_noop
assert_eq "30:null" "$DRIVER_RC:$(run_state '.resolution // null')" "a plain-text no-change fix leaves no resolution"
pass "#850: fix records an already-resolved judgment without changing the exit"

# #1247: fix가 파일을 고친 뒤 stop → resume하면 fix가 다시 돌고 추가 변경이 없어도, 처음 fix가 시작한 트리 대비 변경이 있으므로 verify로 간다.
new_driver_repo bug_fix_stop_resume
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "the bug-fix run waits for approval before the stop/resume check"
touch "$FAKE_LOG.hold"
driver_tty_approve >/dev/null 2>&1 &
BF_APPROVE_PID=$!
for _ in $(seq 1 100); do [[ -f "$FAKE_LOG.fix.wrote" ]] && break; sleep 0.1; done
[[ -f "$FAKE_LOG.fix.wrote" ]] || { pkill -P "$BF_APPROVE_PID" 2>/dev/null || true; fail "the first fix call did not write the cause file within 10s"; }
driver stop
assert_eq "0:stopped" "$DRIVER_RC:$(run_state .status)" "stop ends the run during fix ($DRIVER_OUT)"
rm -f "$FAKE_LOG.hold"
wait "$BF_APPROVE_PID" 2>/dev/null || true
pkill -P "$BF_APPROVE_PID" 2>/dev/null || true
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "resume after a stop in fix reaches done, not 'fix changed nothing' ($DRIVER_OUT)"
assert_eq "2" "$(grep -c '^fix ' "$FAKE_LOG")" "fix ran twice: the first call, then the resumed one that changed nothing"
assert_contains "$(run_state '[.history[] | .from + ">" + .to] | join(",")')" "fix>verify" "the resumed fix goes to verify"
assert_eq "false" "$(run_state 'has("fix_start_fingerprint")')" "the fix start fingerprint is dropped once fix moves on to verify"
pass "#1247: a fix interrupted by stop keeps its start tree, so the resumed fix is judged against it"

finish_tests
