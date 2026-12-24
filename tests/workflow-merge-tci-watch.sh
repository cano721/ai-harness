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

# B7(#1366): 병합 커밋 CI 실패가 환경 미배정(runner를 받지 못한 cancelled job + 집계 job 실패)뿐이면 고칠 이슈도 알림도 없이 재실행 필요만 남긴다.
# FAKE_CI_JOBS를 주면 가짜 gh가 실패 run 987654321과 그 job 목록을 답한다.
TCI_JOBS_ENV="$TEST_TMP/jobs-env.json"
cat >"$TCI_JOBS_ENV" <<'EOF'
{"jobs":[
  {"name":"macos (1)","conclusion":"cancelled","runner_name":null,"started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:10:00Z"},
  {"name":"linux (1)","conclusion":"success","runner_name":"GitHub Actions 3","started_at":"2026-12-01T00:00:00Z","completed_at":"2026-12-01T00:05:00Z"},
  {"name":"test","conclusion":"failure","runner_name":"GitHub Actions 5","started_at":"2026-12-01T00:10:05Z","completed_at":"2026-12-01T00:10:20Z"}]}
EOF
tci_issue_source() { # 테스트 origin은 어댑터가 GitHub로 보지 못한다 — 개인 로컬 이슈 소스 설정(B5와 같다)
  mkdir -p "$DRIVER_TMP/data/issues"
  printf '{"source":"github","repo":"acme/app"}\n' >"$DRIVER_TMP/data/issues/$(jq -r .project_id "$DRIVER_REPO/.ai-harness/harness.json").json"
}
tci_issues() { grep -c '^issue create' "$TCI_GH_LOG" || true; }
tci_run pm_tci_watch_env
TCI_RUN_ID="$(run_state .run_id)"
tci_issue_source
: >"$TCI_GH_LOG"; : >"$NOTIFY_LOG"
FAKE_CI_JOBS="$TCI_JOBS_ENV" FAKE_TCI_WATCH=failed HM_DESKTOP_NOTIFY=1 HM_PLUGIN_ROOT="$ROOT" FAKE_ISSUE_LOG="$TCI_GH_LOG" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the watcher leaves the run status"
assert_eq 0 "$(tci_issues)" "an unassigned-runner failure opens no issue"
assert_eq 0 "$(run_state '.alerts // [] | length')" "an unassigned-runner failure records no alert"
assert_eq "" "$(cat "$NOTIFY_LOG")" "an unassigned-runner failure sends no desktop notification"
assert_eq "runner_unassigned:true" "$(run_state '.post_merge.target_ci | "\(.environment):\(.rerun_needed)"')" "the result marks the runner as unassigned and a rerun as needed"
assert_contains "$(run_state '.post_merge.target_ci | tojson')" "987654321" "the result carries the failed run id"
assert_contains "$(<"$(tci_dir)/progress.log")" "gh run rerun 987654321 --failed" "progress.log names the rerun command"
pass "watch-target-ci records a rerun need instead of an issue for an unassigned-runner failure (#1366)"

# B8(#1366): 동기 post_merge_verify는 되돌리기 안내 대신 재실행 명령과 resume을 안내하고 incomplete로 멈춘다. resume에서 다시 확인한다.
FAKE_CI_JOBS="$TCI_JOBS_ENV" FAKE_TCI_WATCH=failed HM_PLUGIN_ROOT="$ROOT" tci_run pm_tci_sync_env
assert_eq "30:incomplete" "$DRIVER_RC:$(run_state .status)" "an unassigned-runner failure stops as incomplete"
assert_contains "$DRIVER_OUT" "gh run rerun 987654321 --failed" "the stop message names the rerun command"
assert_contains "$DRIVER_OUT" "resume" "the stop message says to resume"
[[ "$DRIVER_OUT $(run_state '.findings // [] | join(" ")')" != *"git revert"* ]] || fail "an unassigned-runner failure suggests no rollback"
TCI_RUN_ID="$(run_state .run_id)"
FAKE_TCI_WATCH=passed HM_PLUGIN_ROOT="$ROOT" DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver resume --run "$TCI_RUN_ID"
assert_eq "0:done:passed" "$DRIVER_RC:$(run_state .status):$(run_state .post_merge.target_ci.status)" "resume reads the rerun CI again"
pass "post_merge_verify asks for a rerun instead of a rollback for an unassigned-runner failure (#1366)"

# B9(#1366): 실제 job 실패가 섞이면(미배정보다 먼저 시작, 또는 뒤에 시작해 집계 job까지 실패) 코드 실패라 이슈 하나를 연다.
TCI_JOBS_MIX_EARLY="$TEST_TMP/jobs-mix-early.json"
jq '.jobs[1] |= (.conclusion = "failure")' "$TCI_JOBS_ENV" >"$TCI_JOBS_MIX_EARLY"
TCI_JOBS_MIX_LATE="$TEST_TMP/jobs-mix-late.json"
jq '.jobs[1] |= (.name = "lint" | .conclusion = "failure" | .started_at = "2026-12-01T00:10:05Z" | .completed_at = "2026-12-01T00:10:20Z")
  | .jobs[2] |= (.started_at = "2026-12-01T00:10:25Z" | .completed_at = "2026-12-01T00:10:35Z")' "$TCI_JOBS_ENV" >"$TCI_JOBS_MIX_LATE"
for mix in early late; do
  jobs="$TCI_JOBS_MIX_EARLY"; [[ "$mix" == early ]] || jobs="$TCI_JOBS_MIX_LATE"
  tci_run "pm_tci_watch_mix_$mix"
  TCI_RUN_ID="$(run_state .run_id)"
  tci_issue_source
  : >"$TCI_GH_LOG"
  FAKE_CI_JOBS="$jobs" FAKE_TCI_WATCH=failed HM_PLUGIN_ROOT="$ROOT" FAKE_ISSUE_LOG="$TCI_GH_LOG" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
  assert_eq "0:1:1" "$DRIVER_RC:$(tci_issues):$(run_state '.alerts // [] | length')" "a $mix real failure mixed with unassigned jobs opens one issue"
done
pass "watch-target-ci treats real failures mixed with unassigned jobs as code failures (#1366)"

# B10(#1366): 플러그인이 없으면 환경 판별 없이 지금처럼 실패로 처리한다.
tci_run pm_tci_watch_noplugin
TCI_RUN_ID="$(run_state .run_id)"
FAKE_CI_JOBS="$TCI_JOBS_ENV" FAKE_TCI_WATCH=failed HM_PLUGIN_ROOT="$TEST_TMP/no-plugin" PATH="$NOTIFY_BIN:$PATH" driver watch-target-ci --run "$TCI_RUN_ID"
assert_eq "0:failed:1:null" "$DRIVER_RC:$(run_state .post_merge.target_ci.status):$(run_state '.alerts | length'):$(run_state '.post_merge.target_ci.environment // null')" "without the plugin the failure is alerted as before"
pass "watch-target-ci keeps the failure path without the plugin (#1366)"

finish_tests
