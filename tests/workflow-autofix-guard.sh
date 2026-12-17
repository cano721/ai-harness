#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 권한 경계(start --guard, #710): 이슈 감시 큐의 모니터링 기록(#1197)이 넘긴 허용 목록이 쓰기·명령 노드 세션에
# 그대로 들어가고, resume 뒤에도 유지되며, guard 실행은 무인 실행이 아니라 개인 자동화 단계대로 병합한다.
# 실행: bash tests/run.sh workflow-autofix-guard
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"

# scripts/autofix-guard.sh guard_json과 같은 모양의 권한 경계. ./scripts/ci.sh*·true는 HM_AUTOFIX_BASH_ALLOW로 더한 프로젝트 명령이다
# (true는 가짜 Brief의 기본 검사 명령 FAKE_CHECK).
GUARD_FILE="$DRIVER_TMP/guard.json"
# pr_tool은 가짜 open-pr(tests/fixtures/driver/open-pr.sh)다 — 러너 publish(#309)가 그것으로 PR을 조회·생성한다.
jq -n --arg tool "$ROOT/tests/fixtures/driver/open-pr.sh" '{allow: ["Read", "Grep", "Glob", "Edit", "Write", "Agent", "Bash(./gradlew *)", "Bash(npm test*)", "Bash(./scripts/ci.sh*)", "Bash(true)",
    "Bash(git status*)", "Bash(git commit *)", "Bash(git push origin fix/*)", "Bash(jq *)", "Bash(gh pr checks *)"],
  disallow: ["Edit(//data/**)", "Write(//data/**)", "Read(~/.ssh/**)", "Write(//runs/**)", "Bash(gh * --repo*)", "Bash(gh * -R*)"],
  unset_env: ["SENTRY_AUTH_TOKEN", "DD_API_KEY"], settings: {env: {SENTRY_AUTH_TOKEN: "", DD_API_KEY: ""}}, branch_prefix: "fix/", pr_tool: $tool}' >"$GUARD_FILE"
export FAKE_CLAUDE_ARGS_LOG="$DRIVER_TMP/claude-args.jsonl" SENTRY_AUTH_TOKEN=monitor-secret
calls() { jq -c --arg n "$1" 'select(.node == $n)' "$FAKE_CLAUDE_ARGS_LOG"; }
has_arg() { jq -e --arg a "$2" '.args | index($a) != null' <<<"$1" >/dev/null; }
after_flag() { jq -r --arg f "$2" '.args as $a | ($a | index($f)) as $i | if $i == null then "" else $a[$i + 1] end' <<<"$1"; }
guarded() { # node-call-json 설명
  local c="$1"
  [[ -n "$c" ]] || fail "$2: the node session ran"
  has_arg "$c" "Bash(./gradlew *)" || fail "$2: build tools are allowed"
  has_arg "$c" "Bash(git push origin fix/*)" || fail "$2: push is limited to fix branches"
  has_arg "$c" "Bash(./scripts/ci.sh*)" || fail "$2: HM_AUTOFIX_BASH_ALLOW entries are allowed"
  has_arg "$c" "--disallowedTools" || fail "$2: credential and data paths are denied"
  has_arg "$c" "Write(//runs/**)" || fail "$2: the run directory cannot be written"
  # PR은 origin에 고정된 pr_tool로만 연다. gh pr create(--repo로 남의 저장소)와 다른 저장소를 겨눈 gh는 막힌다.
  jq -e '.args as $a | ($a | index("--disallowedTools") // ($a | length)) as $d | $a[:$d] | any(.[]; startswith("Bash(gh pr create")) | not' <<<"$c" >/dev/null || fail "$2: gh pr create is not allowed"
  has_arg "$c" "Bash(gh * --repo*)" || fail "$2: gh against another repository (--repo) is denied"
  has_arg "$c" "Bash(gh * -R*)" || fail "$2: gh against another repository (-R) is denied"
  assert_eq "dontAsk" "$(after_flag "$c" --permission-mode)" "$2: unlisted commands are denied without asking"
  assert_eq '{"env":{"SENTRY_AUTH_TOKEN":"","DD_API_KEY":""}}' "$(after_flag "$c" --settings)" "$2: settings blank the monitor credentials"
  [[ "$(after_flag "$c" --allowedTools)" != Bash ]] || fail "$2: unlimited Bash is not allowed"
  assert_eq "<unset>|1" "$(jq -r '"\(.sentry)|\(.internal)"' <<<"$c")" "$2: the session has no monitor secret and is internal"
}

# A7: 쓰기·명령 노드는 guard 허용 목록만 받는다. 승인 대기 뒤 resume해도 state의 guard를 그대로 쓴다.
new_driver_repo guard_bugfix
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
assert_eq "10" "$DRIVER_RC" "the guarded bug-fix run waits for approval"
assert_eq "fix/|false" "$(run_state '"\(.policy.guard.branch_prefix)|\(.policy.unattended)"')" "the guard is stored and the run is not unattended"
guarded "$(calls reproduce | head -n 1)" "reproduce (command node)"
AG_TRIAGE="$(calls triage | head -n 1)"
has_arg "$AG_TRIAGE" "--allowedTools" && fail "a read-only node keeps its read-only tools"
has_arg "$AG_TRIAGE" "--disallowedTools" || fail "a read-only node of a guarded run denies credential and data paths"
has_arg "$AG_TRIAGE" "Read(~/.ssh/**)" || fail "a read-only node of a guarded run cannot read credential files"
assert_eq "<unset>|1" "$(jq -r '"\(.sentry)|\(.internal)"' <<<"$AG_TRIAGE")" "every node session of a guarded run drops the secret"
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the guarded run finishes after approval"
guarded "$(calls fix | head -n 1)" "fix after resume (write node)"
guarded "$(calls regression | head -n 1)" "regression after resume (write node)"
# 명령을 실행하는 읽기 노드는 허용 목록의 커밋·push도 거부한다(거부가 허용보다 우선, #834). 쓰기 노드는 그대로 push한다.
for n in reproduce review; do
  has_arg "$(calls "$n" | head -n 1)" "Bash(git push*)" || fail "the guarded $n session refuses push before its verdict"
  has_arg "$(calls "$n" | head -n 1)" "Bash(git commit*)" || fail "the guarded $n session refuses commits"
done
has_arg "$(calls fix | head -n 1)" "Bash(git push*)" && fail "a guarded write node keeps its push"
pass "A7: a guarded run limits Bash on write and command nodes, also after resume"

# A7: guard는 명령 단위 허용 목록이 있는 claude만 받는다. 틀린 guard와 이어 가는 명령의 --guard는 거부한다.
new_driver_repo guard_codex
driver start --workflow bug-fix --runtime codex --request "total ignores tax" --guard "$GUARD_FILE"
assert_eq "2" "$DRIVER_RC" "a guard with the codex runtime does not start"
assert_contains "$DRIVER_OUT" "--guard needs the claude runtime" "the refusal says why"
printf '{"allow":[]}\n' >"$DRIVER_TMP/bad-guard.json"
driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$DRIVER_TMP/bad-guard.json"
assert_eq "2" "$DRIVER_RC" "a malformed guard does not start"
driver resume --guard "$GUARD_FILE"
assert_eq "2" "$DRIVER_RC" "resume cannot replace the stored guard"
pass "A7: the guard needs claude and cannot be swapped later"

# A7: --guard 없이 시작한 실행의 노드 인자는 그대로다(무제한 Bash, 세션 환경 그대로).
new_driver_repo guard_none
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
AG_REPRO="$(calls reproduce | head -n 1)"
assert_eq "Bash" "$(after_flag "$AG_REPRO" --allowedTools)" "an unguarded command node keeps --allowedTools Bash"
has_arg "$AG_REPRO" "--settings" && fail "an unguarded run adds no settings"
assert_eq "monitor-secret|<unset>" "$(jq -r '"\(.sentry)|\(.internal)"' <<<"$AG_REPRO")" "an unguarded session keeps its environment"
assert_eq "null" "$(run_state '.policy.guard // null')" "no guard is stored"
pass "A7: runs without a guard are unchanged"

# A7: guard 실행에서 Brief의 검사 명령(러너가 bash -c로 돌린다)이 허용 목록 밖이면 정책 승인을 하지 않는다.
# Brief는 외부 입력(에러 본문)을 읽은 노드가 쓰므로, 거기 심은 명령이 러너 권한으로 돌면 안 된다.
# 목록 밖 명령, 허용 패턴 뒤에 셸 제어 문자로 붙인 명령 모두 사람을 기다리고 아무것도 실행하지 않는다.
gb=0
for bad in "touch $DRIVER_TMP/pwned" "./gradlew test; touch $DRIVER_TMP/pwned" "./gradlew test \$(touch $DRIVER_TMP/pwned)" "true && touch $DRIVER_TMP/pwned"; do
  gb=$((gb + 1))
  new_driver_repo "guard_bad_check$gb"
  with_policy pr-only auto
  FAKE_CHECK="$bad" driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
  assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a check outside the guard allow list is not auto-approved: $bad"
  assert_contains "$DRIVER_OUT" "outside the guard allow list" "the wait says why: $bad"
  assert_eq "null" "$(run_state '.approval // null')" "nothing approved the brief: $bad"
  assert_not_file "$DRIVER_TMP/pwned"
done
# 승인 기록이 사람의 것이 아니면(정책 승인이 어떻게든 남았다고 가정) 러너는 목록 밖 검사를 돌리지 않고 사람에게 넘긴다.
GB_STATE="$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"
jq '.approval = {source: "auto-policy", at: "2999-01-01T00:00:00Z", brief_hash: .brief_hash}' "$GB_STATE" >"$GB_STATE.tmp" && mv "$GB_STATE.tmp" "$GB_STATE"
FAKE_CHECK="true && touch $DRIVER_TMP/pwned" driver resume
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "the driver refuses to run a check outside the guard allow list without a person's approval"
assert_contains "$(run_state .message)" "outside the guard allow list" "the stop says why"
assert_not_file "$DRIVER_TMP/pwned"
# 허용 목록 안 검사(true)는 그대로 정책 승인된다 — 아래 A8이 같은 guard로 병합까지 간다.
pass "A7: a guarded run never runs brief checks outside the guard allow list without a person"

# A7(#1031): 자리표시자에 무언가를 덧붙이거나 모양이 다른 변형은 계속 허용 목록 밖이다 — 중립 치환은 정확한 두 형태만 건드린다.
# 목록 밖이면 사람을 기다리고 아무것도 실행하지 않는다.
gj=0
# shellcheck disable=SC2016  # ${HM_TEST_JOBS} 자리표시자를 문자 그대로 Brief에 싣는다
for bad in './gradlew test --max-workers="${HM_TEST_JOBS:-2}"$(touch '"$DRIVER_TMP"'/pwned)' \
  './gradlew test --max-workers="${HM_TEST_JOBS:-2}"$HOME' \
  './gradlew test --max-workers="${HM_TEST_JOBS:-2}"; touch '"$DRIVER_TMP"'/pwned' \
  './gradlew test --max-workers="$HM_TEST_JOBS"; touch '"$DRIVER_TMP"'/pwned' \
  './gradlew test --max-workers="${HM_TEST_JOBS:-$(touch '"$DRIVER_TMP"'/pwned)}"' \
  './gradlew test --max-workers=${HM_TEST_JOBS:-2}' \
  './gradlew test --max-workers="${HM_TEST_JOBS}"' \
  './gradlew test --max-workers="${HM_TEST_JOBS:=2}"'; do
  gj=$((gj + 1))
  new_driver_repo "guard_jobs_bad$gj"
  with_policy pr-only auto
  FAKE_CHECK="$bad" driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
  assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a check that only looks like the HM_TEST_JOBS placeholder is not auto-approved: $bad"
  assert_contains "$DRIVER_OUT" "outside the guard allow list" "the wait says why: $bad"
  assert_eq "null" "$(run_state '.approval // null')" "nothing approved the brief: $bad"
  assert_not_file "$DRIVER_TMP/pwned"
done
pass "A7: HM_TEST_JOBS look-alikes and appended commands stay outside the guard allow list"

# A7(#1031): 자리표시자에 백틱 명령 치환을 붙여도 승인·실행되지 않는다. Brief 경로에서는 check_format_gap(#376)이 승인 전에 거부하고,
# guard 판정 자체(guard_check_gaps, approval·run_checks·interrogate 공용)도 그 명령을 허용 목록 밖으로 본다.
# shellcheck disable=SC2016  # 자리표시자와 백틱을 문자 그대로 싣는다
GJ_BT1='./gradlew test --max-workers="${HM_TEST_JOBS:-2}"`touch '"$DRIVER_TMP"'/pwned`'
# shellcheck disable=SC2016
GJ_BT2='./gradlew test --max-workers="$HM_TEST_JOBS"`touch '"$DRIVER_TMP"'/pwned`'
gj=0
for bad in "$GJ_BT1" "$GJ_BT2"; do
  gj=$((gj + 1))
  new_driver_repo "guard_jobs_backtick$gj"
  with_policy pr-only auto
  FAKE_CHECK="$bad" driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
  [[ "$(run_state .status)" != "done" ]] || fail "a backtick check finished the run: $bad"
  assert_eq "null" "$(run_state '.approval // null')" "nothing approved the backtick brief: $bad"
  assert_not_file "$DRIVER_TMP/pwned"
done
eval "$(sed -n '/^guard_check_gaps() {/,/^}/p' "$ROOT/templates/workflow-driver/workflow-driver.sh")"
# shellcheck disable=SC2034  # 추출한 guard_check_gaps가 읽는다
GUARD_JSON="$(<"$GUARD_FILE")"
# shellcheck disable=SC2016
assert_eq "" "$(guard_check_gaps "$(jq -nc '["./gradlew test --max-workers=\"${HM_TEST_JOBS:-2}\""]')")" "the extracted guard_check_gaps accepts the plain placeholder"
assert_eq "$GJ_BT1"$'\n'"$GJ_BT2" "$(guard_check_gaps "$(jq -nc --arg a "$GJ_BT1" --arg b "$GJ_BT2" '[$a, $b]')")" "guard_check_gaps reports backtick checks as gaps"
unset GUARD_JSON
assert_not_file "$DRIVER_TMP/pwned"
pass "A7: HM_TEST_JOBS placeholders with backticks are never approved or run"

# A7(#1031): TEST_JOBS_RULE이 지시한 "${HM_TEST_JOBS:-N}"·"$HM_TEST_JOBS" 검사는 guard 목록 안 명령이다.
# `$`가 있다는 이유만으로 gap이면 HM_APPROVAL=auto인데도 approval에서 멈춘다. 러너는 검사에 검증된 정수를 export한다.
gj=0
# shellcheck disable=SC2016  # ${HM_TEST_JOBS} 자리표시자를 문자 그대로 Brief에 싣는다
for ok in './gradlew test --max-workers="${HM_TEST_JOBS:-2}"' './gradlew test --max-workers="$HM_TEST_JOBS"'; do
  gj=$((gj + 1))
  new_driver_repo "guard_jobs_ok$gj"
  GJ_ARGS="$DRIVER_TMP/gradlew-args-$gj"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >>"%s"\nexit 0\n' "$GJ_ARGS" >"$DRIVER_REPO/gradlew"
  chmod +x "$DRIVER_REPO/gradlew"
  git -C "$DRIVER_REPO" add gradlew && git -C "$DRIVER_REPO" commit -q -m "gradlew stub"
  with_policy pr-only auto
  FAKE_CHECK="$ok" driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
  assert_eq "auto-policy" "$(run_state '.approval.source // "none"')" "the HM_TEST_JOBS placeholder check is auto-approved: $ok"
  [[ "$(run_state .status)" != waiting_approval ]] || fail "the run stopped at waiting_approval: $ok"
  [[ "$DRIVER_OUT" != *"outside the guard allow list"* ]] || fail "the check was treated as outside the guard allow list: $ok"
  assert_file "$GJ_ARGS"
  GJ_MW="$(grep '^--max-workers=' "$GJ_ARGS" | head -n 1)"
  [[ "${GJ_MW#--max-workers=}" =~ ^[1-9][0-9]*$ ]] || fail "the placeholder expanded to a positive integer (got: $GJ_MW): $ok"
done
pass "A7: HM_TEST_JOBS placeholder checks are not guard gaps and run with an integer"

# A8: guard 실행은 무인 실행이 아니다 — 개인 단계 merge면 merge 노드가 병합한다.
export FAKE_PROTECTION=classic
new_driver_repo merge_ok
with_policy pr-only auto
as_host_repo github.com/acme/app
jq --argjson m "$MP_BASIC" '.merge_policy = $m' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
  && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
merge_config "$MP_BASIC"
cp "$MR_DATA/config" "$DRIVER_TMP/data/config"
DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver start --runtime claude --request "add feature" --guard "$GUARD_FILE"
assert_eq "0:done:false" "$DRIVER_RC:$(run_state .status):$(run_state .policy.unattended)" "a guarded run at delivery level merge finishes"
assert_contains "$(<"$FAKE_LOG")" "gh merge https://github.com/acme/app/pull/7" "the merge node merges the guarded run's PR"
assert_eq "1111111111111111111111111111111111111111" "$(run_state .merge.commit)" "the merge commit is recorded"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "branch must start with fix/" "the publish node is told the fix/ branch prefix"
assert_eq "fix/add-feature" "$(run_state .publish.branch)" "the runner pushes the fix/ branch"
# guard는 curl 같은 명령을 막으므로 /bitbucket 같은 PR 도구가 돌지 않는다. 러너 publish(#309)가 guard의 pr_tool로 PR을 찾고 연다.
# 러너 merge 노드는 draft PR을 병합하지 않는다(not_draft). open-pr.sh는 기본이 draft라 --ready로 연다.
assert_contains "$(<"$FAKE_LOG")" "open-pr --list-open" "the runner looks for an open PR with the guard's PR tool"
assert_contains "$(<"$FAKE_LOG")" "open-pr --ready --base main --title feat: add feature --body-file " "the runner opens a ready (not draft) PR with the guard's PR tool"
grep -q '^open-pr --merge\|^open-pr --decline' "$FAKE_LOG" && fail "the runner never merges or declines with the PR tool"
GP_CALL="$(calls publish | tail -n 1)"
assert_eq "Read,Grep,Glob" "$(after_flag "$GP_CALL" --tools)" "the guarded publish session only reads"
pass "A8: a guarded run is not unattended and merges at delivery level merge"

# A8: autofix 작업 디렉토리(make_work_dir clone)에서 실제 러너를 시작한다. 원본 저장소가 기준이 아닌 브랜치에 있어도
# clone의 origin/HEAD는 autofix 기준 브랜치(develop)를 가리키고, 러너의 병합 기준도 develop이다(merge_policy.base 없음).
new_driver_repo guard_clone
with_policy pr-only auto
jq '.merge_policy = {"verify":["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
  && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" remote set-head origin develop
git -C "$DRIVER_REPO" checkout -q -b feature/elsewhere
GC_SRC="$DRIVER_REPO"
eval "$(sed -n '/^make_work_dir() {/,/^}/p' "$ROOT/scripts/lib.sh")"
make_work_dir "$GC_SRC" origin/develop "$DRIVER_TMP/autofix-guard_clone" || fail "make_work_dir builds the clone"
DRIVER_REPO="$(cd "$DRIVER_TMP/autofix-guard_clone" && pwd -P)"
assert_eq "origin/develop" "$(git -C "$DRIVER_REPO" symbolic-ref --short refs/remotes/origin/HEAD)" "the clone's origin/HEAD points at the autofix base"
git -C "$DRIVER_REPO" rev-parse -q --verify refs/remotes/origin/develop >/dev/null || fail "the clone keeps the base branch ref"
git -C "$GC_SRC" rev-parse -q --verify refs/heads/feature/elsewhere >/dev/null || fail "the source branch is untouched"
as_host_repo github.com/acme/app
merge_config '{"verify":["target_ci"]}'
cp "$MR_DATA/config" "$DRIVER_TMP/data/config"
DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
assert_eq "develop" "$(run_state '.policy.merge.base')" "the runner merges into the autofix base, not the source checkout's branch"
[[ -n "$(run_state '.publish.pr_url // empty')" ]] || fail "the guarded bug-fix run from the autofix clone reaches publish"
pass "A8: a guarded run started in the autofix clone uses the autofix base branch"

# #729 AC1: bug-fix Brief의 impact가 비면 러너가 거부하고 다시 요청한다. 다시 낸 Brief가 채우면 승인을 기다린다.
# feature Brief는 impact 없이 지금처럼 통과하고 brief.md에 새 절이 없다.
run_file() { printf '%s/%s' "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" "$1"; }
new_driver_repo rc_impact_once
FAKE_BUG_BRIEF='{"impact":"  "}' FAKE_BUG_BRIEF_ONCE=1 driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a rewritten brief with impact waits for approval"
assert_eq "2" "$(grep -c '^brief ' "$FAKE_LOG")" "the rejected brief was asked for again"
assert_contains "$(<"$FAKE_LOG.revise")" "impact is empty" "the request again says why"
new_driver_repo rc_feature
driver start --runtime claude --request "add feature"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a feature brief needs no impact"
assert_eq "1" "$(grep -c '^brief ' "$FAKE_LOG")" "the feature brief was asked for once"
case "$(<"$(run_file brief.md)")" in *"## 영향"*) fail "a feature brief has no impact section" ;; esac
jq -e '.properties.impact' "$(run_file brief-schema.json)" >/dev/null && fail "the feature brief schema has no impact"
pass "#729 AC1: a bug-fix brief without impact is rejected and asked for again; a feature brief is unchanged"

# #729 AC2: 출처 없는 방어 수정·근거 없는 '저장소 밖'·저장소 안 출처의 none·빈 followup은 한도까지 다시 요청한 뒤 끝난다.
rc_n=0
for bad in '{"impact":""}' '{"defensive_fix":true,"data_origin":" "}' '{"defensive_fix":true,"data_origin":"저장소 밖:  ","origin_action":"none"}' \
  '{"defensive_fix":true,"data_origin":"src/orders.ts:12 — 생성 경로가 할인 0을 빼먹는다","origin_action":"none"}' \
  '{"defensive_fix":true,"data_origin":"src/orders.ts:12 — x","origin_action":"followup","followups":[]}'; do
  rc_n=$((rc_n + 1))
  new_driver_repo "rc_bad$rc_n"
  FAKE_BUG_BRIEF="$bad" driver start --workflow bug-fix --runtime claude --request "total ignores tax"
  assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "a brief that stays invalid is not approved: $bad"
  assert_eq "3" "$(grep -c '^brief ' "$FAKE_LOG")" "the brief was asked for again up to the limit: $bad"
  assert_contains "$(run_state .message)" "brief was rejected" "the stop says why: $bad"
  assert_eq "null" "$(run_state '.approval // null')" "nothing approved the brief: $bad"
done
new_driver_repo rc_valid
FAKE_BUG_BRIEF='{"defensive_fix":true,"data_origin":"src/orders.ts:12 — 생성 경로가 채널을 채우지 않는다","origin_action":"followup","followups":[{"title":"생성 경로에서 채널 채우기","location":"src/orders.ts:12","reason":"다른 팀 승인이 필요하다"}]}' \
  driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "a valid defensive brief waits for approval"
RC_MD="$(<"$(run_file brief.md)")"
assert_contains "$RC_MD" "## 데이터 출처" "brief.md has the data origin section"
assert_contains "$RC_MD" "src/orders.ts:12 — 생성 경로가 채널을 채우지 않는다" "the data origin is shown"
assert_contains "$RC_MD" "## 영향" "brief.md has the impact section"
assert_contains "$RC_MD" "하루 22건" "the impact is shown"
assert_contains "$RC_MD" "## 후속 조치" "brief.md has the followups section"
assert_contains "$RC_MD" "- 생성 경로에서 채널 채우기 — src/orders.ts:12: 다른 팀 승인이 필요하다" "each followup is listed"
new_driver_repo rc_outside
FAKE_BUG_BRIEF='{"defensive_fix":true,"data_origin":"저장소 밖: rg channel_id 결과 생성 코드 없음","origin_action":"none"}' \
  driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10:waiting_approval" "$DRIVER_RC:$(run_state .status)" "an outside origin with evidence needs no origin action"
pass "#729 AC2: invalid root-cause briefs are rejected; a valid one renders data origin, impact, and followups"

# #729 AC3: bug-fix review는 출처 처리 없는 방어 수정을 blocking으로 본다.
new_driver_repo rc_review
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the bug-fix run finishes"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "A defensive fix alone" "the review prompt names the defensive-fix rule"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "origin_action fix_origin and the diff does not change the origin" "the review prompt blocks a fix_origin brief without an origin change"
pass "#729 AC3: the bug-fix review blocks a defensive fix without origin handling"

# 저장소 .claude/settings.json의 permissions.allow: 러너가 띄운 claude -p는 신뢰되지 않은 worktree라 저장소 허용 규칙을 버린다.
# 러너가 start 때 HEAD의 목록을 읽어 --allowedTools 뒤에 이어 붙인다(guard 실행은 폭 넓은 Bash·Bash(*)·Bash(:*)를 뺀다).
allowed_vals() { jq -c '.args as $a | ($a | index("--allowedTools")) as $i | if $i == null then [] else ($a[$i + 1:]) as $r | ($r | map(startswith("--")) | index(true) // ($r | length)) as $n | $r[:$n] end' <<<"$1"; }
commit_repo_settings() { # allow-json-array 또는 원문 → .claude/settings.json을 HEAD에 커밋
  mkdir -p "$DRIVER_REPO/.claude"
  if [[ "$1" == raw:* ]]; then printf '%s\n' "${1#raw:}" >"$DRIVER_REPO/.claude/settings.json"
  else jq -n --argjson a "$1" '{permissions: {allow: $a}}' >"$DRIVER_REPO/.claude/settings.json"; fi
  git -C "$DRIVER_REPO" add .claude/settings.json && git -C "$DRIVER_REPO" commit -q -m "repo settings"
}
RA_ALLOW='["Bash(bash tests/run.sh:*)","Bash","Bash(*)"]'

# 저장소 허용 규칙(guard): 목록의 명령은 reproduce 세션 --allowedTools에 들어가고, 가드를 무력화하는 Bash·Bash(*)는 빠진다. 거부 목록은 그대로다.
new_driver_repo repo_allow_guard
commit_repo_settings "$RA_ALLOW"
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax" --guard "$GUARD_FILE"
assert_eq "10" "$DRIVER_RC" "the guarded run with repo settings waits for approval"
RA_G="$(calls reproduce | head -n 1)"
guarded "$RA_G" "reproduce with repo allow (guard)"
assert_eq "true" "$(jq -r --argjson v "$(allowed_vals "$RA_G")" -n '$v | index("Bash(bash tests/run.sh:*)") != null')" "the guarded reproduce session allows the repository's Bash(bash tests/run.sh:*)"
assert_eq "false" "$(jq -r --argjson v "$(allowed_vals "$RA_G")" -n '$v | index("Bash(*)") != null')" "the guarded run drops the wildcard Bash(*) from the repository allow list"
assert_eq "false" "$(jq -r --argjson v "$(allowed_vals "$RA_G")" -n '$v | index("Bash") != null')" "the guarded run drops the bare Bash from the repository allow list"
has_arg "$RA_G" "Bash(git push*)" || fail "the guarded reproduce session still refuses push"
pass "repo allow (guard): repository permissions are added to the allowed tools without defeating the guard"

# 저장소 허용 규칙(비 guard): Bash는 그대로 두고 저장소 규칙을 덧붙인다.
new_driver_repo repo_allow_plain
commit_repo_settings "$RA_ALLOW"
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "the unguarded run with repo settings waits for approval"
RA_P="$(calls reproduce | head -n 1)"
assert_eq "true" "$(jq -r --argjson v "$(allowed_vals "$RA_P")" -n '$v | (index("Bash") != null) and (index("Bash(bash tests/run.sh:*)") != null)')" "the unguarded reproduce session allows Bash and the repository's Bash(bash tests/run.sh:*)"
pass "repo allow (plain): repository permissions are added next to Bash"

# 저장소 허용 규칙은 start 때 HEAD에서 읽어 state에 둔다 — resume 뒤 worktree의 커밋 안 된 편집은 반영하지 않는다.
new_driver_repo repo_allow_resume
commit_repo_settings '["Bash(bash tests/run.sh:*)"]'
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "the run waits for approval before the worktree edit"
jq '.permissions.allow += ["Bash(curl:*)"]' "$DRIVER_REPO/.claude/settings.json" >"$DRIVER_REPO/.claude/settings.tmp" && mv "$DRIVER_REPO/.claude/settings.tmp" "$DRIVER_REPO/.claude/settings.json"
# 승인 대기 중 저장소가 바뀌면 러너는 승인하지 않는다 — resume --accept-changes로 편집을 받아들인 뒤 터미널 approve한다(reproduce는 승인 전 Bash 노드라 터미널 승인만 받는다).
driver resume --accept-changes
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run finishes after approval"
RA_F="$(calls fix | head -n 1)"
assert_eq "true" "$(jq -r --argjson v "$(allowed_vals "$RA_F")" -n '$v | index("Bash(bash tests/run.sh:*)") != null')" "the fix node keeps the committed repository rule"
assert_eq "false" "$(jq -r --argjson v "$(allowed_vals "$RA_F")" -n '$v | index("Bash(curl:*)") != null')" "the fix node ignores an uncommitted worktree edit made after start"
pass "repo allow (resume): the allow list comes from the start commit, not the worktree"

# 설정 파일이 없거나 JSON이 깨졌어도 start는 이어진다(저장소 허용 규칙은 빈 목록).
new_driver_repo repo_allow_missing
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "a repository without .claude/settings.json starts"
[[ -n "$(calls reproduce | head -n 1)" ]] || fail "reproduce ran without a settings file"
new_driver_repo repo_allow_broken
commit_repo_settings 'raw:{ "permissions": { "allow": [ '
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "a repository with broken .claude/settings.json starts"
[[ -n "$(calls reproduce | head -n 1)" ]] || fail "reproduce ran with a broken settings file"
pass "repo allow (fallback): a missing or broken settings file does not stop start"

# #1206 AC2 문구: 수정 절차(fix-bug SKILL.md와 render 사본)와 러너의 bug-fix Brief 프롬프트에 중복 보고 규칙이 있다.
DUP_RULE="진행 중 PR과 근본 원인이 같으면 새 PR을 열지 않고 duplicate로 보고"
for dup_f in templates/fix-bug/SKILL.md .claude/commands/fix-bug.md .agents/skills/fix-bug/SKILL.md templates/workflow-driver/workflow-driver.sh; do
  assert_contains "$(<"$ROOT/$dup_f")" "$DUP_RULE" "$dup_f carries the duplicate rule"
done
# shellcheck disable=SC2016  # sed 범위식이다 — $는 문자 그대로 넘긴다
DUP_PROMPT_RANGE='/^brief_prompt() {/,/^  elif \[\[ "\$WORKFLOW" == general \]\]; then/p'
assert_contains "$(sed -n "$DUP_PROMPT_RANGE" "$ROOT/templates/workflow-driver/workflow-driver.sh")" "\$DUPLICATE_RULE" \
  "the bug-fix brief prompt includes the duplicate rule"
grep -q '"from": "brief", "to": "user_decision", "when": "duplicate_of_in_progress_fix"' "$ROOT/templates/fix-bug/references/bug-fix-graph.json" \
  || fail "the bug-fix graph declares brief -> user_decision on duplicate_of_in_progress_fix"
pass "#1206 AC2: the fix-bug procedure and the bug-fix brief tell the agent to report a same-root-cause duplicate"

# #1206 AC2: --monitor-error 런에서 Brief가 duplicate_of를 내면 러너는 state .duplicate_of를 남기고 승인·수정 없이 user_decision(exit 20)으로 멈춘다.
# --monitor-error가 없는 런은 같은 Brief에서도 멈추지 않는다(필드를 무시하고 승인 대기로 간다).
printf '%s\n' '{"signature":"sentry:202","title":"KeyError 202","in_progress":[{"signature":"sentry:101","title":"TypeError 101","pr":"https://github.com/acme/app/pull/77","summary":"x"}]}' \
  >"$DRIVER_TMP/dup-error.json"
export FAKE_BRIEF_EXTRA='{"duplicate_of":{"signature":"sentry:101","pr":"https://github.com/acme/app/pull/77"}}'
new_driver_repo dup_monitor
: >"$FAKE_CLAUDE_ARGS_LOG"
driver start --workflow bug-fix --runtime claude --request "fix the crash" --monitor-error "$DRIVER_TMP/dup-error.json"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a duplicate brief stops the monitor run for a decision"
assert_eq "sentry:101|https://github.com/acme/app/pull/77" "$(run_state '"\(.duplicate_of.signature)|\(.duplicate_of.pr)"')" "the state keeps the duplicate target"
assert_eq "brief:duplicate_of_in_progress_fix:user_decision" "$(run_state '.history[-1] | "\(.from):\(.outcome):\(.to)"')" "the run stops on the brief -> user_decision edge"
[[ -z "$(calls regression)$(calls fix)$(calls approval)" ]] || fail "no regression, fix or approval session runs after a duplicate brief"
new_driver_repo dup_plain
driver start --workflow bug-fix --runtime claude --request "total ignores tax"
assert_eq "10:null" "$DRIVER_RC:$(run_state '.duplicate_of // null')" "a run without --monitor-error ignores duplicate_of and waits for approval"
unset FAKE_BRIEF_EXTRA
pass "#1206 AC2: a monitor run stops on a duplicate brief before approval and any change"

finish_tests
