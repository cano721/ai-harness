#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 이슈 닫기(#998): --issue 런이 러너 merge 노드로 병합하고 병합 뒤 검증까지 통과해 done이면
# 결과 코멘트 뒤 set_state done → close 순서로 이슈를 닫는다. 닫기 미지원(exit 5)·그 밖 실패·이미 닫힘·병합 안 함·검증 실패·
# 이슈 아닌 런·다시 finish를 본다. 실제 GitHub은 부르지 않는다: HM_PLUGIN_ROOT를 임시 루트로 바꿔 가짜 어댑터가 호출을 기록한다.
# 실행: bash tests/run.sh workflow-issue-close
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-merge.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-merge.sh"

IC_ROOT="$TEST_TMP/ic-plugin"
export IC_LOG="$TEST_TMP/ic-adapter.log"
mkdir -p "$IC_ROOT/scripts"
# 가짜 이슈 어댑터: 호출을 한 줄씩 남기고, close는 IC_CLOSE(ok·already·unsupported·fail)대로 답한다.
cat >"$IC_ROOT/scripts/issue-source.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IC_LOG"
case "$1" in
  fetch) jq -n '{source:"github", id:"42", url:"https://github.com/acme/app/issues/42", title:"Export orders", body:"주문을 내보낸다", type:"feature", acceptance:["add feature"]}' ;;
  close)
    case "${IC_CLOSE:-ok}" in
      ok) echo '{"closed":true}' ;;
      already) echo '{"closed":false,"reason":"already"}' ;;
      unsupported) echo "jira 출처는 close를 지원하지 않습니다" >&2; exit 5 ;;
      *) echo "HTTP 502 from acme" >&2; exit 3 ;;
    esac ;;
  *) echo '{}' ;;
esac
EOF
export HM_PLUGIN_ROOT="$IC_ROOT"
export FAKE_PROTECTION=classic

ic_run() { # scenario [delivery-level] → merge_run과 같되 --issue 42로 시작한다
  new_driver_repo "$1"
  with_policy pr-only auto
  as_host_repo github.com/acme/app
  jq --argjson m "$MP_BASIC" '.merge_policy = $m' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "repository facts"
  printf 'HM_APPROVAL=auto\nHM_DELIVERY_LEVEL=%s\n' "${2:-merge}" >"$MR_DATA/config"
  cp "$MR_DATA/config" "$DRIVER_TMP/data/config"
  : >"$IC_LOG"
  DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver start --runtime codex --issue 42
}
ic_calls() { awk '{print $1}' "$IC_LOG" | grep -E '^(comment|set_state|close)$' | tr '\n' ' ' | sed 's/ $//'; }
ic_tail3() { ic_calls | awk '{print $(NF-2), $(NF-1), $NF}'; }
ic_has() { grep -qx -- "$1" "$IC_LOG"; }

# AC1: 병합+검증 통과 → comment → set_state done → close, closed_at 기록, progress.log에 닫음 한 줄.
ic_run pm_ic_ok
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an issue run that merges and verifies ends done ($DRIVER_OUT)"
assert_eq "comment set_state close" "$(ic_tail3)" "the issue is commented, set done, then closed"
ic_has "set_state 42 done" || fail "set_state done names the issue ($(cat "$IC_LOG"))"
ic_has "close 42" || fail "close names the issue ($(cat "$IC_LOG"))"
assert_eq "true" "$(run_state '(.issue.closed_at // "") != ""')" "closed_at is recorded"
assert_contains "$(wtc_progress)" "issue: closed 42" "progress.log says the issue was closed"
pass "a merged and verified issue run sets the issue done and closes it"

# AC8: 같은 런을 다시 finish(resume)하면 comment·close를 다시 부르지 않는다.
: >"$IC_LOG"
DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "resuming a done run finishes done again ($DRIVER_OUT)"
assert_eq "" "$(ic_calls)" "a finished and closed run does not comment or close again"
# 코멘트는 있으나 closed_at이 없으면(검증 실패 뒤 resume 등) 닫기만 한다.
ST="$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"
jq 'del(.issue.closed_at)' "$ST" >"$ST.tmp" && mv "$ST.tmp" "$ST"
IC_CLOSE=already DRIVER_DATA_OVERRIDE="$MR_DATA" HARNESS_METRICS_DIR="$MR_DATA" driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "resume still ends done"
assert_eq "set_state close" "$(ic_calls)" "a commented run without closed_at closes without commenting again"
pass "re-finishing a run does not comment or close twice"

# AC4: 이미 닫힌 이슈(어댑터 reason already) → 실패 log 없음, closed_at 기록.
IC_CLOSE=already ic_run pm_ic_already
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an already closed issue does not change the result"
assert_eq "true" "$(run_state '(.issue.closed_at // "") != ""')" "closed_at is recorded for an already closed issue"
assert_contains "$(wtc_progress)" "issue: 42 already closed" "progress.log says the issue was already closed"
[[ "$(wtc_progress)" != *"close failed"* ]] || fail "an already closed issue is not a failure"
pass "closing an already closed issue is idempotent"

# AC2: 닫기 미지원(exit 5) → done 라벨만, 오류 아님, closed_at 기록.
IC_CLOSE=unsupported ic_run pm_ic_unsup
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an unsupported close keeps done and exit 0"
ic_has "set_state 42 done" || fail "set_state done still runs ($(cat "$IC_LOG"))"
assert_contains "$(wtc_progress)" "issue: close not supported for 42" "progress.log says close is not supported"
[[ "$(wtc_progress)" != *"close failed"* ]] || fail "an unsupported close is not a failure"
assert_eq "true" "$(run_state '(.issue.closed_at // "") != ""')" "closed_at marks the unsupported close so it is not retried"
pass "a source without close support keeps the done label only"

# AC3: 그 밖 실패(exit 3) → log만, status·exit 유지, closed_at 없음.
IC_CLOSE=fail ic_run pm_ic_fail
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a failed close does not change the run result"
assert_contains "$(wtc_progress)" "issue: close failed for 42" "progress.log names the failed close"
assert_eq "false" "$(run_state '(.issue.closed_at // "") != ""')" "a failed close leaves closed_at empty"
pass "a failed close is logged without changing the run result"

# AC5: 개인 자동화 단계 pr(병합 안 함) → close·set_state done 없음, pr-open은 그대로.
ic_run pm_ic_pr pr
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a PR-only issue run ends done ($DRIVER_OUT)"
ic_has "set_state 42 pr-open" || fail "the PR-only run still marks pr-open ($(cat "$IC_LOG"))"
! ic_has "set_state 42 done" || fail "a run that did not merge does not set done"
! grep -q '^close' "$IC_LOG" || fail "a run that did not merge does not close"
pass "an issue run that does not merge leaves the issue open"

# AC6: 병합 뒤 검증 실패 → user_decision, close·set_state done 없음.
ic_run pm_ci_fail
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a failed post-merge check goes to a person"
! ic_has "set_state 42 done" || fail "a failed post-merge check does not set done"
! grep -q '^close' "$IC_LOG" || fail "a failed post-merge check does not close"
pass "an issue run whose post-merge check fails leaves the issue open"

# AC7: --issue 아닌 병합 런 → 어댑터 호출 0회.
: >"$IC_LOG"
merge_run pm_ic_noissue "$MP_BASIC"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a request run merges and verifies"
assert_eq "" "$(cat "$IC_LOG")" "a run without --issue never calls the issue adapter"
pass "a run without an issue does not touch the issue adapter"

unset FAKE_PROTECTION
finish_tests
