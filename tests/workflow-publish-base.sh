#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 런 기준 브랜치(#957): publish가 PR 대상을 origin/HEAD가 아니라 작업 브랜치를 딴 기준(또는 start --base)으로 정하고,
# 호스트가 답한 PR의 실제 대상(destination)을 state·완료 보고에 싣는다. 대상이 다르거나 운영 브랜치(main·master)로 미출시 커밋이 섞이면 사람에게 넘긴다.
# 외부 호출은 없다: 원격은 bare 저장소, PR은 가짜 gh·curl(tests/fixtures/driver).
# 실행: bash tests/run.sh workflow-publish-base
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

remote_ref() { git --git-dir "$DRIVER_TMP/remote-$FAKE_SCENARIO.git" rev-parse -q --verify "refs/heads/$1" 2>/dev/null || true; }
publish_edge() { run_state '.history[] | select(.from == "publish") | "\(.outcome):\(.to)"'; }
# 원격 HEAD=master, 원격 develop = master + 커밋 하나(ahead=1이면). 로컬 origin/HEAD → origin/master. 작업 브랜치 work는 origin/<from>의 커밋에서 딴다.
# 해시에서 따서 reflog 출처(#1022)가 없게 한다 — 이 영역은 fork_scan 경로를 본다. reflog 경로는 tests/workflow-base-rules.sh가 본다.
base_repo() { # scenario from [ahead]
  local remote
  new_driver_repo "$1"
  with_policy pr-only auto
  remote="$DRIVER_TMP/remote-$1.git"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/master
  if [[ "${3:-1}" == 1 ]]; then
    git -C "$DRIVER_REPO" commit -q --allow-empty -m "unreleased develop work"
  fi
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
  git --git-dir "$remote" symbolic-ref HEAD refs/heads/master
  git -C "$DRIVER_REPO" fetch -q origin
  git -C "$DRIVER_REPO" remote set-head origin master >/dev/null
  git -C "$DRIVER_REPO" checkout -q -b work "$(git -C "$DRIVER_REPO" rev-parse "origin/$2")"
}

# AC1: merge_policy.base 없음, origin/HEAD=master, develop에서 딴 작업 브랜치 → PR은 develop으로, state·보고에 실제 대상이 실린다.
base_repo pub_base_fork develop
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run is done ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "the PR is opened against develop, not origin/HEAD"
assert_eq '{"branch":"develop","source":"fork"}' "$(run_state '.policy.base | tojson')" "the run base is the branch the work forked from"
assert_eq "develop:develop" "$(run_state '"\(.publish.base):\(.publish.destination)"')" "the host's destination is stored"
assert_contains "$DRIVER_OUT" "PR: https://github.com/acme/app/pull/7 → develop" "the report names the destination"
assert_contains "$(<"$FAKE_LOG")" "gh pr view https://github.com/acme/app/pull/7 --json baseRefName" "the created PR is read back"
pass "AC1: a branch cut from develop opens its PR into develop although origin/HEAD is master"

# AC1b: develop과 master가 같은 커밋이면(동점) fork로 정하지 않고 다음 순위(폴백: origin/develop)로 넘기며 동점 후보를 남긴다.
base_repo pub_base_tie develop 0
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the tie run is done ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "a tie falls back to origin/develop"
assert_eq 'develop:fallback:["develop","master"]' "$(run_state '"\(.policy.base.branch):\(.policy.base.source):\(.policy.base.fork_tie | tojson)"')" "a tie is not recorded as fork"
pass "AC1b: a tie between develop and master does not decide the base by fork"

# F1: push된 hotfix/<x> 작업 브랜치(develop에서 땀)는 자기 원격 사본을 기준으로 잡지 않는다 — 시작이 막히지 않고 PR은 develop으로.
base_repo pub_base_self develop
git -C "$DRIVER_REPO" checkout -q -b hotfix/login-bug
git -C "$DRIVER_REPO" commit -q --allow-empty -m "wip"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/login-bug
git -C "$DRIVER_REPO" fetch -q origin
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a pushed hotfix/* work branch starts and finishes ($DRIVER_OUT)"
assert_eq '{"branch":"develop","source":"fork"}' "$(run_state '.policy.base | tojson')" "the work branch's own remote copy is not a fork candidate"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "the PR goes to develop"
# push 뒤 로컬 커밋을 더 쌓아 자기 사본이 뒤처져도 자기를 기준으로 잡지 않는다.
base_repo pub_base_self_ahead develop
git -C "$DRIVER_REPO" checkout -q -b hotfix/x
git -C "$DRIVER_REPO" commit -q --allow-empty -m "p1"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/x
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" commit -q --allow-empty -m "p2"
driver start --runtime codex --request "add feature"
assert_eq "0:develop:fork" "$DRIVER_RC:$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "a pushed and then advanced hotfix/* branch is not its own base ($DRIVER_OUT)"
# review 전달 자격도 자기 사본을 기준으로 보지 않는다.
base_repo pub_base_self_review develop
git -C "$DRIVER_REPO" checkout -q -b hotfix/login-bug
git -C "$DRIVER_REPO" commit -q --allow-empty -m "wip"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/login-bug
git -C "$DRIVER_REPO" fetch -q origin
HM_DELIVERY_LEVEL=merge driver start --workflow review --runtime codex --request "review my work branch"
assert_eq "true" "$(run_state '.review_delivery.eligible')" "review delivery stays eligible ($(run_state '.review_delivery | tojson'))"
assert_eq "develop" "$(run_state '.policy.base.branch')" "the review run base is develop"
pass "F1: a pushed hotfix/* work branch does not pick itself as the base"

# F2: master에서 갓 딴(커밋 없는) 브랜치는 master·develop과 동점이다 — develop의 미출시 커밋으로 fast-forward하지 않는다.
base_repo pub_base_fresh master
driver start --runtime codex --request "hotfix login"
assert_eq "0" "$(git -C "$DRIVER_REPO" log --format=%s | grep -c 'unreleased develop work' || true)" "the work branch does not take unreleased develop commits ($DRIVER_OUT)"
[[ "$DRIVER_OUT" != *fast-forwarded* ]] || fail "no catch-up on an ambiguous fork ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "not fast-forwarding to origin/develop" "the skipped catch-up is logged"
assert_eq 'fallback:["develop","master"]' "$(run_state '"\(.policy.base.source):\(.policy.base.fork_tie | tojson)"')" "the ambiguous fork is recorded, not used"
pass "F2: a commit-less branch cut from master is not fast-forwarded onto develop"

# F3: 우선순위는 --base → fork → merge_policy.base. merge_policy.base=develop이어도 hotfix/1.2.3에서 딴 작업은 hotfix/1.2.3으로.
base_repo pub_base_order master
jq '.merge_policy = {"base":"develop"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/1.2.3
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -B work origin/hotfix/1.2.3
git -C "$DRIVER_REPO" commit -q --allow-empty -m "fix"
driver start --runtime codex --request "fix"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the hotfix run is done ($DRIVER_OUT)"
assert_eq '{"branch":"hotfix/1.2.3","source":"fork"}' "$(run_state '.policy.base | tojson')" "fork outranks merge_policy.base"
assert_eq "1" "$(grep -c '^gh pr create --base hotfix/1.2.3 ' "$FAKE_LOG")" "the PR goes to the hotfix branch"
# fork를 정할 수 없으면(동점) merge_policy.base를 쓴다.
base_repo pub_base_order_tie develop 0
jq '.merge_policy = {"base":"master"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop HEAD:refs/heads/master
git -C "$DRIVER_REPO" fetch -q origin
driver start --runtime codex --request "add feature"
assert_eq "master:merge_policy" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "an ambiguous fork falls through to merge_policy.base ($DRIVER_OUT)"
pass "F3: the base follows --base → fork → merge_policy.base → fallback"

# F4: guard pr_tool(scripts/open-pr.sh)은 --list-open에 base를 주지 않는다 — 러너가 --status로 대상을 읽어 확인한다.
PB_GUARD="$DRIVER_TMP/pub-base-guard.json"
jq -n --arg tool "$ROOT/tests/fixtures/driver/open-pr.sh" '{allow: ["Read", "Grep", "Glob", "Edit", "Write", "Bash(true)", "Bash(git status*)"],
  disallow: ["Read(~/.ssh/**)"], unset_env: ["DD_API_KEY"], settings: {env: {DD_API_KEY: ""}}, branch_prefix: "fix/", pr_tool: $tool}' >"$PB_GUARD"
base_repo pub_base_tool develop
git -C "$DRIVER_REPO" branch -q -m fix/pub-base
driver start --runtime claude --request "add feature" --guard "$PB_GUARD"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the pr_tool run is done ($DRIVER_OUT)"
assert_contains "$(<"$FAKE_LOG")" "open-pr --status https://github.com/acme/app/pull/7" "the created PR is read back with --status"
assert_eq "develop:develop" "$(run_state '"\(.publish.base):\(.publish.destination)"')" "the pr_tool destination is stored"
base_repo pub_base_tool_bad develop
git -C "$DRIVER_REPO" branch -q -m fix/pub-base
FAKE_PR_TOOL_BASE=master driver start --runtime claude --request "add feature" --guard "$PB_GUARD"
assert_eq "20:publish_failed:user_decision" "$DRIVER_RC:$(publish_edge)" "a pr_tool PR into another base stops ($DRIVER_OUT)"
assert_eq "master:develop" "$(run_state '"\(.publish.destination):\(.publish.base)"')" "the pr_tool destination and base are stored"
pass "F4: with the real pr_tool shape the destination is read with --status"

# AC2: start --base hotfix/1.2.3 → 그 브랜치로 PR을 연다.
base_repo pub_base_flag master
git -C "$DRIVER_REPO" commit -q --allow-empty -m "hotfix prep"
git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/1.2.3
git -C "$DRIVER_REPO" fetch -q origin
git -C "$DRIVER_REPO" checkout -q -B work origin/hotfix/1.2.3
driver start --runtime codex --request "add feature" --base hotfix/1.2.3
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the --base run is done ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base hotfix/1.2.3 ' "$FAKE_LOG")" "the PR goes to the --base branch"
assert_eq "hotfix/1.2.3:flag:hotfix/1.2.3" "$(run_state '"\(.policy.base.branch):\(.policy.base.source):\(.publish.destination)"')" "the flag is recorded and verified"
pass "AC2: start --base names the PR target"

# AC2b: 잘못된 --base는 런을 만들지 않고 2로 끝난다. 다른 하위 명령의 --base도 2다.
base_repo pub_base_bad develop
for bad in -x a..b nosuch; do
  driver start --runtime codex --request "add feature" --base "$bad"
  assert_eq "2" "$DRIVER_RC" "--base $bad is refused ($DRIVER_OUT)"
done
assert_contains "$DRIVER_OUT" "git fetch origin" "a missing origin ref tells how to fetch it"
driver start --runtime codex --workflow release --base develop
assert_eq "2" "$DRIVER_RC" "--base with the release workflow is refused"
assert_contains "$DRIVER_OUT" "release_policy.base" "the release refusal names release_policy.base"
driver status --base develop
assert_eq "2" "$DRIVER_RC" "--base on status is refused"
# 런 기준(fork 감지로 develop) 위에서는 시작하지 않는다 — origin/HEAD(master)가 아니어도 막는다.
git -C "$DRIVER_REPO" checkout -q -B develop origin/develop
driver start --runtime codex --request "add feature"
assert_eq "2" "$DRIVER_RC" "a run on the run base branch is refused"
assert_contains "$DRIVER_OUT" "not the base branch develop" "the refusal names the run base"
assert_eq "" "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json 2>/dev/null)" "no run was created"
pass "AC2b: invalid --base values and other commands are refused before a run exists"

# AC3: 이미 열린 PR의 대상이 런 기준과 다르면 publish_failed → user_decision, 두 값이 state·문제에 남는다.
base_repo pub_base_open develop
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/99 FAKE_GH_PR_BASE=master driver start --runtime codex --request "add feature"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a reused PR into another base stops ($DRIVER_OUT)"
assert_eq "publish_failed:user_decision" "$(publish_edge)" "publish fails to user_decision"
assert_eq "master:develop" "$(run_state '"\(.publish.destination):\(.publish.base)"')" "destination and base are both stored"
assert_contains "$(run_state '.findings | join(";")')" "targets master, but the base branch of this run is develop" "the problem names both branches"
assert_contains "$(run_state '.publish.problems | join(";")')" "pull/99" "the problem names the PR"
pass "AC3: a reused PR into another base goes to a person"

# AC3b: 새로 만든 PR을 다시 읽었는데 대상이 다르면 같은 결과다.
base_repo pub_base_created develop
FAKE_GH_PR_BASE=main driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed:user_decision" "$DRIVER_RC:$(publish_edge)" "a created PR into another base stops"
assert_eq "main:develop" "$(run_state '"\(.publish.destination):\(.publish.base)"')" "the read-back destination is stored"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "the PR was created against develop"
pass "AC3b: a created PR read back with another base goes to a person"

# AC3c: Bitbucket origin이면 응답의 destination.branch.name이 .publish.destination이 된다.
base_repo dl_bb_base develop
as_host_repo bitbucket.org/acme/app
ATLASSIAN_USER='me@example.com' BITBUCKET_API_TOKEN='token' driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the Bitbucket run is done ($DRIVER_OUT)"
assert_eq "develop:develop" "$(jq -r .destination.branch.name "$FAKE_LOG.pr-body"):$(run_state .publish.destination)" "the Bitbucket destination is stored"
pass "AC3c: a Bitbucket PR's destination comes from the API response"

# AC4: 기준이 운영 브랜치(start --base master)인데 develop(master보다 앞섬)에서 딴 작업 브랜치 → 세션·push·PR 없이 publish_failed.
# merge_policy.base=master만으로는 develop fork가 앞서므로(F3) PR이 develop으로 간다.
base_repo pub_base_prod develop
jq '.merge_policy = {"base":"master"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
driver start --runtime codex --request "add feature"
assert_eq "develop:fork" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "a develop fork outranks merge_policy.base=master ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "the PR goes to develop, not master"
base_repo pub_base_prod_flag develop
driver start --runtime codex --request "add feature" --base master
assert_eq "20:publish_failed:user_decision" "$DRIVER_RC:$(publish_edge)" "the production base guard stops publish ($DRIVER_OUT)"
assert_eq "master:flag" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the run base is the flag"
assert_eq "0" "$(grep -c '^gh pr create' "$FAKE_LOG" || true)" "no PR is opened"
assert_eq "0" "$(grep -c '^publish ' "$FAKE_LOG" || true)" "no publish session is started"
assert_eq "" "$(remote_ref feat/add-feature)" "nothing is pushed"
for w in "base branch is master" "forked from develop" "start --base develop"; do
  assert_contains "$(run_state '.findings | join(";")')" "$w" "the problem says: $w"
done
pass "AC4: a production base with a work branch from develop stops before any push"

finish_tests
