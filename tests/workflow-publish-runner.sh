#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 러너 publish(#309): 모델은 PR 텍스트만 내고 러너가 커밋·체크포인트 squash·일반 push·PR 조회/생성을 한다.
# 링크 worktree + codex, 열린 PR 재사용, 인증·git 메타데이터 쓰기 실패 분류, base·접두어 거부, push한 커밋·병합 커밋 위의 squash 금지, Bitbucket.
# 외부 호출은 없다: 원격은 bare 저장소, PR은 가짜 gh·curl(tests/fixtures/driver).
# 실행: bash tests/run.sh workflow-publish-runner
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

pr_repo() { # scenario [git_policy] → merge_policy.base=develop, 원격 develop = 시작 커밋. 작업은 기준이 아닌 main에서 시작한다
  new_driver_repo "$1"
  with_policy "${2:-pr-only}" auto
  jq '.merge_policy = {"base":"develop"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add -A
  git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
}
remote_ref() { git --git-dir "$DRIVER_TMP/remote-$FAKE_SCENARIO.git" rev-parse -q --verify "refs/heads/$1" 2>/dev/null || true; }
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
last_outcome() { run_state '.history | last | .outcome'; }

# AC1: codex, pr-only. 세션은 읽기 전용으로 PR 텍스트만 내고, 러너가 체크포인트를 커밋 메시지 한 커밋으로 합쳐 push하고 gh로 PR을 연다.
pr_repo pub_ok
PR_START="$(git -C "$DRIVER_REPO" rev-parse HEAD)"
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the runner-published run is done ($DRIVER_OUT)"
assert_eq "publish read-only schema=yes" "$(grep '^publish ' "$FAKE_LOG")" "the publish session runs read-only without network"
assert_eq "true" "$(jq '[.title, .body, .commit_message, .branch, .milestone] | all(type == "string")' "$(run_dir)/publish.out")" "publish.out is the PR text JSON"
assert_eq "1" "$(grep -c '^gh pr create ' "$FAKE_LOG")" "the runner opens one PR"
assert_eq "gh pr create --base develop --head feat/add-feature --title feat: add feature --body-file $(run_dir)/pr-body.md" "$(grep '^gh pr create ' "$FAKE_LOG")" "the runner opens the PR against the base with the model's title and a body file outside the repository"
assert_eq "Adds feature.txt." "$(head -n 1 "$FAKE_LOG.pr-body")" "the PR body starts with the model's body"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the work branch is pushed"
assert_eq "feat: add feature" "$(git -C "$DRIVER_REPO" log --format=%s "$PR_START..HEAD")" "the checkpoint commit became one commit with the model's message"
assert_eq "$PR_START" "$(git -C "$DRIVER_REPO" rev-parse HEAD^)" "the squash sits on start_head"
assert_eq "https://github.com/acme/app/pull/7:[]" "$(run_state '"\(.publish.pr_url):\(.publish.problems | tojson)"')" "pr_url is the URL gh printed"
assert_eq "published_or_not_required:remote_ci" "$(run_state '.history[] | select(.from == "publish") | "\(.outcome):\(.to)"')" "publish goes on to remote_ci"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "nothing is left uncommitted"
pass "AC1: the runner commits, squashes, pushes, and opens the PR outside the model"

# AC2: git worktree add로 만든 링크 worktree에서 codex로 돌려도 publish가 PR까지 간다 — git 메타데이터는 러너가 쓴다.
NEW_REPO_LINKED=1 pr_repo pub_linked
[[ -f "$DRIVER_REPO/.git" ]] || fail "the run works in a linked worktree"
driver start --runtime codex --request "add feature"
[[ "$DRIVER_RC" != 20 ]] || fail "a linked worktree run does not stop at user_decision ($DRIVER_OUT)"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the linked worktree run is done"
[[ -n "$(run_state '.publish.pr_url // ""')" ]] || fail "pr_url is filled in a linked worktree"
assert_eq "[]" "$(run_state '.publish.problems | tojson')" "publish has no problems in a linked worktree"
case "$(run_state '.findings | join(";")')" in *"HEAD is not pushed"*|*"pr_url is empty"*) fail "no unpushed or missing-PR finding" ;; esac
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the linked worktree's branch is pushed"
pass "AC2: a linked worktree run with codex publishes through the runner"

# AC3: 이 브랜치에 열린 PR이 있으면 새로 열지 않고 그 URL을 쓴다. push는 한다.
pr_repo pub_existing
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/99 driver start --runtime codex --request "add feature"
assert_eq "0:done:https://github.com/acme/app/pull/99" "$DRIVER_RC:$(run_state .status):$(run_state .publish.pr_url)" "the open PR is reused"
assert_eq "1:0" "$(grep -c '^gh pr list --head feat/add-feature --state open --json url' "$FAKE_LOG"):$(grep -c '^gh pr create ' "$FAKE_LOG" || true)" "the runner looks the PR up and opens none"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the branch is still pushed"
pass "AC3: an open PR for the branch is reused"

# AC4: 인증 실패는 publish_failed와 원인(authentication)을 남기고, 로컬 커밋은 남는다.
pr_repo pub_auth_create
FAKE_GH_AUTH_FAIL=create driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:publish_failed" "$DRIVER_RC:$(run_state .status):$(last_outcome)" "a PR create 401 fails publish"
assert_contains "$(run_state '.findings | join(";")')" "PR create failed (authentication): HTTP 401: Requires authentication" "the finding names the step and the cause"
assert_eq "$(run_state '.findings')" "$(run_state '.publish.problems')" "the same reason is in .publish.problems"
assert_contains "$(<"$(run_dir)/publish-git.log")" "HTTP 401" "the step's stderr is kept in publish-git.log"
assert_eq "feat: add feature" "$(git -C "$DRIVER_REPO" log -1 --format=%s)" "the squashed local commit stays"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "the working tree is clean"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the branch was pushed before the PR failed"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(run_state .repo_baseline.head)" "the baseline follows the runner's commit"
pr_repo pub_auth_list
FAKE_GH_AUTH_FAIL=list driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a PR lookup 401 fails publish"
assert_contains "$(run_state '.findings | join(";")')" "PR lookup failed (authentication)" "the lookup step and cause are named"
pr_repo pub_auth_push
mkdir -p "$DRIVER_TMP/remote-pub_auth_push.git/hooks"
printf '#!/bin/sh\necho "fatal: Authentication failed for '\''https://github.com/acme/app.git/'\''" >&2\nexit 1\n' >"$DRIVER_TMP/remote-pub_auth_push.git/hooks/pre-receive"
chmod +x "$DRIVER_TMP/remote-pub_auth_push.git/hooks/pre-receive"
driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a push auth failure fails publish"
assert_contains "$(run_state '.findings | join(";")')" "push failed (authentication)" "the push step and cause are named"
assert_eq "feat: add feature:feat/add-feature" "$(git -C "$DRIVER_REPO" log -1 --format=%s):$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD)" "the local commit and branch stay"
assert_eq "" "$(remote_ref feat/add-feature)" "nothing reached the remote"
assert_eq "0" "$(grep -c '^gh pr ' "$FAKE_LOG" || true)" "no PR call follows a failed push"
pass "AC4: authentication failures are publish_failed with the cause, and local commits stay"

# AC5: git 메타데이터를 쓰지 못하면(ref 잠금) publish_failed와 원인(git metadata write)을 남기고 기존 커밋은 그대로다.
pr_repo pub_ref_lock
git -C "$DRIVER_REPO" checkout -q -b feat/add-feature
driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a locked ref fails publish"
assert_contains "$(run_state '.findings | join(";")')" "squash failed (git metadata write)" "the squash step and cause are named"
assert_eq "$(run_state '.checkpoints | last')" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "HEAD stays at the checkpoint commit"
assert_contains "$(git -C "$DRIVER_REPO" log -1 --format=%s)" "wip(implement-feature): deliver" "the checkpoint commit is untouched"
assert_eq "" "$(remote_ref feat/add-feature)" "nothing was pushed"
rm -f "$DRIVER_REPO/.git/refs/heads/feat/add-feature.lock"
pass "AC5: a git metadata write failure is publish_failed with the cause, and commits stay"

# AC6: runtime claude, pr-only, 자동 승인 결정 사항 — PR 본문에 결정 사항 절이 brief 원문 그대로 붙는다.
pr_repo pub_claude
driver start --runtime claude --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the claude run is done"
PC_SECTION="$(awk '$0 == "## 결정 사항" { on = 1; print; next } on && /^## / { exit } on { print }' "$(run_dir)/brief.md")"
[[ -n "$PC_SECTION" ]] || fail "the auto brief has a decisions section"
assert_contains "$(<"$FAKE_LOG.pr-body")" "$PC_SECTION" "the runner copies the decisions section unchanged into the PR body"
assert_eq "1" "$(grep -c '^## 결정 사항$' "$FAKE_LOG.pr-body")" "the section is copied once"
assert_eq "https://github.com/acme/app/pull/7:feat/add-feature" "$(run_state '"\(.publish.pr_url):\(.publish.branch)"')" "pr_url and branch are recorded"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(git -C "$DRIVER_REPO" rev-parse '@{upstream}')" "upstream is HEAD"
pass "AC6: runtime claude publishes through the same runner path with the decisions section"

# AC8: base 브랜치 이름이나 guard 접두어 밖 이름은 push 없이 publish_failed다.
pr_repo pub_base_name
PB_DEVELOP="$(remote_ref develop)"
PB_BRANCH="$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD)"
FAKE_PUBLISH_BRANCH=develop driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a base branch name fails publish"
assert_contains "$(run_state '.findings | join(";")')" "publish returned the base branch develop" "the reason names the base branch"
assert_eq "$PB_DEVELOP" "$(remote_ref develop)" "the remote base is untouched"
assert_eq "$PB_BRANCH" "$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD)" "no branch was created"
pr_repo pub_bad_name
FAKE_PUBLISH_BRANCH='feat/bad..name' driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "an invalid branch name fails publish"
assert_contains "$(run_state '.findings | join(";")')" "invalid branch name" "the reason names the invalid name"
pr_repo pub_prefix
PG_GUARD="$DRIVER_TMP/guard-prefix.json"
jq -n '{allow: ["Read", "Grep", "Glob", "Edit", "Write", "Bash(true)"], disallow: ["Read(~/.ssh/**)"], unset_env: ["SENTRY_AUTH_TOKEN"], settings: {}, branch_prefix: "fix/"}' >"$PG_GUARD"
FAKE_PUBLISH_BRANCH=feat/add-feature driver start --runtime claude --request "add feature" --guard "$PG_GUARD"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a branch outside the guard prefix fails publish"
assert_contains "$(run_state '.findings | join(";")')" "may push only branches under fix/" "the reason names the prefix"
assert_eq "" "$(remote_ref feat/add-feature)" "nothing was pushed"
pass "AC8: base and out-of-prefix branch names are refused before any push"

# AC8: 이미 push한 커밋은 다시 쓰지 않는다 — 원격 CI 실패 뒤 repair 체크포인트만 새 커밋으로 합치고 일반 push한다.
pr_repo ci_fail_once
PR_START="$(git -C "$DRIVER_REPO" rev-parse HEAD)"
driver start --runtime codex --request "add feature"
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "the repaired run is done"
assert_eq "2" "$(git -C "$DRIVER_REPO" rev-list --count "$PR_START..HEAD")" "the first pushed commit stays and the repair is one more commit"
assert_eq "fixed" "$(git -C "$DRIVER_REPO" show HEAD:feature.txt)" "the repair is in the new commit"
assert_eq "v1" "$(git -C "$DRIVER_REPO" show HEAD^:feature.txt)" "the pushed commit is not rewritten"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the repair is pushed with a normal push"
pass "AC8: the runner never squashes over pushed commits"

# AC8: 체크포인트 범위에 병합 커밋이 섞이면 합치지 않는다(base를 되돌릴 위험, #594·#601). 그대로 push하고 fork 지점이 같다.
pr_repo pub_merge_range
PM_CLONE="$DRIVER_TMP/other-pub_merge_range"
git clone -q -b develop "$DRIVER_TMP/remote-pub_merge_range.git" "$PM_CLONE"
printf 'other\n' >"$PM_CLONE/other.txt"
git -C "$PM_CLONE" add -A && git -C "$PM_CLONE" -c user.email=t@t -c user.name=t commit -qm "other work"
git -C "$PM_CLONE" push -q origin HEAD:refs/heads/develop
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a range with a merge commit still publishes"
assert_eq "$(run_state '.checkpoints | last')" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "the merge checkpoint is pushed as is"
git -C "$DRIVER_REPO" rev-parse -q --verify HEAD^2 >/dev/null || fail "HEAD is the merge checkpoint"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature)" "the branch is pushed without rewriting"
pass "AC8: a checkpoint range with a merge commit is not squashed"

# AC9: origin이 bitbucket.org면 Bitbucket REST API로 PR을 찾고 연다(자격증명은 stdin).
pr_repo dl_bb_publish
as_host_repo bitbucket.org/acme/app
ATLASSIAN_USER='me@example.com' BITBUCKET_API_TOKEN='token' driver start --runtime codex --request "add feature"
assert_eq "0:done:https://bitbucket.org/acme/app/pull-requests/7" "$DRIVER_RC:$(run_state .status):$(run_state .publish.pr_url)" "a Bitbucket origin opens the PR through the REST API"
assert_contains "$(<"$FAKE_LOG")" "curl GET acme/app/pullrequests?q=source.branch.name%3D%22feat%2Fadd-feature%22%20AND%20state%3D%22OPEN%22" "the runner looks up an open PR for the branch"
assert_contains "$(<"$FAKE_LOG")" "curl POST acme/app/pullrequests" "the runner creates the PR"
assert_eq "feat/add-feature:develop:feat: add feature" "$(jq -r '"\(.source.branch.name):\(.destination.branch.name):\(.title)"' "$FAKE_LOG.pr-body")" "the PR goes from the work branch into the base"
assert_eq "0" "$(grep -c '^gh pr ' "$FAKE_LOG" || true)" "gh is not used for Bitbucket"
pass "AC9: a Bitbucket origin opens the PR through the REST API"

# AC10(#997): milestone이 저장소의 열린 마일스톤에 없으면 --milestone 없이 PR을 열고 사실을 progress.log와 state message에 남긴다. 있으면 붙인다.
pr_repo pub_ms_missing
FAKE_PUBLISH_MILESTONE=v0.120.0 FAKE_GH_MILESTONES='[{"title":"v0.125.0"}]' driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a missing milestone does not fail publish ($DRIVER_OUT)"
assert_eq "1:0" "$(grep -c '^gh pr create ' "$FAKE_LOG"):$(grep '^gh pr create ' "$FAKE_LOG" | grep -c -e '--milestone' || true)" "the PR is opened without --milestone"
assert_contains "$(<"$(run_dir)/progress.log")" "milestone 'v0.120.0' not found; opened without it" "progress.log names the skipped milestone"
assert_contains "$(run_state .message)" "milestone 'v0.120.0' not found; opened without it" "the state message names the skipped milestone"
pr_repo pub_ms_found
FAKE_PUBLISH_MILESTONE=v0.125.0 FAKE_GH_MILESTONES='[{"title":"v0.125.0"}]' driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an existing milestone publishes ($DRIVER_OUT)"
assert_contains "$(grep '^gh pr create ' "$FAKE_LOG")" "--milestone v0.125.0" "an open milestone is passed to gh pr create"
pass "AC10: a milestone missing from the repository is dropped with a note; an existing one is kept"

# AC11(#997): 마일스톤 조회가 실패해도(HTTP 403) publish는 --milestone 없이 PR을 열고 같은 문구를 남긴다.
pr_repo pub_ms_lookup_fail
FAKE_PUBLISH_MILESTONE=v0.120.0 FAKE_GH_MILESTONES=fail driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a milestone lookup failure does not fail publish ($DRIVER_OUT)"
assert_eq "0" "$(grep '^gh pr create ' "$FAKE_LOG" | grep -c -e '--milestone' || true)" "the PR is opened without --milestone"
assert_contains "$(<"$(run_dir)/progress.log")" "milestone 'v0.120.0' not found; opened without it" "progress.log names the skipped milestone"
assert_contains "$(run_state .message)" "milestone 'v0.120.0' not found; opened without it" "the state message names the skipped milestone"
pass "AC11: a failed milestone lookup opens the PR without the milestone"

# AC12(#997): 원격에 HEAD 조상이 아닌 같은 이름 브랜치가 있고 열린 PR이 없으면 <이름>-2로 옮겨 push하고 PR을 연다. 원 원격 브랜치는 그대로다.
pr_repo pub_remote_clash
PC_CLONE="$DRIVER_TMP/other-pub_remote_clash"
git clone -q -b develop "$DRIVER_TMP/remote-pub_remote_clash.git" "$PC_CLONE"
printf 'unrelated\n' >"$PC_CLONE/unrelated.txt"
git -C "$PC_CLONE" add -A && git -C "$PC_CLONE" -c user.email=t@t -c user.name=t commit -qm "unrelated work"
git -C "$PC_CLONE" push -q origin HEAD:refs/heads/feat/add-feature
PC_ORIG="$(remote_ref feat/add-feature)"
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a clashing remote branch does not fail publish ($DRIVER_OUT)"
assert_eq "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$(remote_ref feat/add-feature-2)" "HEAD is pushed to the -2 branch"
assert_eq "$PC_ORIG" "$(remote_ref feat/add-feature)" "the original remote branch is untouched"
assert_eq "1" "$(grep '^gh pr create ' "$FAKE_LOG" | grep -c -e '--head feat/add-feature-2 ' || true)" "the PR is opened from the -2 branch"
assert_eq "feat/add-feature-2:origin/feat/add-feature-2" "$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD):$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref '@{upstream}')" "the local branch is renamed and tracks the -2 branch"
pass "AC12: a clashing remote branch without an open PR is published under the -2 name"

# AC13(#997): 같은 이름 원격 브랜치에 열린 PR이 있으면 publish_failed로 멈추고 사유에 PR 번호를 남긴다. 원격 ref는 그대로고 -2는 만들지 않는다.
pr_repo pub_remote_clash_pr
PC_CLONE="$DRIVER_TMP/other-pub_remote_clash_pr"
git clone -q -b develop "$DRIVER_TMP/remote-pub_remote_clash_pr.git" "$PC_CLONE"
printf 'unrelated\n' >"$PC_CLONE/unrelated.txt"
git -C "$PC_CLONE" add -A && git -C "$PC_CLONE" -c user.email=t@t -c user.name=t commit -qm "unrelated work"
git -C "$PC_CLONE" push -q origin HEAD:refs/heads/feat/add-feature
PC_ORIG="$(remote_ref feat/add-feature)"
FAKE_GH_OPEN_PR_HEAD=feat/add-feature driver start --runtime codex --request "add feature"
assert_eq "20:publish_failed" "$DRIVER_RC:$(last_outcome)" "a clashing branch with an open PR fails publish"
assert_contains "$(run_state '.findings | join(";")')" "#57" "the reason names the open PR number"
assert_eq "$PC_ORIG" "$(remote_ref feat/add-feature)" "the original remote branch is untouched"
assert_eq "" "$(remote_ref feat/add-feature-2)" "no -2 branch reaches the remote"
pass "AC13: a clashing remote branch with an open PR fails publish naming the PR"

# AC14(#926): PR 생성이 GitHub 일시 오류(GraphQL "Something went wrong"·5xx·rate limit)로 실패하면 간격을 두고 다시 시도한다.
# 실패한 호출이 PR을 만들었으면 다시 만들지 않고 조회한 PR을 쓴다. 한도를 넘기면 publish_failed에 transient 표시를 남긴다(issue-auto가 자동 재시도로 받는다).
export HM_PUBLISH_RETRY_SECONDS=0
pr_repo pub_transient
FAKE_GH_TRANSIENT=2 driver start --runtime codex --request "add feature"
assert_eq "0:done:https://github.com/acme/app/pull/7" "$DRIVER_RC:$(run_state .status):$(run_state .publish.pr_url)" "a transient PR create failure is retried ($DRIVER_OUT)"
assert_eq "3" "$(grep -c '^gh pr create ' "$FAKE_LOG")" "PR create ran until it succeeded"
assert_contains "$(<"$(run_dir)/progress.log")" "transient" "the retry is logged"
pr_repo pub_transient_created
FAKE_GH_TRANSIENT=1 FAKE_GH_TRANSIENT_CREATED=1 driver start --runtime codex --request "add feature"
assert_eq "0:done:https://github.com/acme/app/pull/7" "$DRIVER_RC:$(run_state .status):$(run_state .publish.pr_url)" "a PR created despite the error is used"
assert_eq "1" "$(grep -c '^gh pr create ' "$FAKE_LOG")" "no second PR is created when the failed call opened one"
pr_repo pub_transient_stuck
FAKE_GH_TRANSIENT=99 HM_PUBLISH_RETRIES=2 driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:publish_failed" "$DRIVER_RC:$(run_state .status):$(last_outcome)" "a transient failure past the retry limit fails publish"
assert_eq "3" "$(grep -c '^gh pr create ' "$FAKE_LOG")" "the first try plus two retries"
assert_contains "$(run_state '.findings | join(";")')" "PR create failed (transient)" "the finding names the transient cause"
assert_eq "true" "$(run_state .publish.transient)" "the state marks the failure as transient"
pr_repo pub_auth_create2
FAKE_GH_AUTH_FAIL=create driver start --runtime codex --request "add feature"
assert_eq "1:false" "$(grep -c '^gh pr create ' "$FAKE_LOG"):$(run_state '.publish.transient')" "an authentication failure is not retried"
unset HM_PUBLISH_RETRY_SECONDS
pass "AC14: transient GitHub failures are retried with backoff and marked transient when they persist"

finish_tests
