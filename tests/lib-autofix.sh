#!/usr/bin/env bash
# autofix 영역(tests/autofix*.sh)이 source하는 공용 준비: monitor 설정을 커밋한 저장소와 로컬 bare 원격, 모니터링 HTTP·PR 상태 스텁,
# monitor-fetch·autofix-auto 실행 함수. tests/lib.sh 다음에 source한다. 단독 실행하지 않는다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다
AF_DATA="$TEST_TMP/autofix-data"
AF_STUB="$TEST_TMP/autofix-stub"
AF_ORIGIN="$TEST_TMP/autofix-origin.git"
AF_REPO="$TEST_TMP/autofix-repo"
mkdir -p "$AF_STUB" "$AF_DATA"
git init -q --bare "$AF_ORIGIN"
git clone -q "$AF_ORIGIN" "$AF_REPO" 2>/dev/null
git -C "$AF_REPO" config user.email test@example.com
git -C "$AF_REPO" config user.name test
# PR URL 소속 확인은 origin 설정값(github.com/acme/svc)으로, 실제 fetch·push는 로컬 bare 저장소로 간다.
git -C "$AF_REPO" remote set-url origin git@github.com:acme/svc.git
git -C "$AF_REPO" config url."$AF_ORIGIN".insteadOf git@github.com:acme/svc.git
af_manifest() { # $1=monitor json → develop에 커밋·push
  mkdir -p "$AF_REPO/.ai-harness"
  jq -n --argjson m "$1" '{project_id:"af-svc",level:"standard",git_policy:"pr-only",monitor:$m}' >"$AF_REPO/.ai-harness/harness.json"
  git -C "$AF_REPO" add -A && git -C "$AF_REPO" commit -q -m "monitor" && git -C "$AF_REPO" push -q origin HEAD:develop 2>/dev/null
  git -C "$AF_REPO" fetch -q origin
}
git -C "$AF_REPO" checkout -q -b develop
af_manifest '{"provider":"sentry","org":"acme","project":"api","environment":"production","min_events":10,"deploy_branch":"main","grace_hours":0,"quiet_hours":0}'
git -C "$AF_REPO" push -q origin develop:main 2>/dev/null

cat >"$AF_STUB/http" <<'EOF'
#!/usr/bin/env bash
# $1=METHOD $2=URL [$3=body]
printf '%s %s\n' "$1" "$2" >>"$AF_STUB/http.log"
case "$2" in
  */issues/\?query=*) cat "$AF_STUB/sentry-issues.json" ;;
  */events/latest/) cat "$AF_STUB/sentry-latest.json" ;;
  */events/\?start=*) cat "$AF_STUB/sentry-events.json" ;;
  */logs/events/search)
    if [[ "$3" == *'"from":"now-'* ]]; then cat "$AF_STUB/dd-logs.json"; else cat "$AF_STUB/dd-count.json"; fi ;;
  *) echo "unexpected $2" >&2; exit 9 ;;
esac
EOF
chmod +x "$AF_STUB/http"
jq -n '[
  {id:"101",title:"NullPointerException: \"user\" is null\tx",culprit:"UserService.load",count:"900",firstSeen:"2026-10-01T00:00:00Z",lastSeen:"2026-10-28T00:00:00Z",permalink:"https://acme.sentry.io/issues/101/",stats:{"24h":[[1,20],[2,30]]}},
  {id:"102",title:"rare",culprit:"x",count:"3",stats:{"24h":[[1,1],[2,2]]}}
]' >"$AF_STUB/sentry-issues.json"
jq -n '{message:"boom token=abcd1234secretvalue",entries:[{type:"exception",data:{values:[{type:"NullPointerException",value:"user is null",
  stacktrace:{frames:[{filename:"Lib.java",function:"x",lineNo:1,inApp:false},{filename:"UserService.java",function:"load",lineNo:42,inApp:true}]}}]}}],
  tags:[{key:"environment",value:"production"},{key:"user.email",value:"a@b.c"}]}' >"$AF_STUB/sentry-latest.json"
printf '[]\n' >"$AF_STUB/sentry-events.json"
export AF_STUB
af_fetch() { HARNESS_METRICS_DIR="$AF_DATA" HM_MONITOR_HTTP="$AF_STUB/http" "$ROOT/scripts/monitor-fetch.sh" "$@"; }
# 받은 URL을 pr-calls.log에 남긴다. $AF_STUB/pr-fail이 있으면 그 내용을 stderr로 내고 실패한다(PR 상태 조회 실패, #1194).
# 종료 코드는 pr-fail-rc(없으면 1). pr-fail-match가 있으면 URL에 그 문자열이 든 PR만 실패한다(#1311).
cat >"$AF_STUB/pr" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$1" >>"$AF_STUB/pr-calls.log"
match="" rc=1
[[ ! -f "$AF_STUB/pr-fail-match" ]] || match="$(<"$AF_STUB/pr-fail-match")"
[[ ! -f "$AF_STUB/pr-fail-rc" ]] || rc="$(<"$AF_STUB/pr-fail-rc")"
if [[ -f "$AF_STUB/pr-fail" && "$1" == *"$match"* ]]; then cat "$AF_STUB/pr-fail" >&2; exit "$rc"; fi
cat "$AF_STUB/pr-state.json"
EOF
chmod +x "$AF_STUB/pr"
# 무인 실행은 이슈 감시 큐가 한다(#1197). autofix-auto.sh는 판정(sweep=verify)·후보·큐 상태 기록만 한다.
af_auto() {
  HARNESS_METRICS_DIR="$AF_DATA" HM_AUTOFIX_AUTO=1 HM_AUTOFIX_REPOS="${HM_AUTOFIX_REPOS-other, af-svc}" HM_MONITOR_HTTP="$AF_STUB/http" \
    HM_AUTOFIX_PR_STATUS_CMD="$AF_STUB/pr" \
    HM_AUTOFIX_REPOS_CMD="$ROOT/scripts/sync-auto.sh repos --root $AF_REPO" "$ROOT/scripts/autofix-auto.sh" "$@"
}
af_sig() { HARNESS_METRICS_DIR="$AF_DATA" "$ROOT/scripts/autofix-auto.sh" status --project af-svc | jq -r --arg s "${2:-sentry:101}" "select(.signature==\$s) | $1"; }
af_state() { jq "$1" "$AF_DATA/autofix/p-af-svc/state.json" >"$AF_STUB/st.tmp" && mv "$AF_STUB/st.tmp" "$AF_DATA/autofix/p-af-svc/state.json"; }
# 이슈 감시 worker가 모니터링 기록 하나를 PR까지 진행할 때 남기는 큐 상태 기록을 그대로 따라 한다: 후보 → queued → working → PR 연결 → pr-open.
af_queue_pr() { # $1=PR URL [$2=signature]
  local sig="${2:-sentry:101}"
  af_auto queue candidates --project af-svc --root "$AF_REPO" >/dev/null
  af_auto queue mark --project af-svc --signature "$sig" --state queued
  af_auto queue mark --project af-svc --signature "$sig" --state working
  af_auto queue link --project af-svc --signature "$sig" --pr "$1" >/dev/null
  af_auto queue mark --project af-svc --signature "$sig" --state pr-open
}
# 뒤 블록 영역의 앞단: autofix 앞 블록이 남기던 상태(자동 수정이 연 PR 1, 상태 파일)를 다시 만든다.
af_prime() {
  af_queue_pr https://github.com/acme/svc/pull/1
  [[ "$(af_sig '.status')" == pr_open ]] || fail "af_prime: the queue did not record the PR"
}
