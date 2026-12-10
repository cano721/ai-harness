#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 새 화면 시안 2~3개와 선택(#882): design_options 노드, 사람 실행의 DESIGN 결정, 무인 실행의 추천 채택
# 실행: bash tests/run.sh workflow-design-options
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

do_run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
do_option_line() { # run-dir key title summary → brief.md 시안 한 줄
  printf -- '- %s %s — %s · 캡처: %s/design-options/%s.png · HTML: %s/design-options/%s.html' "$2" "$3" "$4" "$1" "$2" "$1" "$2"
}
DO_REASON="반려 사유를 요청 옆에서 바로 쓴다"

# (a) 새 화면 + 사람 실행: 시안 셋을 실행 디렉터리에 그리고, DESIGN 결정으로 멈춘다. 고른 시안이 deliver에 간다.
new_driver_repo design_new_human
driver start --runtime codex --request "add feature"
assert_eq "10:waiting_decision" "$DRIVER_RC:$(run_state .status)" "a new screen in a run a person started waits for the design decision"
DO_RUN="$(do_run_dir)"
for f in A.html A.png B.html B.png C.html C.png; do
  assert_file "$DO_RUN/design-options/$f"
done
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "drawing the options does not touch the working tree"
DO_MD="$(<"$DO_RUN/brief.md")"
assert_contains "$DO_MD" "## 디자인 시안" "brief.md has the design options section"
assert_contains "$DO_MD" "$(do_option_line "$DO_RUN" A "표 중심" "목록을 표로 보이고 반려는 행 끝 버튼")" "option A is listed with its capture and HTML"
assert_contains "$DO_MD" "$(do_option_line "$DO_RUN" B "카드 목록" "요청마다 카드, 반려 사유 패널을 카드 안에 펼침")" "option B is listed"
assert_contains "$DO_MD" "$(do_option_line "$DO_RUN" C "분할 화면" "왼쪽 목록·오른쪽 상세와 반려 패널")" "option C is listed"
assert_contains "$DO_MD" "추천: B — $DO_REASON" "the recommendation and its reason follow the options"
case "$DO_MD" in *"## 디자인"$'\n\n'"방향"*"## 디자인 시안"*) ;; *) fail "the design options section follows the design section" ;; esac
DO_ASK="$(<"$DO_RUN/decisions-comment.md")"
assert_contains "$DO_ASK" "**DESIGN** 새 화면 시안 선택" "the question asks for the design option"
assert_contains "$DO_ASK" "design-options/A.png" "the question carries the capture of A"
assert_contains "$DO_ASK" "design-options/C.png" "the question carries the capture of C"
assert_contains "$DO_ASK" "- B: 카드 목록 — 요청마다 카드, 반려 사유 패널을 카드 안에 펼침 (캡처: $DO_RUN/design-options/B.png) ★" "the recommended option is starred"
assert_contains "$DRIVER_OUT" "**DESIGN**" "the question is printed"
assert_eq "true" "$(run_state '[.history[].to] | index("design_options") != null')" "the run went through design_options"
driver resume --decide DESIGN=C
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "after the answer the brief is rewritten and waits for approval"
assert_contains "$(<"$FAKE_LOG.revise")" "DESIGN 새 화면 시안 선택 → C (분할 화면" "the rewrite follows the chosen option"
assert_eq "1" "$(grep -c '^design_options ' "$FAKE_LOG")" "the options already drawn are not drawn again"
# 시안 노드는 캡처 때문에 Bash를 받아 승인 전에 돈다(#894) — 이 실행은 터미널 approve만 받는다.
assert_eq "design_options" "$(run_state .pre_approval_bash.node)" "the pre-approval design_options node marks the run terminal-only"
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the approved run finishes"
DO_PROMPT="$(<"$FAKE_LOG.deliver.prompt")"
assert_contains "$DO_PROMPT" "Build the chosen design option C — 분할 화면 (HTML $DO_RUN/design-options/C.html, capture $DO_RUN/design-options/C.png); do not build the other options." "deliver builds the chosen option"
case "$DO_PROMPT" in *"Build the chosen design option A"*|*"Build the chosen design option B"*) fail "deliver is not told to build an option nobody chose" ;; esac
assert_eq "C:decision" "$(run_state '"\(.design_choice.key):\(.design_choice.source)"')" "the chosen option is recorded in the state"
assert_contains "$(<"$DO_RUN/brief.md")" "- DESIGN 새 화면 시안 선택 → C (분할 화면" "the answer is in the decision record"
pass "AC1·AC2: a new screen in a person's run draws the options, asks DESIGN with captures and ★, and deliver builds the chosen one"

# (b) 새 화면 + 무인 실행: 멈추지 않고 추천 시안으로 간다. 선택 이유와 고르지 않은 시안 캡처가 brief.md와 publish 지시에 남는다.
new_driver_repo design_new_auto
with_policy pr-only auto
HM_INTERNAL_SESSION=1 driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an unattended run with a new screen does not wait for a decision"
DO_RUN="$(do_run_dir)"
assert_not_file "$DO_RUN/decisions.json"
assert_file "$DO_RUN/design-options/B.png"
DO_MD="$(<"$DO_RUN/brief.md")"
assert_contains "$DO_MD" "선택: B (무인 실행이라 추천 시안을 채택) — $DO_REASON" "the unattended choice and its reason are in the brief"
assert_contains "$DO_MD" "$(printf '고르지 않은 시안 캡처:\n- %s/design-options/A.png\n- %s/design-options/C.png' "$DO_RUN" "$DO_RUN")" "the captures of the options not chosen are listed"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "Build the chosen design option B — 카드 목록 (HTML $DO_RUN/design-options/B.html, capture $DO_RUN/design-options/B.png)" "deliver builds the recommended option"
assert_eq "B:recommended" "$(run_state '"\(.design_choice.key):\(.design_choice.source)"')" "the recommended option is recorded as chosen"
DO_PUB="$(<"$FAKE_LOG.publish.prompt")"
assert_contains "$DO_PUB" "\"디자인 시안\" sections unchanged" "the driver appends the design options section to the PR body"
assert_contains "$DO_PUB" "선택: B (무인 실행이라 추천 시안을 채택) — $DO_REASON" "publish sees the choice and its reason"
assert_contains "$DO_PUB" "$DO_RUN/design-options/A.png" "publish sees the captures not chosen"
pass "AC3: an unattended run adopts the recommended option and leaves the reason and the other captures for the PR body"

# (c) 새 화면이 아니면 시안 단계를 건너뛰고 지금 흐름과 같다.
start_and_approve ds_plain
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run without UI scenarios finishes as before"
DO_RUN="$(do_run_dir)"
assert_eq "$(printf '# Brief\n- add feature.txt\n\n\n---\n승인 모드: human (출처: default)')" "$(<"$DO_RUN/brief.md")" "brief.md without UI scenarios is unchanged"
start_and_approve ui_design_skill
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a UI run that is not a new screen finishes as before"
DO_RUN="$(do_run_dir)"
[[ ! -e "$DO_RUN/design-options" ]] || fail "a screen with siblings draws no design options"
assert_not_file "$DO_RUN/decisions.json"
assert_eq "false" "$(run_state '[.history[].to, .history[].from] | index("design_options") != null')" "the run does not pass design_options"
case "$(<"$DO_RUN/brief.md")" in *"## 디자인 시안"*) fail "brief.md has no design options section when the screen is not new" ;; esac
case "$(<"$FAKE_LOG.deliver.prompt")" in *"Build the chosen design option"*) fail "deliver gets no design option when the screen is not new" ;; esac
pass "AC4: a change that is not a new screen skips the design options step"

# (d) 시안 캡처가 빠지면 보지 못한 시안으로 묻지 않고 사람 판단으로 끝낸다.
new_driver_repo design_missing_capture
driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a missing capture ends at user_decision"
assert_contains "$DRIVER_OUT" "B.png" "the message names the missing capture"
assert_eq "design_options:user_decision" "$(run_state '.history[-1] | "\(.from):\(.to)"')" "the run ends from design_options"
pass "AC1: a missing option capture ends as unverified at user_decision"

# (e) new_screen인데 시안이 하나뿐이면 Brief를 다시 요청하고 한도를 넘으면 끝낸다.
new_driver_repo design_one_option
driver start --runtime codex --request "add feature"
assert_contains "$(<"$FAKE_LOG.revise")" "[runner] the brief was rejected: design_options" "a single option sends the brief back"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "the brief that keeps one option ends incomplete"
[[ ! -e "$(do_run_dir)/design-options" ]] || fail "a rejected brief draws no options"
pass "AC1: a new screen brief with fewer than two options is asked again"

# (f) design_options는 feature Brief 스키마에만 있다. 생성 사본과 그래프 검증.
new_driver_repo do_schema_feature
driver start --runtime codex --request "add feature"
jq -e '(.required | index("design_options")) and .properties.design_options.additionalProperties == false
  and (.properties.design_options.required | sort) == ["new_screen", "options", "reason", "recommended"]
  and (.properties.design_options.properties.options.items.required | sort) == ["key", "summary", "title"]' "$(do_run_dir)/brief-schema.json" >/dev/null \
  || fail "the feature brief schema requires design_options"
new_driver_repo do_schema_auto
with_policy pr-only auto
driver start --runtime codex --request "add feature"
jq -e '(.required | index("design_options")) and .properties.decisions' "$(do_run_dir)/brief-schema.json" >/dev/null \
  || fail "the auto feature brief schema requires design_options"
[[ "$(<"$FAKE_LOG.brief.prompt")" == *"design_options.new_screen"* ]] || fail "the brief node is asked for design_options"
new_driver_repo do_schema_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
jq -e '(.required | index("design_options")) or .properties.design_options' "$(do_run_dir)/brief-schema.json" >/dev/null \
  && fail "the bug-fix brief schema has no design_options"
rel_repo do_schema_release
driver start --runtime codex --workflow release --version 1.3.0
jq -e '(.required | index("design_options")) or .properties.design_options' "$(do_run_dir)/release-plan-schema.json" >/dev/null \
  && fail "the release plan schema has no design_options"
jq -e '(.required | index("restatement")) or (.required | index("external_evidence")) or .properties.restatement or .properties.external_evidence' "$(do_run_dir)/release-plan-schema.json" >/dev/null \
  && fail "the release plan schema has no restatement or external_evidence (#967)"
cmp -s "$DRIVER" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the generated runner copy matches the template"
cmp -s "$FEATURE_GRAPH" "$ROOT/.ai-harness/workflows/feature-delivery-graph.json" || fail "the generated graph copy matches the template"
jq -e '.nodes.design_options == {"write": false, "actor": "agent", "browser": true, "output": "design_option_captures"}' "$FEATURE_GRAPH" >/dev/null \
  || fail "the graph declares the design_options read node"
bash "$ROOT/scripts/validate-feature-graph.sh" "$FEATURE_GRAPH" >/dev/null || fail "the graph with design_options is valid"
DO_BAD="$TEST_TMP/bad-graph.json"
jq '.transitions += [{"from": "design_options", "to": "deliver", "when": "x"}]' "$FEATURE_GRAPH" >"$DO_BAD"
bash "$ROOT/scripts/validate-feature-graph.sh" "$DO_BAD" >/dev/null 2>&1 && fail "design_options may not lead to a write node"
jq 'del(.nodes.design_options) | .transitions |= map(select(.from != "design_options" and .to != "design_options"))' "$FEATURE_GRAPH" >"$DO_BAD"
bash "$ROOT/scripts/validate-feature-graph.sh" "$DO_BAD" >/dev/null || fail "a graph without design_options stays valid"
pass "AC5·AC6: only the feature schema has design_options, copies match, and the graph validator checks the node"

finish_tests
