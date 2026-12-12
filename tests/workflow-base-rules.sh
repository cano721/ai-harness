#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 런 기준의 출처와 규칙(#1022): fork가 fork_scan보다 먼저 작업 브랜치 reflog의 "Created from <브랜치>"를 보고,
# merge_policy.base_rules([{from:<glob>, base:<브랜치>|"same"}], 첫 일치)가 있으면 출처에 맞는 규칙의 대상을 런 기준으로 쓴다.
# fork_scan 경로(해시에서 딴 작업 브랜치)는 tests/workflow-publish-base.sh가 본다.
# 외부 호출은 없다: 원격은 bare 저장소, PR은 가짜 gh(tests/fixtures/driver).
# 실행: bash tests/run.sh workflow-base-rules
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

publish_edge() { run_state '.history[] | select(.from == "publish") | "\(.outcome):\(.to)"'; }
# 원격 HEAD=master, main=master, develop=release/1.2=master+커밋 하나. merge_policy.base=develop, 규칙은 둘째 인자(없으면 base_rules 키 없음).
# 기준 저장소는 develop 커밋에 서 있다. 작업 브랜치는 블록마다 따로 딴다.
rules_repo() { # scenario [base_rules JSON]
  new_driver_repo "$1"
  with_policy pr-only auto
  jq --argjson r "${2:-null}" '.merge_policy = ({base: "develop"} + (if $r == null then {} else {base_rules: $r} end))' \
    "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "repository facts"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/master HEAD:refs/heads/main
  git -C "$DRIVER_REPO" commit -q --allow-empty -m "unreleased develop work"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop HEAD:refs/heads/release/1.2
  git --git-dir "$DRIVER_TMP/remote-$1.git" symbolic-ref HEAD refs/heads/master
  git -C "$DRIVER_REPO" fetch -q origin
  git -C "$DRIVER_REPO" remote set-head origin master >/dev/null
}
# 로컬 release/1.2에서 worktree add -b로 작업 브랜치를 따고 DRIVER_REPO를 그 worktree로 옮긴다.
worktree_from_release() { # scenario
  git -C "$DRIVER_REPO" branch -q release/1.2 origin/release/1.2
  git -C "$DRIVER_REPO" worktree add -q -b feat/x "$DRIVER_TMP/wt-$1" release/1.2
  DRIVER_REPO="$(cd "$DRIVER_TMP/wt-$1" && pwd -P)"
}

# R1a: develop과 같은 커밋인 release/1.2에서 갓 딴 브랜치 + release/* → same 규칙 → 런 기준은 release/1.2(rule), 출처는 reflog.
rules_repo br_rule_same '[{"from":"release/*","base":"same"}]'
worktree_from_release br_rule_same
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the rule run is done ($DRIVER_OUT)"
assert_eq "release/1.2:rule" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the rule names the run base"
assert_eq '{"branch":"release/1.2","via":"reflog"}' "$(run_state '.policy.base.fork_source | tojson')" "the source comes from the reflog"
assert_eq "release/*:release/1.2" "$(run_state '"\(.policy.base.rule.from):\(.policy.base.rule.base)"')" "the matched rule is stored"
assert_eq "null" "$(run_state '.policy.base.fork_tie')" "the reflog source is not a tie"
assert_eq "1" "$(grep -c '^gh pr create --base release/1.2 ' "$FAKE_LOG")" "the PR goes to release/1.2"
pass "R1a: a branch cut from release/1.2 follows the release/* → same rule"

# R1b: 규칙이 없어도 fork가 reflog로 release/1.2를 잡는다(동점 아님). .policy.base 모양은 예전과 같다.
rules_repo br_reflog_fork
worktree_from_release br_reflog_fork
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the reflog fork run is done ($DRIVER_OUT)"
assert_eq '{"branch":"release/1.2","source":"fork"}' "$(run_state '.policy.base | tojson')" "the fork comes from the reflog without base_rules"
assert_eq "1" "$(grep -c '^gh pr create --base release/1.2 ' "$FAKE_LOG")" "the PR goes to release/1.2"
# R1c: origin/release/1.2에서 checkout -b로 따도(origin/ 접두를 벗김) 같다.
rules_repo br_reflog_origin
git -C "$DRIVER_REPO" checkout -q -b feat/y origin/release/1.2
driver start --runtime codex --request "add feature"
assert_eq '{"branch":"release/1.2","source":"fork"}' "$(run_state '.policy.base | tojson')" "origin/release/1.2 is read as release/1.2 ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base release/1.2 ' "$FAKE_LOG")" "the PR from origin/release/1.2 goes to release/1.2"
pass "R1b/c: without base_rules the reflog breaks the develop/release tie"

# R2: reflog가 HEAD·해시·origin에 없는 브랜치를 가리키면 fork_scan으로 넘어간다 — 동점이 남고 따라잡기를 건너뛴다.
for case in head hash local; do
  rules_repo "br_scan_$case"
  case "$case" in
    head) git -C "$DRIVER_REPO" checkout -q -b feat/z ;;
    hash) git -C "$DRIVER_REPO" checkout -q -b feat/z "$(git -C "$DRIVER_REPO" rev-parse HEAD)" ;;
    local) git -C "$DRIVER_REPO" branch -q local-only && git -C "$DRIVER_REPO" checkout -q -b feat/z local-only ;;
  esac
  driver start --runtime codex --request "add feature"
  assert_eq 'develop:merge_policy:["develop","release/1.2"]' "$(run_state '"\(.policy.base.branch):\(.policy.base.source):\(.policy.base.fork_tie | tojson)"')" "$case: the scan tie is kept ($DRIVER_OUT)"
  assert_contains "$DRIVER_OUT" "not fast-forwarding to origin/develop" "$case: the catch-up is skipped"
done
pass "R2: Created from HEAD, a hash, or a branch missing on origin falls back to fork_scan"

# R3: base_rules가 있고 출처(push된 feat/a 위에 쌓음)가 규칙에 없으면 merge_policy.base로 간다. 출처는 남는다.
rules_repo br_rule_nomatch '[{"from":"release/*","base":"same"}]'
git -C "$DRIVER_REPO" checkout -q -b feat/a
git -C "$DRIVER_REPO" commit -q --allow-empty -m "a1"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/feat/a
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -b feat/b feat/a
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the unmatched run is done ($DRIVER_OUT)"
assert_eq "develop:merge_policy" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "an unmatched source goes to merge_policy.base"
assert_eq '{"branch":"feat/a","via":"reflog"}' "$(run_state '.policy.base.fork_source | tojson')" "the unmatched source is still recorded"
assert_eq "null" "$(run_state '.policy.base.rule')" "no rule is recorded"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "the PR goes to develop"
pass "R3: a source no rule matches goes to merge_policy.base"

# R4: 형태 검사를 못 통과한 규칙(-로 시작, .., from이 문자열 아님)은 쓰지 않고 notice를 남긴다. 다음 규칙으로 정한다.
rules_repo br_rule_bad '[{"from":"release/*","base":"-bad"},{"from":"release/*","base":"a..b"},{"from":5,"base":"develop"},{"from":"release/*","base":"same"}]'
worktree_from_release br_rule_bad
driver start --runtime codex --request "add feature"
assert_eq "release/1.2:rule" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the first valid rule decides ($DRIVER_OUT)"
for w in 'notice: merge_policy.base_rules[0] {"from":"release/*","base":"-bad"} is skipped' \
  'notice: merge_policy.base_rules[1] {"from":"release/*","base":"a..b"} is skipped' 'notice: merge_policy.base_rules[2] {"from":5,"base":"develop"} is skipped'; do
  assert_contains "$DRIVER_OUT" "$w" "the start output says: $w"
done
assert_eq "3" "$(run_state '[.policy.notices[] | select(startswith("merge_policy.base_rules["))] | length')" "the notices are stored"
pass "R4: a rule with an invalid base or from is skipped with a notice"

# R5: hotfix/* → main. hotfix/9(main과 같은 커밋)에서 딴 브랜치의 런 기준은 main(rule)이고 PR은 main으로 간다.
rules_repo br_rule_hotfix '[{"from":"hotfix/*","base":"main"}]'
git -C "$DRIVER_REPO" push -q origin origin/main:refs/heads/hotfix/9
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -b fix/login origin/hotfix/9
git -C "$DRIVER_REPO" commit -q --allow-empty -m "fix"
driver start --runtime codex --request "fix login"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the hotfix rule run is done ($DRIVER_OUT)"
assert_eq "main:rule:hotfix/*" "$(run_state '"\(.policy.base.branch):\(.policy.base.source):\(.policy.base.rule.from)"')" "hotfix/* → main decides the run base"
assert_eq "1" "$(grep -c '^gh pr create --base main ' "$FAKE_LOG")" "the PR goes to main"
# 운영 브랜치 가드는 그대로다: hotfix/8이 main보다 앞서면 그 미출시 커밋이 main으로 섞이므로 push 전에 멈춘다.
rules_repo br_rule_hotfix_guard '[{"from":"hotfix/*","base":"main"}]'
git -C "$DRIVER_REPO" checkout -q -b fix/guard origin/main
git -C "$DRIVER_REPO" commit -q --allow-empty -m "hotfix prep"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/8
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -b fix/on-8 origin/hotfix/8
git -C "$DRIVER_REPO" commit -q --allow-empty -m "fix"
driver start --runtime codex --request "fix login"
assert_eq "main:rule" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the rule still names main ($DRIVER_OUT)"
assert_eq "20:publish_failed:user_decision" "$DRIVER_RC:$(publish_edge)" "the production base guard stops publish"
assert_contains "$(run_state '.findings | join(";")')" "forked from hotfix/8" "the guard names the source"
assert_eq "0" "$(grep -c '^gh pr create' "$FAKE_LOG" || true)" "no PR is opened"
pass "R5: hotfix/* → main sets the run base and keeps the production base guard"

# R6: reflog 출처가 fork_scan 최소보다 멀면(origin/master에서 딴 뒤 checkout -B로 hotfix 위로 옮김) 쓰지 않고 scan 결과를 쓴다.
rules_repo br_reflog_stale
git -C "$DRIVER_REPO" commit -q --allow-empty -m "hotfix prep"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/7
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -b feat/moved origin/master
git -C "$DRIVER_REPO" checkout -q -B feat/moved origin/hotfix/7
driver start --runtime codex --request "fix"
assert_eq '{"branch":"hotfix/7","source":"fork"}' "$(run_state '.policy.base | tojson')" "a stale reflog source does not decide ($DRIVER_OUT)"
pass "R6: a reflog source farther than the fork_scan minimum is dropped"

finish_tests
