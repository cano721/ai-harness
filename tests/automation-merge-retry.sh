#!/usr/bin/env bash
# 회귀 테스트 — 이슈 감시 큐 자동 병합의 자기 재시도(#1096): 리뷰어 판정 실패(no_verdict·budget) 재시도, 같은 커밋의 다른 실행에서
# 통과한 불안정 CI job 재실행, 병합 시점 기준 브랜치 충돌의 merge 방식 갱신 뒤 재리뷰, 리뷰가 지목한 이슈 범위 밖 변경 제거 뒤 재리뷰,
# 보호 경로는 재시도 없이 사람에게. 호스트는 가짜 open-pr(상태·갱신·CI job·재실행), 리뷰는 PATH 앞 가짜 claude, 원격은 로컬 저장소다.
# 실행: bash tests/run.sh automation-merge-retry
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

AMX="$TEST_TMP/amx"
AM_DATA="$AMX/data"
AM_SINCE="2026-11-03T00:00:00Z"
AM_ACC='{"status":"done","criteria":[{"c":"동작한다","met":true}]}'
make_repo "$AMX/remote" https://github.com/acme/am.git
git -C "$AMX/remote" checkout -q -b develop
mkdir -p "$AMX/remote/.ai-harness" "$AMX/remote/tests"
jq -n '{project_id:"am-svc",harness_version:"0.1.0",git_policy:"pr-only",managed_files:{}}' >"$AMX/remote/.ai-harness/harness.json"
printf 'x\n' >"$AMX/remote/app.js"
printf 'base fixture\n' >"$AMX/remote/tests/fixture.txt"
git -C "$AMX/remote" add -A && git -C "$AMX/remote" commit -q -m base
git -C "$AMX/remote" update-ref refs/remotes/origin/develop develop
git clone -q "$AMX/remote" "$AMX/obj" 2>/dev/null
git -C "$AMX/obj" config user.email test@example.com && git -C "$AMX/obj" config user.name test
# 갱신·push용 임시 저장소는 https·ssh·git@ 원격만 받는다. GitHub URL을 로컬 원격으로 바꿔(insteadOf) 쓴다.
git -C "$AMX/obj" remote set-url origin https://github.com/acme/am-objects.git
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$AMX/remote.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/acme/am-objects.git
mkdir -p "$AMX/state" "$AMX/tmp"
export AMX_STATE="$AMX/state" AMX_REMOTE="$AMX/remote"

# 리뷰 diff 파일의 확인 마커를 모아 '-'로 잇는다(stdin: 프롬프트).
cat >"$AMX/nonces" <<'STUB'
#!/usr/bin/env bash
df="" l="" out=""
while IFS= read -r l || [[ -n "$l" ]]; do [[ -n "$df" || "$l" != "diff 파일: "* ]] || df="${l#diff 파일: }"; l=""; done
re='^@@ AUTO_MERGE_REVIEW_CHECKPOINT ([a-z0-9]+) @@$'
if [[ -n "$df" && -f "$df" ]]; then
  while IFS= read -r l || [[ -n "$l" ]]; do [[ ! "$l" =~ $re ]] || out="${out:+$out-}${BASH_REMATCH[1]}"; l=""; done <"$df"
fi
printf '%s\n' "$out"
STUB
chmod +x "$AMX/nonces"
export AMX_NONCES="$AMX/nonces"

# 가짜 claude: 모드 파일(pass|fail|noverdict|budget|oos)대로 결과 줄을 낸다. oos는 AMX_OOS 파일의 첫 줄(지목 경로, "-"면 빈 목록)을
# 하나씩 꺼내 out_of_scope 판정으로 내고, 꺼낼 줄이 없으면 pass다. 호출마다 AMX_CALLS에 한 줄, 받은 diff는 AMX_DIFF로.
mkdir -p "$AMX/bin"
cat >"$AMX/bin/claude" <<'STUB'
#!/usr/bin/env bash
IFS= read -r -d '' in || true
printf 'call\n' >>"$AMX_CALLS"
printf '%s' "$in" >"$AMX_PROMPT"
df="$(sed -n 's/^diff 파일: //p' <<<"$in" | head -n 1)"
if [[ -n "$df" && -f "$df" ]]; then cp "$df" "$AMX_DIFF"; else : >"$AMX_DIFF"; fi
re='AUTO_MERGE_REVIEW ([a-z0-9]{16}) pass'; token=""; [[ ! "$in" =~ $re ]] || token="${BASH_REMATCH[1]}"
nonces="$("$AMX_NONCES" <<<"$in")"
mode=pass; [[ ! -f "$AMX_MODE" ]] || mode="$(<"$AMX_MODE")"
line=""
if [[ "$mode" == oos ]]; then
  mode=pass
  if [[ -s "$AMX_OOS" ]]; then
    line="$(head -n 1 "$AMX_OOS")"; tail -n +2 "$AMX_OOS" >"$AMX_OOS.t"; mv "$AMX_OOS.t" "$AMX_OOS"; mode=oosline
    [[ "$line" != "-" ]] || line=""
  fi
fi
res() { jq -cn --arg r "$1" '{type:"result",subtype:"success",result:$r}'; }
case "$mode" in
  pass) res "$(printf '문제 없음\nAUTO_MERGE_REVIEW %s pass %s' "$token" "$nonces")" ;;
  fail) res "$(printf '결론: 테스트가 약해졌다\nAUTO_MERGE_REVIEW %s fail 테스트 약화' "$token")" ;;
  oosline) res "$(printf '이슈와 무관한 변경이 있다\nAUTO_MERGE_REVIEW %s fail out_of_scope: %s' "$token" "$line")" ;;
  noverdict) res '판정을 못 했다' ;;
  budget) printf '%s\n' '{"type":"result","subtype":"error_max_budget_usd","is_error":true}'; exit 1 ;;
esac
STUB
chmod +x "$AMX/bin/claude"
export AMX_MODE="$AMX/mode" AMX_CALLS="$AMX/calls" AMX_DIFF="$AMX/diff" AMX_OOS="$AMX/oos" AMX_PROMPT="$AMX/prompt"

# 가짜 PR 호스트(open-pr.sh 대역). --update-branch는 원격에서 기준 브랜치를 PR 브랜치로 병합(merge 커밋)하고 상태 head를 바꾼다.
# --ci-jobs는 state/<id>.jobs(없으면 []), 종료 코드는 state/ci-jobs-rc. --rerun-failed는 rerun.log에 "<PR>|<run>"을 남긴다(state/rerun-rc로 실패).
# --ci-env는 state/<id>.env(없으면 code 판정), 종료 코드는 state/ci-env-rc, 부른 PR은 ci-env.log.
cat >"$AMX/pr" <<'STUB'
#!/usr/bin/env bash
st="$AMX_STATE"
case "$1" in
  --status)
    # head는 실제 호스트처럼 원격 PR 브랜치가 가리키는 커밋이다(push하면 바로 바뀐다).
    id="${2##*/}"; [[ -f "$st/$id.json" ]] || exit 1
    if [[ -f "$st/$id.branch" ]] && h="$(git -C "$AMX_REMOTE" rev-parse -q --verify "refs/heads/$(<"$st/$id.branch")")"; then
      jq -c --arg h "$h" '.head = $h' "$st/$id.json"
    else printf '%s\n' "$(<"$st/$id.json")"; fi ;;
  --update-branch)
    id="${2##*/}"; printf '%s\n' "$2" >>"$st/update.log"
    rc=0; [[ ! -f "$st/update-rc" ]] || rc="$(<"$st/update-rc")"; [[ "$rc" == 0 ]] || exit "$rc"
    br="$(<"$st/$id.branch")"
    git -C "$AMX_REMOTE" checkout -q "$br" && git -C "$AMX_REMOTE" merge -q --no-edit develop >/dev/null 2>&1 || exit 5
    head="$(git -C "$AMX_REMOTE" rev-parse HEAD)"
    git -C "$AMX_REMOTE" checkout -q develop
    jq --arg h "$head" '.head = $h | .mergeable = "mergeable" | .behind = false' "$st/$id.json" >"$st/tmp.json" && mv "$st/tmp.json" "$st/$id.json" ;;
  --ci-jobs)
    printf '%s\n' "$2" >>"$st/ci-jobs.log"
    rc=0; [[ ! -f "$st/ci-jobs-rc" ]] || rc="$(<"$st/ci-jobs-rc")"; [[ "$rc" == 0 ]] || exit "$rc"
    f="$st/${2##*/}.jobs"; if [[ -f "$f" ]]; then printf '%s\n' "$(<"$f")"; else echo '[]'; fi ;;
  --ci-env)
    printf '%s\n' "$2" >>"$st/ci-env.log"
    rc=0; [[ ! -f "$st/ci-env-rc" ]] || rc="$(<"$st/ci-env-rc")"; [[ "$rc" == 0 ]] || exit "$rc"
    f="$st/${2##*/}.env"; if [[ -f "$f" ]]; then printf '%s\n' "$(<"$f")"; else echo '{"verdict":"code","runs":[]}'; fi ;;
  --rerun-failed)
    [[ "$3" == --run ]] || exit 2
    rc=0; [[ ! -f "$st/rerun-rc" ]] || rc="$(<"$st/rerun-rc")"; [[ "$rc" == 0 ]] || exit "$rc"
    printf '%s|%s\n' "$2" "$4" >>"$st/rerun.log" ;;
  --merge) printf '%s|%s|%s\n' "$2" "$4" "$6" >>"$st/merged.log" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$AMX/pr"

amx() { # auto-merge.sh 인자...
  TMPDIR="$AMX/tmp" PATH="$AMX/bin:$PATH" HM_ISSUE_AUTO_MERGE=1 HM_AUTO_MERGE_REVIEW_CMD="" HM_LLM_BACKOFF_HOURS=0 \
    HM_AUTO_MERGE_UPDATE_WAIT_SEC=2 HARNESS_METRICS_DIR="$AM_DATA" HM_OPEN_PR_CMD="$AMX/pr" "$ROOT/scripts/auto-merge.sh" "$@"
}
amx_url() { printf 'https://github.com/acme/am/pull/%s' "$1"; }
amx_enqueue() { # id head → stdout 마지막 줄
  amx enqueue --project am-svc --scope issue --repo "$AMX/remote" --objects "$AMX/obj" --base origin/develop --head "$2" --pr "$(amx_url "$1")" \
    --since "$AM_SINCE" --result improved --acceptance "$AM_ACC" | tail -n 1
}
amx_pr() { # id 파일... → origin/develop에서 딴 PR 브랜치(파일마다 한 줄 쓰기)를 원격에 올리고 호스트 상태를 적은 뒤 head를 찍는다
  local id="$1" f=""; shift
  git -C "$AMX/obj" checkout -q -B "pr-$id" origin/develop
  for f in "$@"; do
    mkdir -p "$AMX/obj/$(dirname "$f")" && printf 'change %s %s\n' "$id" "$f" >"$AMX/obj/$f"
  done
  git -C "$AMX/obj" add -A && git -C "$AMX/obj" commit -q -m "pr $id"
  git -C "$AMX/obj" push -q origin "pr-$id" 2>/dev/null
  printf 'pr-%s\n' "$id" >"$AMX/state/$id.branch"
  jq -n --arg h "$(git -C "$AMX/obj" rev-parse HEAD)" --arg r "pr-$id" \
    '{state:"open",head:$h,head_ref:$r,base:"develop",created:"2026-11-03T00:05:00",activity:0,mergeable:"mergeable",ci:"success",draft:true,behind:false}' \
    >"$AMX/state/$id.json"
  git -C "$AMX/obj" rev-parse HEAD
}
amx_set() { jq "$2" "$AMX/state/$1.json" >"$AMX/state/tmp.json" && mv "$AMX/state/tmp.json" "$AMX/state/$1.json"; }
amx_advance() { # 기준 브랜치에 다른 PR이 병합된 것처럼 커밋을 더하고 objects clone이 새 base를 본다
  git -C "$AMX/remote" checkout -q develop
  printf '%s\n' "$1" >"$AMX/remote/other-$1.txt"
  git -C "$AMX/remote" add -A && git -C "$AMX/remote" commit -q -m "other $1"
  git -C "$AMX/remote" update-ref refs/remotes/origin/develop develop
  git -C "$AMX/obj" fetch -q origin
}
amx_start() { # data-name → 새 데이터 디렉토리·호출 기록
  AM_DATA="$AMX/data-$1"
  : >"$AMX_CALLS"; : >"$AMX/state/merged.log"; : >"$AMX/state/update.log"; : >"$AMX/state/rerun.log"; : >"$AMX/state/ci-jobs.log"; : >"$AMX/state/ci-env.log"
  rm -f "$AMX/state/update-rc" "$AMX/state/ci-jobs-rc" "$AMX/state/ci-env-rc" "$AMX/state/rerun-rc" "$AMX/state"/*.env "$AMX_OOS"
}
amx_mode() { printf '%s\n' "$1" >"$AMX_MODE"; }
amx_calls() { wc -l <"$AMX_CALLS" | tr -d ' '; }
amx_pfile() { printf '%s/auto-merge/pending/%s.json' "$AM_DATA" "$(printf '%s' "$(amx_url "$1")" | shasum | cut -c1-16)"; }
amx_p() { jq -r "$2" "$(amx_pfile "$1")"; }
amx_pending() { find "$AM_DATA/auto-merge/pending" -name '*.json' 2>/dev/null | wc -l | tr -d ' '; }
amx_runs() { jq -sr "$1" "$AM_DATA/harvest-auto/runs.jsonl"; }
amx_last() { amx_runs "[.[] | select(.artifact == \"$(amx_url "$1")\")] | last | \"\(.event)|\(.reason // \"\")\""; }
amx_lines() { grep -c . "$1" 2>/dev/null || true; }

# AMX-R1 리뷰어 오류(no_verdict): enqueue는 review_pending으로 남기고, 다음 sweep에서 리뷰가 통과하면 병합된다.
amx_start r1
AMX_H1="$(amx_pr 701 src/a.js)"
amx_mode noverdict
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(amx_enqueue 701 "$AMX_H1")" "a review without a verdict stays queued as review pending"
assert_eq "true|0|no_verdict" "$(amx_p 701 '"\(.review_pending)|\(.review_retries)|\(.review_error)"')" "the entry records review_pending for no_verdict"
assert_eq "0" "$(amx_runs '[.[] | select(.event == "auto_merge_skipped")] | length')" "no skip for a missing verdict"
amx_mode pass
assert_eq "" "$(amx sweep)" "the retry sweep prints nothing"
assert_eq "$(amx_url 701)|$AMX_H1|default" "$(<"$AMX/state/merged.log")" "a passing re-review merges"
assert_eq "2" "$(amx_calls)" "the review ran at enqueue and once in the sweep"
pass "AMX-R1 a review without a verdict is retried and merges after a pass"

# AMX-R2 계속 no_verdict면 재시도 3회 뒤 independent_review_error:no_verdict로 사람에게 넘긴다.
amx_start r2
AMX_H2="$(amx_pr 702 src/b.js)"
amx_mode noverdict
assert_eq "auto_merge_review_pending independent_review_error:no_verdict" "$(amx_enqueue 702 "$AMX_H2")" "PR 702 waits on no_verdict"
amx sweep >/dev/null; amx sweep >/dev/null
assert_eq "2|true" "$(amx_p 702 '"\(.review_retries)|\(.review_pending)"')" "two retries keep the entry"
amx sweep >/dev/null
assert_eq "0" "$(amx_pending)" "the entry is dropped after the third retry"
assert_eq "auto_merge_skipped|independent_review_error:no_verdict" "$(amx_last 702)" "the give-up names no_verdict"
assert_eq "4" "$(amx_calls)" "the review ran at enqueue and in three retries"
assert_eq "" "$(<"$AMX/state/merged.log")" "never merged without a pass"
pass "AMX-R2 a persistent missing verdict is handed over after the retry limit"

# AMX-R3 예산 초과(budget)도 같은 재시도 경로다.
amx_start r3
AMX_H3="$(amx_pr 703 src/c.js)"
amx_mode budget
assert_eq "auto_merge_review_pending independent_review_error:budget" "$(amx_enqueue 703 "$AMX_H3")" "a review over budget stays queued as review pending"
assert_eq "true|budget" "$(amx_p 703 '"\(.review_pending)|\(.review_error)"')" "the entry records the budget cause"
amx_mode pass
amx sweep >/dev/null
assert_eq "$(amx_url 703)|$AMX_H3|default" "$(<"$AMX/state/merged.log")" "a passing re-review after budget merges"
amx_start r3b
AMX_H3B="$(amx_pr 704 src/d.js)"
amx_mode budget
amx_enqueue 704 "$AMX_H3B" >/dev/null
amx sweep >/dev/null; amx sweep >/dev/null; amx sweep >/dev/null
assert_eq "auto_merge_skipped|independent_review_error:budget" "$(amx_last 704)" "a persistent budget error is handed over after the retry limit"
pass "AMX-R3 a review over budget is retried like a missing verdict"

# AMX-C1 불안정 CI: 실패 job이 같은 커밋의 다른 실행에서 통과했으면 실패 run의 실패 job만 재실행하고 결론 없이 대기열에 남긴다.
amx_start c1
AMX_HC="$(amx_pr 711 src/e.js)"
amx_mode pass
assert_eq "auto_merge_queued" "$(amx_enqueue 711 "$AMX_HC")" "PR 711 is queued"
amx_set 711 '.ci = "failure"'
printf '%s\n' '[{"run":101,"name":"test","conclusion":"failure"},{"run":102,"name":"test","conclusion":"success"},{"run":101,"name":"lint","conclusion":"success"}]' >"$AMX/state/711.jobs"
assert_eq "" "$(amx sweep)" "a flaky failure prints nothing"
assert_eq "$(amx_url 711)|101" "$(<"$AMX/state/rerun.log")" "only the failed run is rerun"
assert_eq "1|1" "$(amx_p 711 .ci_reruns)|$(amx_pending)" "the rerun is counted and the PR stays queued"
assert_eq "0" "$(amx_runs '[.[] | select(.event == "auto_merge_skipped")] | length')" "no conclusion for a flaky failure"
assert_eq "" "$(<"$AMX/state/merged.log")" "a failing CI is never merged"
amx sweep >/dev/null
assert_eq "2|2" "$(amx_lines "$AMX/state/rerun.log")|$(amx_p 711 .ci_reruns)" "the second flaky failure is rerun again"
amx sweep >/dev/null
assert_eq "2" "$(amx_lines "$AMX/state/rerun.log")" "no rerun past the limit"
assert_eq "auto_merge_skipped|ci_failed:flaky_limit" "$(amx_last 711)" "the rerun limit hands the PR over as flaky_limit"
assert_eq "0" "$(amx_pending)" "the PR leaves the queue"
# 재실행 뒤 통과하면 병합된다.
AMX_HC2="$(amx_pr 712 src/f.js)"
amx_enqueue 712 "$AMX_HC2" >/dev/null
amx_set 712 '.ci = "failure"'
printf '%s\n' '[{"run":201,"name":"test","conclusion":"failure"},{"run":202,"name":"test","conclusion":"success"}]' >"$AMX/state/712.jobs"
amx sweep >/dev/null
amx_set 712 '.ci = "success"'
amx sweep >/dev/null
assert_eq "$(amx_url 712)|$AMX_HC2|default" "$(<"$AMX/state/merged.log")" "a rerun that passes merges"
pass "AMX-C1 a flaky CI job is rerun up to the limit"

# AMX-C2 다른 실행에 통과 기록이 없으면 진짜 실패다(재실행 없음). 호스트가 job 목록을 지원하지 않으면(exit 3) 지금처럼 ci_failed.
amx_start c2
AMX_HD="$(amx_pr 713 src/g.js)"
amx_enqueue 713 "$AMX_HD" >/dev/null
amx_set 713 '.ci = "failure"'
printf '%s\n' '[{"run":301,"name":"test","conclusion":"failure"},{"run":302,"name":"lint","conclusion":"success"},{"run":303,"name":"build","conclusion":"failure"},{"run":304,"name":"build","conclusion":"success"}]' >"$AMX/state/713.jobs"
amx sweep >/dev/null
assert_eq "auto_merge_skipped|ci_failed" "$(amx_last 713)" "a failure without a pass elsewhere is a real failure"
assert_eq "0" "$(amx_lines "$AMX/state/rerun.log")" "no rerun for a real failure"
AMX_HE="$(amx_pr 714 src/h.js)"
amx_enqueue 714 "$AMX_HE" >/dev/null
amx_set 714 '.ci = "failure"'
printf '%s\n' '[{"run":401,"name":"test","conclusion":"failure"},{"run":402,"name":"test","conclusion":"success"}]' >"$AMX/state/714.jobs"
printf '3\n' >"$AMX/state/ci-jobs-rc"
amx sweep >/dev/null
assert_eq "auto_merge_skipped|ci_failed" "$(amx_last 714)" "a host without job listing keeps ci_failed"
assert_eq "0" "$(amx_lines "$AMX/state/rerun.log")" "no rerun on an unsupported host"
pass "AMX-C2 a real or unreadable CI failure is handed over as ci_failed"

# AMX-C3 open-pr.sh --ci-jobs·--rerun-failed: 인자 검증(usage exit 2), GitHub 밖 호스트는 exit 3, gh 경로의 요청·출력 형태, --status의 head_ref.
AMX_RC=0; AMX_ERR="$("$ROOT/scripts/open-pr.sh" --ci-jobs 2>&1 >/dev/null)" || AMX_RC=$?
assert_eq "2" "$AMX_RC" "--ci-jobs without a PR URL is a usage error"
assert_contains "$AMX_ERR" "--ci-jobs" "usage explains --ci-jobs"
assert_contains "$AMX_ERR" "--rerun-failed" "usage explains --rerun-failed"
AMX_RC=0; "$ROOT/scripts/open-pr.sh" --rerun-failed https://github.com/o/r/pull/1 >/dev/null 2>&1 || AMX_RC=$?
assert_eq "2" "$AMX_RC" "--rerun-failed without --run is a usage error"
AMX_RC=0; "$ROOT/scripts/open-pr.sh" --rerun-failed https://github.com/o/r/pull/1 --run abc >/dev/null 2>&1 || AMX_RC=$?
assert_eq "2" "$AMX_RC" "--run must be a run id"
AMX_RC=0; "$ROOT/scripts/open-pr.sh" --ci-jobs https://bitbucket.org/ws/r/pull-requests/4 >/dev/null 2>&1 || AMX_RC=$?
assert_eq "3" "$AMX_RC" "Bitbucket CI jobs are not supported"
AMX_RC=0; "$ROOT/scripts/open-pr.sh" --rerun-failed https://bitbucket.org/ws/r/pull-requests/4 --run 7 >/dev/null 2>&1 || AMX_RC=$?
assert_eq "3" "$AMX_RC" "Bitbucket rerun is not supported"
mkdir -p "$AMX/gh"
cat >"$AMX/gh/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$AMX_STATE/gh.log"
case "$1 $2" in
  "pr view")
    if [[ "$*" == *headRefOid* && "$*" != *headRefName* ]]; then echo 1111111111111111111111111111111111111111
    else jq -n '{state:"OPEN",headRefOid:"1111111111111111111111111111111111111111",headRefName:"feat/x",baseRefName:"develop",mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",statusCheckRollup:[]}'; fi ;;
  "run list") printf '11\n12\n' ;;
  "run view") if [[ "$3" == 11 ]]; then jq -n '{jobs:[{name:"test",conclusion:"FAILURE"},{name:"lint",conclusion:"success"}]}'; else jq -n '{jobs:[{name:"test",conclusion:"success"}]}'; fi ;;
  "run rerun") exit 0 ;;
esac
STUB
chmod +x "$AMX/gh/gh"
: >"$AMX/state/gh.log"
assert_eq '[{"run":11,"name":"test","conclusion":"failure"},{"run":11,"name":"lint","conclusion":"success"},{"run":12,"name":"test","conclusion":"success"}]' \
  "$(PATH="$AMX/gh:$PATH" "$ROOT/scripts/open-pr.sh" --ci-jobs https://github.com/acme/svc/pull/3 | jq -c .)" "--ci-jobs collects the jobs of every run on the head commit"
assert_contains "$(<"$AMX/state/gh.log")" "run list --repo acme/svc --commit 1111111111111111111111111111111111111111" "the runs are listed for the head commit"
assert_eq "rerun https://github.com/acme/svc/pull/3 run 11" "$(PATH="$AMX/gh:$PATH" "$ROOT/scripts/open-pr.sh" --rerun-failed https://github.com/acme/svc/pull/3 --run 11)" "--rerun-failed reruns one run"
assert_contains "$(<"$AMX/state/gh.log")" "run rerun 11 --failed --repo acme/svc" "only the failed jobs of that run are rerun"
assert_eq "feat/x" "$(PATH="$AMX/gh:$PATH" "$ROOT/scripts/open-pr.sh" --status https://github.com/acme/svc/pull/3 | jq -r .head_ref)" "--status reports the head branch"
assert_eq "github|https://github.com/acme/svc/pull/3|11" "$(HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --rerun-failed https://github.com/acme/svc/pull/3 --run 11 | jq -r '"\(.provider)|\(.rerun_failed)|\(.run)"')" "dry-run rerun request"
pass "AMX-C3 open-pr.sh --ci-jobs and --rerun-failed"

# AMX-K1 병합 시점 충돌: 기준 브랜치를 merge 방식으로 들인 뒤 새 head로 다시 판정하고, 변경분 지문이 같아도 독립 리뷰를 다시 돌린다.
amx_start k1
AMX_HK="$(amx_pr 721 src/k.js)"
amx_mode pass
assert_eq "auto_merge_queued" "$(amx_enqueue 721 "$AMX_HK")" "PR 721 is queued"
AMX_KEY="$(amx_p 721 .diff_key)"
amx_advance k1
amx_set 721 '.mergeable = "conflicting"'
AMX_C0="$(amx_calls)"
assert_eq "" "$(amx sweep)" "a conflicting PR is updated without a conclusion"
assert_eq "1" "$(amx_lines "$AMX/state/update.log")" "the branch is updated once"
AMX_NK="$(jq -r .head "$AMX/state/721.json")"
[[ "$AMX_NK" != "$AMX_HK" ]] || fail "the update makes a new head"
git -C "$AMX/remote" merge-base --is-ancestor "$AMX_HK" "$AMX_NK" || fail "the update merges the base into the PR branch without rewriting it"
assert_eq "$AMX_NK" "$(amx_p 721 .head)" "the queue pins the updated head"
assert_eq "$AMX_KEY" "$(amx_p 721 .diff_key)" "the PR change itself is unchanged"
assert_eq "$((AMX_C0 + 1))" "$(amx_calls)" "the independent review runs again even with the same fingerprint"
assert_eq "0" "$(amx_runs '[.[] | select(.event == "auto_merge_review_reused")] | length')" "the review is not reused after a conflict update"
assert_eq "" "$(<"$AMX/state/merged.log")" "the updated head waits for its CI"
amx sweep >/dev/null
assert_eq "$(amx_url 721)|$AMX_NK|default" "$(<"$AMX/state/merged.log")" "the next sweep merges the updated head"
# 자동으로 풀 수 없는 충돌(exit 9)만 사람에게 넘긴다.
AMX_HK2="$(amx_pr 722 src/k2.js)"
amx_enqueue 722 "$AMX_HK2" >/dev/null
amx_set 722 '.mergeable = "conflicting"'
printf '9\n' >"$AMX/state/update-rc"
amx sweep >/dev/null
assert_eq "auto_merge_skipped|head_not_on_base:conflict" "$(amx_last 722)" "an unresolvable conflict goes to a person"
pass "AMX-K1 a merge-time conflict is updated by merge and reviewed again"

# AMX-S1 범위 밖 변경: 리뷰가 out_of_scope로 지목한 경로를 base 버전으로 되돌리는(base에 없으면 지우는) 커밋을 만들어 PR 브랜치에
# 일반 push(fast-forward)하고, 새 head로 내용 판정·독립 리뷰를 다시 돌린다.
amx_start s1
AMX_HS="$(amx_pr 731 src/main.js tests/fixture.txt notes/extra.txt)"
amx_mode oos
printf '%s\n' 'tests/fixture.txt, notes/extra.txt' >"$AMX_OOS"
assert_eq "auto_merge_queued" "$(amx_enqueue 731 "$AMX_HS")" "a PR whose out-of-scope change is removed is queued"
assert_contains "$(<"$AMX_PROMPT")" "fail out_of_scope: <경로>" "the issue review prompt offers the out_of_scope verdict"
AMX_NS="$(git -C "$AMX/remote" rev-parse pr-731)"
[[ "$AMX_NS" != "$AMX_HS" ]] || fail "a new commit is pushed to the PR branch"
assert_eq "$AMX_HS" "$(git -C "$AMX/remote" rev-parse "pr-731^")" "the fix commit sits on top of the old head (fast-forward)"
assert_eq "base fixture" "$(git -C "$AMX/remote" show pr-731:tests/fixture.txt)" "the named file is back to its base version"
git -C "$AMX/remote" cat-file -e pr-731:notes/extra.txt 2>/dev/null && fail "a named file missing on the base is removed"
assert_eq "change 731 src/main.js" "$(git -C "$AMX/remote" show pr-731:src/main.js)" "the other changes stay"
assert_eq "$AMX_NS" "$(amx_p 731 .head)" "the queue pins the fixed head"
assert_eq "2" "$(amx_calls)" "the fixed head is reviewed again"
assert_eq "src/main.js" "$(sed -n 's/^# - \([^ ]*\) .*/\1/p' "$AMX_DIFF")" "the re-review reads only the remaining change"
assert_eq "1|1" "$(amx_p 731 .scope_fixes)|$(amx_runs '[.[] | select(.event == "auto_merge_scope_fixed")] | length')" "the fix is counted and recorded"
pass "AMX-S1 an out-of-scope change named by the review is removed and reviewed again"

# AMX-S2 검증 실패는 커밋 없이 independent_review_failed:out_of_scope: diff에 없는 경로, 보호 경로, 모든 변경 파일, 빈 목록.
amx_start s2
amx_mode oos
AMX_N=740
for AMX_CASE in 'nope/missing.txt' '.github/workflows/x.yml' 'src/s.js, tests/fixture.txt' '-'; do
  AMX_N=$((AMX_N + 1))
  AMX_HB="$(amx_pr "$AMX_N" src/s.js tests/fixture.txt)"
  printf '%s\n' "$AMX_CASE" >"$AMX_OOS"
  assert_eq "auto_merge_skipped independent_review_failed:out_of_scope" "$(amx_enqueue "$AMX_N" "$AMX_HB")" "an invalid out_of_scope verdict ($AMX_CASE) goes to a person"
  assert_eq "$AMX_HB" "$(git -C "$AMX/remote" rev-parse "pr-$AMX_N")" "no commit is pushed for $AMX_CASE"
done
assert_eq "0" "$(amx_pending)" "nothing is queued"
# 상한: PR당 2회까지만 고친다. 세 번째 지목은 커밋 없이 사람에게.
amx_start s3
AMX_HL="$(amx_pr 751 src/l.js notes/a.txt notes/b.txt notes/c.txt)"
amx_mode oos
printf '%s\n' notes/a.txt notes/b.txt notes/c.txt >"$AMX_OOS"
assert_eq "auto_merge_skipped independent_review_failed:out_of_scope" "$(amx_enqueue 751 "$AMX_HL")" "a third out_of_scope fix goes to a person"
assert_eq "$AMX_HL" "$(git -C "$AMX/remote" rev-parse 'pr-751~2')" "exactly two fix commits were pushed"
git -C "$AMX/remote" cat-file -e pr-751:notes/c.txt || fail "the third named file is left alone"
assert_eq "3" "$(amx_calls)" "the review ran three times"
# head 브랜치가 PR의 대상 브랜치와 같으면 고치는 커밋을 대상 브랜치에 바로 올리게 되므로 고치지 않고 사람에게.
amx_start s4
AMX_HT="$(amx_pr 759 src/t.js notes/t.txt)"
amx_set 759 '.head_ref = "develop"'
AMX_DEV="$(git -C "$AMX/remote" rev-parse develop)"
amx_mode oos
printf '%s\n' notes/t.txt >"$AMX_OOS"
assert_eq "auto_merge_skipped independent_review_failed:out_of_scope" "$(amx_enqueue 759 "$AMX_HT")" "a PR whose head branch is the target goes to a person"
assert_eq "$AMX_DEV" "$(git -C "$AMX/remote" rev-parse develop)" "nothing is pushed to the target branch"
assert_eq "$AMX_HT" "$(git -C "$AMX/remote" rev-parse pr-759)" "nothing is pushed to the PR branch"
assert_eq "head_is_target" "$(amx_runs '[.[] | select(.artifact == "'"$(amx_url 759)"'")] | last | .scope_fix // ""')" "the skip names head_is_target"
pass "AMX-S2 an out_of_scope verdict that cannot be applied safely goes to a person"

# AMX-P1 보호 경로는 지금처럼 즉시 사람에게 — 리뷰·갱신·push 같은 재시도 호출이 없다.
amx_start p1
AMX_HP="$(amx_pr 761 .github/workflows/x.yml)"
amx_mode pass
assert_eq "auto_merge_skipped protected_path:.github/workflows/x.yml" "$(amx_enqueue 761 "$AMX_HP")" "a protected path is handed over at once"
assert_eq "0|0|$AMX_HP" "$(amx_calls)|$(amx_lines "$AMX/state/update.log")|$(git -C "$AMX/remote" rev-parse pr-761)" "no review, update or push for a protected path"
pass "AMX-P1 a protected path is not retried"

# 실행기 미배정(#1366) 블록 공용: PR을 대기열에 넣고 CI를 실패로 바꾼 뒤 --ci-env 판정을 둔다.
amx_env_pr() { # id data-name [env JSON]
  local h=""
  amx_start "$2"; amx_mode pass
  h="$(amx_pr "$1" "src/env$1.js")"
  amx_enqueue "$1" "$h" >/dev/null
  amx_set "$1" '.ci = "failure"'
  [[ -z "${3:-}" ]] || printf '%s\n' "$3" >"$AMX/state/$1.env"
}
amx_pv() { if [[ -f "$(amx_pfile "$1")" ]]; then amx_p "$1" "$2"; else echo dropped; fi; } # 대기열에서 빠졌으면 dropped
amx_skips() { amx_runs '[.[] | select(.event == "auto_merge_skipped")] | length'; }

# AMX-R1E(#1366) 실행기 미배정(env)은 코드 실패가 아니다: 판정이 준 run만 다시 돌리고 대기열에 남기며, 간격이 지나기 전에는 다시 돌리지 않는다.
amx_env_pr 771 env1 '{"verdict":"env","runs":[501,502]}'
# 불안정 CI로도 보이는 job 목록을 함께 둬, env 판정이 기존 재실행보다 먼저인지 본다.
printf '%s\n' '[{"run":999,"name":"test","conclusion":"failure"},{"run":998,"name":"test","conclusion":"success"}]' >"$AMX/state/771.jobs"
amx sweep >/dev/null
assert_eq "1|0" "$(amx_pending)|$(amx_skips)" "an unassigned runner keeps the PR queued without a conclusion"
assert_eq "$(printf '%s|501\n%s|502' "$(amx_url 771)" "$(amx_url 771)")" "$(<"$AMX/state/rerun.log")" "only the runs named by --ci-env are rerun"
assert_eq "1|$(jq -r .head "$AMX/state/771.json")" "$(amx_pv 771 '"\(.ci_env_reruns)|\(.ci_env_head)"')" "the entry counts the env rerun for the PR head"
assert_eq "true" "$(amx_pv 771 '(.ci_env_at // "" | tostring) != ""')" "the entry records when the env rerun started"
assert_eq "0" "$(amx_pv 771 '.ci_reruns // 0')" "an env rerun does not spend the flaky rerun count"
amx sweep >/dev/null
assert_eq "2|1|0" "$(amx_lines "$AMX/state/rerun.log")|$(amx_pv 771 .ci_env_reruns)|$(amx_skips)" "no second rerun inside the default interval"
HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0 amx sweep >/dev/null
assert_eq "4|2|0" "$(amx_lines "$AMX/state/rerun.log")|$(amx_pv 771 .ci_env_reruns)|$(amx_skips)" "after the interval the env runs are rerun again"
pass "AMX-R1E an unassigned runner reruns the env runs at intervals and stays queued"

# AMX-R1W(#1366) 아직 끝나지 않은 run이 있으면(waiting) 재실행도 결론도 없이 기다리고, wait_hours를 넘기면 ci_not_finished다.
amx_env_pr 772 envw '{"verdict":"waiting","runs":[]}'
amx sweep >/dev/null
assert_eq "1|0|0" "$(amx_pending)|$(amx_skips)|$(amx_lines "$AMX/state/rerun.log")" "a waiting verdict neither reruns nor concludes"
if [[ -f "$(amx_pfile 772)" ]]; then
  jq -c '.at = "2020-01-01T00:00:00Z"' "$(amx_pfile 772)" >"$AMX/state/tmp.json" && mv "$AMX/state/tmp.json" "$(amx_pfile 772)"
fi
amx sweep >/dev/null
assert_eq "auto_merge_skipped|ci_not_finished" "$(amx_last 772)" "waiting past wait_hours is ci_not_finished"
assert_eq "0|0" "$(amx_pending)|$(amx_lines "$AMX/state/rerun.log")" "the PR leaves the queue without a rerun"
pass "AMX-R1W a waiting verdict is kept until wait_hours runs out"

# AMX-R1C(#1366) 코드 실패(code)와 판정 명령 실패(지원하지 않는 호스트 3, 그 밖 1)는 기존 ci_failed·불안정 CI 재실행 그대로다.
amx_env_pr 773 envc '{"verdict":"code","runs":[]}'
amx sweep >/dev/null
assert_eq "auto_merge_skipped|ci_failed" "$(amx_last 773)" "a code verdict keeps ci_failed"
assert_eq "0" "$(amx_lines "$AMX/state/rerun.log")" "no rerun for a code failure"
assert_eq "$(amx_url 773)" "$(<"$AMX/state/ci-env.log")" "a CI failure asks --ci-env first"
amx_env_pr 774 envc2 '{"verdict":"code","runs":[]}'
printf '%s\n' '[{"run":601,"name":"test","conclusion":"failure"},{"run":602,"name":"test","conclusion":"success"}]' >"$AMX/state/774.jobs"
amx sweep >/dev/null
assert_eq "$(amx_url 774)|601" "$(<"$AMX/state/rerun.log")" "a code verdict keeps the flaky rerun"
assert_eq "1|0" "$(amx_pv 774 .ci_reruns)|$(amx_pv 774 '.ci_env_reruns // 0')" "the flaky rerun is counted as before"
AMX_N=774
for AMX_CASE in 3 1; do
  AMX_N=$((AMX_N + 1))
  amx_env_pr "$AMX_N" "envrc$AMX_CASE" '{"verdict":"env","runs":[611]}'
  printf '%s\n' "$AMX_CASE" >"$AMX/state/ci-env-rc"
  amx sweep >/dev/null
  assert_eq "auto_merge_skipped|ci_failed" "$(amx_last "$AMX_N")" "a failing --ci-env (exit $AMX_CASE) keeps ci_failed"
  assert_eq "0" "$(amx_lines "$AMX/state/rerun.log")" "no rerun when --ci-env exits $AMX_CASE"
done
pass "AMX-R1C a code failure or an unreadable env verdict keeps the previous handling"

# AMX-R3E(#1366) 환경 미배정 재실행 상한(기본 2, HM_ISSUE_AUTO_CI_ENV_RERUN_MAX)을 쓰면 ci_env_unassigned:rerun_limit으로 넘긴다.
amx_env_pr 781 envl '{"verdict":"env","runs":[511]}'
for AMX_CASE in 1 2 3; do HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0 amx sweep >/dev/null; done
assert_eq "auto_merge_skipped|ci_env_unassigned:rerun_limit" "$(amx_last 781)" "the env rerun limit hands the PR over"
assert_eq "2" "$(amx_runs '[.[] | select(.event == "auto_merge_skipped")] | last | .ci_env_reruns // ""')" "the skip records how many env reruns ran"
assert_eq "2|0" "$(amx_lines "$AMX/state/rerun.log")|$(amx_pending)" "two env reruns at most, then the PR leaves the queue"
amx_env_pr 782 envl1 '{"verdict":"env","runs":[512]}'
for AMX_CASE in 1 2; do HM_ISSUE_AUTO_CI_ENV_RERUN_MAX=1 HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN=0 amx sweep >/dev/null; done
assert_eq "auto_merge_skipped|ci_env_unassigned:rerun_limit|1" "$(amx_last 782)|$(amx_lines "$AMX/state/rerun.log")" "HM_ISSUE_AUTO_CI_ENV_RERUN_MAX sets the limit"
pass "AMX-R3E the env rerun limit hands the PR over with the rerun count"

# AMX-R3U(#1366) 재실행 명령이 실패하면 기다려도 풀리지 않으므로 ci_env_unassigned:rerun_unavailable로 넘긴다.
amx_env_pr 783 envu '{"verdict":"env","runs":[513]}'
printf '5\n' >"$AMX/state/rerun-rc"
amx sweep >/dev/null
assert_eq "auto_merge_skipped|ci_env_unassigned:rerun_unavailable" "$(amx_last 783)" "a failing rerun command hands the PR over"
assert_eq "0" "$(amx_pending)" "the PR leaves the queue when the rerun is unavailable"
pass "AMX-R3U an env rerun that cannot start is handed over"

# AMX-R7(#1366) open-pr.sh --ci-env: 미배정 job과 그 뒤 집계 job뿐이면 env, 실제 실패가 섞이거나 조회에 실패하면 code, 안 끝난 run은 waiting.
# 가짜 gh는 $AMX/ghenv의 runs.json·jobs-<run>.json을 내고(-q/--jq 적용), list-fail·jobs-fail이 있으면 그 조회가 실패한다.
mkdir -p "$AMX/ghenv/bin"
cat >"$AMX/ghenv/bin/gh" <<'STUB'
#!/usr/bin/env bash
d="$AMX_GHENV"
q="" path="" prev=""
for a in "$@"; do
  case "$prev" in -q|--jq) q="$a" ;; esac
  case "$a" in *actions/runs/*/jobs*) path="$a" ;; esac
  prev="$a"
done
out() { if [[ -n "$q" ]]; then jq -r "$q" <<<"$1"; else printf '%s\n' "$1"; fi; }
sha=1111111111111111111111111111111111111111
case "$1 $2" in
  "pr view") out "{\"state\":\"OPEN\",\"headRefOid\":\"$sha\",\"headRefName\":\"feat/x\",\"baseRefName\":\"develop\"}" ;;
  "run list") [[ ! -f "$d/list-fail" ]] || exit 1; out "$(<"$d/runs.json")" ;;
  *)
    [[ "$1" == api && -n "$path" && ! -f "$d/jobs-fail" ]] || exit 1
    id="${path##*actions/runs/}"; id="${id%%/*}"
    [[ -f "$d/jobs-$id.json" ]] || exit 1
    out "$(<"$d/jobs-$id.json")" ;;
esac
STUB
chmod +x "$AMX/ghenv/bin/gh"
export AMX_GHENV="$AMX/ghenv"
amx_job() { # name conclusion runner started completed
  jq -cn --arg n "$1" --arg c "$2" --arg r "$3" --arg s "2026-11-03T$4Z" --arg e "2026-11-03T$5Z" \
    '{name:$n, status:"completed", conclusion:$c, runner_name:(if $r == "" then null else $r end), started_at:$s, completed_at:$e}'
}
amx_jobs() { local id="$1"; shift; printf '%s\n' "$@" | jq -cs '{total_count: length, jobs: .}' >"$AMX/ghenv/jobs-$id.json"; }
amx_cienv() { # → "<종료 코드>|<verdict>|<runs>"
  local rc=0 out=""
  out="$(PATH="$AMX/ghenv/bin:$PATH" "$ROOT/scripts/open-pr.sh" --ci-env https://github.com/acme/svc/pull/3 2>/dev/null)" || rc=$?
  printf '%s|%s|%s\n' "$rc" "$(jq -r '.verdict // ""' <<<"$out" 2>/dev/null)" "$(jq -c '.runs // empty' <<<"$out" 2>/dev/null)"
}
amx_verdict() { local r=""; r="$(amx_cienv)"; printf '%s\n' "${r%|*}"; } # → "<종료 코드>|<verdict>"
AMX_UNASSIGNED="$(amx_job build cancelled "" 10:00:00 10:05:00)"
AMX_AGG="$(amx_job ci-ok failure runner-a 10:20:00 10:21:00)"
AMX_OK="$(amx_job lint success runner-a 10:00:00 10:02:00)"
printf '%s\n' '[{"databaseId":11,"status":"completed","conclusion":"failure","headSha":"1111111111111111111111111111111111111111"},{"databaseId":12,"status":"completed","conclusion":"success","headSha":"1111111111111111111111111111111111111111"}]' >"$AMX/ghenv/runs.json"
amx_jobs 12 "$AMX_OK"
amx_jobs 11 "$AMX_OK" "$AMX_UNASSIGNED" "$AMX_AGG"
assert_eq "0|env|[11]" "$(amx_cienv)" "an unassigned job and the aggregate job are an env verdict for that run"
amx_jobs 11 "$AMX_UNASSIGNED" "$(amx_job test failure runner-a 10:00:00 10:03:00)" "$AMX_AGG"
assert_eq "0|code" "$(amx_verdict)" "a real failure that started first makes it a code failure"
amx_jobs 11 "$AMX_UNASSIGNED" "$(amx_job test failure runner-a 10:06:00 10:10:00)" "$AMX_AGG"
assert_eq "0|code" "$(amx_verdict)" "a late real failure next to the aggregate failure is a code failure"
amx_jobs 11 "$AMX_UNASSIGNED" "$AMX_AGG"
: >"$AMX/ghenv/jobs-fail"
assert_eq "0|code" "$(amx_verdict)" "unreadable jobs are a code failure"
rm -f "$AMX/ghenv/jobs-fail"
: >"$AMX/ghenv/list-fail"
assert_eq "0|code" "$(amx_verdict)" "an unreadable run list is a code failure"
rm -f "$AMX/ghenv/list-fail"
printf '%s\n' '[{"databaseId":11,"status":"completed","conclusion":"failure","headSha":"1111111111111111111111111111111111111111"},{"databaseId":13,"status":"in_progress","conclusion":"","headSha":"1111111111111111111111111111111111111111"}]' >"$AMX/ghenv/runs.json"
assert_eq "0|waiting" "$(amx_verdict)" "a run that has not finished is waited for"
AMX_RC=0; "$ROOT/scripts/open-pr.sh" --ci-env https://bitbucket.org/ws/r/pull-requests/4 >/dev/null 2>&1 || AMX_RC=$?
assert_eq "3" "$AMX_RC" "Bitbucket CI env verdict is not supported"
unset AMX_GHENV
pass "AMX-R7 open-pr.sh --ci-env tells an unassigned runner from a code failure"

assert_eq "" "$(ls -A "$AMX/tmp")" "temporary review and update directories are removed"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
finish_tests
