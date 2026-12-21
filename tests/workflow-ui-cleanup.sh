#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — ui_review 노드가 끝나면 run 폴더에 코드 사본·정적 빌드가 남지 않는다(#1304)
# 프롬프트는 run 폴더 밖 임시 폴더를 주고, 노드가 끝나면(성공·스키마 불일치 모두) 러너가 그 폴더와 증거 폴더의 큰 산출물 디렉터리를 지운다.
# 실행: bash tests/run.sh workflow-ui-cleanup
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
assert_gone() { [[ ! -e "$1" ]] || fail "$2 (still there: $1)"; }
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }

# C1·C3: 검증 통과. 사본(base)·빌드(dist)는 지워지고 캡처·출력은 남으며, 프롬프트가 준 run 폴더 밖 임시 폴더도 지워진다.
start_and_approve ui_bulky
UC_RUN="$(run_dir)"
UC_EV="$(find "$UC_RUN" -mindepth 1 -maxdepth 1 -type d -name 'ui-review-*' | head -n 1)"
[[ -n "$UC_EV" ]] || fail "ui_review made no evidence folder under $UC_RUN"
assert_contains "$(run_state '[.history[] | select(.from == "ui_review") | .outcome] | join(",")')" "ui_verified" "the run goes on with ui_verified"
assert_gone "$UC_EV/base" "the base code copy is removed"
assert_gone "$UC_EV/dist" "the static build is removed"
assert_file "$UC_EV/shots/default.png" "the capture stays"
assert_file "$UC_EV.out" "the node output stays"
assert_contains "$(<"$UC_RUN/progress.log")" "ui_review: removed build/copy artifacts from $UC_EV" "progress.log records what was removed"
pass "C1: ui_review keeps captures and output but no code copy or static build"

UC_SCRATCH="$(<"$FAKE_LOG.scratch")"
[[ -n "$UC_SCRATCH" ]] || fail "the ui_review prompt names no scratch folder ($(<"$FAKE_LOG.ui_review.prompt"))"
case "$UC_SCRATCH/" in "$UC_RUN"/*) fail "the scratch folder is inside the run folder ($UC_SCRATCH)" ;; esac
assert_gone "$UC_SCRATCH" "the scratch folder is removed when the node ends"
pass "C3: the prompt names a scratch folder outside the run folder and the runner removes it"

# C2: 스키마 불일치로 incomplete가 돼도 사본·빌드·임시 폴더가 남지 않는다.
start_and_approve ui_bulky_bad
UC_RUN="$(run_dir)"
UC_EV="$(find "$UC_RUN" -mindepth 1 -maxdepth 1 -type d -name 'ui-review-*' | head -n 1)"
[[ -n "$UC_EV" ]] || fail "ui_review made no evidence folder under $UC_RUN"
assert_eq "incomplete" "$(run_state .status)" "a ui_review output that does not match the schema leaves the run incomplete"
assert_gone "$UC_EV/base" "the base code copy is removed on failure"
assert_gone "$UC_EV/dist" "the static build is removed on failure"
assert_file "$UC_EV/shots/default.png" "the capture stays on failure"
UC_SCRATCH="$(<"$FAKE_LOG.scratch")"
[[ -z "$UC_SCRATCH" ]] || assert_gone "$UC_SCRATCH" "the scratch folder is removed on failure"
pass "C2: a ui_review that fails the schema still leaves no code copy or static build"

finish_tests
