#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 모니터링 이슈(start --issue monitor:<provider>:<hash>, #1310): publish 지시문, PR 제목에서 기록 키 제거,
# PR 본문의 '이슈:' 줄, PR URL과 autofix 시그니처의 연결. GitHub·Jira 런의 제목 규칙은 tests/workflow-issue.sh가 본다.
# 실제 모니터링 서비스·GitHub는 부르지 않는다: HM_MONITOR_HTTP 스텁과 tests/fixtures/driver의 가짜 CLI를 쓴다.
# 실행: bash tests/run.sh workflow-issue-monitor
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 모니터링 이슈(#1310): 기록 키 monitor:<provider>:<hash>는 PR 제목·커밋에 넣지 않고 PR 본문의 '이슈:' 줄과 브랜치 이름에만 남긴다.
# 모델이 제목에 넣어도 러너가 지운다. PR과 시그니처는 제목이 아니라 PR URL로 이어진다.
cat >"$TEST_TMP/mon-http" <<'EOF'
#!/usr/bin/env bash
case "$2" in
  */issues/\?query=*) jq -cn '[{id:"101",title:"TypeError: cart is undefined",culprit:"cart.js",count:"50",firstSeen:"2026-12-01T00:00:00Z",
    lastSeen:"2026-12-10T03:00:00Z",permalink:"https://acme.sentry.io/issues/101/",stats:{"24h":[[1,20],[2,30]]}}]' ;;
  */events/latest/) jq -cn '{message:"cart is undefined",entries:[]}' ;;
  *) echo "unexpected $2" >&2; exit 9 ;;
esac
EOF
chmod +x "$TEST_TMP/mon-http"
export HM_MONITOR_HTTP="$TEST_TMP/mon-http" HM_PLUGIN_ROOT="$ROOT"
MON_ID="monitor:sentry:101"
pr_title() { sed -n 's/^gh pr create .*--title \(.*\) --body-file .*/\1/p' "$FAKE_LOG"; } # 가짜 gh가 받은 pr create --title
mon_source() { (cd "$DRIVER_REPO" && HARNESS_METRICS_DIR="$DRIVER_TMP/data" "$ROOT/scripts/issue-source.sh" "$@"); }
mon_run() { # scenario title body commit_message → 모니터링 이슈 런을 publish까지 돌린다
  local issue
  new_driver_repo "$1"
  with_policy pr-only ""
  mkdir -p "$DRIVER_TMP/data/autofix/monitors"
  printf '%s\n' '{"provider":"sentry","org":"acme","project":"api","min_events":10,"window_hours":24}' \
    >"$DRIVER_TMP/data/autofix/monitors/$(basename "$DRIVER_REPO").json"
  mon_source candidates --source monitor --since 2026-01-01T00:00:00Z >/dev/null # 후보를 시그니처로 기록한다
  issue="$(mon_source fetch "$MON_ID")"
  FAKE_BRIEF_EXTRA="$(jq -c '{acceptance_map: [.acceptance[] | {criterion: ., covered_by: "feature.txt exists (checks)", out_of_scope_reason: ""}]}' <<<"$issue")"
  FAKE_PUBLISH_OUT="$(jq -cn --arg t "$2" --arg b "$3" --arg c "$4" \
    '{summary: "x", branch: "fix/sentry-101-cart", title: $t, body: $b, commit_message: $c, milestone: ""}')"
  export FAKE_BRIEF_EXTRA FAKE_PUBLISH_OUT
  driver start --runtime codex --workflow feature --issue "$MON_ID"
  say_in_claude "승인"
  driver resume
  unset FAKE_BRIEF_EXTRA FAKE_PUBLISH_OUT
}

# A1·A4·B1·B3: 사람 문장 제목은 그대로 쓰고, 본문에 빠진 시그니처는 러너가 한 줄 붙이며, PR URL이 시그니처에 이어진다.
mon_run is_mon_plain "fix: handle undefined cart" "Guards the empty cart." "fix: handle undefined cart"
assert_eq "0:done:monitor:$MON_ID" "$DRIVER_RC:$(run_state .status):$(run_state .issue.source):$(run_state .issue.id)" "the monitor issue run reaches done ($DRIVER_OUT)"
MON_PROMPT="$(<"$FAKE_LOG.publish.prompt")"
[[ "$MON_PROMPT" != *"put $MON_ID in title"* ]] || fail "publish is not told to put the monitor id in the title"
assert_contains "$MON_PROMPT" "leave $MON_ID and its signature out of title and commit_message" "publish is told to keep the id out of the title and commit"
assert_contains "$MON_PROMPT" "\"이슈: $MON_ID\"" "publish is told to put the issue line in the body"
assert_contains "$MON_PROMPT" "use sentry-101 in branch" "publish is told a branch form without colons"
assert_eq "fix: handle undefined cart" "$(pr_title)" "a readable title is used as is"
assert_eq 1 "$(grep -cxF "이슈: $MON_ID" "$FAKE_LOG.pr-body" || true)" "the runner adds the signature line the model left out"
assert_eq "Guards the empty cart." "$(head -n 1 "$FAKE_LOG.pr-body")" "the model body comes first"
MON_AF="$(grep -l '"signatures"' "$DRIVER_TMP"/data/autofix/*/state.json)"
assert_eq "https://example.test/pr/7|pr_open" "$(jq -r '.signatures["sentry:101"] | "\(.pr)|\(.status)"' "$MON_AF")" "the PR URL is linked to the signature"
assert_eq false "$(run_state '.issue | has("reference_missing")')" "a monitor run is not checked for a commit reference"
[[ "$(<"$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")/progress.log")" != *"no commit of this run references"* ]] || fail "a monitor run logs no missing reference"
pass "monitor issue run: readable PR title, signature in the body, PR linked by URL (#1310)"

# A2·B2: 모델이 제목 앞·중간·끝에 넣은 id는 지우고 남은 구분자를 정리한다. 본문에 이미 있는 시그니처는 겹쳐 쓰지 않는다.
MON_N=0
for t in "$MON_ID: fix: X" "fix: $MON_ID: X" "fix: X ($MON_ID)"; do
  MON_N=$((MON_N + 1))
  mon_run "is_mon_title$MON_N" "$t" $'Guards the empty cart.\n\n이슈: '"$MON_ID" "fix: guard cart"
  assert_eq "0:fix: X" "$DRIVER_RC:$(pr_title)" "the id is removed from the title: $t ($DRIVER_OUT)"
  assert_eq 1 "$(grep -cF "$MON_ID" "$FAKE_LOG.pr-body" || true)" "the signature stays in the body once: $t"
done
pass "monitor issue run: the runner removes the id from the PR title wherever the model puts it (#1310)"

# A3: 제목이 id뿐이면 정리한 커밋 제목을 쓰고, 그것도 비면 push·PR 없이 publish_failed로 끝낸다.
mon_run is_mon_only "$MON_ID" "Guards the empty cart." "fix: guard cart ($MON_ID)"$'\n\nbody'
assert_eq "0:fix: guard cart" "$DRIVER_RC:$(pr_title)" "the cleaned commit subject becomes the title ($DRIVER_OUT)"
mon_run is_mon_empty "$MON_ID" "Guards the empty cart." "fix: $MON_ID"
[[ "$DRIVER_RC" != 0 ]] || fail "a run without a readable title does not succeed"
assert_eq "" "$(grep '^gh pr create' "$FAKE_LOG" || true)" "no pull request is opened without a readable title"
assert_eq true "$(run_state 'any(.history[]; .from == "publish" and .outcome == "publish_failed")')" "the run leaves publish through publish_failed"
assert_contains "$(run_state '.publish.problems | join(" ")')" "no readable title" "the reason is recorded"
pass "monitor issue run: a title that is only the id falls back to the commit subject or fails with the reason (#1310)"

# 제목 정리 함수만 꺼내 본다: 호출 괄호·겹친 공백처럼 id와 떨어진 사람 문장은 건드리지 않는다.
sed -n '/^pub_strip_id() {/,/^}/p' "$DRIVER" >"$TEST_TMP/pub-strip-id.sh"
# shellcheck source=/dev/null
source "$TEST_TMP/pub-strip-id.sh"
while IFS='|' read -r t want; do
  assert_eq "$want" "$(pub_strip_id "$t" "$MON_ID")" "strip the id: $t"
done <<EOF
[$MON_ID] fix: X|fix: X
fix($MON_ID): X|fix: X
fix $MON_ID: X|fix: X
fix: X - $MON_ID|fix: X
fix: X — $MON_ID|fix: X
$MON_ID - fix: X|fix: X
fix: guard  load() ($MON_ID)|fix: guard  load()
fix: handle $MON_ID crash|fix: handle crash
$MON_ID: fix: X ($MON_ID)|fix: X
fix(cart): $MON_ID|
fix: X|fix: X
EOF
pass "removing the monitor id keeps the rest of the title (#1310)"

finish_tests
