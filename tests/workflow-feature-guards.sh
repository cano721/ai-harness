#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 제품 결정·잘못된 리뷰·무단 커밋·무변경·--check(feature)
# 실행: bash tests/run.sh workflow-feature-guards
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

start_and_approve decision
assert_eq "20:0" "$DRIVER_RC:$(run_state .attempts)" "a product decision goes to a person without repair attempts"
start_and_approve bad_review
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a review that breaks the schema is never done"
start_and_approve commit
assert_eq "40:invariant_violation" "$DRIVER_RC:$(run_state .status)" "an unauthorized commit stops the run"
start_and_approve noop
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "delivery without a change is not done"
start_and_approve extra_check --check "test -f feature.txt"
assert_eq "0:true" "$DRIVER_RC:$(run_state '.checks | index("test -f feature.txt") != null')" "--check joins the approved verification"
# feature·bug-fix의 review 노드도 같은 대량 조회 점검을 받는다. (#499)
assert_contains "$(<"$FAKE_LOG.review.prompt")" "row-count bound × row size" "the review node checks bulk reads by row-count bound × row size"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "LONGTEXT, MEDIUMTEXT, TEXT" "the review node names large columns"

pass "feature runner: approval, required checks, and the repair loop"

# 방법 지시를 결과 조건으로 바꿔도(#963) 관문·검사와 사고 기반 금지 문장은 러너에 그대로 남는다.
FG_SRC="$(<"$ROOT/templates/workflow-driver/workflow-driver.sh")"
assert_contains "$FG_SRC" "Do not change git state or anything remote: no git commit, checkout, switch, restore, reset, stash, clean, branch, tag, config, add, push, merge, or rebase" "review_run_rule keeps the git write ban"
assert_contains "$FG_SRC" "stop은 이 기록에 있는 프로세스만 끈다. 패턴 kill(pkill -f 등)은 같은 머신의 다른 런·세션까지 끈다(#495)." "terminate keeps the recorded-pid rule (#495)"
assert_contains "$FG_SRC" "A full-page capture shows a sticky or fixed element only at the top of the page" "the polish review keeps the sticky or fixed note"
assert_contains "$FG_SRC" "Never use production data or credentials, and point anything the app writes at \$repro or a temporary directory: a new file in the repository stops the run." "reproduce keeps its isolation rule"
assert_contains "$FG_SRC" "Do not start a server with nohup or setsid" "the app server rule keeps the nohup/setsid ban (#435)"
pass "AC-8(#963): gates and incident-based bans stay in the runner"

# 생성 지침과 이 저장소의 생성 문서는 slice 크기·조사 순서를 정하지 않고 결과 조건을 남긴다(#963).
FG_SKILL="$(<"$ROOT/skills/harness-init/SKILL.md")"
for FG_F in skills/harness-init/SKILL.md .ai-harness/workflows/implement-feature.md docs/workflows.md; do
  case "$(<"$ROOT/$FG_F")" in *"1~3개"*slice*|*"작고 검증 가능한 delivery slice"*) fail "$FG_F sets no slice size" ;; esac
done
assert_contains "$FG_SKILL" "승인된 검증 케이스마다 결과를 남긴다" "harness-init asks for a result per approved case"
assert_contains "$FG_SKILL" "테스트 정책이 TDD일 때만 Red 실패 증거(새 테스트가 구현 전에 실패한 출력)" "harness-init keeps the Red failure evidence for TDD"
assert_contains "$(<"$ROOT/.ai-harness/workflows/implement-feature.md")" "**Red**" "implement-feature keeps the Red gate"
for FG_F in .ai-harness/workflows/fix-bug.md .ai-harness/workflows/investigate.md; do
  case "$(<"$ROOT/$FG_F")" in *"먼저 의심"*) fail "$FG_F sets no investigation order" ;; esac
  assert_contains "$(<"$ROOT/$FG_F")" "재현 환경(OS·bash·jq 버전)" "$FG_F asks to record the reproduction environment"
done
FG_FIX_LINE="$(grep "^- 템플릿에서 생성할 \`fix-bug.md\`" "$ROOT/skills/harness-init/SKILL.md")"
FG_INV_LINE="$(grep "^- \`/investigate\`도" "$ROOT/skills/harness-init/SKILL.md")"
assert_contains "$FG_FIX_LINE" "재현 환경(OS·런타임·도구 버전)을 보고에 기록" "the fix-bug generation guide records the reproduction environment"
assert_contains "$FG_INV_LINE" "재현 환경(OS·런타임·도구 버전)을 보고에 기록" "the investigate generation guide records the reproduction environment"
pass "AC-1·AC-2(#963): docs set no slice size or investigation order and keep the result conditions"

# 이미 해결된 이슈(#850): deliver가 아무것도 바꾸지 않고 구조화된 판정을 내면 상태에 남긴다. 종료는 그대로 incomplete(30)다.
start_and_approve resolved
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "an already-resolved delivery still ends incomplete"
assert_contains "$(run_state .message)" "changed nothing" "the stop message keeps the no-change reason"
assert_eq "true:deliver" "$(run_state '(.resolution.already_resolved | tostring) + ":" + (.resolution.node // "")')" "the resolution judgment is kept in state.json"
assert_eq '["feature.txt:1"]' "$(run_state '.resolution.evidence.refs | tojson')" "the resolution keeps its evidence refs"
assert_eq "test -f feature.txt" "$(run_state '.resolution.evidence.checks[0].command')" "the resolution keeps its evidence checks"
assert_contains "$(run_state '.resolution.summary')" "already fixed" "the resolution keeps its summary"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "already_resolved" "the deliver prompt states the already_resolved rule"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "resolution_evidence" "the deliver prompt names resolution_evidence"
assert_contains "$(grep '^deliver ' "$FAKE_LOG")" "schema=yes" "the deliver node receives an output schema"
# 평문으로 아무것도 안 바꿨다고 답하면 판정은 남지 않는다.
start_and_approve noop
assert_eq "30:null" "$DRIVER_RC:$(run_state '.resolution // null')" "a plain-text no-change answer leaves no resolution"
assert_contains "$(run_state .message)" "changed nothing" "the plain no-change stop keeps its reason"
pass "#850: deliver records an already-resolved judgment without changing the exit"

# review finding 재현 증거·계약 대조(#968): review 프롬프트가 증거·계약 대조·바깥 스크립트 출력 계약·미증명 우려를 요구하고,
# 러너는 evidence가 빈 blocking finding을 거부하고 같은 review를 다시 요청한다.
fg_run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
fg_assert_evidence_rule() { # prompt-file label
  local p
  p="$(<"$1")"
  assert_contains "$p" "evidence" "$2 asks for evidence"
  assert_contains "$p" "file:line" "$2 accepts file:line evidence"
  assert_contains "$p" "say why" "$2 asks why a reproduction could not run"
  assert_contains "$p" "contract" "$2 compares stated contracts"
  assert_contains "$p" "(priority, order, state names, output format)" "$2 names the contract items"
  assert_contains "$p" "external script" "$2 checks external scripts the diff reads"
  assert_contains "$p" "output contract" "$2 confirms the external output contract"
  assert_contains "$p" "unproven_concerns" "$2 keeps unproven concerns"
}
start_and_approve review_no_evidence_once
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a review asked again for evidence goes on to repair and done"
fg_assert_evidence_rule "$FAKE_LOG.review.prompt" "the feature review"
assert_eq "3" "$(grep -c '^review ' "$FAKE_LOG")" "the review without evidence runs again before repair, then re-reviews"
assert_file "$(fg_run_dir)/review-0.no-evidence-1.out"
assert_contains "$(<"$(fg_run_dir)/review-0.no-evidence-1.out")" '"evidence": ""' "the rejected review output is kept"
assert_eq "1" "$(grep -c '^repair ' "$FAKE_LOG")" "the evidenced finding is repaired"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "missing case (evidence: bash -c" "the repair prompt carries the finding with its evidence"
assert_eq '["missing case (evidence: bash -c \"grep case feature.txt\" exits 1)"]' "$(run_state '.repaired_findings | tojson')" "the state keeps findings as strings with evidence"
assert_eq '["the empty input may be slow"]' "$(run_state '.unproven_concerns | tojson')" "the review's unproven concerns are kept in the state"
assert_eq "0" "$(run_state '.evidence_rewrites')" "the rewrite counter resets once the review has evidence"
pass "#968: a review without evidence is asked again, then repaired with the evidence"

# 재요청 한도(MAX_EVIDENCE_REWRITES, 기본 2)를 넘으면 repair 없이 incomplete로 끝난다. 옛 문자열 항목도 증거 없음이다.
start_and_approve review_no_evidence
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a review that never gives evidence is not done"
assert_contains "$(run_state .message)" "without evidence" "the stop says the findings had no evidence"
assert_eq "3" "$(grep -c '^review ' "$FAKE_LOG")" "the review runs once plus two rewrites"
assert_eq "0" "$(grep -c '^repair ' "$FAKE_LOG")" "nothing is repaired from findings without evidence"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "[runner] review rejected: blocking findings without evidence: missing case" "the rewrite prompt names the findings without evidence"
assert_file "$(fg_run_dir)/review-0.no-evidence-2.out"
start_and_approve review_string_finding
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a plain-string blocking finding counts as one without evidence"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "[runner] review rejected: blocking findings without evidence: missing case" "the string finding is named in the rewrite prompt"
assert_eq "0" "$(grep -c '^repair ' "$FAKE_LOG")" "a string finding is not repaired"
pass "#968: blocking findings without evidence stop after the rewrite limit"

finish_tests
