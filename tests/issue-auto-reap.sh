#!/usr/bin/env bash
# 회귀 테스트 — 이슈 감시 큐의 끝난 일 런 정리(scripts/issue-auto.sh reap_runs, #1124): sync·run 회차가 runs 루트의 멈춘 러너 런 중
# 이슈가 닫힌 런(issue_closed), 태그·릴리스 PR 병합이 끝난 릴리스 런(release_published), 같은 이슈의 오래된 런(superseded by <id>)을
# 플러그인 러너 abandon으로 닫는다. 러너가 살아 있는 런·열린 이슈·확인할 수 없는 릴리스는 그대로, 이슈 상태 조회는 회차당 graphql 한 번,
# 조회가 실패하면 아무 런도 바꾸지 않는다. 실제 GitHub은 부르지 않는다(가짜 gh, 로컬 bare origin, 임시 runs 루트).
# 실행: bash tests/run.sh issue-auto-reap
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

RP_DIR="svc-00000000"
rp_state() { printf '%s/%s/%s/state.json' "$IA_RUNS" "$RP_DIR" "$1"; }
mk_run() { # $1=run id $2=status $3=이슈 URL(빈 값이면 이슈 없음) [$4=추가 jq 식] — 러너가 남기는 모양의 state.json을 만든다
  mkdir -p "$(dirname "$(rp_state "$1")")"
  jq -n --arg id "$1" --arg st "$2" --arg u "$3" --arg r "$IA_REPO" '{run_id: $id, workflow: "feature", runtime: "codex", repo: $r,
      node: "approval", status: $st, started_at: "2026-11-01T00:00:00Z",
      history: [{from: "discover", outcome: "ok", to: "approval", at: "2026-11-01T00:05:00Z"}]}
    + (if $u == "" then {} else {issue: {ref: $u, source: "github", id: ($u | split("/") | last), url: $u, title: "t", acceptance: []}} end)
    | '"${4:-.}" >"$(rp_state "$1")"
}
rp_get() { jq -r "$2" "$(rp_state "$1")"; } # run id, jq 식
rp_url() { printf 'https://github.com/acme/%s/issues/%s' "${2:-svc}" "$1"; }
rp_graphql() { grep -c '^api graphql ' "$IA_STUB/gh.log" || true; }
rp_sums() { find "$IA_RUNS" -name state.json -exec cksum {} + | sort; }
dead_pid() { sleep 0 & local p=$!; wait "$p" 2>/dev/null || true; printf '%s' "$p"; }

# R1. 닫힌 이슈의 멈춘 런(user_decision·stopped·incomplete·waiting_approval, 러너가 죽은 running)은 abandoned·issue_closed가 되고
# 원래 상태와 history 전이를 남긴다. 열린 이슈의 런과 러너가 살아 있는 running 런은 그대로다. 저장소 둘·이슈 여럿이어도 graphql은 한 번.
ia_reset
for n in 11 13 14 15 16 17 18; do ia_issue "$n" bob "" "body"; done
ia_issue 12 bob "" "body"
for n in 11 13 14 15 16 17 18; do ia_edit_issue "$n" '.state = "CLOSED"'; done
mk_run r-ud user_decision "$(rp_url 11)"
mk_run r-st stopped "$(rp_url 13)"
mk_run r-inc incomplete "$(rp_url 14)"
mk_run r-wa waiting_approval "$(rp_url 15)"
mk_run r-dead running "$(rp_url 16)" ".process = {pid: $(dead_pid), lstart: \"x\"}"
sleep 30 &
LIVE_PID=$!
LIVE_LSTART="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$LIVE_PID")"
mk_run r-live running "$(rp_url 17)" ".process = {pid: $LIVE_PID, lstart: \"$LIVE_LSTART\"}"
mk_run r-web stopped "$(rp_url 18 web)"
mk_run r-open stopped "$(rp_url 12)"
LIVE_SUM="$(cksum <"$(rp_state r-live)")" OPEN_SUM="$(cksum <"$(rp_state r-open)")"
rc=0; ia sync >/dev/null 2>&1 || rc=$?
assert_eq 0 "$rc" "sync exits 0"
for pair in r-ud:user_decision r-st:stopped r-inc:incomplete r-wa:waiting_approval r-dead:running r-web:stopped; do
  id="${pair%%:*}" from="${pair#*:}"
  assert_eq "abandoned:issue_closed:$from" "$(rp_get "$id" '"\(.status):\(.abandoned.reason):\(.abandoned.from_status)"')" "$id on a closed issue is abandoned"
  assert_eq "abandoned:issue_closed" "$(rp_get "$id" '.history[-1] | "\(.outcome):\(.reason)"')" "$id records the abandoned transition in history"
done
assert_eq "$LIVE_SUM" "$(cksum <"$(rp_state r-live)")" "a run whose runner is alive is left alone"
assert_eq "$OPEN_SUM" "$(cksum <"$(rp_state r-open)")" "a run on an open issue is left alone"
kill -0 "$LIVE_PID" 2>/dev/null || fail "the live runner stand-in is still running"
assert_eq 1 "$(rp_graphql)" "one graphql call reads every issue state in the round"
assert_eq 6 "$(grep -c '"event":"run_reaped"' "$IA_DATA/issue-auto/runs.jsonl" || true)" "each closed run is logged as run_reaped"
assert_eq "r-ud:issue_closed" "$(jq -r 'select(.event == "run_reaped" and .run_id == "r-ud") | "\(.run_id):\(.reason)"' "$IA_DATA/issue-auto/runs.jsonl")" "the event carries the run id and reason"
kill "$LIVE_PID" 2>/dev/null || true
wait "$LIVE_PID" 2>/dev/null || true
pass "sync abandons stopped runs of closed issues with one batched lookup, and leaves open issues and live runners alone"

# R2. 이슈 상태 조회가 실패하면(오프라인) 닫힌 이슈의 런·중복 런 모두 바이트 그대로다.
ia_reset
ia_issue 21 bob "" "body"
ia_issue 22 bob "" "body"
ia_edit_issue 21 '.state = "CLOSED"'
mk_run r-closed stopped "$(rp_url 21)"
mk_run r-dup-old stopped "$(rp_url 22)"
mk_run r-dup-new stopped "$(rp_url 22)" '.started_at = "2026-11-03T00:00:00Z" | .history[-1].at = "2026-11-03T00:05:00Z"'
touch "$IA_STUB/graphql-fail"
BEFORE="$(rp_sums)"
rc=0; ia sync >/dev/null 2>&1 || rc=$?
assert_eq 0 "$rc" "sync exits 0 when the lookup fails"
assert_eq "$BEFORE" "$(rp_sums)" "a failed lookup changes no run"
assert_eq 1 "$(rp_graphql)" "the failed lookup is tried once"
assert_eq 0 "$(grep -c '"event":"run_reaped"' "$IA_DATA/issue-auto/runs.jsonl" || true)" "no run is logged as reaped"
assert_contains "$(cat "$IA_DATA/issue-auto/runs.jsonl")" '"event":"reap_skipped"' "the skipped round is logged"
pass "a failed issue lookup leaves every run as it was"

# R3. 같은 이슈의 멈춘 런 둘: 오래된 쪽만 superseded by <최근 id>로 닫고 최근 쪽은 그대로(이슈 열림).
rm -f "$IA_STUB/graphql-fail"
: >"$IA_STUB/gh.log"
NEW_SUM="$(cksum <"$(rp_state r-dup-new)")"
ia sync >/dev/null 2>&1 || true
assert_eq "abandoned:superseded by r-dup-new" "$(rp_get r-dup-old '"\(.status):\(.abandoned.reason)"')" "the older run of the same issue is superseded"
assert_eq "$NEW_SUM" "$(cksum <"$(rp_state r-dup-new)")" "the most recent run of the issue is kept"
assert_eq "abandoned:issue_closed" "$(rp_get r-closed '"\(.status):\(.abandoned.reason)"')" "the closed issue run is abandoned once the lookup works"
pass "an older run of the same issue is closed as superseded by the most recent one"

# R4. 릴리스 런: origin에 태그가 있고 릴리스 PR이 MERGED이며 develop 동기화(.release.sync)까지 기록됐으면 release_published로 닫는다.
# 태그가 없거나 PR이 열려 있거나, 태그 뒤 verify·record·sync 단계에서 멈췄으면(sync 기록 없음) 그대로 — resume으로 마저 끝낸다.
ia_reset
REL_ORIGIN="$TEST_TMP/rel-origin.git" REL_REPO="$TEST_TMP/rel-repo"
git init -q --bare "$REL_ORIGIN"
make_repo "$REL_REPO" "$REL_ORIGIN"
git -C "$REL_REPO" tag v1.2.0
git -C "$REL_REPO" push -q origin HEAD:main v1.2.0 2>/dev/null
jq -n '{"https://github.com/acme/svc/pull/90": "MERGED", "https://github.com/acme/svc/pull/91": "OPEN"}' >"$IA_STUB/prs.json"
rel() { # $1=id $2=tag $3=pr [$4=release 추가 jq] — 러너가 start 때 남긴 .origin으로 태그를 본다(worktree가 지워진 실행도)
  mk_run "$1" user_decision "" ".workflow = \"release\" | .repo = \"$TEST_TMP/gone-worktree\" | .origin = \"$REL_ORIGIN\"
    | .release = ({version: \"x\", tag: \"$2\", sync: {fast_forward: true}} ${4:-}) | .publish = {pr_url: \"https://github.com/acme/svc/pull/$3\"}"
}
rel r-rel-ok v1.2.0 90
rel r-rel-notag v1.3.0 90
rel r-rel-open v1.2.0 91
rel r-rel-nosync v1.2.0 90 "| del(.sync)"
# .origin이 없으면 실행 저장소의 origin으로 본다.
mk_run r-rel-repo user_decision "" ".workflow = \"release\" | .repo = \"$REL_REPO\" | .release = {version: \"x\", tag: \"v1.2.0\", sync: {fast_forward: false}} | .publish = {pr_url: \"https://github.com/acme/svc/pull/90\"}"
NOTAG_SUM="$(cksum <"$(rp_state r-rel-notag)")" OPENPR_SUM="$(cksum <"$(rp_state r-rel-open)")" NOSYNC_SUM="$(cksum <"$(rp_state r-rel-nosync)")"
ia sync >/dev/null 2>&1 || true
assert_eq "abandoned:release_published:user_decision" "$(rp_get r-rel-ok '"\(.status):\(.abandoned.reason):\(.abandoned.from_status)"')" "a published release run is abandoned"
assert_eq "abandoned:release_published" "$(rp_get r-rel-repo '"\(.status):\(.abandoned.reason)"')" "without .origin the run repository's origin is read"
assert_eq "$NOTAG_SUM" "$(cksum <"$(rp_state r-rel-notag)")" "a release run without its tag on origin is left alone"
assert_eq "$OPENPR_SUM" "$(cksum <"$(rp_state r-rel-open)")" "a release run whose PR is open is left alone"
assert_eq "$NOSYNC_SUM" "$(cksum <"$(rp_state r-rel-nosync)")" "a release run stopped before its develop sync is left alone"
assert_eq 0 "$(rp_graphql)" "release runs need no issue lookup"
pass "a release run is closed only when its tag is on origin, its PR is merged and its sync is recorded"

# R5. 꺼져 있으면(HM_ISSUE_AUTO 없음) 정리하지 않는다. 켜진 run(tick) 회차도 정리한다.
ia_reset
ia_issue 31 bob "" "body"
ia_edit_issue 31 '.state = "CLOSED"'
mk_run r-off stopped "$(rp_url 31)"
rm -f "$IA_DATA/config"
ia sync >/dev/null 2>&1 || true
ia run >/dev/null 2>&1 || true
assert_eq "stopped" "$(rp_get r-off .status)" "nothing is reaped while the watch queue is off"
assert_eq 0 "$(rp_graphql)" "no lookup while off"
# shellcheck disable=SC2119  # 기본 설정
ia_conf
ia run >/dev/null 2>&1 || true
assert_eq "abandoned:issue_closed" "$(rp_get r-off '"\(.status):\(.abandoned.reason)"')" "the run round reaps too"
pass "reaping follows the watch queue switch and runs in both sync and run"

finish_tests
