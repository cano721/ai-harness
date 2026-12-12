#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 화면 변경 Brief의 디자인 절과 deliver의 design-screen 안내(#881)
# 실행: bash tests/run.sh workflow-design-screen
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

ds_run_file() { printf '%s/%s' "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" "$1"; }
DS_GUIDE="follow the design-screen skill procedure"
# 사용자의 실제 홈·플러그인 캐시를 보지 않게 스킬을 찾는 모든 경로를 빈 폴더로 둔다. 블록마다 필요한 것만 바꾼다.
DS_EMPTY="$TEST_TMP/ds-empty"
mkdir -p "$DS_EMPTY/home" "$DS_EMPTY/plugin" "$DS_EMPTY/claude-skills" "$DS_EMPTY/codex-skills"
ds_isolated() { # 명령... → 스킬이 어디에도 설치되지 않은 환경에서 실행한다
  HOME="$DS_EMPTY/home" HM_PLUGIN_ROOT="$DS_EMPTY/plugin" HM_CLAUDE_SKILLS_DIR="$DS_EMPTY/claude-skills" HM_CODEX_SKILLS_DIR="$DS_EMPTY/codex-skills" "$@"
}

# (a) 화면 변경이 없는 Brief는 디자인 절이 없고 brief.md가 지금과 바이트 단위로 같다. deliver에는 design-screen 안내가 없다.
DS_PLUGIN="$TEST_TMP/ds-plugin"
mkdir -p "$DS_PLUGIN/skills/design-screen"
printf -- '---\nname: design-screen\n---\n' >"$DS_PLUGIN/skills/design-screen/SKILL.md"
HM_PLUGIN_ROOT="$DS_PLUGIN" start_and_approve ds_plain
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run without UI scenarios finishes as before"
assert_eq "$(printf '# Brief\n- add feature.txt\n\n\n---\n승인 모드: human (출처: default)')" "$(<"$(ds_run_file brief.md)")" "brief.md without UI scenarios is unchanged"
case "$(<"$FAKE_LOG.deliver.prompt")" in *design-screen*) fail "deliver without UI scenarios is not pointed at design-screen" ;; esac
pass "AC1·AC5: a brief without UI scenarios has no design section and deliver gets no design-screen guide"

# (b) 화면 변경 Brief는 ## 디자인 절을 렌더하고, 설치된 design-screen 스킬의 절차와 경로를 deliver에 안내한다.
HOME="$DS_EMPTY/home" HM_PLUGIN_ROOT="$DS_PLUGIN" start_and_approve ui_design_skill
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "a UI run with a design section finishes through ui_review"
DS_MD="$(<"$(ds_run_file brief.md)")"
assert_contains "$DS_MD" "## 화면 검증 시나리오" "the UI scenarios section stays"
assert_contains "$DS_MD" "## 디자인" "brief.md has the design section"
assert_contains "$DS_MD" "방향: 승인 목록 이웃 화면(src/pages/approvals.html)과 docs/design-system.md 표 패턴을 따른다" "the design direction is shown"
assert_contains "$DS_MD" "$(printf '재사용할 컴포넌트·토큰:\n- src/components/table.css — 목록 표\n- --color-danger 토큰 — 반려 버튼')" "the reused components and tokens are listed"
assert_contains "$DS_MD" "$(printf '새로 만들 것:\n- 반려 사유 입력 패널 — 기존에 사유 입력 컴포넌트가 없다')" "what is new is listed"
case "$DS_MD" in *"## 화면 검증 시나리오"*"## 디자인"*) ;; *) fail "the design section follows the UI scenarios" ;; esac
DS_PROMPT="$(<"$FAKE_LOG.deliver.prompt")"
assert_contains "$DS_PROMPT" "$DS_GUIDE ($DS_PLUGIN/skills/design-screen/SKILL.md)" "deliver names the design-screen skill and its path"
# 작업 순서(먼저 읽기)는 지시하지 않고 결과 조건만 준다: design.reuse를 재사용하고 design.new만 새로 만든다. 리뷰가 대조한다(#963).
case "$DS_PROMPT" in *"Read the design system and the sibling screens first"*) fail "deliver is not told what to read first" ;; esac
assert_contains "$DS_PROMPT" "The result reuses what the brief's design section lists under design.reuse and creates only what it lists under design.new" "deliver gets the design result condition"
assert_contains "$DS_PROMPT" "the review node compares the diff with both lists" "deliver knows the review checks the design lists"
[[ "$(<"$FAKE_LOG.brief.prompt")" == *"design.direction"* ]] || fail "the brief node is asked for the design section"
# 프로젝트 안의 스킬이 플러그인 사본보다 먼저다.
new_driver_repo ui_design_local
mkdir -p "$DRIVER_REPO/.agents/skills/design-screen"
printf -- '---\nname: design-screen\n---\n' >"$DRIVER_REPO/.agents/skills/design-screen/SKILL.md"
git -C "$DRIVER_REPO" add .agents && git -C "$DRIVER_REPO" commit -qm skill
HM_PLUGIN_ROOT="$DS_PLUGIN" driver start --runtime codex --request "add feature"
say_in_claude "승인"
HM_PLUGIN_ROOT="$DS_PLUGIN" driver resume
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "$DS_GUIDE (.agents/skills/design-screen/SKILL.md)" "a project skill comes before the plugin copy"
pass "AC2·AC3: a UI brief renders the design section and deliver follows the installed design-screen skill"

# (c) 화면 변경이 있어도 스킬이 어디에도 없으면 안내만 빠지고 런은 그대로 진행한다.
ds_isolated start_and_approve ui_design_noskill
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .ui_review.status)" "a UI run without the skill reaches ui_review and finishes"
case "$(<"$FAKE_LOG.deliver.prompt")" in *design-screen*) fail "deliver has no design-screen guide when the skill is not installed" ;; esac
pass "AC4: without the design-screen skill deliver gets no guide and the run continues"

# (d) design은 feature Brief 스키마에만 있다. bug-fix·release 스키마에는 없다.
new_driver_repo ds_schema_feature
driver start --runtime codex --request "add feature"
jq -e '(.required | index("design")) and .properties.design.additionalProperties == false
  and (.properties.design.required | sort) == ["direction", "new", "reuse"]' "$(ds_run_file brief-schema.json)" >/dev/null \
  || fail "the feature brief schema requires design {direction, reuse, new}"
new_driver_repo ds_schema_auto
with_policy pr-only auto
driver start --runtime codex --request "add feature"
jq -e '(.required | index("design")) and .properties.decisions' "$(ds_run_file brief-schema.json)" >/dev/null \
  || fail "the auto feature brief schema requires design"
new_driver_repo ds_schema_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
jq -e '(.required | index("design")) or .properties.design' "$(ds_run_file brief-schema.json)" >/dev/null \
  && fail "the bug-fix brief schema has no design"
rel_repo ds_schema_release
driver start --runtime codex --workflow release --version 1.3.0
# release plan은 러너가 쓴다(#1027): 모델 스키마가 없고 brief.json에 design이 없다.
[[ ! -e "$(ds_run_file release-plan-schema.json)" ]] || fail "the release run writes no plan schema"
[[ -f "$(ds_run_file brief.json)" ]] || fail "the release run writes its plan"
jq -e 'has("design")' "$(ds_run_file brief.json)" >/dev/null && fail "the release plan has no design"
pass "AC7: only the feature brief schema has design"

# (e) design.reuse/design.new 대조는 feature review 노드가 한다(#963). 화면 Brief 런의 review 프롬프트에만 대조 문장이 있고,
# 화면 변경이 없는 런의 review 프롬프트에는 없다. 가짜 review가 디자인 불일치 blocking finding을 내면 러너가 그것을 findings로 repair에 넘긴다.
DS_REVIEW_RULE="Compare the diff with the approved brief's design section"
case "$(<"$DRIVER_TMP/ds_plain.log.review.prompt")" in *"$DS_REVIEW_RULE"*|*design.reuse*) fail "a run without UI scenarios has no design comparison in its review prompt" ;; esac
assert_contains "$(<"$DRIVER_TMP/ui_design_skill.log.review.prompt")" "$DS_REVIEW_RULE" "a UI run's review compares the diff with the design section"
DS_RV="$(<"$DRIVER_TMP/ui_design_skill.log.review.prompt")"
assert_contains "$DS_RV" "design.reuse" "the review names design.reuse"
assert_contains "$DS_RV" "design.new" "the review names design.new"
assert_contains "$DS_RV" "is a blocking finding" "a design mismatch is a blocking finding"
HOME="$DS_EMPTY/home" HM_PLUGIN_ROOT="$DS_PLUGIN" start_and_approve ui_design_mismatch
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a design mismatch goes through one repair and then finishes"
assert_eq "1" "$(grep -c '^repair ' "$FAKE_LOG")" "the repair node ran once"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "design: src/components/reject-table.css creates a new table instead of design.reuse src/components/table.css" "the design finding reaches repair through findings"
pass "AC-4(#963): the review compares the diff with design.reuse/design.new only on UI runs and a mismatch is a blocking finding"

cmp -s "$DRIVER" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the generated runner copy matches the template"
pass "AC6: the generated runner copy is byte-identical to the template"

finish_tests
