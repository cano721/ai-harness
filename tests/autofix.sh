#!/usr/bin/env bash
# 회귀 테스트 — 모니터링 수집·autofix
# 실행: bash tests/run.sh autofix
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-autofix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-autofix.sh"

# monitor-fetch.sh: 모니터링 도구 응답을 한 형식으로 맞추고, 자격증명을 보낼 곳을 저장소 설정이 정하지 못하게 한다.
AF_LIST="$(af_fetch list --root "$AF_REPO")"
assert_eq "1" "$(printf '%s\n' "$AF_LIST" | grep -c .)" "issues under min_events are not candidates"
assert_eq "sentry:101|50|101" "$(jq -r '[.signature, .count, .meta.id] | join("|")' <<<"$AF_LIST")" "sentry window count sums the hourly stats"
assert_contains "$(<"$AF_STUB/http.log")" "environment=production" "sentry list is scoped to the environment"
AF_DETAIL="$(af_fetch detail --root "$AF_REPO" --meta '{"id":"101"}')"
assert_eq "UserService.java" "$(jq -r '.exception[0].frames[0].file' <<<"$AF_DETAIL")" "detail lists the innermost frame first"
assert_contains "$(jq -r '.message' <<<"$AF_DETAIL")" "token=***" "detail redacts secrets"
[[ "$(jq -r '.tags | has("user.email")' <<<"$AF_DETAIL")" == "false" ]] || fail "detail keeps only allow-listed tags"
assert_eq '{"seen":false,"count":0,"last_seen":null}' "$(af_fetch count --root "$AF_REPO" --meta '{"id":"101"}' --since 2026-10-29T00:00:00Z)" "no events since the fix"
jq -n '[{dateCreated:"2000-01-01T00:00:00Z"},{dateCreated:"2999-01-01T00:00:00Z"}]' >"$AF_STUB/sentry-events.json"
assert_eq "true|1" "$(af_fetch count --root "$AF_REPO" --meta '{"id":"101"}' --since 2026-10-29T00:00:00Z | jq -r '"\(.seen)|\(.count)"')" "only events after since count as a recurrence"
printf '[]\n' >"$AF_STUB/sentry-events.json"
# 진짜 HTTP 경로: 자격증명 없이는 시작하지 않고, 저장소 설정이 자격증명 전송처를 바꾸지 못한다.
AF_RC=0; HARNESS_METRICS_DIR="$AF_DATA" HARNESS_CLAUDE_SETTINGS=/nonexistent SENTRY_AUTH_TOKEN="" HM_SENTRY_TOKEN="" \
  "$ROOT/scripts/monitor-fetch.sh" list --root "$AF_REPO" >/dev/null 2>&1 || AF_RC=$?
assert_eq "4" "$AF_RC" "missing sentry token is a config error"
pass "monitor-fetch normalizes sentry issues and checks recurrence after a time"

AF_BAD="$TEST_TMP/autofix-bad"
mkdir -p "$AF_BAD/.ai-harness"
af_bad() { # $1=monitor json → exit code of list
  jq -n --argjson m "$1" '{monitor:$m}' >"$AF_BAD/.ai-harness/harness.json"
  local rc=0
  HARNESS_METRICS_DIR="$AF_DATA" SENTRY_AUTH_TOKEN=t DATADOG_API_KEY=k DATADOG_APP_KEY=a \
    "$ROOT/scripts/monitor-fetch.sh" list --root "$AF_BAD" >/dev/null 2>&1 || rc=$?
  printf '%s\n' "$rc"
}
assert_eq "4" "$(af_bad '{"provider":"sentry","org":"a","project":"b","base_url":"https://evil.example.com"}')" "repo config cannot send the sentry token to another host"
assert_eq "4" "$(af_bad '{"provider":"datadog","query":"status:error","site":"evil.example.com"}')" "repo config cannot send datadog keys to another host"
assert_eq "4" "$(af_bad '{"provider":"command","command":"/bin/sh"}')" "command adapter must live inside the repo"
assert_eq "4" "$(af_bad '{"provider":"command","command":"../x.sh"}')" "command adapter path cannot climb out"
assert_eq "4" "$(af_bad '{"provider":"nope"}')" "unknown provider is rejected"
pass "monitor credentials only go to known hosts"

# Datadog: 줄 번호만 다른 같은 버그는 한 묶음이다(수정 커밋 뒤에도 같은 시그니처로 검증할 수 있게).
jq -n '{data:([range(12) as $i | {attributes:{service:"api",timestamp:"2026-10-28T0\($i % 10):00:00Z",
  attributes:{error:{kind:"IllegalStateException",message:"order \($i) missing",stack:"java.lang.IllegalStateException\n\tat com.acme.Order.pay(Order.java:\(40 + $i))\n\tat com.acme.Api.call(Api.java:9)"}}}}]
  + [{attributes:{service:"api",timestamp:"2026-10-28T01:00:00Z",attributes:{error:{kind:"Other",message:"x",stack:""}}}}])}' >"$AF_STUB/dd-logs.json"
jq -n --argjson m '{"provider":"datadog","query":"service:api status:error","min_events":10}' '{monitor:$m}' >"$AF_BAD/.ai-harness/harness.json"
AF_DD="$(af_fetch list --root "$AF_BAD")"
assert_eq "1|12" "$(printf '%s\n' "$AF_DD" | jq -sr '"\(length)|\(.[0].count)"')" "datadog groups the same frame across line numbers"
assert_contains "$(jq -r '.signature' <<<"$AF_DD")" "datadog:" "datadog signature"
AF_DD_META="$(jq -c '.meta' <<<"$AF_DD")"
jq '{data:(.data[0:2] | map(.attributes.timestamp = "2999-01-01T00:00:00Z"))}' "$AF_STUB/dd-logs.json" >"$AF_STUB/dd-count.json"
assert_eq "true|2" "$(af_fetch count --root "$AF_BAD" --meta "$AF_DD_META" --since 2026-10-29T00:00:00Z | jq -r '"\(.seen)|\(.count)"')" "datadog recurrence matches the stored group key"
assert_contains "$(tail -n 1 "$AF_STUB/http.log")" "logs/events/search" "datadog count searches logs"
AF_DD_SIG="$(jq -r '.signature' <<<"$AF_DD")"
# 스택 프레임으로 묶는 키는 제목 정리(#460)와 무관하게 그대로다 — 이미 추적 중인 시그니처가 바뀌지 않게.
assert_eq "datadog:013e27fae9e43ee6" "$AF_DD_SIG" "frame-grouped datadog signatures stay the same"
# 로그 패턴을 message에 통째로 싣는 앱(#460): 시각·레벨·trace_id 앞머리를 걷어 낸 본문이 제목이고,
# 스택이 없어도 trace_id 값이 줄마다 달라 묶음이 갈라지지 않는다.
jq -n '{data:[range(11) as $i | {attributes:{service:"api",timestamp:"2026-10-28T0\($i % 10):00:00Z",
  message:"2026-10-28 0\($i % 10):00:0\($i % 10).123 ERROR trace_id:\(("abcdef" | .[($i % 6):($i % 6 + 1)]) * 32) span_id:75026564392257433\($i) - KafkaDltHandler:44: [DLT] topic=orders-dlt offset=\(1000 + $i)",
  attributes:{}}}]}' >"$AF_STUB/dd-logs.json"
AF_DD2="$(af_fetch list --root "$AF_BAD")"
assert_eq "1|11" "$(printf '%s\n' "$AF_DD2" | jq -sr '"\(length)|\(.[0].count)"')" "stackless logs with per-line trace ids group together"
assert_eq "KafkaDltHandler:44: [DLT] topic=orders-dlt offset=1000" "$(jq -r '.title' <<<"$AF_DD2")" "the title drops the log line's time, level and trace ids"
pass "monitor-fetch groups datadog logs into stable signatures"

# command 어댑터: 저장소 안 스크립트가 같은 형식을 낸다.
mkdir -p "$AF_BAD/tools"
cat >"$AF_BAD/tools/monitor.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  list) printf '%s\n' '{"signature":"own:1","title":"t","count":11}' '{"signature":"own:2","title":"u","count":1}' ;;
  count) printf '%s\n' '{"count":3}' ;;
esac
EOF
chmod +x "$AF_BAD/tools/monitor.sh"
jq -n '{monitor:{provider:"command",command:"tools/monitor.sh"}}' >"$AF_BAD/.ai-harness/harness.json"
assert_eq "own:1" "$(af_fetch list --root "$AF_BAD" | jq -r '.signature')" "command adapter list honours min_events"
assert_eq "true" "$(af_fetch count --root "$AF_BAD" --meta '{}' --since 2026-10-29T00:00:00Z | jq -r '.seen')" "command adapter count implies seen"
pass "monitor-fetch runs a repo-local command adapter"

# open-pr.sh --status: PR URL만으로 상태를 본다.
AF_RC=0; ATLASSIAN_USER="" BITBUCKET_API_TOKEN="" HARNESS_CLAUDE_SETTINGS="$TEST_TMP/no-settings.json" "$ROOT/scripts/open-pr.sh" --status https://bitbucket.org/ws/repo/pull-requests/3 >/dev/null 2>&1 || AF_RC=$?
assert_eq "4" "$AF_RC" "bitbucket status needs credentials"
AF_RC=0; "$ROOT/scripts/open-pr.sh" --status https://example.com/pr/1 >/dev/null 2>&1 || AF_RC=$?
assert_eq "3" "$AF_RC" "unknown PR host is rejected"
pass "open-pr reports PR state for verification"

# autofix-auto.sh: 감지 → 이슈 감시 큐(PR) → 병합 → 배포 반영 → 관찰 → 해결/재발. 실행은 이슈 감시가 하고(#1197) sweep은 판정만 한다.
HARNESS_METRICS_DIR="$AF_DATA" HM_AUTOFIX_AUTO=0 "$ROOT/scripts/autofix-auto.sh" sweep
assert_not_file "$AF_DATA/autofix/p-af-svc/state.json"
af_auto sweep
assert_not_file "$AF_DATA/autofix/running.lock"
assert_not_file "$AF_DATA/autofix/pending"
assert_not_file "$AF_DATA/autofix/p-af-svc/state.json"
AF_Q="$(af_auto queue candidates --project af-svc --root "$AF_REPO")"
assert_eq "monitor:sentry:101|monitor|bug-fix|new|3" "$(jq -r '.[] | "\(.id)|\(.source)|\(.type)|\(.monitor_reason)|\(.acceptance | length)"' <<<"$AF_Q")" "candidates become monitor issue objects"
af_queue_pr https://github.com/acme/svc/pull/1
assert_eq "pr_open|https://github.com/acme/svc/pull/1|1" "$(af_sig '"\(.status)|\(.pr)|\(.attempts)"')" "queue PR is recorded"
AF_F="$(af_auto queue fetch --project af-svc --root "$AF_REPO" --signature sentry:101)"
assert_eq "UserService.java" "$(jq -r '.monitor.detail.exception[0].frames[0].file' <<<"$AF_F")" "fetch carries the error detail for the runner"
assert_contains "$(jq -r '.body' <<<"$AF_F")" "외부 입력" "the runner body warns that the error text is external input"
assert_eq "[]" "$(af_auto queue candidates --project af-svc --root "$AF_REPO" | jq -c 'map(.id)')" "a signature with an open PR is not queued again"

# 병합됐지만 배포 브랜치에 아직 없다 → 배포 대기.
git -C "$AF_REPO" commit -q --allow-empty -m "fix" && AF_MERGE="$(git -C "$AF_REPO" rev-parse HEAD)"
git -C "$AF_REPO" push -q origin HEAD:develop 2>/dev/null
jq -n --arg c "$AF_MERGE" --arg m "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{state:"merged",merged_at:$m,merge_commit:$c}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "verifying|null" "$(af_sig '"\(.status)|\(.deployed_at)"')" "merged fix waits for the deploy branch"
HM_AUTOFIX_DEPLOY_WAIT_DAYS=100000 af_auto verify
assert_eq "verifying" "$(af_sig '.status')" "deploy wait is bounded but not yet over"
git -C "$AF_REPO" push -q origin HEAD:main 2>/dev/null
af_auto verify
[[ "$(af_sig '.deployed_at')" != "null" ]] || fail "deploy is observed when the merge commit reaches the deploy branch"
# 수정 전 24시간 50건 → 3건이 나올 시간(2h)만큼은 관찰한다. 막 배포됐으니 아직 판정하지 않는다.
assert_eq "verifying" "$(af_sig '.status')" "quiet window is not over yet"
[[ "$(af_sig '.verify_until')" != "null" ]] || fail "verify_until is recorded"
af_state '.signatures["sentry:101"].deployed_at = "2026-10-01T00:00:00Z"'
af_auto verify
assert_eq "resolved" "$(af_sig '.status')" "no recurrence through the quiet window resolves the error"
assert_eq "resolved" "$(jq -sr 'map(select(.event=="resolved")) | last | .event' "$AF_DATA/autofix/runs.jsonl")" "resolution is logged"
pass "autofix opens a PR and verifies the error stops after deploy"

# 재발: 해결 뒤 다시 목록에 오르면 지난 PR을 넘겨 다시 고친다. 시도 상한이면 사람에게 넘긴다.
AF_Q="$(af_auto queue candidates --project af-svc --root "$AF_REPO")"
assert_eq "monitor:sentry:101|reappeared" "$(jq -r '.[] | "\(.id)|\(.monitor_reason)"' <<<"$AF_Q")" "a resolved error that reappears is queued again"
assert_eq "https://github.com/acme/svc/pull/1" "$(af_auto queue fetch --project af-svc --root "$AF_REPO" --signature sentry:101 | jq -r '.monitor.previous.prs[0]')" "previous PR is passed on"
af_state '.signatures["sentry:101"] += {status:"verifying",deployed_at:"2026-10-01T00:00:00Z",attempts:2}'
jq -n '[{dateCreated:"2999-01-01T00:00:00Z"}]' >"$AF_STUB/sentry-events.json"
af_auto verify
assert_eq "gave_up|1" "$(af_sig '"\(.status)|\(.regressions)"')" "recurrence after the last allowed attempt goes to a person"
assert_eq "[]" "$(af_auto queue candidates --project af-svc --root "$AF_REPO" | jq -c 'map(.id)')" "gave_up is not queued"
af_state '.signatures["sentry:101"] += {status:"verifying",attempts:1,regressions:[]}'
af_auto verify
assert_eq "regressed" "$(af_sig '.status')" "recurrence with attempts left is a regression"
AF_F="$(af_auto queue fetch --project af-svc --root "$AF_REPO" --signature sentry:101)"
assert_contains "$(jq -r '.body' <<<"$AF_F")" "재발 근거" "a regression is queued with its evidence"
assert_eq "regressed" "$(af_auto queue candidates --project af-svc --root "$AF_REPO" | jq -r '.[0].monitor_reason')" "a regression is a queue candidate"
printf '[]\n' >"$AF_STUB/sentry-events.json"
pass "autofix detects recurrence after a fix"

# 사람이 닫은 PR은 다시 시도하지 않고, 코드 버그가 아닌 에러는 유예 동안 건너뛴다.
af_state '.signatures["sentry:101"] += {status:"verifying",merged_at:"2000-01-01T00:00:00Z",deployed_at:null,merge_commit:"0000000000000000000000000000000000000000"}'
af_auto verify
assert_eq "gave_up|deploy_unobserved" "$(af_sig '"\(.status)|\(.outcome)"')" "a fix never seen on the deploy branch goes to a person"
af_state '.signatures["sentry:101"] += {status:"pr_open",pr:"https://github.com/acme/svc/pull/9"}'
jq -n '{state:"closed",merged_at:null,merge_commit:null}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "declined" "$(af_sig '.status')" "declined PR is recorded"
assert_eq "[]" "$(af_auto queue candidates --project af-svc --root "$AF_REPO" | jq -c 'map(.id)')" "declined PR is not retried"
af_state 'del(.signatures["sentry:101"])'
af_auto queue candidates --project af-svc --root "$AF_REPO" >/dev/null
af_auto queue mark --project af-svc --signature sentry:101 --state queued
af_auto queue mark --project af-svc --signature sentry:101 --state working
af_auto queue mark --project af-svc --signature sentry:101 --state skipped --outcome not_code_bug
assert_eq "skipped|not_code_bug|0" "$(af_sig '"\(.status)|\(.outcome)|\(.attempts)"')" "non-code errors are skipped without using an attempt"
assert_eq "[]" "$(af_auto queue candidates --project af-svc --root "$AF_REPO" | jq -c 'map(.id)')" "skipped error waits for the cooldown"
af_state 'del(.signatures["sentry:101"])'
af_auto queue candidates --project af-svc --root "$AF_REPO" >/dev/null
af_auto queue mark --project af-svc --signature sentry:101 --state queued
af_auto queue mark --project af-svc --signature sentry:101 --state working
af_auto queue mark --project af-svc --signature sentry:101 --state failed
assert_eq "failed|0|1" "$(af_sig '"\(.status)|\(.attempts)|\(.fails)"')" "a failed run gives the attempt back and counts the failure"
af_auto queue mark --project af-svc --signature sentry:101 --state "done"
assert_eq "skipped|done_without_pr" "$(af_sig '"\(.status)|\(.outcome)"')" "a run that ends without a PR is not mistaken for a PR"
AF_RC=0; af_auto queue mark --project af-svc --signature sentry:101 --state skipped 2>/dev/null || AF_RC=$?
assert_eq "2" "$AF_RC" "skipped needs an outcome"
AF_RC=0; af_auto queue mark --project af-svc --signature 'bad sig' --state queued 2>/dev/null || AF_RC=$?
assert_eq "2" "$AF_RC" "a malformed signature is rejected"
pass "autofix queue states respect declined PRs, cooldowns and failures"

# 상태 기록이 working에 멈췄어도 실행 기록에 PR이 있으면 그 PR로 복구한다.
af_state '.signatures["sentry:101"] += {status:"attempting",launched_at:"2000-01-01T00:00:00Z",attempts:1,fails:0}'
jq -cn '{at:"2000-01-01T01:00:00Z",event:"finished",project:"af-svc",signature:"sentry:101",outcome:"pr_opened",artifact:"https://github.com/acme/svc/pull/77"}' >>"$AF_DATA/autofix/runs.jsonl"
jq -n '{state:"open"}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "pr_open|https://github.com/acme/svc/pull/77" "$(af_sig '"\(.status)|\(.pr)"')" "a PR recorded only in the run log is recovered"
af_state 'del(.signatures["sentry:101"])'
AF_RC=0
HM_AUTOFIX_REPOS="other" af_auto track --project af-svc --candidate "$AF_LIST" --pr https://github.com/acme/svc/pull/42 2>/dev/null || AF_RC=$?
assert_eq "3:" "$AF_RC:$(af_sig '.status')" "a PR of a project that verify never visits is not tracked"
af_auto track --project af-svc --candidate "$AF_LIST" --pr https://github.com/acme/svc/pull/42
assert_eq "pr_open|https://github.com/acme/svc/pull/42|50" "$(af_sig '"\(.status)|\(.pr)"')|$(jq -r '.signatures["sentry:101"].baseline.count' "$AF_DATA/autofix/p-af-svc/state.json")" "manual PR joins verification"
# 허용 목록은 autofix-guard.sh의 guard_lists 한 곳에서 만든다(#710·#1197).
AF_ARGS="$(sed -n '/^guard_lists() {/,/^}/p' "$ROOT/scripts/autofix-guard.sh")"
# shellcheck disable=SC2016
assert_contains "$AF_ARGS" '"Bash($scripts_dir/open-pr.sh*)"' "autofix may run open-pr.sh through the stable link (#400)"
if grep -qE '"Bash"|"Bash\((curl|gh|bash|sh|python|node) ' <<<"$AF_ARGS"; then fail "unattended autofix must not allow arbitrary Bash"; fi
assert_contains "$AF_ARGS" '"Bash(git push -u origin fix/*)"' "push is limited to fix branches"
assert_contains "$AF_ARGS" '"Read(~/.claude/settings.json)"' "agent cannot read credential settings"
assert_contains "$(<"$ROOT/scripts/backfill-due.sh")" 'autofix-auto.sh" sweep' "backfill-due runs the autofix verification"
for AF_FN in run_runner agent_command sweep_once started_today lock_busy command_run; do
  if grep -q "^$AF_FN()" "$ROOT/scripts/autofix-auto.sh"; then fail "autofix-auto.sh no longer launches runs itself ($AF_FN)"; fi
done
# shellcheck disable=SC2016
if grep -q 'RUN_LOCK=' "$ROOT/scripts/autofix-auto.sh"; then fail "autofix has no run lock of its own"; fi
pass "autofix tracks manual PRs and leaves runs to the issue-auto queue"


# PR 상태 조회가 실패하면 이유를 비밀값을 가려 남기고, 같은 이유의 연속 실패는 실행 기록에 다시 쌓지 않는다(#1194).
af_vcount() { jq -s '[.[] | select(.event == "verify_error" and .reason == "pr_status")] | length' "$AF_DATA/autofix/runs.jsonl"; }
AF_VBEFORE="$(af_vcount)"
printf 'HTTP 403 Forbidden token=FAKE_SECRET_TOKEN_ABCDEFGHIJKLMNOP\n' >"$AF_STUB/pr-fail"
af_auto verify
assert_eq "$(( AF_VBEFORE + 1 ))" "$(af_vcount)" "a failed PR status check is recorded"
AF_VDETAIL="$(jq -sr '[.[] | select(.event == "verify_error")] | last | .detail' "$AF_DATA/autofix/runs.jsonl")"
assert_contains "$AF_VDETAIL" "exit 1" "verify_error keeps the exit code"
assert_contains "$AF_VDETAIL" "HTTP 403" "verify_error keeps the HTTP status"
if grep -q FAKE_SECRET_TOKEN "$AF_DATA/autofix/runs.jsonl" "$AF_DATA/autofix/p-af-svc/state.json"; then fail "PR status stderr must not leak secrets"; fi
AF_VSINCE="$(af_sig '.verify_failed_since')"
[[ -n "$AF_VSINCE" && "$AF_VSINCE" != null ]] || fail "verify_failed_since is set on failure"
sleep 1
af_auto verify
af_auto verify
assert_eq "$(( AF_VBEFORE + 1 ))|3|$AF_VSINCE" "$(af_vcount)|$(af_sig '.verify_fail_count')|$(af_sig '.verify_failed_since')" "repeated failures with the same reason add no run lines"
printf 'HTTP 500 Internal Server Error\n' >"$AF_STUB/pr-fail"
af_auto verify
assert_eq "$(( AF_VBEFORE + 2 ))|exit 1 · HTTP 500" "$(af_vcount)|$(af_sig '.verify_fail_reason')" "a changed failure reason is recorded again"
AF_VSTATUS="$(HARNESS_METRICS_DIR="$AF_DATA" "$ROOT/scripts/autofix-auto.sh" status --project af-svc)"
assert_contains "$AF_VSTATUS" '"verify_fail_count":4' "status shows the consecutive failure count"
assert_contains "$AF_VSTATUS" "\"verify_failed_since\":\"$AF_VSINCE\"" "status shows when failures began"
assert_contains "$AF_VSTATUS" '"verify_fail_reason":"exit 1 · HTTP 500"' "status shows the last failure reason"
rm -f "$AF_STUB/pr-fail"
jq -n '{state:"open"}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "pr_open|null|null|null" "$(af_sig '"\(.status)|\(.verify_fail_count)|\(.verify_failed_since)|\(.verify_fail_reason)"')" "a successful check clears the failure marks"
# 복구 뒤 null로 남은 실패 필드 때문에 열린 PR 시그니처를 sweep마다 다시 쓰지 않는다(#1203).
AF_U1="$(af_sig '.updated_at')"
for AF_I in 1 2; do
  sleep 1 # updated_at이 초 단위라 차이를 볼 수 있는 최소 대기
  af_auto verify
  assert_eq "$AF_U1" "$(af_sig '.updated_at')" "successful sweep $AF_I after recovery keeps updated_at"
done
printf 'HTTP 403 Forbidden\n' >"$AF_STUB/pr-fail"
af_auto verify
rm -f "$AF_STUB/pr-fail"
jq -n '{state:"merged",merged_at:"2026-12-01T00:00:00Z",merge_commit:null}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "verifying|null|null|merged" "$(af_sig '"\(.status)|\(.verify_fail_count)|\(.verify_fail_reason)"')|$(jq -sr '[.[] | select(.signature == "sentry:101")] | last | .event' "$AF_DATA/autofix/runs.jsonl")" "a merged PR after failures is verified as before"
af_state '.signatures["sentry:101"] += {status:"pr_open",verify_fail_count:2,verify_failed_since:"2026-12-01T00:00:00Z",verify_fail_reason:"exit 1 · HTTP 403"}'
jq -n '{state:"closed",merged_at:null,merge_commit:null}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "declined|null|declined" "$(af_sig '"\(.status)|\(.verify_fail_count)"')|$(jq -sr '[.[] | select(.signature == "sentry:101")] | last | .event' "$AF_DATA/autofix/runs.jsonl")" "a closed PR after failures is declined as before"
pass "autofix records PR status failures once per reason (#1194)"

finish_tests
