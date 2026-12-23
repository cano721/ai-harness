#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 병합 뒤 qa 단계(#1317): 단계 deploy에서 ui_review·behavior_review가 돈 런은 /qa 증거 없이 done이 되지 않는다.
# 증거는 scripts/qa.py board --run·--issue-key가 남긴 qa/index.json, 건너뛰기는 skip-qa --reason. 변경 없는 런·bug-fix는 workflow-merge-qa-graphs.
# 실행: bash tests/run.sh workflow-merge-qa
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"
# shellcheck source=tests/lib-merge-qa.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge-qa.sh"

# R1: 단계 deploy·ui_review가 돈 런은 증거가 없으면 user_decision(qa_pending)에서 멈추고 요청 파일을 남긴다. verify 순서는 고정이다.
merge_run ui_qa_pending "$MP_QA"
QA_ID="$(run_state .run_id)"
assert_eq "20:user_decision:user_decision" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a UI run without /qa evidence does not finish ($DRIVER_OUT)"
assert_eq "verified" "$(run_state .ui_review.status)" "the scenario ran ui_review"
assert_eq '["target_ci","smoke","qa"]' "$(run_state '.policy.merge.verify | tojson')" "deploy adds qa after smoke"
assert_eq "pending" "$(run_state .post_merge.qa.status)" "qa is pending"
assert_contains "$(run_state '.findings | join("\n")')" "qa_pending" "the finding names qa_pending"
assert_file "$(qa_run_dir)/qa-request.md"
assert_contains "$(<"$(qa_run_dir)/qa-request.md")" "$QA_ID" "the request names the run"
assert_contains "$(<"$(qa_run_dir)/qa-request.md")" "skip-qa --run $QA_ID" "the request names skip-qa"
assert_contains "$(<"$(qa_run_dir)/qa-request.md")" "심사자: 승인 대기 목록 진입" "the request carries the UI scenarios"
assert_contains "$(<"$(qa_run_dir)/qa-request.md")" "smoke: \`true\` → passed" "the request carries the smoke result"
assert_contains "$DRIVER_OUT" "qa_pending" "the stop message names qa_pending"
pass "R1: deploy run with ui_review stops at qa_pending without /qa evidence"

# R2c: 보드 없이 resume하면 다시 qa_pending이다.
qa_driver resume
assert_eq "20:user_decision:pending" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "resume without a board stays at qa_pending ($DRIVER_OUT)"
assert_contains "$(run_state '.findings | join("\n")')" "qa_pending" "the finding still names qa_pending"
pass "R2c: resume without a /qa board stays at qa_pending"

# R2: 이 런에 이은 보드(blocking 0개)로 resume하면 post_merge_verified를 거쳐 done이다. 닫힌 P1·P2는 막지 않는다.
qa_board "$DRIVER_TMP/qa-work-1" '{"issues":[{"title":"버튼 정렬","sev":"P2"},{"title":"저장 실패","sev":"P1","status":"fixed"}]}' --run "$QA_ID"
qa_driver resume
assert_eq "0:done:passed" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "a linked board with no open blocking issue passes ($DRIVER_OUT)"
assert_eq "post_merge_verified" "$(run_state '[.history[] | select(.from == "post_merge_verify")][-1].outcome')" "qa passes through post_merge_verified"
QA_BOARD="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$DRIVER_TMP/qa-work-1/out/index.html")"
assert_eq "$QA_BOARD" "$(run_state .post_merge.qa.board)" "the board path is recorded"
assert_contains "$DRIVER_OUT" "qa board: $QA_BOARD" "the done report names the board"
pass "R2: a linked /qa board without open blocking issues finishes the run"

# R3b: 끝난 런·qa 대기가 아닌 런에 skip-qa는 2이고 아무것도 바꾸지 않는다.
QA_SUM="$(qa_sum)"
qa_driver skip-qa --run "$QA_ID" --reason "no visible change"
assert_eq "2" "$DRIVER_RC" "skip-qa on a finished run is refused ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "skip-qa refused" "the refusal is named"
assert_eq "$QA_SUM" "$(qa_sum)" "the refused skip-qa changes nothing"

# R2b: 열린 P1 이슈가 있으면 resume해도 다시 user_decision(qa_blocking)이다. 이슈 키로도 찾는다.
merge_run ui_qa_blocking "$MP_QA"
QB_ID="$(run_state .run_id)"
assert_eq "20:pending" "$DRIVER_RC:$(run_state .post_merge.qa.status)" "the second UI run waits for qa"
qa_board "$DRIVER_TMP/qa-work-2" '{"issues":[{"title":"결제 버튼이 눌리지 않는다","sev":"P1"},{"title":"오타","sev":"P3"}]}' --run "$QB_ID"
qa_driver resume
assert_eq "20:user_decision:blocking" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "an open P1 issue keeps the run at user_decision ($DRIVER_OUT)"
assert_contains "$(run_state '.findings | join("\n")')" "qa_blocking" "the finding names qa_blocking"
assert_contains "$(run_state '.findings | join("\n")')" "결제 버튼이 눌리지 않는다" "the finding names the blocking issue"

# R3b: --reason이 없거나 비면 2이고 상태는 그대로다.
QB_SUM="$(qa_sum)"
qa_driver skip-qa --run "$QB_ID"
assert_eq "2" "$DRIVER_RC" "skip-qa without --reason is refused ($DRIVER_OUT)"
qa_driver skip-qa --run "$QB_ID" --reason "  "
assert_eq "2" "$DRIVER_RC" "skip-qa with a blank reason is refused ($DRIVER_OUT)"
assert_eq "$QB_SUM" "$(qa_sum)" "the refused skip-qa leaves the state as it was"
pass "R2b·R3b: open P1 issue blocks; skip-qa needs a reason and a run waiting for qa"

# R3: skip-qa는 사유를 남기고 done으로 잇는다. 완료 보고에 "qa 미실행: <사유>"가 나온다.
qa_driver skip-qa --run "$QB_ID" --reason "no visible change"
assert_eq "0:done:skipped" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "skip-qa finishes the run ($DRIVER_OUT)"
assert_eq "no visible change:skip-qa" "$(run_state '.post_merge.qa.skipped_by_user | "\(.reason):\(.source)"')" "the reason is in the state"
assert_contains "$DRIVER_OUT" "qa 미실행: no visible change" "the done report names the skipped qa"
assert_contains "$(<"$(qa_run_dir)/progress.log")" "qa 미실행: no visible change" "progress.log has the report"
pass "R3: skip-qa records the reason and finishes the run"

unset FAKE_PROTECTION FAKE_PR_URL
finish_tests
