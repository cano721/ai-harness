#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — release 워크플로(#493·#1027): 시작 검사·러너 plan(버전 확정·검사)·러너 publish·단계 pr·단계 merge
# 실행: bash tests/run.sh workflow-release
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

# 1. 인자 검사: --version은 start --workflow release에서 semver만 받는다. release_policy가 없거나 flow가 tag가 아니면 시작하지 않는다.
rel_repo rel_args
driver start --runtime codex --workflow release --version 1.2
assert_eq "2" "$DRIVER_RC" "a version that is not x.y.z is refused"
driver start --runtime codex --workflow feature --version 1.2.3 --request x
assert_eq "2" "$DRIVER_RC" "--version belongs to the release workflow only"
rel_repo rel_nopolicy 'del(.release_policy)'
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "2" "$DRIVER_RC" "a repository without release_policy cannot start a release"
assert_contains "$DRIVER_OUT" "harness-init" "the refusal points at harness-init --sync"
rel_repo rel_unknown '.release_policy.flow = "unknown"'
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "2" "$DRIVER_RC" "flow unknown cannot start a release"
rel_repo rel_onsource
git -C "$DRIVER_REPO" checkout -q -b develop
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "2" "$DRIVER_RC" "a release does not start on the source branch"
pass "release start guards"

# 2. 버전(#1027): plan은 모델 없이 러너가 정한다. --version은 그대로 쓰고, 없으면 bump_cmd 결과를 최신 태그·버전 파일 현재 값 중 큰 값에 적용한다.
# 이미 있는 태그·최신 태그 이하·현재 값 이하·prepare_cmd 미리 실행 실패·bump 규칙 없음은 근거와 함께 사람에게 넘긴다.
plan_llm_calls() { grep -c '^plan ' "$FAKE_LOG" || true; }
rel_repo rel_version
: >"$DRIVER_TMP/data/config"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "10:1.3.0:release v1.3.0" "$DRIVER_RC:$(run_state .release.version):$(run_state .request)" "--version is kept and the plan waits for approval"
assert_eq "0" "$(plan_llm_calls)" "the plan calls no model"
REL_BRIEF="$(<"$(rel_run_dir)/brief.md")"
assert_contains "$REL_BRIEF" "v1.3.0" "brief.md names the version"
assert_contains "$REL_BRIEF" "최신 태그: v1.2.0" "brief.md names the latest tag"
assert_contains "$REL_BRIEF" "버전 파일 현재 값: 1.2.0" "brief.md names the current version"
assert_contains "$REL_BRIEF" "VERSION" "brief.md lists the files the prepare dry run changed"
assert_eq "[]:[]:[]" "$(jq -c '.decisions' "$(rel_run_dir)/brief.json"):$(jq -c '.needs_human' "$(rel_run_dir)/brief.json"):$(jq -c '.open_questions' "$(rel_run_dir)/brief.json")" "brief.json leaves nothing to decide"
# shellcheck disable=SC2016  # rel_repo가 정책에 쓴 명령 문자열 그대로다
assert_eq '["eval \"$FAKE_CHECK\""]' "$(run_state '.checks | tojson')" "checks come from release_policy.checks"
rel_repo rel_proposed
: >"$DRIVER_TMP/data/config"
driver start --runtime codex --workflow release
assert_eq "10:1.3.0:bump" "$DRIVER_RC:$(run_state .release.version):$(run_state .release.version_source)" "bump_cmd minor raises the latest tag to 1.3.0"
rel_repo rel_patch
: >"$DRIVER_TMP/data/config"
FAKE_BUMP="patch" driver start --runtime codex --workflow release
assert_eq "10:1.2.1" "$DRIVER_RC:$(run_state .release.version)" "bump_cmd patch gives 1.2.1"
assert_eq "0" "$(plan_llm_calls)" "the bumped plan calls no model"
rel_repo rel_tag_exists
driver start --runtime codex --workflow release --version 1.2.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a version whose tag already exists goes to a person"
assert_contains "$(run_state .release.blocked)" "v1.2.0" "the reason names the existing tag"
assert_contains "$DRIVER_OUT" "v1.2.0" "the existing tag is named"
assert_eq "0" "$(plan_llm_calls)" "the refused plan calls no model"
rel_repo rel_older
driver start --runtime codex --workflow release --version 1.1.9
assert_eq "20" "$DRIVER_RC" "a version below the latest tag goes to a person"
assert_contains "$(run_state .release.blocked)" "latest tag v1.2.0" "the reason names the latest tag"
rel_repo rel_current
FAKE_CURRENT_VERSION=1.4.0 driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20" "$DRIVER_RC" "a version not above the version files goes to a person"
assert_contains "$(run_state .release.blocked)" "current version 1.4.0" "the reason names the current version"
rel_repo rel_nobump 'del(.release_policy.bump_cmd)'
driver start --runtime codex --workflow release
assert_eq "20" "$DRIVER_RC" "no bump rule and no --version goes to a person"
assert_contains "$(run_state .release.blocked)" "--version" "the reason points at --version"
pass "release plan fixes and checks the version without a model"

# 2b. 잘못된 조각(#1027): prepare_cmd를 origin/develop의 임시 snapshot에서 미리 실행해 실패하면 명령 출력 꼬리를 근거로 사람에게 넘긴다.
# 사용자 worktree의 HEAD·브랜치·작업 트리는 그대로이고 snapshot worktree는 남지 않는다.
# 조각 검사는 파일 이름을 출력에만 낸다 — 근거에 이름이 있으면 명령 문자열이 아니라 출력 꼬리에서 온 것이다.
# shellcheck disable=SC2016  # $f·$HM_RELEASE_VERSION은 러너가 bash -c로 펼친다
rel_repo rel_bad_fragment '.release_policy.prepare_cmd = "for f in changelog.d/*.md; do grep -q \"^### \" \"$f\" || { echo \"$f: missing heading\" >&2; exit 1; }; done; printf \"%s\\n\" \"$HM_RELEASE_VERSION\" >VERSION"'
mkdir -p "$DRIVER_REPO/changelog.d"
printf 'no heading\n' >"$DRIVER_REPO/changelog.d/broken.md"
git -C "$DRIVER_REPO" add changelog.d && git -C "$DRIVER_REPO" commit -qm "docs: broken fragment" && git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
head_before="$(git -C "$DRIVER_REPO" rev-parse HEAD)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failing prepare dry run goes to a person"
assert_contains "$(run_state .release.blocked)" "changelog.d/broken.md: missing heading" "the reason carries the command output"
assert_eq "$head_before:work:" "$(git -C "$DRIVER_REPO" rev-parse HEAD):$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD):$(git -C "$DRIVER_REPO" status --porcelain)" "the user worktree is left as it was"
case "$(git -C "$DRIVER_REPO" worktree list --porcelain)" in *plan-source*) fail "the plan snapshot worktree is removed" ;; esac
assert_eq "0" "$(plan_llm_calls)" "the dry-run plan calls no model"
pass "release plan refuses a broken changelog fragment from a dry run"

# 3. 단계 pr(설정 없음): 릴리스 브랜치·PR·원격 CI까지. 병합·태그는 하지 않고 남은 수동 절차를 남긴다.
# publish는 모델 없이 러너가 push·PR을 한다(#1027). 진행 로그 전이 줄과 history에 노드 소요 초가 남는다.
rel_repo rel_pr
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done:pr" "$DRIVER_RC:$(run_state .status):$(run_state .release.stage)" "stage pr ends after remote CI"
assert_eq "0" "$(grep -c '^gh merge\|^gh release' "$FAKE_LOG" || true)" "stage pr neither merges nor releases"
assert_eq "" "$(remote_ref refs/tags/v1.3.0)" "stage pr leaves no tag"
assert_contains "$(run_state .release.stopped_because)" "gh pr merge" "the manual merge step is left"
assert_contains "$(run_state .release.stopped_because)" "--merge" "the manual merge uses a merge commit"
assert_eq "release/v1.3.0" "$(git -C "$DRIVER_REPO" rev-parse --abbrev-ref HEAD)" "the release branch is cut by the runner"
assert_eq "chore: release v1.3.0" "$(git -C "$DRIVER_REPO" log -1 --format=%s)" "the release commit message"
assert_eq "1.3.0" "$(git --git-dir="$(remote_of)" show refs/heads/release/v1.3.0:VERSION)" "prepare_cmd ran with HM_RELEASE_VERSION"
git --git-dir="$(remote_of)" merge-base --is-ancestor refs/heads/develop refs/heads/release/v1.3.0 || fail "the release branch is cut from origin/develop"
assert_eq "0:0" "$(grep -c '^plan ' "$FAKE_LOG" || true):$(grep -c '^publish ' "$FAKE_LOG" || true)" "plan and publish call no model"
REL_CREATE="$(grep '^gh pr create' "$FAKE_LOG" || true)"
assert_contains "$REL_CREATE" "--base main" "publish targets release_policy.base"
assert_contains "$REL_CREATE" "--title chore: release v1.3.0" "publish opens the release PR with the release title"
assert_eq "https://github.com/acme/app/pull/7" "$(run_state .publish.pr_url)" "the release PR is recorded"
assert_contains "$(<"$FAKE_LOG.pr-body")" "# Release v1.3.0" "the PR body carries the release plan"
assert_contains "$(<"$FAKE_LOG.pr-body")" "the release commit is" "the PR body states the snapshot"
assert_contains "$DRIVER_OUT" "gh pr merge" "the done report names the manual steps"
REL_PROGRESS="$(<"$(rel_run_dir)/progress.log")"
grep -qE 'plan --plan_valid--> approval \([0-9]+s\)$' <<<"$REL_PROGRESS" || fail "the plan transition carries its seconds: $(grep 'plan --' <<<"$REL_PROGRESS")"
grep -qE 'publish --published_or_not_required--> remote_ci \([0-9]+s\)$' <<<"$REL_PROGRESS" || fail "the publish transition carries its seconds: $(grep 'publish --' <<<"$REL_PROGRESS")"
assert_eq "number:number" "$(run_state '[.history[] | select(.from == "plan" or .from == "publish") | .seconds | type] | join(":")')" "history records the node seconds"
pass "release stage pr stops at the pull request"

# 3b. 열린 릴리스 PR이 있으면(#1027) 새로 만들지 않고 그 URL을 쓴다. 그 PR이 release_policy.base가 아닌 곳을 향하면 사람에게 넘긴다.
rel_repo rel_pr_reuse
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/9 FAKE_GH_PR_BASE=main driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release with an open PR finishes"
assert_eq "0" "$(grep -c '^gh pr create' "$FAKE_LOG" || true)" "the open PR is reused, not created again"
assert_eq "https://github.com/acme/app/pull/9" "$(run_state .publish.pr_url)" "the open PR URL is recorded"
rel_repo rel_pr_otherbase
FAKE_GH_OPEN_PR=https://github.com/acme/app/pull/9 FAKE_GH_PR_BASE=develop driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "an open PR into another base goes to a person"
assert_contains "$(run_state '.findings | join(" ")')" "release_policy.base is main" "the reason names the release base"
pass "release publish reuses the open pull request"

# 4. 단계 merge: 병합 → 타깃 CI → 태그·노트 → 기록 → sync 판정 → done. verify_cmd는 deploy 전용이다.
rel_repo rel_merge '.release_policy.verify_cmd = "false"' merge
dev_before="$(remote_ref refs/heads/develop)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "stage merge releases"
assert_eq "remote_ci,merge,post_merge_verify,release,record,sync" \
  "$(run_state '[.history[] | select(.from | IN("remote_ci", "merge", "post_merge_verify", "release", "verify", "record", "sync")) | .from] | join(",")')" "stage merge goes through release, record, and sync, not verify"
assert_eq "skipped" "$(run_state '.release.verify.status')" "verify is recorded as skipped below deploy"
assert_file "$DRIVER_TMP/recorded-rel_merge"
assert_contains "$(<"$FAKE_LOG")" "gh release create v1.3.0 --target 1111111111111111111111111111111111111111 --title v1.3.0 --notes-file" "the release is published at the merge commit"
assert_contains "$(<"$FAKE_LOG")" "--latest --generate-notes" "generate_notes adds GitHub notes"
assert_contains "$(run_state .release.notes)" "release-notes.md" "the notes file is recorded"
assert_contains "$(run_state .release.sync.command)" "git merge --ff-only origin/main" "sync leaves the fast-forward to a person"
assert_contains "$DRIVER_OUT" "git merge --ff-only origin/main" "the done report shows the sync command"
assert_eq "$dev_before" "$(remote_ref refs/heads/develop)" "the runner never pushes develop"
pass "release stage merge publishes, records, and leaves the sync"

# 5. 다른 worktree가 쓰는 릴리스 브랜치(#617): git switch -C는 다른 worktree에 체크아웃된 브랜치도 말없이 옮겨
# 그쪽(같은 버전의 다른 런)의 HEAD를 바꾼다. prepare는 브랜치를 옮기지 않고 사람에게 넘긴다.
rel_repo rel_other_wt
git -C "$DRIVER_REPO" branch -q release/v1.3.0 HEAD
git -C "$DRIVER_REPO" worktree add -q "$DRIVER_TMP/other-wt" release/v1.3.0
other_before="$(git -C "$DRIVER_TMP/other-wt" rev-parse HEAD)"
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "prepare stops when another worktree has the release branch checked out"
assert_contains "$(run_state .release.blocked)" "other-wt" "the reason names the other worktree"
assert_eq "$other_before" "$(git -C "$DRIVER_TMP/other-wt" rev-parse HEAD)" "the other worktree's branch is not moved"
assert_eq "" "$(git -C "$DRIVER_TMP/other-wt" status --porcelain)" "the other worktree is left clean"
pass "release prepare does not move a release branch checked out in another worktree"

# 6. 이어 가기는 그 런의 워크플로를 따른다(#1178 characterization): --workflow 없이 --run으로 이으면 state의 release를 쓰고,
# 다른 워크플로를 지정하면 2로 거부하며 state.json 바이트를 바꾸지 않는다. 빈 state를 feature로 이어 가는 버그 수정이 이 동작을 깨지 않게 고정한다.
rel_repo rel_resume_infer
driver start --runtime codex --workflow release --version 1.2.0
assert_eq "20:release" "$DRIVER_RC:$(run_state .workflow)" "the release run for the resume check waits for a person"
REL_INFER_ID="$(basename "$(rel_run_dir)")"
driver resume --run "$REL_INFER_ID"
assert_contains "$DRIVER_OUT" "[release]" "resume --run without --workflow follows the saved workflow"
[[ "$DRIVER_OUT" != *"[implement-feature]"* ]] || fail "resume --run without --workflow must not fall back to feature"
assert_eq "release" "$(run_state .workflow)" "the run stays a release run after resume"
cp "$(rel_run_dir)/state.json" "$DRIVER_TMP/state-before.json"
driver resume --run "$REL_INFER_ID" --workflow feature
assert_eq "2" "$DRIVER_RC" "resume --workflow feature on a release run is refused"
assert_contains "$DRIVER_OUT" "release" "the refusal names the saved workflow"
assert_contains "$DRIVER_OUT" "feature" "the refusal names the requested workflow"
cmp -s "$DRIVER_TMP/state-before.json" "$(rel_run_dir)/state.json" || fail "a refused workflow mismatch leaves state.json byte-identical"
pass "resume --run follows the saved workflow and refuses a different one without touching state"

# 7. 비었거나 객체가 아닌 state.json(#1178): 이어 가기·상태·중단·포기·대기 모두 feature 기본값으로 읽지 않고 2로 거부하며 파일을 바꾸지 않는다.
rel_repo rel_state_empty
driver start --runtime codex --workflow release --version 1.2.0
assert_eq "20:release" "$DRIVER_RC:$(run_state .workflow)" "the release run for the damaged-state check waits for a person"
REL_BAD_DIR="$(rel_run_dir)"
REL_BAD_ID="$(basename "$REL_BAD_DIR")"
for rel_bad in empty array; do
  for rel_cmd in resume status stop abandon wait; do
    if [[ "$rel_bad" == empty ]]; then : >"$REL_BAD_DIR/state.json"; else printf '[]' >"$REL_BAD_DIR/state.json"; fi
    if [[ "$rel_cmd" == wait ]]; then driver wait --run "$REL_BAD_ID" --timeout 1; else driver "$rel_cmd" --run "$REL_BAD_ID"; fi
    assert_eq "2" "$DRIVER_RC" "$rel_cmd on a $rel_bad state.json is refused with exit 2"
    [[ "$DRIVER_OUT" != *"[implement-feature]"* ]] || fail "$rel_cmd on a $rel_bad state.json must not run as feature (got: $DRIVER_OUT)"
    if [[ "$rel_bad" == empty ]]; then
      assert_eq "0" "$(wc -c <"$REL_BAD_DIR/state.json" | tr -d ' ')" "$rel_cmd leaves an empty state.json empty"
    else
      assert_eq "[]" "$(<"$REL_BAD_DIR/state.json")" "$rel_cmd leaves an array state.json as it was"
    fi
  done
done
pass "resume, status, stop, abandon, and wait refuse an empty or non-object state.json without changing it"

finish_tests
