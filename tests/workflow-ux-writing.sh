#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — review 노드의 UX 라이팅 결정적 점검(#1005)
# ux_writing 규칙(manifest 키 또는 .ai-harness/docs/ux-writing.md)이 있는 화면 없는 저장소의 feature 런: review가 diff에
# ux-writing-lint.py check를 돌려 위반을 blocking finding으로 repair에 넘기고, 결과(또는 미채점)를 PR 본문 절에 남긴다.
# 화면 저장소(stacks에 ui)·화면 시나리오가 있는 런은 ui_review 몫이라 건너뛰고, 설정이 없는 저장소는 그대로다.
# 실행: bash tests/run.sh workflow-ux-writing
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# 러너가 이 저장소의 실제 린터(scripts/ux-writing-lint.py)를 쓰게 한다.
export HM_PLUGIN_ROOT="$ROOT"

uxw_run_file() { printf '%s/%s' "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" "$1"; }
UXW_RULE="UX writing: the driver already ran ux-writing-lint.py"
# 지금 DRIVER_REPO에 규칙 문서(금지 표현 실패하였습니다 → 실패했어요)와 manifest 조각을 두고 커밋한다.
uxw_setup() { # manifest-json-or-empty [doc: yes|no]
  local m="$DRIVER_REPO/.ai-harness/harness.json"
  mkdir -p "$DRIVER_REPO/.ai-harness/docs"
  if [[ "${2:-yes}" == yes ]]; then
    printf '%s\n' '# UX 라이팅 규칙' '## 금지 표현' '- 실패하였습니다 → 실패했어요' >"$DRIVER_REPO/.ai-harness/docs/ux-writing.md"
  fi
  if [[ -n "$1" ]]; then
    [[ -f "$m" ]] || printf '{}\n' >"$m"
    jq --argjson x "$1" '. + $x' "$m" >"$m.tmp" && mv "$m.tmp" "$m"
  fi
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "ux writing facts"
}
# publish까지 가는 저장소: pr-only·auto, merge_policy.base=develop(원격 develop = 시작 커밋).
uxw_pub_repo() { # scenario manifest-json-or-empty [doc]
  local extra="${2:-}"
  [[ -n "$extra" ]] || extra='{}'
  new_driver_repo "$1"
  with_policy pr-only auto
  uxw_setup "$(jq -cn --argjson x "$extra" '{merge_policy: {base: "develop"}} + $x')" "${3:-yes}"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
}

# (AC1) 백엔드 메시지 프로퍼티에 금지 표현 → 첫 review 뒤 ux-writing finding이 repair로 가고, repair 뒤 깨끗한 리뷰면 끝난다.
new_driver_repo uxw_bad
uxw_setup ""
driver start --runtime codex --request "add save error message"
assert_eq "10" "$DRIVER_RC" "the run waits for approval ($DRIVER_OUT)"
say_in_claude "승인"
driver resume
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a UX writing violation goes through one repair and then finishes ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^repair ' "$FAKE_LOG")" "the repair node ran once"
UXW_REPAIR="$(<"$FAKE_LOG.repair.prompt")"
assert_contains "$UXW_REPAIR" "ux-writing: src/main/resources/messages.properties:1 " "the deterministic violation reaches repair"
assert_contains "$UXW_REPAIR" "저장에 실패하였습니다" "the finding quotes the copy"
assert_contains "$UXW_REPAIR" "→ 저장에 실패했어요 (금지 표현: '실패하였습니다' → '실패했어요')" "the finding carries the fix and the rule"
assert_contains "$UXW_REPAIR" "(evidence: ux-writing-lint.py check --diff " "the finding cites the lint command as evidence"
assert_eq "true" "$(jq '[.findings[]] | length >= 1' "$(uxw_run_file ux-writing-review-0.json)")" "the first review round recorded the lint result"
assert_eq "true:0" "$(run_state '"\(.ux_writing.scored):\(.ux_writing.violations)"')" "the state keeps the last scored result"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "$UXW_RULE" "the review prompt says the driver already recorded the deterministic violations"
pass "AC1: a forbidden expression in backend message properties is a blocking review finding that goes to repair"

# (AC2) manifest ux_writing.rules가 없는 문서를 가리키면 lint exit 3: finding 없이 끝나고 PR 본문에 미채점이 남는다.
uxw_pub_repo uxw_nodoc '{"ux_writing":{"rules":"docs/missing.md"}}' no
driver start --runtime codex --request "add save error message"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a missing rule document does not block the run ($DRIVER_OUT)"
assert_eq "false" "$(run_state .ux_writing.scored)" "the state records the run as unscored"
assert_contains "$(run_state .ux_writing.reason)" "docs/missing.md" "the unscored reason names the missing document"
UXW_BODY="$(<"$(uxw_run_file pr-body.md)")"
assert_contains "$UXW_BODY" "## UX 라이팅 점검" "the PR body has the UX writing section"
assert_contains "$UXW_BODY" "미채점: " "the PR body says the run was not scored"
case "$(<"$FAKE_LOG.review.prompt")" in *"$UXW_RULE"*) fail "an unscored run adds no review rule" ;; esac
pass "AC2: a missing rule document is reported as unscored without findings"

# (AC5) 규칙을 지킨 문구 변경: finding 없이 끝나고 PR 본문에 결정적 위반 0건과 규칙 문서 경로가 남는다.
uxw_pub_repo uxw_clean '{"ux_writing":{"rules":".ai-harness/docs/ux-writing.md"}}'
driver start --runtime codex --request "add save error message"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "clean copy finishes without repair ($DRIVER_OUT)"
assert_eq "true:0" "$(run_state '"\(.ux_writing.scored):\(.ux_writing.violations)"')" "the state records zero violations"
assert_contains "$(<"$(uxw_run_file pr-body.md)")" "$(printf '## UX 라이팅 점검\n\n결정적 위반 0건 (규칙 문서 .ai-harness/docs/ux-writing.md)')" "the PR body reports zero violations and the rule document"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "and the driver's \"UX 라이팅 점검\" result" "publish knows the runner appends the UX writing section"
pass "AC5: clean copy reports zero deterministic violations in the PR body"

# (AC3a) 화면 저장소(stacks에 ui): 같은 금지 표현이어도 러너 점검은 돌지 않는다 — 문구는 ui_review(design-audit) 몫이다.
uxw_pub_repo uxw_screen_stack '{"stacks":["ui"]}'
driver start --runtime codex --request "add save error message"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a screen repository finishes without a UX writing repair ($DRIVER_OUT)"
assert_eq "false" "$(run_state 'has("ux_writing")')" "a screen repository has no ux_writing state"
case "$(<"$FAKE_LOG.review.prompt")" in *"$UXW_RULE"*) fail "a screen repository review prompt has no UX writing rule" ;; esac
case "$(<"$(uxw_run_file pr-body.md)")" in *"UX 라이팅 점검"*) fail "a screen repository PR body has no UX writing section" ;; esac
assert_not_file "$(uxw_run_file ux-writing-review-0.json)"
pass "AC3a: a repository with the ui stack leaves copy to ui_review"

# (AC3b) stacks에 ui는 없지만 런에 화면 시나리오가 있으면 같은 런의 ui_review가 문구를 본다 — 러너 점검은 건너뛴다.
new_driver_repo uxw_screen_run
uxw_setup ""
FAKE_BRIEF_EXTRA='{"ui_scenarios":["사용자: 저장 실패 -> 오류 문구 확인 (데스크톱, 라이트)"]}' driver start --runtime codex --request "add save error message"
say_in_claude "승인"
FAKE_BRIEF_EXTRA='{"ui_scenarios":["사용자: 저장 실패 -> 오류 문구 확인 (데스크톱, 라이트)"]}' driver resume
assert_eq "1:1" "$(grep -c '^review ' "$FAKE_LOG"):$(grep -c '^ui_review ' "$FAKE_LOG")" "the run with screen scenarios went through review and ui_review ($DRIVER_OUT)"
assert_eq "0" "$(grep -c '^repair ' "$FAKE_LOG" || true)" "a run with screen scenarios gets no UX writing repair ($DRIVER_OUT)"
assert_eq "false" "$(run_state 'has("ux_writing")')" "a run with screen scenarios has no ux_writing state"
case "$(run_state '.findings | join("\n")')" in *"ux-writing:"*) fail "a run with screen scenarios has no ux-writing finding" ;; esac
case "$(<"$FAKE_LOG.review.prompt")" in *"$UXW_RULE"*) fail "a run with screen scenarios has no UX writing review rule" ;; esac
pass "AC3b: a run with screen scenarios leaves copy to ui_review"

# (AC4) ux_writing 키도 기본 문서도 없는 저장소: review 프롬프트·스키마·PR 본문·상태에 흔적이 없다.
uxw_pub_repo uxw_plain "" no
driver start --runtime codex --request "add save error message"
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a repository without UX writing rules finishes as before ($DRIVER_OUT)"
assert_eq "false" "$(run_state 'has("ux_writing")')" "no ux_writing state without rules"
case "$(<"$FAKE_LOG.review.prompt")" in *"$UXW_RULE"*|*"ux-writing"*) fail "a review prompt without rules is unchanged" ;; esac
case "$(<"$(uxw_run_file pr-body.md)")" in *"UX 라이팅"*) fail "a PR body without rules has no UX writing section" ;; esac
case "$(<"$FAKE_LOG.publish.prompt")" in *"UX 라이팅"*) fail "a publish prompt without rules is unchanged" ;; esac
assert_eq '["summary","blocking_findings","non_blocking_findings","needs_user_decision","unproven_concerns","attempts"]' "$(jq -c .required "$(uxw_run_file review-schema.json)")" "the review schema is unchanged"
assert_contains "$(<"$(uxw_run_file progress.log)")" "ux-writing: no UX writing rules" "the runner logs that the check was skipped"
pass "AC4: a repository without UX writing rules keeps the review and PR body unchanged"

cmp -s "$DRIVER" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the generated runner copy matches the template"
pass "the generated runner copy is byte-identical to the template"

finish_tests
