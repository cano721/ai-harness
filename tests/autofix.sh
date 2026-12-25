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
# 시그니처별 실패의 예는 404다 — 403은 #1311부터 시그니처가 아니라 호스트 단위 실패라 아래 블록이 본다.
af_vcount() { jq -s '[.[] | select(.event == "verify_error" and .reason == "pr_status")] | length' "$AF_DATA/autofix/runs.jsonl"; }
AF_VBEFORE="$(af_vcount)"
printf 'HTTP 404 Not Found token=FAKE_SECRET_TOKEN_ABCDEFGHIJKLMNOP\n' >"$AF_STUB/pr-fail"
af_auto verify
assert_eq "$(( AF_VBEFORE + 1 ))" "$(af_vcount)" "a failed PR status check is recorded"
AF_VDETAIL="$(jq -sr '[.[] | select(.event == "verify_error")] | last | .detail' "$AF_DATA/autofix/runs.jsonl")"
assert_contains "$AF_VDETAIL" "exit 1" "verify_error keeps the exit code"
assert_contains "$AF_VDETAIL" "HTTP 404" "verify_error keeps the HTTP status"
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
printf 'HTTP 404 Not Found\n' >"$AF_STUB/pr-fail"
af_auto verify
rm -f "$AF_STUB/pr-fail"
jq -n '{state:"merged",merged_at:"2026-12-01T00:00:00Z",merge_commit:null}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "verifying|null|null|merged" "$(af_sig '"\(.status)|\(.verify_fail_count)|\(.verify_fail_reason)"')|$(jq -sr '[.[] | select(.signature == "sentry:101")] | last | .event' "$AF_DATA/autofix/runs.jsonl")" "a merged PR after failures is verified as before"
af_state '.signatures["sentry:101"] += {status:"pr_open",verify_fail_count:2,verify_failed_since:"2026-12-01T00:00:00Z",verify_fail_reason:"exit 1 · HTTP 404"}'
jq -n '{state:"closed",merged_at:null,merge_commit:null}' >"$AF_STUB/pr-state.json"
af_auto verify
assert_eq "declined|null|declined" "$(af_sig '"\(.status)|\(.verify_fail_count)"')|$(jq -sr '[.[] | select(.signature == "sentry:101")] | last | .event' "$AF_DATA/autofix/runs.jsonl")" "a closed PR after failures is declined as before"
pass "autofix records PR status failures once per reason (#1194)"

# PR 호스트에 닿지 않으면(네트워크 오류·403) 시그니처마다가 아니라 호스트 단위로 한 줄만 남기고 나머지 조회를 건너뛴다(#1311).
AF_HOSTS="$AF_DATA/autofix/pr-hosts.json"
AF_RUNS="$AF_DATA/autofix/runs.jsonl"
AF_SVC=https://bitbucket.org/acme/svc/pull-requests
af_lines() { wc -l <"$AF_RUNS" | tr -d ' '; }
af_hcount() { jq -s '[.[] | select(.event == "pr_host_unreachable")] | length' "$AF_RUNS"; }
af_calls() { if [[ -f "$AF_STUB/pr-calls.log" ]]; then wc -l <"$AF_STUB/pr-calls.log" | tr -d ' '; else echo 0; fi; }
af_fail() { # $1=stderr [$2=종료 코드] [$3=실패할 URL 부분 문자열]
  printf '%s\n' "$1" >"$AF_STUB/pr-fail"
  printf '%s' "${2:-1}" >"$AF_STUB/pr-fail-rc"
  printf '%s' "${3:-}" >"$AF_STUB/pr-fail-match"
}
af_ok() { rm -f "$AF_STUB/pr-fail" "$AF_STUB/pr-fail-rc" "$AF_STUB/pr-fail-match"; }
af_hstatus() { # $1=HM_AUTOFIX_REPOS, 나머지는 status 인자
  local allow="$1"
  shift
  HARNESS_METRICS_DIR="$AF_DATA" HM_AUTOFIX_REPOS="$allow" "$ROOT/scripts/autofix-auto.sh" status "$@" | jq -c 'select(.kind == "pr_host")'
}
af_sweep() { rm -f "$AF_STUB/pr-calls.log"; af_auto sweep; }
af_open3() {
  af_state '.signatures = ([1,2,3] | map({key:"sentry:h\(.)", value:{status:"pr_open", pr:"'"$AF_SVC"'/\(.)", updated_at:"2026-12-01T00:00:00Z"}}) | from_entries)'
}
jq -n '{state:"open"}' >"$AF_STUB/pr-state.json"
af_open3
AF_SIGS="$(jq -cS '.signatures' "$AF_DATA/autofix/p-af-svc/state.json")"
AF_L0="$(af_lines)"
af_fail 'curl: (28) Connection timed out' 28
af_sweep
assert_eq "$((AF_L0 + 1))|1" "$(af_lines)|$(af_calls)" "an unreachable host adds one line and stops after one PR lookup"
assert_eq "pr_host_unreachable|bitbucket.org|false|false" "$(tail -n 1 "$AF_RUNS" | jq -r '[.event, .host, has("project"), has("signature")] | map(tostring) | join("|")')" "the line belongs to the host"
assert_eq "$AF_SIGS" "$(jq -cS '.signatures' "$AF_DATA/autofix/p-af-svc/state.json")" "signatures are untouched while the host is down"
AF_HSINCE="$(jq -r '.hosts["bitbucket.org"].since' "$AF_HOSTS")"
sleep 1 # since가 초 단위라 유지되는지 볼 수 있는 최소 대기
af_fail 'Bitbucket PR 조회 실패 (HTTP 403)' 5; af_sweep
assert_eq "1" "$(af_calls)" "a 403 skips the other PRs of the same repository"
af_fail 'curl: (28) Connection timed out' 28; af_sweep
af_fail 'curl: (6) Could not resolve host: api.bitbucket.org' 6; af_sweep
assert_contains "$(jq -r '.hosts["bitbucket.org"].reason' "$AF_HOSTS")" "curl: (6)" "the host keeps the latest reason"
af_fail 'Bitbucket PR 조회 실패 (HTTP 403)' 5; af_sweep
assert_eq "$((AF_L0 + 1))|$AF_HSINCE|exit 5 · HTTP 403" "$(af_lines)|$(jq -r '.hosts["bitbucket.org"] | "\(.since)|\(.reason)"' "$AF_HOSTS")" "alternating reasons are one outage"
AF_HLINE="$(af_hstatus af-svc)"
assert_eq "1|false" "$(grep -c . <<<"$AF_HLINE")|$(jq 'has("signature")' <<<"$AF_HLINE")" "status shows one host line"
assert_contains "$AF_HLINE" "PR 호스트에 닿지 않음 (since $AF_HSINCE)" "status says since when"
assert_eq "bitbucket.org" "$(af_hstatus af-svc --project af-svc | jq -r '.host')" "status --project shows the host its PRs use"
assert_eq "" "$(af_hstatus 'af-svc other' --project other)" "status --project hides hosts the project does not use"
pass "an unreachable PR host is recorded once, not per signature (#1311)"

# 복구하면 표시가 풀리고 조회가 재개된다. 시그니처별 실패는 #1194 규칙 그대로이고, 다시 끊기면 새 한 줄이 남는다.
af_ok; af_sweep
assert_eq "$((AF_L0 + 1))|3|0|" "$(af_lines)|$(af_calls)|$(jq '.hosts | length' "$AF_HOSTS")|$(af_hstatus af-svc)" "recovery clears the mark and checks every PR again"
af_fail 'Bitbucket PR 조회 실패 (HTTP 500)' 5; af_sweep; af_sweep
assert_eq "$((AF_L0 + 4))|3|2" "$(af_lines)|$(af_calls)|$(af_sig '.verify_fail_count' sentry:h1)" "a reachable host still records failures per signature once per reason"
af_fail 'curl: (7) Failed to connect' 7; af_sweep
assert_eq "$((AF_L0 + 5))|2" "$(af_lines)|$(af_sig '.verify_fail_count' sentry:h1)" "a new outage adds one new line"
pass "PR lookups resume when the host answers again (#1311)"

# 403은 그 저장소만 막는다: 같은 호스트의 다른 저장소는 계속 판정하고, 반복해도 줄이 늘지 않는다. verifying 판정도 멈추지 않는다.
af_ok; af_sweep
af_open3
af_state '.signatures["sentry:web1"] = {status:"pr_open", pr:"https://bitbucket.org/acme/web/pull-requests/9"}'
jq -n '{state:"merged",merged_at:"2026-12-01T00:00:00Z",merge_commit:null}' >"$AF_STUB/pr-state.json"
AF_H0="$(af_hcount)"
af_fail 'Bitbucket PR 조회 실패 (HTTP 403)' 5 /acme/svc/
af_sweep
assert_eq "verifying|pr_open|2" "$(af_sig '.status' sentry:web1)|$(af_sig '.status' sentry:h1)|$(af_calls)" "another repository on the host is still judged"
jq -n '{state:"open"}' >"$AF_STUB/pr-state.json"
af_state '.signatures["sentry:web2"] = {status:"pr_open", pr:"https://bitbucket.org/acme/web/pull-requests/10"}'
af_sweep; af_sweep
assert_eq "$((AF_H0 + 1))|[\"acme/svc\"]" "$(af_hcount)|$(jq -c '.hosts["bitbucket.org"].repos' "$AF_HOSTS")" "a blocked repository adds no more lines"
af_state '.signatures["sentry:v"] = {status:"verifying", merged_at:"2026-01-01T00:00:00Z", deployed_at:"2026-01-01T00:00:00Z", baseline:{count:0,window_hours:24}, meta:{id:"101"}}'
af_fail 'curl: (28) Connection timed out' 28
af_sweep
assert_eq "resolved" "$(af_sig '.status' sentry:v)" "verification continues while the PR host is down"
pass "a 403 blocks one repository and verification continues (#1311)"

# PR이 더는 그 호스트를 가리키지 않으면 status가 바로 숨기고 verify가 상태 파일에서 지운다.
assert_contains "$(af_hstatus af-svc)" '"host":"bitbucket.org"' "the host is shown while its PRs are open"
assert_eq "" "$(af_hstatus '')" "a project taken off the target list no longer shows its host"
af_state '.signatures = {}'
assert_eq "" "$(af_hstatus af-svc)" "status hides a host no open PR uses"
af_ok; af_sweep
assert_eq "0" "$(jq '.hosts | length' "$AF_HOSTS")" "verify removes a host no open PR uses"

# gh의 네트워크 문구와 IP allow list 거부도 호스트 불통이다. stderr 원문(토큰)은 어디에도 남지 않는다.
af_state '.signatures = {"sentry:g1":{status:"pr_open",pr:"https://github.com/acme/svc/pull/1"},"sentry:g2":{status:"pr_open",pr:"https://github.com/acme/svc/pull/2"}}'
AF_L0="$(af_lines)"
af_fail 'error connecting to api.github.com token=FAKE_SECRET_TOKEN_ABCDEFGHIJKLMNOP'
af_sweep
assert_eq "$((AF_L0 + 1))|1|github.com|exit 1 · 네트워크 오류" "$(af_lines)|$(af_calls)|$(tail -n 1 "$AF_RUNS" | jq -r '"\(.host)|\(.reason)"')" "a gh network error is a host outage"
AF_ALL="$(cat "$AF_RUNS" "$AF_HOSTS"; af_hstatus af-svc)"
case "$AF_ALL" in *FAKE_SECRET_TOKEN*) fail "gh stderr must not leak secrets" ;; esac
af_fail 'GraphQL: Although you appear to have the correct authorization credentials, the acme organization has an IP allow list enabled'
af_sweep
assert_eq "$((AF_L0 + 1))|false|[\"acme/svc\"]" "$(af_lines)|$(jq -r '.hosts["github.com"] | "\(.network)|\(.repos | tojson)"' "$AF_HOSTS")" "an IP allow list refusal blocks the repository in the same outage"
af_ok; af_state '.signatures = {}'; af_sweep
pass "gh network errors and stale hosts are handled (#1311)"

# 이슈 감시 tick은 프로젝트마다 verify를 따로 부른다. 같은 호스트 불통은 겹쳐 불러도 한 줄이다.
AF_TWO="$TEST_TMP/autofix-two"
for AF_P in one two; do
  AF_PD="$AF_TWO/autofix/$(hm_short_key "$AF_P")"
  mkdir -p "$AF_PD"
  jq -n --arg p "$AF_P" '{project:$p,signatures:{"sentry:1":{status:"pr_open",pr:"https://bitbucket.org/acme/\($p)/pull-requests/1"}}}' >"$AF_PD/state.json"
  jq -cn --arg p "$AF_P" --arg r "$AF_TWO" '{repo:$r,project:$p,base:"develop",manifest:{monitor:{provider:"sentry",org:"acme",project:"api"}}}' >>"$AF_TWO/repos.json"
done
af_two() {
  HARNESS_METRICS_DIR="$AF_TWO" HM_AUTOFIX_AUTO=1 HM_AUTOFIX_REPOS=one,two HM_AUTOFIX_PR_STATUS_CMD="$AF_STUB/pr" \
    HM_AUTOFIX_REPOS_CMD="cat $AF_TWO/repos.json" "$ROOT/scripts/autofix-auto.sh" "$@"
}
af_fail 'curl: (28) Connection timed out' 28
af_two verify --project one & AF_P1=$!
af_two verify --project two & AF_P2=$!
wait "$AF_P1" "$AF_P2"
af_two verify --project one
assert_eq "1|pr_host_unreachable" "$(wc -l <"$AF_TWO/autofix/runs.jsonl" | tr -d ' ')|$(jq -r '.event' "$AF_TWO/autofix/runs.jsonl")" "separate verify calls share one host record"
rm -f "$AF_STUB/pr-calls.log"
af_two verify
assert_eq "1" "$(af_calls)" "one run skips the host across projects"
af_ok
pass "projects share one host outage record (#1311)"

finish_tests
