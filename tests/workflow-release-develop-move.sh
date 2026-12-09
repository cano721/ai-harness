#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — release 워크플로(#493·#925): develop이 움직여도 snapshot 릴리스·빠진 커밋 수 보고·ff 불가 sync 안내·이전 revalidate 런 resume·plan 프롬프트 단계 문구
# 실행: bash tests/run.sh workflow-release-develop-move
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

# 8. develop 이동(#925): 따라잡지 않고 prepare가 자른 snapshot을 릴리스한다. checks는 한 번만 돌고, 빠진 커밋 수를 보고한다.
# publish 전에 움직이는 경우: checks가 도는 동안 다른 사람이 develop에 push한다.
rel_repo rel_move_before
REL_MOVER="$DRIVER_TMP/move-before.sh"
printf '[ -f %q ] || { touch %q; %s; }\n' "$DRIVER_TMP/moved-before" "$DRIVER_TMP/moved-before" "$(move_develop_cmd other.txt moved)" >"$REL_MOVER"
snap_before="$(remote_ref refs/heads/develop)"
FAKE_CHECK="echo run >>$REL_CHECKS; bash $REL_MOVER" driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release finishes when develop moves before publish"
case ",$(run_state '.history | map(.from, .to) | join(",")')," in *",revalidate,"*) fail "the run does not go through revalidate" ;; esac
assert_eq "1" "$(wc -l <"$REL_CHECKS" | tr -d ' ')" "checks run once"
moved="$(remote_ref refs/heads/develop)"
[[ "$moved" != "$snap_before" ]] || fail "develop moved during the run"
if git --git-dir="$(remote_of)" merge-base --is-ancestor "$moved" refs/heads/release/v1.3.0; then fail "the pushed release branch does not carry the moved develop"; fi
assert_eq "$snap_before" "$(run_state .release.source_commit)" "the snapshot is the develop commit prepare cut"
assert_eq "$snap_before:1:publish" "$(run_state '.release.source_drift | "\(.source_commit):\(.behind):\(.node)"')" "the drift counts the commit develop gained before publish"
assert_contains "$DRIVER_OUT" "released snapshot ${snap_before:0:12}" "the done report names the snapshot commit"
assert_contains "$DRIVER_OUT" "1 commit(s) on origin/develop after it go to the next release" "the done report counts the missed commits"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "$snap_before" "the publish prompt carries the snapshot commit"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "1 commit(s) reached develop after it and are not in this release" "the publish prompt carries the missed commit count"
driver status
assert_contains "$DRIVER_OUT" "released snapshot ${snap_before:0:12}; 1 commit(s) on origin/develop after it go to the next release" "status shows the snapshot and the missed commits"
REL_PLAN_PR="$(<"$FAKE_LOG.plan.prompt")"
pass "release ships the snapshot when develop moves before publish"

# 단계 merge에서 원격 CI 중에 움직이는 경우: merge commit 병합·태그·기록까지 가고, sync는 ff 대신 merge commit 병합을 안내한다.
rel_repo rel_move_after '.' merge
main_before="$(remote_ref refs/heads/main)"
FAKE_ON_REMOTE_CI="$(move_develop_cmd other.txt moved)" driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a release finishes when develop moves before the merge"
case ",$(run_state '.history | map(.from, .to) | join(",")')," in *",revalidate,"*) fail "the merge-stage run does not go through revalidate" ;; esac
assert_eq "1" "$(wc -l <"$REL_CHECKS" | tr -d ' ')" "checks run once at stage merge"
assert_eq "1" "$(grep -c '^remote_ci ' "$FAKE_LOG")" "remote CI is checked once"
assert_contains "$(<"$FAKE_LOG")" "gh merge https://github.com/acme/app/pull/7 --merge" "the release is merged with a merge commit"
[[ -n "$(remote_ref refs/tags/v1.3.0)" ]] || fail "the release is tagged"
assert_file "$DRIVER_TMP/recorded-rel_move_after"
snap="$(run_state .release.source_commit)"
assert_eq "$snap:1:merge" "$(run_state '.release.source_drift | "\(.source_commit):\(.behind):\(.node)"')" "the drift is counted again before the merge"
assert_contains "$DRIVER_OUT" "released snapshot ${snap:0:12}, 1 commit(s) on origin/develop after it go to the next release" "the merge-stage report counts the missed commits"
assert_eq "false" "$(run_state .release.sync.fast_forward)" "develop cannot fast-forward to the release"
assert_contains "$(run_state .release.sync.command)" "gh pr create --base develop --head main" "sync leaves a main to develop pull request"
assert_contains "$(run_state .release.sync.command)" "gh pr merge <PR> --merge" "the sync pull request is merged with a merge commit"
assert_contains "$(run_state .release.sync.local_command)" "git merge --no-ff origin/main" "sync also leaves a plain git merge commit command"
assert_contains "$DRIVER_OUT" "gh pr create --base develop --head main" "the done report shows the sync pull request"
assert_contains "$DRIVER_OUT" "git merge --no-ff origin/main" "the done report shows the git merge command"
assert_eq "0" "$(grep -c 'gh pr create --base develop' "$FAKE_LOG" || true)" "the runner does not open the sync pull request"
assert_eq "feat: moved" "$(git --git-dir="$(remote_of)" log -1 --format=%s refs/heads/develop)" "origin/develop stays at the commit another person pushed"
assert_eq "$snap" "$(git --git-dir="$(remote_of)" rev-parse refs/heads/develop~1)" "the runner adds nothing to origin/develop"
assert_eq "$(remote_ref refs/heads/release/v1.3.0)" "$(remote_ref refs/heads/main)" "origin/main only moves by the release merge"
[[ "$main_before" != "$(remote_ref refs/heads/main)" ]] || fail "origin/main moved by the release merge"
REL_PLAN_MERGE="$(<"$FAKE_LOG.plan.prompt")"
pass "release ships the snapshot when develop moves before the merge and leaves a merge-commit sync"

# 9. 이전 버전 러너가 revalidate에서 멈춘 런(#925): resume은 따라잡지 않고 snapshot 그대로 publish로 간다.
rel_repo rel_legacy_reval
driver start --runtime codex --workflow release --version 1.3.0
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the legacy scenario starts from a finished stage pr run"
snap="$(run_state .release.source_commit)"
head_before="$(git -C "$DRIVER_REPO" rev-parse HEAD)"
legacy_state="$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"
jq '.node = "revalidate" | .status = "stopped" | del(.publish, .remote_ci, .release.source_drift, .release.pr_url, .release.stopped_because)
  | .history = ([.history[] | select(.from | IN("publish", "remote_ci") | not)] + [{from: "publish", outcome: "source_moved", to: "revalidate", at: "2026-01-01T00:00:00Z"}])' \
  "$legacy_state" >"$DRIVER_TMP/legacy.json" && mv "$DRIVER_TMP/legacy.json" "$legacy_state"
bash -c "$(move_develop_cmd other.txt moved)" >/dev/null 2>&1
: >"$FAKE_LOG"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run stopped at revalidate resumes to done"
assert_eq "revalidate:resumed_as_snapshot:publish" "$(run_state '[.history[] | select(.from == "revalidate")] | last | "\(.from):\(.outcome):\(.to)"')" "the legacy revalidate goes to publish"
assert_eq "$head_before" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "the resumed run does not catch up with develop"
assert_eq "1" "$(wc -l <"$REL_CHECKS" | tr -d ' ')" "the resumed run does not run the checks again"
assert_eq "$snap:1" "$(run_state '.release.source_drift | "\(.source_commit):\(.behind)"')" "the resumed run reports the missed commit"
assert_contains "$(<"$FAKE_LOG")" "publish " "the resumed run publishes"
pass "a run stopped at revalidate by an older driver resumes as a snapshot"

# 13. plan 프롬프트의 단계 문구(#554): $(case ...) 가 macOS /bin/bash 3.2에서 구문 오류를 내 문구가 깨졌다. 단계별 문장이 그대로 들어가야 한다.
assert_contains "$REL_PLAN_PR" "so the run stops at the pull request" "the pr stage plan prompt says the run stops at the pull request"
assert_contains "$REL_PLAN_MERGE" "merges it with a merge commit" "the merge stage plan prompt says it merges with a merge commit"
assert_contains "$REL_PLAN_PR" "The driver runs both once after the release commit" "the plan prompt says the checks run once"
case "$REL_PLAN_PR" in *"catches up"*) fail "the plan prompt no longer promises a catch-up" ;; esac
case "$REL_PLAN_PR$REL_PLAN_MERGE" in *"syntax error"* | *"esac)"* | *";;"*) fail "no plan prompt carries a shell syntax error or the unexpanded case text" ;; esac
if [[ -x /bin/bash ]] && [[ "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}')" == 3 ]]; then
  # PATH의 bash가 최신이어도 /bin/bash 3.2로 러너를 돌려, 사용자 macOS와 같은 조건으로 확인한다.
  mkdir -p "$DRIVER_TMP/bash32-shim"
  printf '#!/bin/sh\nexec /bin/bash "$@"\n' >"$DRIVER_TMP/bash32-shim/bash"
  chmod +x "$DRIVER_TMP/bash32-shim/bash"
  for lvl in "" merge; do
    rel_repo "rel_plan_b32_${lvl:-pr}" '.' "$lvl"
    PATH="$DRIVER_TMP/bash32-shim:$PATH" driver start --runtime codex --workflow release --version 1.3.0
    p32="$(<"$FAKE_LOG.plan.prompt")"
    case "$p32" in *"syntax error"* | *"esac)"* | *";;"*) fail "bash 3.2 plan prompt (${lvl:-pr}) has no syntax error or unexpanded case text" ;; esac
    if [[ -z "$lvl" ]]; then
      assert_contains "$p32" "so the run stops at the pull request" "bash 3.2 pr stage plan prompt wording"
    else
      assert_contains "$p32" "merges it with a merge commit" "bash 3.2 merge stage plan prompt wording"
    fi
  done
fi
pass "release plan prompt states the delivery stage"

finish_tests
