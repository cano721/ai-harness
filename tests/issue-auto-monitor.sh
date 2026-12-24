#!/usr/bin/env bash
# 회귀 테스트 — 이슈 감시 큐의 모니터링 소스(#1197): autofix 후보가 <project>#monitor:<signature> 기록으로 같은 큐에 들어가
# 트래커 이슈와 함께 돌고, guard를 단 bug-fix 러너로만 실행되며, 중복·결정 대기·이어 가기·슬롯·연결 실패 처리를 그대로 받는다.
# 실행: bash tests/run.sh issue-auto-monitor
# shellcheck disable=SC2016  # jq 식·러너 hook·bash -c 본문은 작은따옴표 안의 $를 그대로 넘긴다
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

# AC-design: 설계 문서가 이슈 번호대로 일곱 결정(3 = 수용 기준 합성)과 거부한 대안을 남긴다.
IM_DOC="$ROOT/docs/design/autofix-issue-auto-queue.md"
assert_file "$IM_DOC"
for n in 1 2 3 4 5 6 7; do
  grep -q "^## 결정 $n" "$IM_DOC" || fail "the design doc has a section for decision $n"
done
grep -q '^## 결정 3\. 모니터링 후보의 수용 기준 합성' "$IM_DOC" || fail "decision 3 is the acceptance synthesis for monitor candidates"
IM_D3="$(sed -n '/^## 결정 3\./,/^## 결정 4\./p' "$IM_DOC")"
assert_contains "$IM_D3" "needs-info" "decision 3 explains the needs-info gate"
assert_contains "$IM_D3" "경로는 바꾸지 않는다" "decision 3 says why the needs-info path stays"
assert_contains "$IM_D3" "거부한 대안" "decision 3 records rejected alternatives"
assert_contains "$(cat "$IM_DOC")" "#1206" "the design doc leaves cross-signature root-cause duplicates to #1206"
grep -q '^## 거부한 대안' "$IM_DOC" || fail "the design doc has a rejected alternatives section"
assert_contains "$(sed -n '/^## 거부한 대안/,$p' "$IM_DOC")" "공통 무인 실행 라이브러리" "the rejected alternatives name the shared unattended library"
pass "AC-design: the design doc records seven decisions and the rejected alternatives"

# ── 모니터링 준비: 로컬 monitor 설정(acme), 가짜 Sentry, --guard·--monitor-error를 받는 러너와 bug-fix 그래프 ──
mkdir -p "$IA_DATA/autofix/monitors"
printf '%s\n' '{"provider":"sentry","org":"acme","project":"api","min_events":10,"window_hours":24,"deploy_branch":"develop","grace_hours":0,"quiet_hours":0}' \
  >"$IA_DATA/autofix/monitors/acme.json"
# im-errors: 가짜 Sentry가 내는 에러 id 목록(줄마다 하나, 뒤에 예외 클래스를 붙일 수 있다 — 없으면 TypeError). 기본은 101 하나.
cat >"$IA_STUB/mon-http" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "$1" "$2" >>"$IA_STUB/mon-http.log"
case "$2" in
  */issues/\?query=*)
    while IFS=' ' read -r i cls; do
      [[ -n "$i" ]] || continue
      jq -cn --arg i "$i" --arg cls "${cls:-TypeError}" '{id:$i,title:"\($cls) \($i)",culprit:"cart.js",count:"50",firstSeen:"2026-12-01T00:00:00Z",
        lastSeen:"2026-12-10T03:00:00Z",permalink:"https://acme.sentry.io/issues/\($i)/",stats:{"24h":[[1,20],[2,30]]}}'
    done <"$IA_STUB/im-errors" | jq -sc . ;;
  */events/latest/) jq -cn '{message:"x is undefined",entries:[{type:"exception",data:{values:[{type:"TypeError",value:"x is undefined",stacktrace:{frames:[{filename:"cart.js",function:"add",lineNo:7,inApp:true}]}}]}}]}' ;;
  */events/\?start=*) cat "$IA_STUB/im-events.json" 2>/dev/null || echo '[]' ;;
  *) echo "unexpected $2" >&2; exit 9 ;;
esac
EOF
cat >"$IA_STUB/af-pr" <<'EOF'
#!/usr/bin/env bash
cat "$IA_STUB/af-pr-state.json" 2>/dev/null || echo '{"state":"open"}'
EOF
chmod +x "$IA_STUB/mon-http" "$IA_STUB/af-pr"
# 가짜 러너에 --guard·--monitor-error를 받는 분기를 넣는다(받은 파일을 복사해 둔다). 원래 러너는 IM_OLD_RUNNER로 남긴다.
IM_OLD_RUNNER="$IA_STUB/old-runner.sh"
cp "$IA_RUNNER" "$IM_OLD_RUNNER"
awk '{print} /--issue\) ref="\$2"; shift 2 ;;/ {
  print "    --guard) cp \"$2\" \"$IA_STUB/guard-arg.json\"; printf \"%s\\n\" \"$2\" >>\"$IA_STUB/guard-paths.log\"; shift 2 ;;"
  print "    --monitor-error) cp \"$2\" \"$IA_STUB/monerr-arg.json\"; shift 2 ;;" }' "$IM_OLD_RUNNER" >"$IA_RUNNER"
grep -q -- '--guard)' "$IA_RUNNER" || fail "setup: the fake runner takes --guard"
im_commit_runner() { # $1=러너 파일 $2=bug-fix 그래프를 둘지(1|0)
  cp "$1" "$IA_REPO/.ai-harness/workflows/workflow-driver.sh"
  if [[ "$2" == 1 ]]; then cp "$ROOT/.ai-harness/workflows/bug-fix-graph.json" "$IA_REPO/.ai-harness/workflows/bug-fix-graph.json"
  else rm -f "$IA_REPO/.ai-harness/workflows/bug-fix-graph.json"; fi
  git -C "$IA_REPO" add -A && git -C "$IA_REPO" commit -q -m "runner $2" --allow-empty
  git -C "$IA_REPO" push -q origin HEAD:develop 2>/dev/null
  git -C "$IA_REPO" fetch -q origin
}
im_commit_runner "$IA_RUNNER" 1

IM_STATE="$IA_DATA/autofix/$(hm_short_key acme)/state.json"
im() {
  HM_MONITOR_HTTP="$IA_STUB/mon-http" HM_AUTOFIX_REPOS_CMD="$IA_STUB/repos" HM_AUTOFIX_PR_STATUS_CMD="$IA_STUB/af-pr" ia "$@"
}
# shellcheck disable=SC2120  # 추가 줄은 블록이 넘긴다
im_conf() { ia_conf "HM_AUTOFIX_AUTO=1" "HM_AUTOFIX_REPOS=acme" "$@"; }
im_reset() {
  ia_reset
  im_conf
  rm -rf "$IA_DATA/autofix/$(hm_short_key acme)"
  rm -f "$IA_STUB"/{mon-http.log,guard-arg.json,guard-paths.log,monerr-arg.json,im-events.json,af-pr-state.json}
  printf '101\n' >"$IA_STUB/im-errors"
  jq --arg c "$CUR0" '.cursors["acme#monitor"] = $c' "$IA_DATA/issue-auto/state.json" >"$TEST_TMP/im-st" && mv "$TEST_TMP/im-st" "$IA_DATA/issue-auto/state.json"
  unset HM_AUTOFIX_GUARD_CMD
}
im_rec() { jq -r --arg k "acme#monitor:sentry:$1" ".issues[\$k]$2" "$IA_DATA/issue-auto/state.json"; }
im_sig() { jq -r --arg s "sentry:$1" ".signatures[\$s]$2" "$IM_STATE"; }
im_state() { jq "$1" "$IM_STATE" >"$TEST_TMP/im-sig" && mv "$TEST_TMP/im-sig" "$IM_STATE"; }
im_ia_state() { jq "$@" "$IA_DATA/issue-auto/state.json" >"$TEST_TMP/im-st" && mv "$TEST_TMP/im-st" "$IA_DATA/issue-auto/state.json"; }

# AC-coexist·AC-guard: 트래커 이슈와 모니터링 후보가 한 저장소에서 같은 tick에 큐에 들어간다. 기록 키·커서는 소스별이다.
# 모니터링 기록만 러너에 --guard·--monitor-error를 넘기고, guard는 autofix-guard.sh의 guard_json과 같다.
im_reset
ia_issue 7 alice "" "$ACC"
im run >/dev/null 2>&1
assert_eq "needs-review|needs-review" "$(ia_rec 7 .status)|$(im_rec 101 .status)" "the tracker issue and the monitor candidate both run"
assert_eq "monitor:sentry:101|bug-fix|acme" "$(im_rec 101 '| "\(.id)|\(.type)|\(.project)"')" "the monitor record keeps its own key"
assert_eq "true|true" "$(jq -r '.cursors | "\(has("acme"))|\(has("acme#monitor"))"' "$IA_DATA/issue-auto/state.json")" "cursors are kept per source"
[[ "$(jq -r '.cursors["acme#monitor"]' "$IA_DATA/issue-auto/state.json")" != "$CUR0" ]] || fail "the monitor cursor moves on"
assert_eq 2 "$(ia_starts)" "two runs start"
IM_TRACK_START="$(grep '^start --issue 7 ' "$IA_STUB/runner.log")"
IM_MON_START="$(grep '^start --issue monitor:sentry:101 ' "$IA_STUB/runner.log")"
case "$IM_TRACK_START" in *--guard*|*--monitor-error*) fail "a tracker record gets no guard" ;; esac
assert_contains "$IM_MON_START" "--workflow bug-fix --guard " "the monitor record starts the bug-fix runner with a guard"
assert_contains "$IM_MON_START" "--monitor-error " "the monitor record passes the error to the runner"
IM_WANT="$(env HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" HM_FEATURE_RUNS_DIR="$IA_RUNS" bash -c \
  'ROOT="$1"; source "$ROOT/scripts/lib.sh"; source "$ROOT/scripts/autofix-guard.sh"; guard_json' _ "$ROOT")"
assert_eq "$(jq -c '{allow, disallow, unset_env}' <<<"$IM_WANT")" "$(jq -c '{allow, disallow, unset_env}' "$IA_STUB/guard-arg.json")" "the guard equals guard_json"
assert_eq "sentry:101|cart.js" "$(jq -r '"\(.signature)|\(.detail.exception[0].frames[0].file)"' "$IA_STUB/monerr-arg.json")" "the runner gets the error detail"
[[ ! -e "$(cat "$IA_STUB/guard-paths.log")" ]] || fail "the guard file outside the clone is removed after the run"
assert_eq "pr_open|1" "$(im_sig 101 '| "\(.status)|\(.attempts)"')" "the signature follows the queue (working → pr-open)"
if grep -q 'monitor' "$IA_STUB/gh.log"; then fail "the monitor record makes no tracker call"; fi
pass "AC-coexist·AC-guard: tracker and monitor records share one queue with separate keys and cursors"

# 이슈 감시가 꺼져 있어도 HM_AUTOFIX_AUTO=1 저장소는 모니터링 행만 돈다(트래커 검색 없음).
im_reset
printf 'HM_AUTOFIX_AUTO=1\nHM_AUTOFIX_REPOS=acme\n' >"$IA_DATA/config"
ia_issue 8 alice "" "$ACC"
im run >/dev/null 2>&1
assert_eq "null|needs-review" "$(ia_rec 8 .status)|$(im_rec 101 .status)" "only the monitor row runs while issue-auto is off"
[[ ! -s "$IA_STUB/gh-search.log" ]] || fail "no tracker search runs while issue-auto is off"
pass "the autofix switch alone runs the monitor rows"

# AC-guard: guard를 못 만들거나 러너가 --guard를 모르면 러너를 띄우지 않고 failed다.
im_reset
HM_AUTOFIX_GUARD_CMD=false im run >/dev/null 2>&1
assert_eq "failed|guard_unavailable|0" "$(im_rec 101 '| "\(.status)|\(.reason)"')|$(ia_starts)" "no guard, no run"
assert_eq "failed|0" "$(im_sig 101 '| "\(.status)|\(.attempts // 0)"')" "the signature is failed without using an attempt"
pass "AC-guard: a missing guard stops the run before the runner"

# 분류 결과(결정 4): 러너가 triage에서 사람 판단으로 멈췄으면(PR 없음) 코드 버그 아님 — 기록 ignored, 시그니처 skipped.
im_reset
ia_mode '{"exit":20,"status":"user_decision","state":{"history":[{"from":"triage","to":"user_decision"}]}}'
im run >/dev/null 2>&1
assert_eq "ignored|not_code_bug" "$(im_rec 101 '| "\(.status)|\(.reason)"')" "a triage stop is ignored as not a code bug"
assert_eq "skipped|not_code_bug|0" "$(im_sig 101 '| "\(.status)|\(.outcome)|\(.attempts)"')" "the signature is skipped without using an attempt"
im_reset
ia_mode '{"exit":20,"status":"user_decision","state":{"history":[{"from":"reproduce","to":"user_decision"}]}}'
im run >/dev/null 2>&1
assert_eq "ignored|not_reproducible" "$(im_rec 101 '| "\(.status)|\(.reason)"')" "a reproduce stop is ignored as not reproducible"
assert_eq "skipped|not_reproducible" "$(im_sig 101 '| "\(.status)|\(.outcome)"')" "the signature is skipped as not reproducible"
pass "classified monitor runs are ignored and the signature is skipped"

# AC-queue 결정 대기: 러너가 waiting_decision이면 needs-decision(시그니처 awaiting_approval)이 되고, 보드 답(answer)으로 resume한다.
im_reset
ia_mode '{"exit":10,"status":"waiting_decision"}'
im run >/dev/null 2>&1
assert_eq "needs-decision|awaiting_approval" "$(im_rec 101 .status)|$(im_sig 101 .status)" "a decision wait maps to awaiting_approval"
rid="$(im_rec 101 .run_id)"; clone="$(im_rec 101 .clone)"; rdir="$(im_rec 101 .runner_dir)"
jq -n '[{id:"D1", question:"범위?", options:[{key:"A", text:"좁게"}, {key:"B", text:"넓게"}], recommended:"A", rationale:"",
  depends_on:[], round:1, status:"open", answer:null, answered_by:null, answered_at:null, applied:false}]' >"$rdir/decisions.json"
ia_mode '{"exit":0,"status":"done","pr":"https://github.com/acme/svc/pull/21"}'
im answer --run "$rid" --decide D1=A --decided-by board >/dev/null 2>&1 || fail "the board answer is accepted"
assert_eq "resume --run $rid --repo $clone --decide D1=A --decided-by board" "$(grep '^resume ' "$IA_STUB/runner.log" | tail -n 1)" "the answer resumes the monitor run"
assert_eq "needs-review|pr_open|1" "$(im_rec 101 .status)|$(im_sig 101 '| "\(.status)|\(.attempts)"')" "the resumed run opens a PR without a second attempt"
pass "AC-queue: a monitor decision wait resumes with the board answer"

# AC-queue 이어 가기: worker가 사라진 working 모니터링 기록은 tick의 resume_lost가 같은 런으로 잇는다.
im_reset
dead="$(sh -c 'echo $$')"
clone="$TEST_TMP/im-lost-clone"; rid="im-lost-run"; rdir="$IA_STUB/runs/$rid"
mkdir -p "$clone/.ai-harness/workflows" "$rdir"
cp "$IA_RUNNER" "$clone/.ai-harness/workflows/workflow-driver.sh"
jq -n --arg id "$rid" --argjson pid "$dead" '{run_id:$id, status:"running", process:{pid:$pid, child_pgid:$pid}}' >"$rdir/state.json"
im_ia_state --argjson pid "$dead" --arg id "$rid" --arg c "$clone" --arg d "$rdir" \
  '.issues["acme#monitor:sentry:101"] = {project:"acme", id:"monitor:sentry:101", status:"working", worker_pid:$pid, action:"pr", type:"bug-fix",
    run_id:$id, clone:$c, runner_dir:$d, started_at:"2026-11-02T00:00:00Z", seen:"2026-12-10T03:00:00Z"}'
im run >/dev/null 2>&1
assert_eq "resume --run $rid --repo $clone" "$(grep '^resume ' "$IA_STUB/runner.log" | tail -n 1)" "a lost monitor run is resumed in its clone"
assert_eq "needs-review|true" "$(im_rec 101 '| "\(.status)|\(.auto_resumed)"')" "the resumed monitor run reaches review"
pass "AC-queue: a lost monitor worker is resumed by tick"

# AC-queue 슬롯: 동시 실행 1이면 모니터링 후보 둘 중 하나만 working이고 나머지는 queued로 남는다.
im_reset
printf '101\n202\n' >"$IA_STUB/im-errors"
im_conf "HM_ISSUE_AUTO_CONCURRENCY=1"
ia_mode '{"exit":0,"status":"done","pr":"https://github.com/acme/svc/pull/31","hook":"jq -r \".issues | to_entries | map(.value.status) | sort | join(\\\",\\\")\" \"$HARNESS_METRICS_DIR/issue-auto/state.json\" >>\"$IA_STUB/slot.log\""}'
rm -f "$IA_STUB/slot.log"
im run >/dev/null 2>&1
assert_eq "queued,working" "$(head -n 1 "$IA_STUB/slot.log")" "one slot runs one monitor record while the other waits"
assert_eq 2 "$(jq '[.issues | to_entries[] | select(.key | startswith("acme#monitor:"))] | length' "$IA_DATA/issue-auto/state.json")" "both candidates are queued"
pass "AC-queue: the slot limit applies to monitor records"

# AC-queue 같은 기록 키 중복 PR: 같은 모니터링 기록의 러너 PR이 둘 이상 OPEN이면 duplicate_prs를 한 번 남긴다.
# 다른 시그니처 간 근본 원인 중복(#1195 시나리오)은 기록 키가 달라 여기서 잡지 않는다 — #1206 범위.
im_reset
printf '' >"$IA_STUB/im-errors"
im_ia_state '.issues["acme#monitor:sentry:101"] = {project:"acme", id:"monitor:sentry:101", status:"needs-review", pr:"https://github.com/acme/svc/pull/42", result:"pr_opened", reason:"pr_opened"}'
jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at, event:"finished", project:"acme", issue:"acme#monitor:sentry:101", outcome:"pr_opened", pr:"https://github.com/acme/svc/pull/41"}' \
  >"$IA_DATA/issue-auto/runs.jsonl"
im run >/dev/null 2>&1
assert_eq "acme#monitor:sentry:101|https://github.com/acme/svc/pull/41,https://github.com/acme/svc/pull/42" \
  "$(jq -r 'select(.event == "duplicate_prs") | "\(.issue)|\(.prs | sort | join(","))"' "$IA_DATA/issue-auto/runs.jsonl")" "duplicate runner PRs of a monitor record are reported"
assert_eq 2 "$(im_rec 101 '.dup_prs | length')" "the record keeps dup_prs"
pass "AC-queue: duplicate PRs under the same monitor record key are detected"

# AC-queue #1193 연결 실패: 러너가 이슈(어댑터)를 읽지 못하고 연결 오류로 끝나면 런을 만들지 않은 채 network_retry로 다시 큐에 넣는다.
# 로그인 만료 대기(auth_wait) 중에는 모니터링 후보도 띄우지 않는다.
im_reset
ia_mode '{"early":"start --issue monitor:sentry:101: cannot read the issue (adapter exit 3): error connecting to api.github.com","exit":2}'
im run >/dev/null 2>&1
assert_eq "queued|network_retry|adapter_unreachable" "$(im_rec 101 '| "\(.status)|\(.reason)|\(.net_cause)"')" "an adapter connection error requeues the monitor record"
assert_eq "null" "$(im_rec 101 .run_id)" "no run is created"
im_reset
im_ia_state --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.auth_wait = {since:$at, home:"", notified_session:"", checked_tick:""}'
ia_auth_seam
im run >/dev/null 2>&1
assert_eq "0" "$(ia_starts)" "no monitor run starts while the login is expired"
assert_eq "true" "$(jq -r '.auth_wait != null' "$IA_DATA/issue-auto/state.json")" "the auth wait stays"
pass "AC-queue #1193: connection failures and the auth wait hold monitor runs"

# AC-regress: tick은 후보를 모으기 전에 autofix verify를 부른다(병합된 PR → verifying). 재발로 regressed가 된 시그니처는
# 같은 키로 다시 queued가 되고, 러너가 읽는 본문에 지난 PR과 재발 근거가 있다.
im_reset
mkdir -p "${IM_STATE%/*}"
jq -n '{project:"acme", signatures:{"sentry:101":{status:"pr_open", pr:"https://github.com/acme/svc/pull/50", attempts:1, title:"TypeError 101",
  provider:"sentry", meta:{id:"101"}, baseline:{count:50, window_hours:24}, first_detected_at:"2026-12-01T00:00:00Z"}}}' >"$IM_STATE"
jq -n --arg c "$(git -C "$IA_REPO" rev-parse origin/develop)" '{state:"merged", merged_at:"2026-12-11T00:00:00Z", merge_commit:$c}' >"$IA_STUB/af-pr-state.json"
im_ia_state '.issues["acme#monitor:sentry:101"] = {project:"acme", id:"monitor:sentry:101", status:"done", pr:"https://github.com/acme/svc/pull/50", result:"merged", reason:"merged", seen:"2026-12-10T03:00:00Z"}'
im run >/dev/null 2>&1
assert_eq "verifying" "$(im_sig 101 .status)" "tick verifies before collecting candidates"
assert_eq 0 "$(ia_starts)" "a verifying signature is not queued"
im_state '.signatures["sentry:101"] += {status:"regressed", regressions:[{at:"2026-12-12T00:00:00Z", since:"2026-12-11T00:00:00Z", count:12, last_seen:"2026-12-11T23:00:00Z", pr:"https://github.com/acme/svc/pull/50"}]}'
ia_mode '{"exit":10,"status":"waiting_decision"}'
im run >/dev/null 2>&1
assert_eq 1 "$(grep -c '^start --issue monitor:sentry:101 ' "$IA_STUB/runner.log")" "the regressed signature runs again under the same key"
assert_eq "needs-decision|2" "$(im_rec 101 .status)|$(im_sig 101 .attempts)" "the requeued record runs as a second attempt"
IM_BODY="$(cd "$IA_REPO" && HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" HM_MONITOR_HTTP="$IA_STUB/mon-http" "$ROOT/scripts/issue-source.sh" fetch monitor:sentry:101 | jq -r .body)"
assert_contains "$IM_BODY" "https://github.com/acme/svc/pull/50" "the body names the previous PR"
assert_contains "$IM_BODY" "재발 근거: 2026-12-12T00:00:00Z" "the body carries the regression evidence"
pass "AC-regress: tick verifies first and a regressed signature is requeued with its evidence"

# AC-migrate 이어 가기: migrate --apply로 옮긴 기록은 다음 tick에서 이어진다 — needs-review는 PR 상태 동기화, needs-decision은 결정 대기.
im_reset
printf '' >"$IA_STUB/im-errors"
mkdir -p "${IM_STATE%/*}" "$IA_STUB/runs/mig-run"
cp "$IA_RUNNER" "$TEST_TMP/mig-runner.sh"
printf '{"run_id":"mig-run","status":"waiting_decision"}\n' >"$IA_STUB/runs/mig-run/state.json"
jq -n --arg st "$IA_STUB/runs/mig-run/state.json" '{project:"acme", signatures:{
  "sentry:m1":{status:"pr_open", pr:"https://github.com/acme/svc/pull/61", attempts:1, title:"m1"},
  "sentry:m2":{status:"awaiting_approval", attempts:1, title:"m2", runner:{run_id:"mig-run", state:$st, repo:"/tmp/none"}}}}' >"$IM_STATE"
HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" "$ROOT/scripts/autofix-auto.sh" migrate --apply >/dev/null
ia_pr https://github.com/acme/svc/pull/61 MERGED
im run >/dev/null 2>&1
assert_eq "done" "$(im_rec m1 .status)" "a migrated PR record follows the PR state on the next tick"
assert_eq "needs-decision|mig-run" "$(im_rec m2 '| "\(.status)|\(.run_id)"')" "a migrated decision wait keeps waiting on its run"
assert_eq 0 "$(ia_starts)" "migrated records start no new run"
pass "AC-migrate: migrated records continue on the next tick"

# ── #1206 근본 원인이 같은 다른 시그니처: 예외 클래스가 달라 기록 키가 다른 두 에러로 #1195 상황을 재현한다 ──
# A = TypeError 101(기록 키 acme#monitor:sentry:101, autofix 상태 pr_open·PR 77), B = KeyError 202(기록 키 acme#monitor:sentry:202, 새 에러).
IM_A_PR="https://github.com/acme/svc/pull/77"
im_af() {
  HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" HM_MONITOR_HTTP="$IA_STUB/mon-http" HM_AUTOFIX_REPOS_CMD="$IA_STUB/repos" HM_AUTOFIX_REPOS=acme \
    HM_AUTOFIX_PR_STATUS_CMD="$IA_STUB/af-pr" "$ROOT/scripts/autofix-auto.sh" "$@"
}
im_seed_a() { # [$1=A 상태(기본 pr_open)]
  mkdir -p "${IM_STATE%/*}"
  jq -n --arg st "${1:-pr_open}" --arg pr "$IM_A_PR" '{project:"acme", signatures:{"sentry:101":{status:$st, pr:$pr, attempts:1, title:"TypeError 101",
    summary:"cart.js add()에서 장바구니 항목이 비어 x가 undefined", provider:"sentry", meta:{id:"101"}, baseline:{count:50, window_hours:24},
    first_detected_at:"2026-12-01T00:00:00Z"}}}' >"$IM_STATE"
  printf '101 TypeError\n202 KeyError\n' >"$IA_STUB/im-errors"
}
IM_DUP_MODE='{"exit":20,"status":"user_decision","state":{"duplicate_of":{"signature":"sentry:101","pr":"https://github.com/acme/svc/pull/77"},"history":[{"from":"brief","to":"user_decision","outcome":"duplicate_of_in_progress_fix"}]}}'

# #1206 AC1·AC4: B를 큐에서 실행하면 러너 입력(--monitor-error)의 in_progress에 A의 시그니처·제목·PR이 있고 B 자신은 없다.
# 러너가 읽는 본문에는 외부 입력 경고와 함께 '진행 중인 다른 자동 수정' 절과 A의 PR이 있다.
im_reset
im_seed_a
ia_mode '{"exit":0,"status":"done","pr":"https://github.com/acme/svc/pull/78"}'
im run >/dev/null 2>&1
assert_eq "1|0" "$(grep -c '^start --issue monitor:sentry:202 ' "$IA_STUB/runner.log" || true)|$(grep -c '^start --issue monitor:sentry:101 ' "$IA_STUB/runner.log" || true)" \
  "B runs under its own record key and A with an open PR is not queued"
assert_eq "sentry:101|TypeError 101|$IM_A_PR" "$(jq -r '(.in_progress // [])[] | "\(.signature)|\(.title)|\(.pr)"' "$IA_STUB/monerr-arg.json")" \
  "B's runner input lists A as an in-progress fix"
assert_contains "$(jq -r '.in_progress[0].summary // ""' "$IA_STUB/monerr-arg.json")" "장바구니 항목이 비어" "the in-progress entry carries part of A's summary"
assert_eq 0 "$(jq '[(.in_progress // [])[] | select(.signature == "sentry:202")] | length' "$IA_STUB/monerr-arg.json")" "B is not in its own in-progress list"
IM_BODY="$(cd "$IA_REPO" && HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" HM_MONITOR_HTTP="$IA_STUB/mon-http" "$ROOT/scripts/issue-source.sh" fetch monitor:sentry:202 | jq -r .body)"
assert_contains "$IM_BODY" "## 진행 중인 다른 자동 수정" "the body has the in-progress section"
assert_contains "$IM_BODY" "$IM_A_PR" "the body names A's PR"
assert_contains "$(sed -n '/## 진행 중인 다른 자동 수정/,$p' <<<"$IM_BODY")" "duplicate" "the section says to report a same-root-cause fix as a duplicate"
assert_contains "$(sed -n '/## 진행 중인 다른 자동 수정/,$p' <<<"$IM_BODY")" "외부 입력" "the section warns that the list is external input"
pass "#1206 AC1·AC4: a monitor run gets the other in-progress fixes of the project"

# #1206 AC3·AC5: B의 러너가 duplicate_of(A)와 exit 20으로 끝나면 B 시그니처는 duplicate(A에 연결)가 되고, 기록은 ignored(duplicate_of)로 큐에서 빠진다.
# 다음 큐 수집·tick은 B를 다시 띄우지 않고, status 두 곳이 연결 관계를 보인다.
im_reset
im_seed_a
ia_mode "$IM_DUP_MODE"
im run >/dev/null 2>&1
assert_eq "ignored|duplicate_of|sentry:101" "$(im_rec 202 '| "\(.status)|\(.reason)|\(.duplicate_of.signature)"')" "B's record leaves the queue as a duplicate of A"
assert_eq "duplicate|sentry:101|$IM_A_PR|0" "$(im_sig 202 '| "\(.status)|\(.duplicate_of.signature)|\(.duplicate_of.pr)|\(.attempts)"')" \
  "B's signature is linked to A without using an attempt"
assert_eq "pr_open" "$(im_sig 101 .status)" "A is untouched"
assert_eq "" "$(im_af queue candidates --project acme --root "$IA_REPO" | jq -r '.[] | select(.signature == "sentry:202") | .signature')" "the next queue collection leaves B out"
im run >/dev/null 2>&1
assert_eq 1 "$(grep -c '^start --issue monitor:sentry:202 ' "$IA_STUB/runner.log" || true)" "the next tick does not run B again"
assert_eq "sentry:101" "$(ia status | jq -r '(.linked // [])[] | select(.key == "acme#monitor:sentry:202") | .duplicate_of.signature')" "issue-auto status shows B's link"
IM_AFST="$(im_af status --project acme)"
assert_eq "sentry:101" "$(jq -r 'select(.signature == "sentry:202") | .duplicate_of.signature' <<<"$IM_AFST")" "autofix status shows duplicate_of on B"
assert_eq "sentry:202" "$(jq -r 'select(.signature == "sentry:101") | (.duplicates // []) | join(",")' <<<"$IM_AFST")" "autofix status shows B under A's duplicates"
pass "#1206 AC3·AC5: a duplicate report links B to A and keeps it out of the queue"

# #1206 AC3: A가 resolved가 되면 연결된 B는 verifying으로 넘어가 A의 PR·병합·배포 시각을 받고, 다음 판정에서 B가 다시 나오면 regressed다.
im_state '.signatures["sentry:101"] += {status:"verifying", merged_at:"2026-01-01T00:00:00Z", merge_commit:"c0ffee", deployed_at:"2026-01-01T00:00:00Z"}'
rm -f "$IA_STUB/im-events.json"
im_af verify --project acme
assert_eq "resolved" "$(im_sig 101 .status)" "A resolves when its window stays quiet"
assert_eq "verifying|$IM_A_PR|2026-01-01T00:00:00Z|c0ffee|2026-01-01T00:00:00Z|sentry:101" \
  "$(im_sig 202 '| "\(.status)|\(.pr)|\(.merged_at)|\(.merge_commit)|\(.deployed_at)|\(.duplicate_of.signature)"')" "B moves to verifying with A's fix"
printf '[{"dateCreated":"2026-06-01T00:00:00Z"}]\n' >"$IA_STUB/im-events.json"
im_af verify --project acme
assert_eq "regressed|resolved" "$(im_sig 202 .status)|$(im_sig 101 .status)" "B regresses on its own events while A stays resolved"
pass "#1206 AC3: a linked signature is judged for recurrence once its target resolves"

# #1206 AC3: 같은 흐름에서 B가 관찰 창 동안 조용하면 resolved다.
im_reset
im_seed_a verifying
im_state '.signatures["sentry:101"] += {merged_at:"2026-01-01T00:00:00Z", merge_commit:"c0ffee", deployed_at:"2026-01-01T00:00:00Z"}
  | .signatures["sentry:202"] = {status:"duplicate", duplicate_of:{signature:"sentry:101", pr:"https://github.com/acme/svc/pull/77", at:"2026-12-02T00:00:00Z"},
      title:"KeyError 202", provider:"sentry", meta:{id:"202"}, baseline:{count:50, window_hours:24}, attempts:0}'
im_af verify --project acme
im_af verify --project acme
assert_eq "resolved|resolved" "$(im_sig 101 .status)|$(im_sig 202 .status)" "a quiet linked signature resolves after its target"
pass "#1206 AC3: a quiet linked signature resolves"

# #1206: A가 진행 중이 아니면(PR이 닫힘) duplicate_of를 받아도 연결하지 않고 기존 결정 대기 경로를 탄다.
im_reset
im_seed_a declined
ia_mode "$IM_DUP_MODE"
im run >/dev/null 2>&1
assert_eq "needs-decision|runner_exit_20|null" "$(im_rec 202 '| "\(.status)|\(.reason)|\(.duplicate_of)"')" "a duplicate of a finished fix is not linked"
assert_eq "awaiting_approval|null" "$(im_sig 202 '| "\(.status)|\(.duplicate_of)"')" "B's signature waits for a person"
pass "#1206: a duplicate report against a fix that is not in progress goes to a person"

# ── #1223 retry <key>: 멈춘 모니터링 기록을 키로 다시 큐에 넣는다 ──
IM_KEY="acme#monitor:sentry:101"
im_cksum() { cksum <"$IA_DATA/issue-auto/state.json"; }
im_runs_n() { wc -l <"$IA_DATA/issue-auto/runs.jsonl" | tr -d ' '; }

# #1223 AC1: 결정 없이 멈춘 needs-decision(decision_cursor.ids=[]·runner_status·남은 clone·resume_args) 기록은 후보 목록에 시그니처가 없어도
# retry로 queued가 되고(런 필드 비움, clone·resume_args 정리, replaced_run 이벤트), 다음 run이 새 clone에서 새 런으로 시작한다.
im_reset
ia_mode '{"exit":20,"status":"user_decision"}'
im run >/dev/null 2>&1
assert_eq "needs-decision|runner_exit_20" "$(im_rec 101 '| "\(.status)|\(.reason)"')" "setup: the monitor run stops without a decision question"
IM_OLD_RUN="$(im_rec 101 .run_id)"; IM_OLD_CLONE="$(im_rec 101 .clone)"
assert_file "$IM_OLD_CLONE/.ai-harness/workflows/workflow-driver.sh"
IM_ARGS="$TEST_TMP/im-retry.args"
printf -- '--decide x\n' >"$IM_ARGS"
im_ia_state --arg f "$IM_ARGS" --arg k "$IM_KEY" '.issues[$k] += {resume_args:$f, decision_cursor:{at:"2026-12-10T00:00:00Z", ids:[]}, runner_status:"user_decision"}'
printf '' >"$IA_STUB/im-errors"
rc=0; IM_OUT="$(im retry "$IM_KEY" 2>"$TEST_TMP/im-retry.err")" || rc=$?
assert_eq 0 "$rc" "retry on a stopped needs-decision monitor record succeeds ($(cat "$TEST_TMP/im-retry.err"))"
assert_contains "$IM_OUT" '"changed":true' "retry reports the change"
assert_eq "queued|retry|null|null|null|null" "$(im_rec 101 '| "\(.status)|\(.reason)|\(.run_id)|\(.clone)|\(.resume_args)|\(.runner_dir)"')" "the record is queued with the run fields cleared"
[[ ! -d "$IM_OLD_CLONE" ]] || fail "retry removes the old clone ($IM_OLD_CLONE)"
assert_not_file "$IM_ARGS"
assert_eq "retry|$IM_OLD_RUN|cli" "$(jq -r 'select(.event == "queued" and .issue == "acme#monitor:sentry:101") | "\(.reason)|\(.replaced_run)|\(.by)"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)" \
  "the queued event names the replaced run"
# 새 런도 결정 없이 멈추게 해 clone이 남게 한다(PR을 열면 clone을 지운다).
im run >/dev/null 2>&1
assert_eq 2 "$(grep -c '^start --issue monitor:sentry:101 ' "$IA_STUB/runner.log")" "the next run starts the monitor record again"
assert_eq 0 "$(grep -c '^resume ' "$IA_STUB/runner.log" || true)" "the new run is a fresh start, not a resume"
IM_NEW_CLONE="$(im_rec 101 .clone)"
[[ -n "$IM_NEW_CLONE" && "$IM_NEW_CLONE" != null && "$IM_NEW_CLONE" != "$IM_OLD_CLONE" && -d "$IM_NEW_CLONE" ]] || fail "the new run uses a new clone ($IM_NEW_CLONE)"
[[ "$(im_rec 101 .run_id)" != "$IM_OLD_RUN" ]] || fail "the new run has a new run id"
assert_eq "needs-decision" "$(im_rec 101 .status)" "the retried monitor run finishes on its own"
pass "#1223 AC1: retry requeues a needs-decision monitor record without a candidate and the next run starts fresh"

# #1223 AC1: failed 모니터링 기록도 같은 흐름으로 queued가 되고 다음 run이 띄운다.
im_reset
HM_AUTOFIX_GUARD_CMD=false im run >/dev/null 2>&1
assert_eq "failed" "$(im_rec 101 .status)" "setup: the monitor record failed"
printf '' >"$IA_STUB/im-errors"
im retry "$IM_KEY" >"$TEST_TMP/im-retry.out" 2>&1 || fail "retry on a failed monitor record succeeds ($(cat "$TEST_TMP/im-retry.out"))"
assert_eq "queued|retry" "$(im_rec 101 '| "\(.status)|\(.reason)"')" "the failed record is queued"
assert_eq "null" "$(jq -r 'select(.event == "queued" and .issue == "acme#monitor:sentry:101") | .replaced_run' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)" "a failed record names no replaced run"
im run >/dev/null 2>&1
assert_eq 1 "$(grep -c '^start --issue monitor:sentry:101 ' "$IA_STUB/runner.log")" "the next run starts the failed record"
pass "#1223 AC1: retry requeues a failed monitor record"

# #1223 AC2: 열린 결정 질문(decisions.json open + waiting_decision)과 decision_rejected 기록은 거부한다 — exit 3, answer 안내, state 바이트 그대로.
im_reset
ia_mode '{"exit":10,"status":"waiting_decision"}'
im run >/dev/null 2>&1
assert_eq "needs-decision|waiting_decision" "$(im_rec 101 '| "\(.status)|\(.runner_status)"')" "setup: the monitor run waits for a decision"
jq -n '[{id:"D1", question:"범위?", options:[{key:"A", text:"좁게"}], recommended:"A", status:"open"}]' >"$(im_rec 101 .runner_dir)/decisions.json"
IM_SUM="$(im_cksum)"; IM_N="$(im_runs_n)"
rc=0; im retry "$IM_KEY" >"$TEST_TMP/im-retry.out" 2>"$TEST_TMP/im-retry.err" || rc=$?
assert_eq 3 "$rc" "retry refuses a record with an open decision question"
assert_contains "$(cat "$TEST_TMP/im-retry.err")" "answer --run $(im_rec 101 .run_id)" "the refusal points to answer"
assert_eq "$IM_SUM|$IM_N" "$(im_cksum)|$(im_runs_n)" "the refused retry changes nothing"
im_ia_state --arg k "$IM_KEY" '.issues[$k] += {reason:"decision_rejected", runner_status:"user_decision"}'
IM_SUM="$(im_cksum)"
rc=0; im retry "$IM_KEY" >/dev/null 2>"$TEST_TMP/im-retry.err" || rc=$?
assert_eq "3|$IM_SUM" "$rc|$(im_cksum)" "retry refuses a decision_rejected record without changes"
assert_contains "$(cat "$TEST_TMP/im-retry.err")" "answer" "the decision_rejected refusal points to answer"
pass "#1223 AC2: retry refuses records with an open decision question"

# #1223 AC3: 진행 중(working·queued) 기록은 아무것도 바꾸지 않는다 — exit 0, changed:false.
for st in working queued; do
  im_ia_state --arg k "$IM_KEY" --arg s "$st" '.issues[$k] += {status:$s}'
  IM_SUM="$(im_cksum)"; IM_N="$(im_runs_n)"
  rc=0; IM_OUT="$(im retry "$IM_KEY" 2>/dev/null)" || rc=$?
  assert_eq "0|false|$st" "$rc|$(jq -r '"\(.changed)|\(.status)"' <<<"$IM_OUT")" "retry on a $st record is a no-op"
  assert_eq "$IM_SUM|$IM_N" "$(im_cksum)|$(im_runs_n)" "retry on a $st record leaves state and events alone"
done
pass "#1223 AC3: retry leaves in-progress records alone"

# #1223 인자 오류·tick lock: 인자 없음·트래커 키·없는 기록은 exit 2, tick lock을 살아 있는 pid가 잡고 있으면 exit 1이고 상태는 그대로다.
rc=0; im retry >/dev/null 2>&1 || rc=$?; assert_eq 2 "$rc" "retry without a key is a usage error"
rc=0; im retry 'acme#7' >/dev/null 2>"$TEST_TMP/im-retry.err" || rc=$?; assert_eq 2 "$rc" "retry rejects a tracker key"
assert_contains "$(cat "$TEST_TMP/im-retry.err")" "harness:retry" "the tracker key error points to the retry label"
rc=0; im retry 'acme#monitor:sentry:999' >/dev/null 2>&1 || rc=$?; assert_eq 2 "$rc" "retry on a missing record exits 2"
im_ia_state --arg k "$IM_KEY" '.issues[$k] += {status:"failed", reason:"runner_failed"}'
mkdir -p "$IA_DATA/issue-auto/.tick.lock" && printf '%s\n' "$$" >"$IA_DATA/issue-auto/.tick.lock/pid"
IM_SUM="$(im_cksum)"
rc=0; im retry "$IM_KEY" >/dev/null 2>"$TEST_TMP/im-retry.err" || rc=$?
rm -rf "$IA_DATA/issue-auto/.tick.lock"
assert_eq "1|$IM_SUM" "$rc|$(im_cksum)" "retry waits briefly for the tick lock and gives up without changes"
assert_contains "$(cat "$TEST_TMP/im-retry.err")" "회차가 도는 중" "the lock error says a tick is running"
pass "#1223: retry rejects bad keys and respects the tick lock"

# #1309 R7·R8: 모니터링 실행만 러너에 리뷰어 env를 넘기고, 실행이 PR을 남기면 시그니처에 지정 결과를 기록한다. 실제 러너처럼 hook이 PR을 시그니처에 연결한다.
im_rv_mode() { # $1=PR 번호 [$2=PR 도구가 남길 결과 JSON]
  local h='printf "%s|%s\n" "${HM_PR_REVIEWERS-unset}" "${HM_PR_REVIEWERS_RESULT:+file}" >>"$IA_STUB/reviewers-env.log"'
  h+="; [[ -z \"\${HM_AUTOFIX_AUTO:-}\" ]] || bash \"\$HM_PLUGIN_ROOT/scripts/autofix-auto.sh\" queue link --project acme --signature sentry:101 --pr https://github.com/acme/svc/pull/$1 >/dev/null"
  [[ -z "${2:-}" ]] || h+="; printf '%s' '$2' >\"\$HM_PR_REVIEWERS_RESULT\""
  ia_mode "$(jq -cn --arg p "https://github.com/acme/svc/pull/$1" --arg h "$h" '{exit:0, status:"done", pr:$p, hook:$h}')"
}
im_rv() { HARNESS_METRICS_DIR="$IA_DATA" bash "$ROOT/scripts/autofix-auto.sh" status --project acme | jq -r 'select(.signature == "sentry:101") | .reviewers | "\(.status)|\(.requested | tojson)|\(.reason)"'; }
jq '.autofix = {reviewers:["team-default"]}' "$IA_REPO/.ai-harness/harness.json" >"$TEST_TMP/im-m" && cp "$TEST_TMP/im-m" "$IA_REPO/.ai-harness/harness.json"
im_commit_runner "$IA_RUNNER" 1
im_reset; rm -f "$IA_STUB/reviewers-env.log"
im_conf 'HM_AUTOFIX_REVIEWERS_REPOS="acme=alice|acme/core"'
im_rv_mode 31 '{"status":"requested","requested":["alice","acme/core"],"reason":null}'
im run >/dev/null 2>&1
assert_eq "alice,acme/core|file" "$(cat "$IA_STUB/reviewers-env.log")" "R7: the runner gets the personal reviewers"
assert_eq 'requested|["alice","acme/core"]|null' "$(im_rv)" "R7: status shows the requested reviewers"
assert_eq "0" "$(find "$IA_DATA/issue-auto/pending" -name 'reviewers-*' | wc -l | tr -d ' ')" "R7: the result file is removed"
im_reset; rm -f "$IA_STUB/reviewers-env.log"
im_rv_mode 32
im run >/dev/null 2>&1
assert_eq "team-default|file" "$(cat "$IA_STUB/reviewers-env.log")" "R7: the manifest applies without a personal entry"
assert_eq 'failed|[]|existing_pr' "$(im_rv)" "a reused PR has no reviewer request"
pass "#1309 R7: a monitor run passes reviewers to the runner and records the result"

im_reset; rm -f "$IA_STUB/reviewers-env.log"
im_rv_mode 33 '{"status":"failed","requested":[],"reason":"HTTP 400: not a member"}'
im run >/dev/null 2>&1
assert_eq "needs-review|pr_open|failed|[]|HTTP 400: not a member" "$(im_rec 101 .status)|$(im_sig 101 .status)|$(im_rv)" "R8: a failed request keeps the PR and its reason"
git -C "$IA_REPO" show HEAD~1:.ai-harness/harness.json >"$IA_REPO/.ai-harness/harness.json"
im_commit_runner "$IA_RUNNER" 1
im_reset; rm -f "$IA_STUB/reviewers-env.log"
ia_issue 7 alice "" "$ACC"
im_rv_mode 34
im run >/dev/null 2>&1
assert_eq "unset|" "$(sort -u "$IA_STUB/reviewers-env.log")" "R8: tracker runs and unconfigured repositories get no reviewer env"
assert_eq "2" "$(wc -l <"$IA_STUB/reviewers-env.log" | tr -d ' ')" "both runs ran"
assert_eq "pr_open|none|[]|not_configured" "$(im_sig 101 .status)|$(im_rv)" "R8: no setting is recorded as none"
im_reset; rm -f "$IA_STUB/reviewers-env.log"
im_conf 'HM_AUTOFIX_REVIEWERS_REPOS="acme=alice"'
ia_issue 7 alice "" "$ACC"
im_rv_mode 35
im run >/dev/null 2>&1
assert_eq "alice|file unset|" "$(sort "$IA_STUB/reviewers-env.log" | paste -sd ' ' -)" "R8: with a setting only the monitor run gets the env"
pass "#1309 R8: reviewer problems never change the run result"

# #1347: worker가 죽어도 결과를 인수한 회차가 리뷰어 지정 결과를 시그니처에 남기고 결과 파일을 지운다.
im_reset; rm -f "${IA_STUB:?}/reviewers-env.log" "${IA_STUB:?}"/hold-* "${IA_STUB:?}"/release*
im_conf 'HM_AUTOFIX_REVIEWERS_REPOS="acme=alice"'
im_rv_mode 36 '{"status":"requested","requested":["alice"],"reason":null}'
ia_mode "$(jq -c '. + {hold:true}' "$IA_STUB/runner-mode.json")"
IA_FOREGROUND=0 im run >/dev/null 2>&1
im_wait() { local _; for _ in $(seq 1 900); do "$@" && return 0; sleep 0.1; done; touch "$IA_STUB/release"; fail "timed out waiting: $*"; }
im_held() { [[ -f "$IA_STUB/hold-monitor:sentry:101" && "$(im_rec 101 .run_id)" != null ]]; }
im_dead() { ! kill -0 "$1" 2>/dev/null; }
im_wait im_held
IM_W="$(im_rec 101 .worker_pid)"
read -r IM_R IM_S <"$IA_STUB/hold-monitor:sentry:101"
[[ "$(ps -o args= -p "$IM_W")" == *"$ROOT/scripts/issue-auto.sh worker acme#monitor:sentry:101"* ]] || { touch "$IA_STUB/release"; fail "pid $IM_W is not the monitor worker"; }
kill -KILL "$IM_W"
im_wait im_dead "$IM_W"
touch "$IA_STUB/release"
im_wait im_dead "$IM_R"
im_wait im_dead "$IM_S"
im run >/dev/null 2>&1
assert_eq 'needs-review|requested|["alice"]|null' "$(im_rec 101 .status)|$(im_rv)" "the adopting worker records the reviewer result"
assert_eq "1" "$(wc -l <"$IA_STUB/reviewers-env.log" | tr -d ' ')" "the adopting worker starts no second runner"
assert_eq "0" "$(find "$IA_DATA/issue-auto/pending" -name 'reviewers-*' | wc -l | tr -d ' ')" "the adopted result file is removed"
rm -f "${IA_STUB:?}"/hold-* "${IA_STUB:?}"/release*
pass "#1347: an adopted monitor run keeps its reviewer result"

# AC-guard·needs_runner: 러너가 --guard를 모르면 runner_no_guard로 failed(러너 호출 없음), 러너나 bug-fix 그래프가 없으면 needs_runner만 남긴다.
im_commit_runner "$IM_OLD_RUNNER" 1
im_reset
im run >/dev/null 2>&1
assert_eq "failed|runner_no_guard|0" "$(im_rec 101 '| "\(.status)|\(.reason)"')|$(ia_starts)" "an old runner without --guard is not started"
im_commit_runner "$IA_RUNNER" 0
im_reset
im run >/dev/null 2>&1
assert_eq "null|0" "$(im_rec 101 .status)|$(ia_starts)" "a repo without the bug-fix graph queues nothing"
assert_eq 1 "$(jq -Rn '[inputs | fromjson? | select(.event == "source_error" and .source == "monitor" and .reason == "needs_runner")] | length' "$IA_DATA/issue-auto/runs.jsonl")" "needs_runner is logged"
pass "AC-guard: an old runner or a missing graph never runs a monitor record headless"

finish_tests
