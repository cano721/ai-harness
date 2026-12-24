#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — merge 노드: notify 실패 인계·watch-target-ci 알림
# 실행: bash tests/run.sh workflow-merge-tci-watch
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"
# shellcheck source=tests/lib-merge-tci.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge-tci.sh"

# B3: notify에서 한 번 읽은 결과가 실패면 지금처럼 사람에게 넘기고 되돌리기 안내를 붙인다.
FAKE_TCI_ONCE=failed tci_run pm_tci_notify_fail "HM_TARGET_CI=notify"
assert_eq "20:user_decision:failed" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.target_ci.status)" "a failed merge CI read once goes to a person"
assert_contains "$(run_state '.findings | join(" ")')" "git revert" "the failure carries rollback instructions"
assert_eq "null" "$(run_state '.post_merge.target_ci.watcher // null')" "an observed failure starts no watcher"
pass "HM_TARGET_CI notify hands an observed failure to a person"

# B4: 분리 감시를 직접 실행한다. 실패는 ALERT·.alerts·데스크톱 알림(HM_DESKTOP_NOTIFY=0이면 끔), 런의 status는 그대로다.
tci_run pm_tci_watch
TCI_RUN_ID="$(run_state .run_id)"
: >"$NOTIFY_LOG"
FAKE_TCI_WATCH=failed HM_PLUGIN_ROOT="$TEST_TMP/no-plugin" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:done:failed:1" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.target_ci.status):$(run_state '.alerts | length')" "the watcher records the failure and an alert without changing the run status"
assert_contains "$(<"$(tci_dir)/progress.log")" "ALERT: CI on main for merge commit 1111111111111111111111111111111111111111 failed" "the failure is an ALERT line in progress.log"
assert_contains "$(run_state '.alerts[0].rollback_hint')" "git revert" "the alert carries rollback instructions"
assert_eq "" "$(cat "$NOTIFY_LOG")" "HM_DESKTOP_NOTIFY=0 sends no desktop notification"
driver status --run "$TCI_RUN_ID"
assert_contains "$DRIVER_OUT" "ALERT " "status shows the alert"
FAKE_TCI_WATCH=failed HM_DESKTOP_NOTIFY=1 HM_PLUGIN_ROOT="$TEST_TMP/no-plugin" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:2" "$DRIVER_RC:$(run_state '.alerts | length')" "a second failure adds another alert"
assert_contains "$(cat "$NOTIFY_LOG")" "merge commit 1111111111111111111111111111111111111111" "a desktop notification is sent when allowed and no issue can be opened"
FAKE_TCI_WATCH=passed PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:passed:2:done" "$DRIVER_RC:$(run_state .post_merge.target_ci.status):$(run_state '.alerts | length'):$(run_state .status)" "a passing result records passed without an alert"
pass "watch-target-ci alerts on a failed merge CI and leaves the finished run as it was"

# B5(#1070): 이슈 소스가 있으면 실패마다 사람 알림 대신 고칠 이슈를 연다(감시 큐 auto·우선 라벨). 데스크톱 알림은 보내지 않고,
# 같은 병합 커밋의 실패가 다시 와도 이슈를 하나만 둔다.
tci_run pm_tci_watch_issue
TCI_RUN_ID="$(run_state .run_id)"
# 테스트 origin은 insteadOf로 bare 저장소를 가리켜 어댑터가 GitHub 기본값을 못 얻는다 — 개인 로컬 이슈 소스 설정으로 준다.
mkdir -p "$DRIVER_TMP/data/issues"
printf '{"source":"github","repo":"acme/app"}\n' >"$DRIVER_TMP/data/issues/$(jq -r .project_id "$DRIVER_REPO/.ai-harness/harness.json").json"
TCI_GH_LOG="$TEST_TMP/tci-gh.log"
: >"$TCI_GH_LOG"
: >"$NOTIFY_LOG"
FAKE_TCI_WATCH=failed HM_DESKTOP_NOTIFY=1 HM_PLUGIN_ROOT="$ROOT" FAKE_ISSUE_LOG="$TCI_GH_LOG" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:done:https://github.com/acme/app/issues/91" "$DRIVER_RC:$(run_state .status):$(run_state '.alerts[0].issue')" "a failed merge CI opens an issue and records it on the alert"
assert_contains "$(cat "$TCI_GH_LOG")" "--label harness:auto --label priority:high" "the issue goes to the watch queue first"
assert_contains "$(cat "$TCI_GH_LOG.body")" "1111111111111111111111111111111111111111" "the issue names the merge commit"
assert_contains "$(cat "$TCI_GH_LOG.body")" "git revert" "the issue carries rollback instructions"
assert_contains "$(cat "$TCI_GH_LOG.body")" "## Acceptance criteria" "the issue has acceptance criteria for the watch queue"
assert_contains "$(<"$(tci_dir)/progress.log")" "ALERT: opened https://github.com/acme/app/issues/91" "the opened issue is logged"
assert_eq "" "$(cat "$NOTIFY_LOG")" "no desktop notification once an issue is opened"
FAKE_TCI_WATCH=failed HM_DESKTOP_NOTIFY=1 HM_PLUGIN_ROOT="$ROOT" FAKE_ISSUE_LOG="$TCI_GH_LOG" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:2:1" "$DRIVER_RC:$(run_state '.alerts | length'):$(grep -c '^issue create' "$TCI_GH_LOG" | tr -d ' ')" "a repeated failure of the same merge commit opens no second issue"
assert_eq "https://github.com/acme/app/issues/91" "$(run_state '.alerts[1].issue')" "the repeated alert points at the same issue"
assert_eq "" "$(cat "$NOTIFY_LOG")" "the repeated failure sends no desktop notification either"
pass "watch-target-ci opens one issue for a failed merge CI instead of notifying a person"

# B6(#1282): 감시 결과에 깨진 문자(U+FFFD)가 있으면 한 번 다시 돌린다. 계속 깨지면 unverified로 남기고 더 돌리지 않으며, 깨진 .out은 남기지 않는다.
tci_run pm_tci_watch_broken
TCI_RUN_ID="$(run_state .run_id)"
TCI_BREAK="printf '{\"status\":\"passed\",\"commit\":\"1111111111111111111111111111111111111111\",\"summary\":\"\\357\\277\\275\",\"failures\":[]}' >\"\$OUT\""
: >"$FAKE_LOG"
FAKE_BROKEN_NODE=post_merge_verify FAKE_BROKEN_SH="$TCI_BREAK" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:passed:2" "$DRIVER_RC:$(run_state .post_merge.target_ci.status):$(grep -c '^post_merge_verify ' "$FAKE_LOG")" "a watcher result broken once is read again ($DRIVER_OUT)"
: >"$FAKE_LOG"
FAKE_BROKEN_NODE=post_merge_verify FAKE_BROKEN_TIMES=9 FAKE_BROKEN_SH="$TCI_BREAK" HM_PLUGIN_ROOT="$TEST_TMP/no-plugin" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:unverified:done:2" "$DRIVER_RC:$(run_state .post_merge.target_ci.status):$(run_state .status):$(grep -c '^post_merge_verify ' "$FAKE_LOG")" "a watcher result that stays broken is unverified after two sessions ($DRIVER_OUT)"
assert_not_file "$(tci_dir)/post-merge-ci-watch.out"
assert_file "$(tci_dir)/post-merge-ci-watch.out.broken-2"
pass "watch-target-ci reads a broken result again once and records unverified when it stays broken"

# B7(#1368): 병합 커밋 CI가 GitHub 러너 미배정으로만 실패했으면 코드 실패가 아니다. 실패 job만 상한까지 다시 돌리고, 끝내 못 받으면
# 고칠 이슈 대신 미확인 알림을 남긴다. 런은 하나만 만들고 케이스마다 처음 상태로 되돌려 감시를 돌린다.
tci_run pm_tci_unassigned
TCI_RUN_ID="$(run_state .run_id)"
TCI_STATE="$(tci_dir)/state.json"
TCI_STATE_CLEAN="$TEST_TMP/tci-state-clean.json"
cp "$TCI_STATE" "$TCI_STATE_CLEAN"
printf '{"source":"github","repo":"acme/app"}\n' >"$DRIVER_TMP/data/issues/$(jq -r .project_id "$DRIVER_REPO/.ai-harness/harness.json").json"
tci_watch() { # jobs-per-attempt → 이어서 감시한다
  FAKE_TCI_JOBS="$1" HM_TARGET_CI_RERUN_POLL_SECONDS=0 HM_TARGET_CI_RERUN_POLL_RETRIES=4 HM_DESKTOP_NOTIFY=1 HM_PLUGIN_ROOT="$ROOT" \
    FAKE_ISSUE_LOG="$TCI_GH_LOG" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
}
tci_watch_fresh() { # jobs-per-attempt → 처음 상태에서 감시한다
  cp "$TCI_STATE_CLEAN" "$TCI_STATE"
  : >"$FAKE_LOG"
  : >"$TCI_GH_LOG"
  : >"$NOTIFY_LOG"
  : >"$(tci_dir)/progress.log"
  tci_watch "$1"
}
tci_count() { grep -c "$1" "$2" || true; } # pattern file
tci_result() { # → 종료 코드:런 status:target_ci status:env_reruns:alerts 수:재실행 수:연 이슈 수:데스크톱 알림 수
  printf '%s:%s:%s:%s:%s' "$DRIVER_RC" "$(run_state '[.status, .post_merge.target_ci.status, (.post_merge.target_ci.env_reruns // 0), (.alerts // [] | length)] | map(tostring) | join(":")')" \
    "$(tci_count '^gh run rerun ' "$FAKE_LOG")" "$(tci_count '^issue create' "$TCI_GH_LOG")" "$(tci_count . "$NOTIFY_LOG")"
}

# A1: 미배정 → 실패 job만 한 번 다시 돌려 통과.
tci_watch_fresh unassigned,passed
assert_eq "0:done:passed:1:0:1:0:0" "$(tci_result)" "an unassigned runner is rerun once and the passing result is recorded without an alert ($DRIVER_OUT)"
assert_contains "$(cat "$FAKE_LOG")" "gh run rerun 5151 --failed" "only the failed jobs of the failed run are rerun"
assert_contains "$(<"$(tci_dir)/progress.log")" "(1/2)" "the rerun and its limit are logged"
assert_eq "failed:passed" "$(jq -r .status "$(tci_dir)/post-merge-ci-watch.out"):$(jq -r .status "$(tci_dir)/post-merge-ci-watch-rerun-1.out")" "the second wait keeps the first result file"
pass "watch-target-ci reruns jobs that got no runner and records the pass"

# A7: 재실행 직후 옛 attempt가 잠시 보여도 새 결과로 세지 않는다. 끝내 안 보이면 재실행 실패로 다룬다.
FAKE_TCI_RERUN_LAG=2 tci_watch_fresh unassigned,passed
assert_eq "0:done:passed:1:0:1:0:0" "$(tci_result)" "the old attempt shown right after a rerun is not counted as a new result ($DRIVER_OUT)"
FAKE_TCI_RERUN_LAG=99 tci_watch_fresh unassigned,passed
assert_eq "0:done:unverified:1:1:1:0:1" "$(tci_result)" "a rerun that never shows up is unverified ($DRIVER_OUT)"
pass "watch-target-ci waits for the new attempt after a rerun"

# A2: 계속 미배정이면 상한(2)까지만 다시 돌리고, 감시를 다시 띄워도 횟수를 이어 센다.
tci_watch_fresh unassigned
assert_eq "0:done:unverified:2:1:2:0:1" "$(tci_result)" "a runner that never comes is unverified after two reruns and opens no issue ($DRIVER_OUT)"
assert_contains "$(run_state '.alerts[0].message')" "환경 미배정, 재실행 2회" "the alert names the cause and the rerun count"
assert_contains "$(<"$(tci_dir)/progress.log")" "환경 미배정, 재실행 2회" "the ALERT line names the cause and the rerun count"
assert_contains "$(cat "$NOTIFY_LOG")" "환경 미배정, 재실행 2회" "the desktop notification names the cause and the rerun count"
tci_watch unassigned
assert_eq "0:done:unverified:2:2:2:0:2" "$(tci_result)" "a watcher started again does not rerun past the limit ($DRIVER_OUT)"
pass "watch-target-ci stops at the rerun limit without opening an issue"

# A3·A4: 실제 실패가 섞였거나, 러너를 받은 뒤 취소됐거나, 판단할 수 없으면 예전처럼 코드 실패다.
for tci_kind in mixed assigned denied truncated; do
  tci_watch_fresh "$tci_kind"
  assert_eq "0:done:failed:0:1:0:1:0" "$(tci_result)" "$tci_kind jobs stay a code failure with one issue ($DRIVER_OUT)"
done
jq '.publish.pr_url = "https://bitbucket.org/acme/app/pull-requests/7"' "$TCI_STATE_CLEAN" >"$TCI_STATE_CLEAN.bb"
cp "$TCI_STATE_CLEAN" "$TCI_STATE_CLEAN.gh"
mv "$TCI_STATE_CLEAN.bb" "$TCI_STATE_CLEAN"
git -C "$DRIVER_REPO" config remote.origin.url "https://bitbucket.org/acme/app.git"
tci_watch_fresh unassigned
assert_eq "0:done:failed:0:1:0:1:0" "$(tci_result)" "a repository outside GitHub keeps the code failure path ($DRIVER_OUT)"
assert_eq "0" "$(tci_count '/jobs' "$FAKE_LOG")" "no GitHub jobs are read for a repository outside GitHub"
mv "$TCI_STATE_CLEAN.gh" "$TCI_STATE_CLEAN"
git -C "$DRIVER_REPO" config remote.origin.url "https://github.com/acme/app.git"
pass "watch-target-ci keeps real and undecidable failures as code failures"

# A5: 재실행 요청이 실패하면 미확인으로 알린다.
FAKE_RERUN_FAIL=1 tci_watch_fresh unassigned
assert_eq "0:done:unverified:0:1:1:0:1" "$(tci_result)" "a refused rerun is unverified and opens no issue ($DRIVER_OUT)"
assert_contains "$(run_state '.alerts[0].message')" "환경 미배정, 재실행 0회" "the alert says nothing was rerun"
# A6: 재실행 뒤 드러난 실제 실패는 고칠 이슈를 연다.
tci_watch_fresh unassigned,real
assert_eq "0:done:failed:1:1:1:1:0" "$(tci_result)" "a real failure after a rerun opens one issue ($DRIVER_OUT)"
pass "watch-target-ci alerts on a refused rerun and opens an issue for a real failure after one"

finish_tests
