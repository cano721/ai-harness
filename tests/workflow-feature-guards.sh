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

# 깨기 시도 목록(#1325): attempts가 없으면 finding이 0개여도 같은 review를 다시 요청한다.
start_and_approve review_no_attempts_once
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a review asked again for attempts finishes"
assert_eq "2:0" "$(grep -c '^review ' "$FAKE_LOG"):$(grep -c '^repair ' "$FAKE_LOG")" "the review without attempts runs once more, without a repair"
FG_PROMPT="$(<"$FAKE_LOG.review.prompt")"
assert_contains "$FG_PROMPT" "[runner] review rejected: no usable attempts" "the rewrite prompt says attempts is missing"
case "$FG_PROMPT" in *"blocking findings without evidence:"*) fail "a review that only lacks attempts is not told about evidence" ;; esac
assert_file "$(fg_run_dir)/review-0.no-attempts-1.out"
assert_not_file "$(fg_run_dir)/review-0.no-evidence-1.out"
assert_eq "0:0" "$(run_state .evidence_rewrites):$(run_state .attempts)" "the rewrite counter resets and the repair count is untouched"
assert_eq "empty input" "$(jq -r '.attempts[0].attempt' "$(fg_run_dir)/review-0.out")" "the accepted review output keeps its attempts"
pass "AC-1(#1325): a review without attempts is asked again even with no findings"

# 빈 배열과, 두 필드가 함께 채워진 항목이 하나도 없는 목록은 한도까지 다시 요청하고 incomplete로 끝난다.
for FG_S in review_attempts_empty review_attempts_blank; do
  start_and_approve "$FG_S"
  assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "$FG_S is never done"
  assert_contains "$(run_state .message)" "attempts" "$FG_S: the stop names attempts"
  assert_eq "3:0" "$(grep -c '^review ' "$FAKE_LOG"):$(grep -c '^repair ' "$FAKE_LOG")" "$FG_S: the review runs once plus two rewrites, without a repair"
  assert_file "$(fg_run_dir)/review-0.no-attempts-2.out"
done
pass "AC-2(#1325): empty or blank attempts stop after the rewrite limit"

# 증거와 시도 목록이 모두 없으면 재요청 한 번에 둘 다 알리고, 출력은 기존 no-evidence 이름으로 남긴다.
start_and_approve review_no_attempts_both
assert_eq "0:done:2" "$DRIVER_RC:$(run_state .status):$(grep -c '^review ' "$FAKE_LOG")" "one rewrite covers both reasons"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "[runner] review rejected: blocking findings without evidence: missing case" "the combined feedback names the finding"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "no usable attempts" "the combined feedback also asks for attempts"
assert_file "$(fg_run_dir)/review-0.no-evidence-1.out"
assert_not_file "$(fg_run_dir)/review-0.no-attempts-1.out"
pass "#1325: missing evidence and missing attempts are asked for together"

# 유형 목록은 러너 상수 한 줄이 단일 출처다. reviewer.md에 적힌 명령으로 읽은 줄이 프롬프트에 그대로 들어간다.
FG_RV="$ROOT/.ai-harness/agents/reviewer.md"
FG_CMD="grep '^REVIEW_ATTEMPTS_RULE=' .ai-harness/workflows/workflow-driver.sh"
assert_contains "$(<"$FG_RV")" "$FG_CMD" "reviewer.md gives the command that prints the list"
FG_LINE="$(cd "$ROOT" && bash -c "$FG_CMD")" || fail "the command in reviewer.md finds the list"
assert_eq "1" "$(printf '%s\n' "$FG_LINE" | wc -l | tr -d ' ')" "the command prints exactly one line"
FG_RULE="${FG_LINE#REVIEW_ATTEMPTS_RULE=\"}"
FG_RULE="${FG_RULE%\"}"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "$FG_RULE" "the review prompt carries the same list"
for FG_T in "non-ASCII" "next page" "substring" "path normalization" "status or enum" "bash 3.2" "fail-open" "exit code when a write fails" "same rule" "Meaning"; do
  assert_contains "$FG_RULE" "$FG_T" "the list has: $FG_T"
  case "$(<"$FG_RV")" in *"$FG_T"*) fail "reviewer.md does not copy the list: $FG_T" ;; esac
done
assert_contains "$FG_RULE" "does not apply" "the list asks for the reason a type does not apply"
assert_contains "$FG_RULE" "unproven_concerns" "an unproven concern is not blocking"
assert_contains "$FG_RULE" "outside the repository" "destructive attempts stay outside the repository"
assert_eq "true" "$(jq '.required | index("attempts") != null' "$(fg_run_dir)/review-schema.json")" "the review schema requires attempts"
assert_eq '["attempt","result"]' "$(jq -c '.properties.attempts.items.required' "$(fg_run_dir)/review-schema.json")" "each attempt requires both fields"
pass "AC-4·AC-5(#1325): one list feeds the review prompt and reviewer.md"

# feature review는 대상이 결함 수정일 때만 원인 커밋을 대조한다.
assert_contains "$(<"$FAKE_LOG.review.prompt")" "Cause commit: only when the change under review fixes a defect" "the feature review compares the cause commit conditionally"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "git blame $(run_state .start_head) -- <file>" "the blame command names the review base"
pass "AC-6(#1325): the feature review checks the cause commit of a defect fix"

finish_tests
