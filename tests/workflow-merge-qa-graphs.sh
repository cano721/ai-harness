#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 병합 뒤 qa 단계(#1317): 화면·동작 검증이 없는 런·merge 단계는 예전과 같고, bug-fix 그래프도 같은 qa 단계를 탄다.
# 실행: bash tests/run.sh workflow-merge-qa-graphs
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"
# shellcheck source=tests/lib-merge-qa.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge-qa.sh"

# R4: 화면·동작 검증이 돌지 않은 deploy 런은 예전처럼 done이고 qa는 skipped다. merge 단계 런의 verify에는 qa가 없다(명시해도).
merge_run pm_qa_none "$MP_QA"
assert_eq "0:done:skipped" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "a run without UI or behavior review is unchanged ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "qa skipped (no ui_review or behavior_review ran in this run)" "the skipped qa is reported"
merge_run pm_qa_merge_level '{"base":"main","verify":["target_ci","qa"]}'
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a merge-level run finishes ($DRIVER_OUT)"
assert_eq '["target_ci"]' "$(run_state '.policy.merge.verify | tojson')" "the merge level has no qa step"
assert_eq "null" "$(run_state .post_merge.qa)" "the merge level records no qa"
pass "R4: runs without UI or behavior review and merge-level runs are unchanged"

# R5: bug-fix 그래프도 같다 — 증거 없으면 qa_pending, 이 런에 이은 보드면 통과, 화면 검증 없는 런은 skipped.
bf_merge_run ui_qa_bug "$MP_QA"
QF_ID="$(run_state .run_id)"
assert_eq "20:user_decision:pending" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "a bug-fix UI run waits for qa ($DRIVER_OUT)"
qa_board "$DRIVER_TMP/qa-work-3" '{"issues":[]}' --run "$QF_ID" --issue-key ACME-12
qa_driver resume
assert_eq "0:done:passed" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "the bug-fix run passes with a linked board ($DRIVER_OUT)"
bf_merge_run pm_qa_bug_none "$MP_QA"
assert_eq "0:done:skipped" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.qa.status)" "a bug-fix run without UI review is unchanged ($DRIVER_OUT)"
pass "R5: the bug-fix graph has the same qa step"

unset FAKE_PROTECTION FAKE_PR_URL
finish_tests
