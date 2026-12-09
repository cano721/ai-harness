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
# 원격 HEAD=master, 원격 develop = master + 커밋 하나(ahead=1이면). 로컬 origin/HEAD → origin/master. 작업 브랜치 work는 origin/<from>에서 딴다.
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
  git -C "$DRIVER_REPO" checkout -q -b work "origin/$2"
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

# AC1b: develop과 master가 같은 커밋이면(동점) develop을 고른다.
base_repo pub_base_tie develop 0
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the tie run is done ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^gh pr create --base develop ' "$FAKE_LOG")" "a tie picks develop"
assert_eq "develop:fork" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the tie is recorded as fork"
pass "AC1b: develop wins a tie with master"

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

# AC4: merge_policy.base=master인데 develop(master보다 앞섬)에서 딴 작업 브랜치 → 세션·push·PR 없이 publish_failed.
base_repo pub_base_prod develop
jq '.merge_policy = {"base":"master"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
git -C "$DRIVER_REPO" commit -qam "repository facts"
driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed:user_decision" "$DRIVER_RC:$(publish_edge)" "the production base guard stops publish ($DRIVER_OUT)"
assert_eq "master:merge_policy" "$(run_state '"\(.policy.base.branch):\(.policy.base.source)"')" "the run base is merge_policy.base"
assert_eq "0" "$(grep -c '^gh pr create' "$FAKE_LOG" || true)" "no PR is opened"
assert_eq "0" "$(grep -c '^publish ' "$FAKE_LOG" || true)" "no publish session is started"
assert_eq "" "$(remote_ref feat/add-feature)" "nothing is pushed"
for w in "base branch is master" "forked from develop" "start --base develop"; do
  assert_contains "$(run_state '.findings | join(";")')" "$w" "the problem says: $w"
done
base_repo pub_base_prod_flag develop
driver start --runtime codex --request "add feature" --base master
assert_eq "20:publish_failed" "$DRIVER_RC:$(run_state '.history | last | .outcome')" "an explicit --base master is guarded too"
assert_eq "0" "$(grep -c '^gh pr create' "$FAKE_LOG" || true)" "no PR is opened for --base master"
pass "AC4: a production base with a work branch from develop stops before any push"

finish_tests
