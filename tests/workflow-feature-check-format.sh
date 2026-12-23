#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — Brief checks 형식 검사(#376): 백틱·설명·목록 기호가 섞인 항목은 승인 전에 거부하고, exit 127이면 안내를 남긴다. 깨진 문자(U+FFFD)도 승인으로 보내지 않고(#1282) 한글 경로는 그대로 돌린다(#1020)
# 실행: bash tests/run.sh workflow-feature-check-format
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

CF_RULE="checks·final_checks 항목은 셸에서 그대로 실행할 명령 한 줄만, 백틱·설명·주석 금지"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 Brief 항목에 넣는다
CF_BACKTICK='`true` — 설명'
CF_DASH='true — 설명'
CF_BULLET='- true'

# 1. feature·bug-fix Brief 프롬프트는 checks 항목을 셸 명령 한 줄로만 쓰라고 지시한다.
new_driver_repo cf_prompt
driver start --runtime codex --request "add feature"
assert_eq 10 "$DRIVER_RC" "a plain feature brief waits for approval ($DRIVER_OUT)"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "$CF_RULE" "the feature brief prompt names the check format rule"
assert_eq "0" "$(run_state '.brief_rewrites // 0')" "a brief with a plain check is not rewritten"
new_driver_repo cf_prompt_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq 10 "$DRIVER_RC" "a plain bug-fix brief waits for approval ($DRIVER_OUT)"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "$CF_RULE" "the bug-fix brief prompt names the check format rule"
pass "feature and bug-fix brief prompts forbid backticks, descriptions, and comments in checks (#376)"

# 2. 백틱·설명이 붙은 항목은 승인 전에 거부되고, 문제 항목을 담은 피드백으로 Brief를 다시 쓴다. 고친 Brief는 승인으로 간다.
new_driver_repo cf_rewrite
FAKE_CHECK="$CF_BACKTICK" FAKE_CHECK_REWRITE=true driver start --runtime codex --request "add feature"
assert_eq "10:1" "$DRIVER_RC:$(run_state '.brief_rewrites // 0')" "a backtick check sends the brief back once before approval ($DRIVER_OUT)"
assert_eq 2 "$(grep -c '^brief ' "$FAKE_LOG")" "the brief node ran again after the rejection"
CF_LOG="$(<"$(run_dir)/progress.log")"
assert_contains "$CF_LOG" "rejected" "progress.log says the brief was rejected"
assert_contains "$CF_LOG" "$CF_BACKTICK" "progress.log names the offending check"
CF_BP="$(<"$FAKE_LOG.brief.prompt")"
assert_contains "${CF_BP#*Revise it with this feedback}" "$CF_BACKTICK" "the feedback quotes the offending check"
assert_eq "1" "$(run_state '[.history[] | select(.to == "approval")] | length')" "only the rewritten brief reaches approval"
assert_eq '["true"]' "$(run_state '.checks | tojson')" "the approved checks are the rewritten ones"
pass "a brief with a backtick check is rewritten before approval and the fixed brief reaches approval (#376)"

# 3. 다시 써도 같은 형식이면 한도 뒤 incomplete로 끝난다. approval을 한 번도 거치지 않고 사유에 문제 항목이 나온다.
new_driver_repo cf_keep
FAKE_CHECK="$CF_BACKTICK" driver start --runtime codex --request "add feature"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a brief that keeps a backtick check ends incomplete ($DRIVER_OUT)"
assert_eq "$(($(jq -r '.limits.max_brief_rewrites' "$FEATURE_GRAPH") + 1))" "$(grep -c '^brief ' "$FAKE_LOG")" "the brief was asked for again up to the rewrite limit"
assert_eq "0" "$(run_state '[.history[] | select(.to == "approval")] | length')" "the run never reached approval"
assert_contains "$(run_state '[.message // "", (.findings // [])[]] | join("\n")')" "$CF_BACKTICK" "the reason names the offending check"
pass "a brief that keeps a backtick check ends incomplete before approval (#376)"

# 4. 설명 구분자(백틱 없음)·목록 기호 항목도 거부된다. bug-fix도 같은 경로다.
new_driver_repo cf_dash
FAKE_CHECK="$CF_DASH" FAKE_CHECK_REWRITE=true driver start --runtime codex --request "add feature"
assert_eq "10:1" "$DRIVER_RC:$(run_state '.brief_rewrites // 0')" "a check with a ' — ' description is sent back ($DRIVER_OUT)"
assert_contains "$(<"$(run_dir)/progress.log")" "$CF_DASH" "the log names the description check"
new_driver_repo cf_bullet
FAKE_CHECK="$CF_BULLET" FAKE_CHECK_REWRITE=true driver start --runtime codex --request "add feature"
assert_eq "10:1" "$DRIVER_RC:$(run_state '.brief_rewrites // 0')" "a check starting with a list marker is sent back ($DRIVER_OUT)"
assert_contains "$(<"$(run_dir)/progress.log")" "$CF_BULLET" "the log names the list-marker check"
new_driver_repo cf_bug
FAKE_CHECK="$CF_BACKTICK" driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a bug-fix brief that keeps a backtick check ends incomplete ($DRIVER_OUT)"
assert_eq "0" "$(run_state '[.history[] | select(.to == "approval")] | length')" "the bug-fix run never reached approval"
assert_contains "$(<"$(run_dir)/progress.log")" "$CF_BACKTICK" "the bug-fix log names the offending check"
pass "description separators and list markers are rejected, and bug-fix briefs take the same path (#376)"

# 5. --·$(...)·&&가 든 정상 명령은 오탐 없이 재작성 없이 승인으로 간다.
new_driver_repo cf_plain
# shellcheck disable=SC2016  # $(...)는 러너가 bash -c로 펼친다
FAKE_CHECK='x=$(echo ok) && test "$x" = ok && git diff --quiet HEAD -- a b # 끝 주석' \
  FAKE_FINAL_CHECK='bash -c "exit 0" --changed' driver start --runtime codex --request "add feature"
assert_eq "10:0" "$DRIVER_RC:$(run_state '.brief_rewrites // 0')" "plain commands with --, \$(...), && reach approval without a rewrite ($DRIVER_OUT)"
pass "plain check commands pass the format check (#376)"

# 6. release plan의 checks(release_policy.checks, #1027)도 같은 형식 검사를 받는다. 백틱 항목이면 plan_invalid로 user_decision에 가고, 정상이면 plan_valid다.
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"
rel_repo cf_rel_bad ".release_policy.checks = [$(jq -n --arg c "$CF_BACKTICK" '$c')]"
: >"$DRIVER_TMP/data/config"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a release plan with a backtick check goes to a person ($DRIVER_OUT)"
assert_contains "$(brief_history)" "plan --plan_invalid--> user_decision" "the plan is invalid"
assert_contains "$(run_state .release.blocked)" "$CF_BACKTICK" "release.blocked names the offending check"
assert_contains "$(run_state '.findings | join("\n")')" "$CF_BACKTICK" "findings name the offending check"
rel_repo cf_rel_ok
: >"$DRIVER_TMP/data/config"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "10" "$DRIVER_RC" "a release plan with plain checks waits for approval ($DRIVER_OUT)"
assert_contains "$(brief_history)" "plan --plan_valid-->" "the plan is valid"
unset FAKE_CHECK
pass "release plan checks get the same format check (#376)"

# 7. verify의 검사 명령이 exit 127로 끝나면 로그와 checks.json에 형식 확인 안내를 남긴다. exit 1 실패에는 남기지 않는다.
CF_HINT="검사 명령 형식 확인"
FAKE_CHECK=no-such-command-376 start_and_approve cf_127
grep -q "check failed: no-such-command-376 (exit 127, [0-9]*s); $CF_HINT" "$(run_dir)/progress.log" \
  || fail "progress.log gives the format hint on exit 127: $(grep 'check failed' "$(run_dir)/progress.log")"
assert_contains "$(jq -s -r '[.[][] | select(.exit == 127) | .hint // ""] | join("\n")' "$(run_dir)"/*.checks.json)" "$CF_HINT" "checks.json carries the hint on exit 127"
assert_eq "no-such-command-376" "$(jq -s -r '[.[][] | select(.exit == 127) | .command] | unique | join(",")' "$(run_dir)"/*.checks.json)" "the command stays as written"
FAKE_CHECK=false start_and_approve cf_exit1
grep -q "check failed: false (exit 1" "$(run_dir)/progress.log" || fail "the exit 1 check failed"
[[ "$(<"$(run_dir)/progress.log")" != *"$CF_HINT"* ]] || fail "an exit 1 failure gets no format hint"
assert_eq "0" "$(jq -s '[.[][] | select(has("hint"))] | length' "$(run_dir)"/*.checks.json)" "checks.json has no hint for exit 1"
pass "an exit 127 check leaves a format hint in the log and checks.json, exit 1 does not (#376)"

# 8. 여러 줄 --check 하나는 줄마다가 아니라 통째로 bash -c 한 번에 돈다(#549). 줄 단위로 돌리면 if·fi가 갈라져 exit 2로 실패한다.
CF_ML_COUNT="$TEST_TMP/cf-multiline.count"
CF_ML_CHECK="if true; then
  echo once >>'$CF_ML_COUNT'
fi"
start_and_approve cf_multiline --check "$CF_ML_CHECK"
assert_eq "$(jq -cn --arg c "$CF_ML_CHECK" '[$c]')" "$(run_state '.cli_checks | tojson')" "the multi-line --check stays one cli_checks entry"
assert_eq "1" "$(wc -l <"$CF_ML_COUNT" | tr -d ' ')" "the multi-line check ran exactly once"
CF_ML_RAN="$(jq -s -c --arg c "$CF_ML_CHECK" '[.[][] | select(.command == $c and (.reused | not) and (.skipped | not)) | .exit]' "$(run_dir)"/*.checks.json)"
assert_eq "[0]" "$CF_ML_RAN" "checks.json has one entry with the whole multi-line command and exit 0"
assert_eq "0" "$(jq -s '[.[][] | select(.exit == 2)] | length' "$(run_dir)"/*.checks.json)" "no line of the check ran on its own"
[[ "$(brief_history)" != *repair* ]] || fail "the run went to repair: $(brief_history)"
pass "a multi-line --check runs once as a whole and is recorded as written (#549)"

# 9. 한글 경로(#1020): 한글 디렉토리·파일명이 든 check는 원문 그대로 실행돼 통과하고, 기록된 command가 원문과 바이트까지 같다.
CF_KO_CHECK="grep -q 규칙 'design/ux/한글-규칙.md'"
new_driver_repo cf_korean
mkdir -p "$DRIVER_REPO/design/ux"
printf '규칙\n' >"$DRIVER_REPO/design/ux/한글-규칙.md"
git -C "$DRIVER_REPO" add design && git -C "$DRIVER_REPO" commit -qm design
FAKE_CHECK="$CF_KO_CHECK" driver start --runtime codex --request "add feature"
say_in_claude "승인"
FAKE_CHECK="$CF_KO_CHECK" driver resume
assert_eq "0:done:0" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a check with a Korean path runs and the run ends done ($DRIVER_OUT)"
CF_KO_RAN="$(jq -s -r '[.[][] | select((.reused | not) and (.skipped | not)) | "\(.exit) \(.command)"] | unique | join("\n")' "$(run_dir)"/*.checks.json)"
assert_eq "$(printf '0 %s' "$CF_KO_CHECK" | od -An -tx1)" "$(printf '%s' "$CF_KO_RAN" | od -An -tx1)" "checks.json keeps the Korean command byte for byte"
pass "a check with a Korean path runs as written (#1020)"

# 10. Brief 출력의 checks·final_checks에 깨진 문자(U+FFFD)가 있으면 노드 출력의 깨짐 검사(#1282)가 형식 검사보다 먼저 같은 노드를 다시 돌린다.
#     한 번만 깨지면 고친 Brief가 재작성 횟수 없이 승인으로 가고, 계속 깨지면 승인 없이 사람에게 넘긴다. 노드 출력이 아닌 릴리스 정책 checks는 형식 검사가 거부한다(#1020).
export CF_BROKEN="grep -q 규칙 'design/ux/한"$'\xef\xbf\xbd\xef\xbf\xbd'"-규칙.md'"
cf_broken_brief() { # scenario key times
  new_driver_repo "$1"
  FAKE_BROKEN_NODE=brief FAKE_BROKEN_TIMES="$3" FAKE_BROKEN_SH="jq '.$2 = [env.CF_BROKEN]' \"\$OUT\" >\"\$OUT.tmp\" && mv \"\$OUT.tmp\" \"\$OUT\"" \
    FAKE_FINAL_CHECK="echo final" driver start --runtime codex --request "add feature"
}
for key in checks final_checks; do
  cf_broken_brief "cf_broken_$key" "$key" 1
  assert_eq "10:0:2" "$DRIVER_RC:$(run_state '.brief_rewrites // 0'):$(grep -c '^brief ' "$FAKE_LOG")" "broken $key run the brief node again without a rewrite ($DRIVER_OUT)"
  assert_contains "$(<"$(run_dir)/progress.log")" "broken characters (U+FFFD)" "$key: the log names the reason"
  assert_eq '["true"]:["echo final"]' "$(run_state '(.checks | tojson) + ":" + (.final_checks | tojson)')" "$key: the approved commands are the intact ones"
  assert_eq "1" "$(run_state '[.history[] | select(.to == "approval")] | length')" "$key: only the intact brief reaches approval"
  cf_broken_brief "cf_broken_keep_$key" "$key" 9
  assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "$key that stay broken go to a person ($DRIVER_OUT)"
  assert_eq "0" "$(run_state '[.history[] | select(.to == "approval")] | length')" "$key: the broken brief never reached approval"
done
rel_repo cf_rel_broken ".release_policy.checks = [$(jq -n 'env.CF_BROKEN')]"
: >"$DRIVER_TMP/data/config"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a release policy check with U+FFFD goes to a person ($DRIVER_OUT)"
assert_contains "$(run_state .release.blocked)" "깨진 문자(U+FFFD)" "release.blocked names the reason"
pass "checks and final_checks with a broken character never reach approval (#1020, #1282)"

# 11. Brief 프롬프트는 경로를 원문 그대로, 문서의 명령은 필수 인자까지 문서의 형태 그대로 쓰라고 지시한다.
new_driver_repo cf_path_rule
driver start --runtime codex --request "add feature"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "경로는 UTF-8 원문 그대로" "the brief prompt asks for paths as they are"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "프로젝트 문서에 있는 명령은 필수 인자까지 문서의 형태 그대로" "the brief prompt asks for documented command forms"
pass "the brief prompt asks for original paths and documented command forms (#1020)"

finish_tests
