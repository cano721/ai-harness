#!/usr/bin/env bash
# 이슈 감시 큐 영역(tests/issue-auto*.sh)이 source하는 공용 준비: 상태를 가진 가짜 gh, 가짜 러너, 가짜 저장소(로컬 bare origin)와
# ia·ia_conf·ia_reset 같은 헬퍼. tests/lib.sh 다음에 source한다. 단독 실행하지 않는다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다

IA_STUB="$TEST_TMP/ia-stub"
IA_DATA="$TEST_TMP/ia-data"
IA_HOME="$TEST_TMP/ia-home"
IA_ORIGIN="$TEST_TMP/ia-origin.git"
IA_REPO="$TEST_TMP/ia-repo"
# 러너 runs 루트: 끝난 일의 런 정리(#1124)가 사용자 runs 루트를 읽거나 바꾸지 않게 ia가 늘 이 경로를 넘긴다.
IA_RUNS="$TEST_TMP/ia-runs"
mkdir -p "$IA_STUB/bin" "$IA_STUB/cpu" "$IA_DATA" "$IA_HOME"
export IA_STUB

# ── 가짜 gh: issues.json(이슈 목록)·gh-labels(저장소 라벨)·prs.json(PR 상태)을 읽고 쓴다 ──
cat >"$IA_STUB/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/gh.log"
# gh-hook: 호출 인자를 받는 테스트용 끼움 지점(예: 선행 조회 중 다른 쪽이 기록을 가져가는 경쟁 재현).
[[ ! -f "$IA_STUB/gh-hook" ]] || bash "$IA_STUB/gh-hook" "$@"
# gh-view-fail: 이 파일이 있으면 issue view가 실패한다(조회 실패 재현. gh-hook은 종료 코드가 무시돼 못 쓴다).
[[ "$1 $2" != "issue view" || ! -f "$IA_STUB/gh-view-fail" ]] || { echo "gh: connection error" >&2; exit 1; }
# gh-write-fail-edit·gh-write-fail-close·gh-write-fail-comment: 숫자 N>0이면 해당 쓰기 호출(issue edit·close·comment)이 N번 실패하고(N-1을 다시 씀) 이슈 DB·comments.log는 바뀌지 않는다.
write_fail() { # $1=edit|close|comment
  local f="$IA_STUB/gh-write-fail-$1" n=0
  [[ -f "$f" ]] || return 1
  IFS= read -r n <"$f" || true
  [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) || return 1
  printf '%s\n' "$((n - 1))" >"$f"
  echo "error connecting to api.github.com" >&2
}
case "$1 $2" in
  "issue edit") ! write_fail edit || exit 1 ;;
  "issue close") ! write_fail close || exit 1 ;;
  "issue comment") ! write_fail comment || exit 1 ;;
esac
DB="$IA_STUB/issues.json"
# 가짜 이슈 DB는 테스트(ia_issue·ia_edit_issue)와 백그라운드 worker의 가짜 gh issue edit·close가 함께 고친다 — 같은 lock으로 직렬화한다(#1166).
# 남은 lock을 가져가지 않는다 — 가져가는 판정(기다린 시간·잡은 pid)은 막 풀리고 다시 잡힌 lock을 지워 쓰기를 잃는다. ia_reset은 lock을 잡고 DB를 비운다(60초 넘게
# 못 잡으면 지운다) — 앞 테스트의 늦은 쓰기가 비운 DB를 옛 내용으로 덮지 않게. 60초 넘게 못 잡은 쓰기는 실패로 끝난다.
ia_db_lock() {
  local i=0 tok="$$.$RANDOM$RANDOM"
  # uutils mkdir(Ubuntu 26.04 기본)는 확인 후 생성이라 경합에서 진 호출도 성공한다(#1179). mkdir 성공만으로 소유로 보지 않고 owner 파일 배타 생성(noclobber)을 이긴 쪽만 소유자로 본다.
  until mkdir "$IA_STUB/issues.lock" 2>/dev/null && (set -C; printf '%s\n' "$tok" >"$IA_STUB/issues.lock/owner") 2>/dev/null; do
    i=$((i + 1)); (( i < 6000 )) || { echo "fake issue DB lock held over 60s" >&2; return 1; }; sleep 0.01
  done
  IA_DB_TOKEN="$tok"
}
ia_db_unlock() { # 자기가 잡은 lock만 푼다 — ia_reset이 지운 뒤 다른 쪽이 다시 잡은 lock을 앞 테스트의 늦은 gh가 풀면 쓰기가 겹친다
  local o=""; IFS= read -r o <"$IA_STUB/issues.lock/owner" 2>/dev/null || true
  [[ -n "${IA_DB_TOKEN:-}" && "$o" == "$IA_DB_TOKEN" ]] || return 0
  rm -f "$IA_STUB/issues.lock/owner"; rmdir "$IA_STUB/issues.lock" 2>/dev/null || true
}
EP='def ep: (capture("^(?<d>.{19})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$")) as $m
  | (($m.d + "Z") | fromdateiso8601) - (if $m.z == "Z" then 0 else ($m.z | sub(":"; "")) as $z
      | (($z[1:3] | tonumber) * 3600 + ($z[3:5] | tonumber) * 60) * (if $z[0:1] == "-" then -1 else 1 end) end);'
arg() { local want="$1" prev="" a=""; shift; for a in "$@"; do [[ "$prev" == "$want" ]] && { printf '%s' "$a"; return; }; prev="$a"; done; }
case "$1 $2" in
  "issue list")
    lab="$(arg --label "$@")"
    if [[ -n "$lab" ]]; then # 라벨 조회(기록 없는 라벨 이슈 동기화)는 검색 로그를 늘리지 않는다
      printf '%s\n' "$lab" >>"$IA_STUB/gh-label.log"
      jq --arg l "$lab" '[.[] | select(.state == "OPEN") | select(any(.labels[]?; .name == $l))]' "$DB"; exit 0
    fi
    q="$(arg --search "$@")"; lim="$(arg --limit "$@")"
    printf '%s\n' "$q" >>"$IA_STUB/gh-search.log"
    since="$(sed -n 's/.*updated:>=\([^ ]*\).*/\1/p' <<<"$q")"
    jq --arg s "$since" --argjson lim "${lim:-30}" "$EP"'[.[] | select(.state == "OPEN") | select($s == "" or ((.updatedAt | ep) >= ($s | ep)))]
      | sort_by(.updatedAt | ep) | .[0:$lim]' "$DB" ;;
  "issue view") jq --arg n "$3" '.[] | select((.number | tostring) == $n)' "$DB" ;;
  "issue edit")
    add=""; rm=""; prev=""
    for a in "$@"; do
      if [[ "$prev" == --add-label ]]; then
        # grep -qxF 대신 bash로(#1063)
        found=0; while IFS= read -r l; do [[ "$l" != "$a" ]] || { found=1; break; }; done <"$IA_STUB/gh-labels" 2>/dev/null || true
        (( found )) || { echo "'$a' not found" >&2; exit 1; }
        add="$add$a"$'\n'
      fi
      [[ "$prev" != --remove-label ]] || rm="$rm$a"$'\n'
      prev="$a"
    done
    ia_db_lock || exit 1
    jq --arg n "$3" --arg add "$add" --arg rm "$rm" '(now | todate) as $now
      | ($add | split("\n") | map(select(. != ""))) as $a | ($rm | split("\n") | map(select(. != ""))) as $r
      | map(if (.number | tostring) == $n then
          .labels = ([.labels[] | select(.name as $x | $r | index($x) | not)] + [$a[] | {name: .}] | unique_by(.name)) | .updatedAt = $now
        else . end)' "$DB" >"$DB.tmp" && mv "$DB.tmp" "$DB"; rc=$?; ia_db_unlock; exit "$rc" ;;
  "issue close")
    ia_db_lock || exit 1
    jq --arg n "$3" 'map(if (.number | tostring) == $n then .state = "CLOSED" else . end)' "$DB" >"$DB.tmp" && mv "$DB.tmp" "$DB"; rc=$?; ia_db_unlock; exit "$rc" ;;
  "pr list")
    printf '%s\n' "$(arg --search "$@")" >>"$IA_STUB/pr-search.log"
    if [[ -f "$IA_STUB/prs-list.json" ]]; then printf '%s\n' "$(<"$IA_STUB/prs-list.json")"; else echo '[]'; fi ;;
  "issue comment")
    f="$(arg --body-file "$@")"
    first=""; IFS= read -r first <"$f" || true
    printf '%s\t%s\n' "$3" "$first" >>"$IA_STUB/comments.log"
    { printf '=== %s\n' "$3"; cat "$f"; } >>"$IA_STUB/comments-full.log"
    echo "https://github.com/acme/svc/issues/$3#issuecomment-1" ;;
  "label list") # jq 없이 같은 배열(#1063). 라벨 이름의 \ · "만 escape한다(시험 라벨에 제어 문자는 없다).
    out=""; while IFS= read -r l || [[ -n "$l" ]]; do [[ -n "$l" ]] || continue; l="${l//\\/\\\\}"; l="${l//\"/\\\"}"; out+="${out:+,}{\"name\":\"$l\"}"; done <"$IA_STUB/gh-labels" 2>/dev/null
    printf '[%s]\n' "$out" ;;
  "label create") printf '%s\n' "$3" >>"$IA_STUB/gh-labels" ;;
  "pr view")
    if [[ "$*" == *mergeCommit* ]]; then o=""; [[ ! -f "$IA_STUB/pr-merge-commit" ]] || o="$(<"$IA_STUB/pr-merge-commit")"; jq -cn --arg o "$o" '{mergeCommit: (if $o == "" then null else {oid: $o} end)}'
    else
      # prs.json 값은 상태 문자열이거나 {state, head} 객체다(#1132). headRefName은 요청했을 때만 싣는다.
      h=""; [[ "$*" != *headRefName* ]] || h=1
      jq -c --arg u "$3" --arg h "$h" '(.[$u] // "OPEN") as $v | (if ($v | type) == "object" then $v else {state: $v} end) as $p
        | {state: ($p.state // "OPEN")} + (if $h == "1" then {headRefName: ($p.head // "")} else {} end)' "$IA_STUB/prs.json" 2>/dev/null || echo '{"state":"OPEN"}'
    fi ;;
  "pr comment" | "pr close") ;; # 인자는 맨 위에서 gh.log에 남았다(#1132)
  "run list")
    # --branch 조회(기준 브랜치 CI 게이트, #1149)는 base-ci-runs.json을, --commit 조회(병합 뒤 target_ci)는 ci-runs.json을 답한다.
    # base-ci-error 파일이 있으면 --branch 조회만 exit 1로 실패한다.
    # run rerun(#1170)이 한 번이라도 불린 뒤(ci-rerun-done)에는 ci-runs-after.json이 있으면 --commit 조회에 그것을 답한다.
    if [[ -n "$(arg --branch "$@")" ]]; then
      [[ ! -f "$IA_STUB/base-ci-error" ]] || { echo "gh: run list failed" >&2; exit 1; }
      if [[ -f "$IA_STUB/base-ci-runs.json" ]]; then printf '%s\n' "$(<"$IA_STUB/base-ci-runs.json")"; else echo '[]'; fi
    elif [[ -f "$IA_STUB/ci-rerun-done" && -f "$IA_STUB/ci-runs-after.json" ]]; then printf '%s\n' "$(<"$IA_STUB/ci-runs-after.json")"
    elif [[ -f "$IA_STUB/ci-runs.json" ]]; then printf '%s\n' "$(<"$IA_STUB/ci-runs.json")"; else echo '[]'; fi ;;
  "run rerun") # 원격 CI 실패 job 재실행(#1170): 인자는 맨 위에서 gh.log에 남았다. ci-rerun-fail이 있으면 실패한다.
    [[ ! -f "$IA_STUB/ci-rerun-fail" ]] || { echo "gh: rerun failed" >&2; exit 1; }
    touch "$IA_STUB/ci-rerun-done" ;;
  "run view") # 병합 커밋 CI 실패 job 이름(#1184): ci-jobs.json이 있으면 그것을, 없으면 빈 jobs를 답한다.
    if [[ -f "$IA_STUB/ci-jobs.json" ]]; then printf '%s\n' "$(<"$IA_STUB/ci-jobs.json")"; else echo '{"jobs":[]}'; fi ;;
  api\ repos/*/actions/runs/*/jobs*) # 병합 커밋 CI run의 job 목록(REST, 환경 미배정 판별): ci-api-jobs-<run id>.json 우선, 없으면 ci-api-jobs.json, 둘 다 없으면 빈 jobs.
    rid="${2#*/actions/runs/}"; rid="${rid%%/*}"
    if [[ -f "$IA_STUB/ci-api-jobs-$rid.json" ]]; then printf '%s\n' "$(<"$IA_STUB/ci-api-jobs-$rid.json")"
    elif [[ -f "$IA_STUB/ci-api-jobs.json" ]]; then printf '%s\n' "$(<"$IA_STUB/ci-api-jobs.json")"; else echo '{"jobs":[]}'; fi ;;
  "api graphql") # 이슈 상태 묶음 조회(#1124): 저장소 alias(rN) 아래 이슈 alias(iN)를 issues.json의 같은 번호 state로 답한다(저장소는 구분하지 않는다).
    [[ ! -f "$IA_STUB/graphql-fail" ]] || { echo "graphql: could not connect" >&2; exit 1; }
    q="$(arg -f "$@")"; q="${q#query=}"
    jq -cn --arg q "$q" --slurpfile db "$DB" '($q | [match("(r[0-9]+): repository"; "g") | {a: .captures[0].string, o: .offset}]) as $rs
      | {data: (reduce ($q | match("i([0-9]+): issue"; "g") | {n: .captures[0].string, o: .offset}) as $i ({};
          ([$rs[] | select(.o < $i.o)] | last.a) as $r
          | ([$db[0][] | select((.number | tostring) == $i.n)] | first) as $x
          | .[$r]["i" + $i.n] = (if $x == null then null else {state: $x.state} end)))}' ;;
  *) echo "unexpected gh $*" >&2; exit 9 ;;
esac
EOF

# ── 가짜 러너: 인자·env를 기록하고 runner-mode.json대로 진행 줄·state.json·비용 로그·종료 코드를 낸다 ──
IA_RUNNER="$IA_STUB/workflow-driver.sh"
cat >"$IA_RUNNER" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$IA_STUB/runner.log"
cmd="$1"; shift
if [[ "$cmd" == stop ]]; then touch "$IA_STUB/stop-requested"; exit 0; fi
printf 'HM_INTERNAL_SESSION=%s\n' "${HM_INTERNAL_SESSION:-}" >>"$IA_STUB/runner-env.log"
# 실행마다 받은 CLAUDE_CONFIG_DIR(없으면 빈 줄)을 따로 남긴다 — runner-env.log는 정확한 내용을 단언하는 테스트가 있다.
printf '%s\n' "${CLAUDE_CONFIG_DIR:-}" >>"$IA_STUB/runner-config-dir.log"
# HM_TEST_JOBS는 받았을 때만 남긴다(동시 실행 1이면 worker가 더하지 않는다, #1041).
[[ -z "${HM_TEST_JOBS+x}" ]] || printf 'HM_TEST_JOBS=%s\n' "$HM_TEST_JOBS" >>"$IA_STUB/runner-env.log"
# runner-mode.json을 jq 한 번으로 셸 변수 M_<키>에 읽어 둔다(#1063) — 키마다 jq를 띄우지 않는다. null·false는 비어 있는 값(.[$k] // empty와 같다).
eval "$(jq -r 'to_entries[] | select(.value != null and .value != false) | select(.key | test("^[A-Za-z_][A-Za-z0-9_]*$"))
  | "M_\(.key)=\(.value | tostring | @sh)"' "$IA_STUB/runner-mode.json" 2>/dev/null)"
mode() { local v="M_$1"; [[ -z "${!v+x}" ]] || printf '%s\n' "${!v}"; }
ref=""; req=""; rid=""
while (( $# > 0 )); do
  case "$1" in
    --issue) ref="$2"; shift 2 ;;
    --request-file) req="$2"; shift 2 ;;
    --run) rid="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -z "$req" ]] || cp "$req" "$IA_STUB/last-request.md"
issue() { [[ -z "$ref" ]] || bash "$HM_PLUGIN_ROOT/scripts/issue-source.sh" "$@" >/dev/null 2>&1 || true; }
trace() { [[ -z "$ref" ]] || jq -c --arg n "$ref" '[.[] | select((.number | tostring) == $n) | .labels[].name | select(startswith("harness:"))]' "$IA_STUB/issues.json" >>"$IA_STUB/label-trace.log"; }
if [[ "$(mode skipped)" == true ]]; then echo "skipped: issue $ref has no acceptance criteria (unattended run)" >&2; exit 0; fi
# early: 런을 만들기 전에 stderr로 그 문구를 내고 exit 값으로 끝난다(이슈를 읽지 못한 start 등, #1120).
if [[ -n "$(mode early)" ]]; then mode early >&2; exit "$(mode exit)"; fi
id="${rid:-r$$}"; run="$IA_STUB/runs/$id"; mkdir -p "$run"
printf '[00:00:00] run %s · progress: %s/progress.log · follow with: bash x\n' "$id" "$run"
trace
issue set_state "$ref" working
trace
c="$(mode cost)"
printf '{"type":"result","total_cost_usd":%s}\n' "${c:-0}" >"$run/deliver.json"
# usage: 결과 줄이 사용량 한도로 끝난다. hook: 실행 중에 돌릴 셸 명령(예: 다른 무인 실행의 한도 기록 남기기).
[[ "$(mode usage)" != true ]] || echo '{"type":"result","is_error":true,"api_error_status":429,"api_error":"usage_limit_reached","total_cost_usd":0}'
# auth: 결과 줄이 로그인 만료(401)로 끝난다(runner exit·status는 mode가 정한다).
[[ "$(mode auth)" != true ]] || echo '{"type":"result","is_error":true,"api_error_status":401,"result":"Failed to authenticate: this login reached its time limit. Run claude auth login","total_cost_usd":0}'
[[ -z "$(mode hook)" ]] || bash -c "$(mode hook)"
status="$(mode status)"; code="$(mode exit)"; pr="$(mode pr)"
# hold(#1347): 실제 러너처럼 state.json(status running, .process{pid, pgid, lstart})을 먼저 쓰고 hold-<이슈 번호, resume은 런 id>에 "러너pid 부모pid"를
# 남긴 뒤 release 또는 release-<같은 키> 파일이 생길 때까지 기다린다(최대 약 90초).
if [[ "$(mode hold)" == true ]]; then
  jq -n --arg id "$id" --argjson pid "$$" --arg g "$(ps -o pgid= -p $$ | tr -d ' ')" --arg l "$(LC_ALL=C TZ=UTC ps -o lstart= -p $$)" \
    '{run_id:$id, status:"running", process:{pid:$pid, pgid:($g | tonumber), lstart:$l}}' >"$run/state.json"
  printf '%s %s\n' "$$" "$PPID" >"$IA_STUB/hold-${ref:-$id}.tmp" && mv "$IA_STUB/hold-${ref:-$id}.tmp" "$IA_STUB/hold-${ref:-$id}"
  for _ in $(seq 1 1800); do [[ ! -f "$IA_STUB/release" && ! -f "$IA_STUB/release-${ref:-$id}" ]] || break; sleep 0.05; done
fi
if [[ "$(mode hang)" == true ]]; then
  for _ in $(seq 1 300); do [[ -f "$IA_STUB/stop-requested" ]] && break; sleep 0.05; done
  status=stopped code=30
fi
# term_wait(#1230): 제한 시간 TERM을 기다린다. state.json(status running, .node)을 대기 전에 써 두고 짧게 쉬며 기다린다(최대 약 15초 — TERM이 안 와도 끝난다).
# catch: TERM을 잡아 state를 running으로 둔 채 exit 30(실제 러너의 on_stop_signal). nocatch: TERM을 잡지 않아 rc 143. proceed: TERM을 받으면 평소 경로로 마저 진행.
# TERM이 오지 않으면 catch·nocatch는 state running·exit 30으로 끝난다(수정 전 증상 그대로). 받았으면 term-received 파일을 남긴다(proceed·catch).
if [[ -n "$(mode term_wait)" ]]; then
  jq -n --arg id "$id" --arg n "$(mode node)" '{run_id:$id, status:"running", node:($n | if . == "" then "behavior_review" else . end)}' >"$run/state.json"
  termed=""
  [[ "$(mode term_wait)" == nocatch ]] || trap 'termed=1; touch "$IA_STUB/term-received"' TERM
  for _ in $(seq 1 300); do [[ -z "$termed" ]] || break; sleep 0.05; done
  [[ "$(mode term_wait)" == proceed ]] || exit 30
  trap - TERM
fi
if [[ -n "$pr" ]]; then issue set_state "$ref" pr-open; trace; fi
[[ "$(mode write)" != true ]] || echo x >dirty.txt
if [[ "$(mode commit)" == true ]]; then echo y >c.txt; git add c.txt && git commit -qm c; fi
comment=""
if [[ -n "$(mode comment)" ]]; then comment="$run/report.comment.md"; mode comment >"$comment"; fi
# revert_error: publish의 stale revert 확인이 기준 브랜치를 읽지 못했을 때 남기는 .publish.revert_check.error(#1120).
jq -n --arg id "$id" --arg s "${status:-done}" --arg pr "$pr" --arg c "$comment" --argjson acc "$(mode acceptance | grep . || echo null)" --arg rv "$(mode revert_error)" \
  '{run_id:$id, status:$s, publish:(if $pr == "" then null else {pr_url:$pr} end), investigation_report:{comment:$c, summary:"요약"}}
    + (if $acc == null then {} else {issue:{acceptance:$acc}} end)
    + (if $rv == "" then {} else {publish:((if $pr == "" then {} else {pr_url:$pr} end) + {revert_check:{base:"develop", error:$rv}})} end)' >"$run/state.json"
# state: state.json에 덮어 합칠 객체(멈춘 사유 findings·publish.transient 등, #1156).
[[ -z "$(mode state)" ]] || { jq --argjson x "$(mode state)" '. * $x' "$run/state.json" >"$run/state.json.x" && mv "$run/state.json.x" "$run/state.json"; }
# resolution: 러너가 무변경으로 끝나며 남기는 state.json .resolution(#850). 비어 있지 않은 노드 출력(deliver.out)도 같이 남긴다.
if [[ -n "$(mode resolution)" ]]; then
  jq --argjson r "$(mode resolution)" '.resolution = $r' "$run/state.json" >"$run/state.json.res" && mv "$run/state.json.res" "$run/state.json"
  printf '%s\n' "$(mode resolution)" >"$run/deliver.out"
fi
[[ -z "$(mode map)" ]] || jq -n --argjson m "$(mode map)" '{acceptance_map:$m}' >"$run/brief.json"
# decisions: 런 폴더 decisions.json에 그대로 쓴다(열린 결정 수 판정, #1121).
[[ -z "$(mode decisions)" ]] || printf '%s\n' "$(mode decisions)" >"$run/decisions.json"
exit "${code:-0}"
EOF
chmod +x "$IA_STUB/bin/gh" "$IA_RUNNER"

# ── 가짜 저장소: origin 주소는 github.com/acme/svc(어댑터 기본 출처), 실제 fetch는 로컬 bare로 ──
git init -q --bare "$IA_ORIGIN"
make_repo "$IA_REPO" git@github.com:acme/svc.git
git -C "$IA_REPO" config url."$IA_ORIGIN".insteadOf git@github.com:acme/svc.git
# insteadOf는 remote get-url에도 적용돼 어댑터가 origin을 GitHub로 못 본다 — 출처는 개인 로컬 설정 파일로 준다.
mkdir -p "$IA_DATA/issues"
printf '{"source":"github","repo":"acme/svc"}\n' >"$IA_DATA/issues/acme.json"
mkdir -p "$IA_REPO/.ai-harness/workflows"
printf '{"project_id":"acme"}\n' >"$IA_REPO/.ai-harness/harness.json"
cp "$IA_RUNNER" "$IA_REPO/.ai-harness/workflows/workflow-driver.sh"
git -C "$IA_REPO" add -A && git -C "$IA_REPO" commit -q -m harness
git -C "$IA_REPO" push -q origin HEAD:develop 2>/dev/null
git -C "$IA_REPO" fetch -q origin
cat >"$IA_STUB/repos" <<EOF
#!/usr/bin/env bash
jq -cn --arg r "$IA_REPO" '{repo:\$r, project:"acme", base:"origin/develop", manifest:{project_id:"acme"}}'
EOF
chmod +x "$IA_STUB/repos"

ACC=$'## 수용 기준\n- 동작한다'
CUR0="2026-11-01T00:00:00Z"
# IA_FOREGROUND=0이면 worker를 nohup으로 띄운다(동시 실행 테스트).
ia() {
  env -u GH_HOST -u JIRA_BASE_URL -u ATLASSIAN_USER -u ATLASSIAN_API_TOKEN -u HM_ISSUE_RE -u HM_INTERNAL_SESSION -u HM_HARVEST_RUNNING \
    -u HM_LLM_TICK_STARTED_AT -u HM_ISSUE_AUTO -u HM_ISSUE_AUTO_REPOS -u HM_ISSUE_ACTION_REPOS -u HM_ISSUE_AUTO_AUTHORS \
    -u HM_ISSUE_AUTO_DAILY_MAX -u HM_ISSUE_AUTO_CONCURRENCY -u HM_ISSUE_AUTO_BUDGET_USD -u HM_ISSUE_AUTO_TIMEOUT_MIN -u HM_ISSUE_AUTO_TIMEOUT_SECONDS -u HM_ISSUE_AUTO_BASE_CI_GATE -u HM_PLUGIN_ROOT \
    -u HM_ISSUE_AUTO_MERGE -u HM_AUTO_MERGE_CMD -u HM_DELIVERY_LEVEL -u HM_DELIVERY_LEVEL_REPOS -u HM_ISSUE_VERIFY_WAIT_MINUTES -u HM_TEST_JOBS \
    -u HM_ISSUE_AUTO_NET_RETRY_MAX -u HM_ISSUE_AUTO_NET_RETRY_MINUTES -u HM_ISSUE_AUTO_OVERLAP_MAX_TICKS \
    -u HM_ISSUE_AUTO_CI_RERUN_MAX -u HM_ISSUE_AUTO_CI_RERUN_POLL_SEC -u HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES -u HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX \
    -u HM_ISSUE_AUTO_CI_ENV_RERUN_MAX -u HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN \
    -u HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX -u HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN -u HM_ISSUE_AUTO_WRITE_RETRY_MAX \
    HOME="$IA_HOME" HARNESS_METRICS_DIR="$IA_DATA" HM_FEATURE_RUNS_DIR="$IA_RUNS" HARNESS_CLAUDE_SETTINGS="$IA_HOME/settings.json" PATH="$IA_STUB/cpu:$IA_STUB/bin:$PATH" \
    HM_ISSUE_AUTO_REPOS_CMD="$IA_STUB/repos" HM_ISSUE_AUTO_FOREGROUND="${IA_FOREGROUND:-1}" HM_ISSUE_AUTO_POLL_SECONDS="${IA_POLL_SECONDS:-0.05}" HM_ISSUE_AUTO_TIMEOUT_SECONDS="${IA_TIMEOUT_SECONDS:-}" \
    "$ROOT/scripts/issue-auto.sh" "$@"
}
# shellcheck disable=SC2120  # 추가 줄은 영역 파일이 넘긴다
ia_conf() { # 기본 설정 + 추가 줄
  { printf 'HM_ISSUE_AUTO=1\nHM_ISSUE_AUTO_REPOS=acme\nHM_ISSUE_AUTO_AUTHORS=alice\n'; printf '%s\n' "$@"; } >"$IA_DATA/config"
}
# CPU 수 흉내: $IA_STUB/cpu의 getconf 스텁(ia가 PATH 맨 앞에 둔다). 인자가 없으면 스텁을 지워 실제 값으로 돌린다.
ia_ncpu() {
  rm -f "$IA_STUB/cpu/getconf"
  [[ -z "${1:-}" ]] || { printf '#!/usr/bin/env bash\nprintf "%s\\n"\n' "$1" >"$IA_STUB/cpu/getconf"; chmod +x "$IA_STUB/cpu/getconf"; }
}
ia_mode() { printf '%s\n' "$1" >"$IA_STUB/runner-mode.json"; }
ia_reset() { # 이슈·라벨·기록을 비우고 커서를 CUR0로
  rm -rf "$IA_DATA/issue-auto" "$IA_DATA/harvest-auto" "$IA_STUB/runs"
  rm -f "$IA_STUB"/{gh.log,gh-search.log,gh-label.log,pr-search.log,prs-list.json,runner.log,runner-env.log,comments.log,comments-full.log,label-trace.log,stop-requested,term-received,last-request.md}
  rm -f "$IA_STUB"/{am.log,am-reply,ci-runs.json,ci-runs-after.json,ci-rerun-done,ci-rerun-fail,ci-jobs.json,ci-api-jobs.json,base-ci-runs.json,base-ci-error,pr-merge-commit,smoke.log,smoke-count,gh-hook,graphql-fail,gh-write-fail-edit,gh-write-fail-close,gh-write-fail-comment}
  rm -f "$IA_STUB"/ci-api-jobs-*.json
  rm -rf "$IA_RUNS"
  rm -rf "$IA_DATA/auto-merge"
  # 로그인 만료 대기(#1131) 이음매: 가짜 확인·계정 목록 기록과 계정 전환 설정, 이음매 env를 비운다.
  rm -f "$IA_STUB"/{runner-config-dir.log,auth-check.log,auth-check-ok,homes.json} "$IA_DATA/account-switch.json"
  unset HM_ISSUE_AUTO_AUTH_CHECK_CMD HM_ISSUE_AUTO_HOMES_CMD CLAUDE_CONFIG_DIR
  touch "$IA_STUB/gh.log" "$IA_STUB/runner.log" "$IA_STUB/comments.log" "$IA_STUB/gh-labels"
  ia_db_lock 2>/dev/null || { rm -rf "$IA_STUB/issues.lock"; ia_db_lock; }
  printf '[]\n' >"$IA_STUB/issues.json"
  ia_db_unlock
  printf '{}\n' >"$IA_STUB/prs.json"
  mkdir -p "$IA_DATA/issue-auto"
  jq -n --arg c "$CUR0" '{cursors:{acme:$c}, issues:{}}' >"$IA_DATA/issue-auto/state.json"
  ia_source '{}'
  ia_mode '{"exit":0,"status":"done","pr":"https://github.com/acme/svc/pull/7"}'
  # shellcheck disable=SC2119  # 기본 설정만 쓴다
  ia_conf
}
# 가짜 이슈 DB는 테스트(ia_issue·ia_edit_issue)와 백그라운드 worker의 가짜 gh issue edit·close가 함께 고친다 — 같은 lock으로 직렬화한다(#1166).
# 남은 lock을 가져가지 않는다 — 가져가는 판정(기다린 시간·잡은 pid)은 막 풀리고 다시 잡힌 lock을 지워 쓰기를 잃는다. ia_reset은 lock을 잡고 DB를 비운다(60초 넘게
# 못 잡으면 지운다) — 앞 테스트의 늦은 쓰기가 비운 DB를 옛 내용으로 덮지 않게. 60초 넘게 못 잡은 쓰기는 실패로 끝난다.
ia_db_lock() {
  local i=0 tok="$$.$RANDOM$RANDOM"
  # uutils mkdir(Ubuntu 26.04 기본)는 확인 후 생성이라 경합에서 진 호출도 성공한다(#1179). mkdir 성공만으로 소유로 보지 않고 owner 파일 배타 생성(noclobber)을 이긴 쪽만 소유자로 본다.
  until mkdir "$IA_STUB/issues.lock" 2>/dev/null && (set -C; printf '%s\n' "$tok" >"$IA_STUB/issues.lock/owner") 2>/dev/null; do
    i=$((i + 1)); (( i < 6000 )) || { echo "fake issue DB lock held over 60s" >&2; return 1; }; sleep 0.01
  done
  IA_DB_TOKEN="$tok"
}
ia_db_unlock() { # 자기가 잡은 lock만 푼다 — ia_reset이 지운 뒤 다른 쪽이 다시 잡은 lock을 앞 테스트의 늦은 gh가 풀면 쓰기가 겹친다
  local o=""; IFS= read -r o <"$IA_STUB/issues.lock/owner" 2>/dev/null || true
  [[ -n "${IA_DB_TOKEN:-}" && "$o" == "$IA_DB_TOKEN" ]] || return 0
  rm -f "$IA_STUB/issues.lock/owner"; rmdir "$IA_STUB/issues.lock" 2>/dev/null || true
}
ia_issue() { # $1=번호 $2=작성자 $3=라벨(쉼표) $4=본문 [$5=updatedAt]
  local rc=0
  ia_db_lock || return 1
  jq --argjson n "$1" --arg a "$2" --arg l "$3" --arg b "$4" --arg u "${5:-2026-11-02T00:00:00Z}" \
    '. + [{number:$n, url:"https://github.com/acme/svc/issues/\($n)", title:"issue \($n)", body:$b,
      labels:([$l | splits(",") | select(. != "")] | map({name:.})), author:{login:$a}, state:"OPEN", createdAt:$u, updatedAt:$u}]' \
    "$IA_STUB/issues.json" >"$IA_STUB/issues.tmp" && mv "$IA_STUB/issues.tmp" "$IA_STUB/issues.json" || rc=$?
  ia_db_unlock # jq·mv 실패를 unlock의 0이 가리지 않게 한다(#1179)
  return "$rc"
}
ia_db_write() { # $@=jq 인자 — issues.json을 lock 안에서 jq 결과로 바꾼다(ia_issue·ia_edit_issue로 못 쓰는 DB 통째 쓰기·이슈 여러 곳 쓰기용)
  local rc=0
  ia_db_lock || return 1
  jq "$@" "$IA_STUB/issues.json" >"$IA_STUB/issues.tmp" && mv "$IA_STUB/issues.tmp" "$IA_STUB/issues.json" || rc=$?
  ia_db_unlock
  return "$rc"
}
ia_labels() { jq -c --arg n "$1" '[.[] | select((.number | tostring) == $n) | .labels[].name | select(startswith("harness:"))]' "$IA_STUB/issues.json"; }
ia_rec() { jq -r --arg k "acme#$1" ".issues[\$k]$2" "$IA_DATA/issue-auto/state.json"; }
ia_starts() { grep -c '^start ' "$IA_STUB/runner.log" || true; }
ia_launches() { grep -cE '^(start|resume) ' "$IA_STUB/runner.log" || true; } # 새 시작 + 남긴 clone에서 잇기(#1132)
ia_source() { # 개인 로컬 이슈 소스 설정 = 기본(github acme/svc) + $1(JSON 객체, 예: 라벨 설정)
  jq -cn --argjson x "$1" '{source:"github", repo:"acme/svc"} + $x' >"$IA_DATA/issues/acme.json"
}
ia_edit_issue() { # $1=번호 $2=jq 식(이슈 객체에 적용) — 라벨·상태·updatedAt 바꾸기
  local rc=0
  ia_db_lock || return 1
  jq --arg n "$1" "map(if (.number | tostring) == \$n then ($2) else . end)" "$IA_STUB/issues.json" >"$IA_STUB/issues.tmp" \
    && mv "$IA_STUB/issues.tmp" "$IA_STUB/issues.json" || rc=$?
  ia_db_unlock
  return "$rc"
}
ia_pr() { # $1=PR URL $2=상태(OPEN|MERGED|CLOSED) [$3=head 브랜치] — prs.json의 그 PR 항목을 정한다
  jq --arg u "$1" --arg s "$2" --arg h "${3:-}" '.[$u] = {state:$s, head:$h}' "$IA_STUB/prs.json" >"$IA_STUB/prs.tmp" && mv "$IA_STUB/prs.tmp" "$IA_STUB/prs.json"
}
ia_remote_branch() { # $1=브랜치 $2=커밋 제목 — 원격(bare)에 origin/develop 위로 커밋 하나를 얹은 PR head 브랜치를 둔다
  local c=""
  c="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com \
    git -C "$IA_REPO" commit-tree "origin/develop^{tree}" -p origin/develop -m "$2")"
  git -C "$IA_REPO" push -q origin "$c:refs/heads/$1"
}

# ── 로그인 만료 대기(#1131) 이음매: 가짜 로그인 확인(HM_ISSUE_AUTO_AUTH_CHECK_CMD)과 계정 목록(HM_ISSUE_AUTO_HOMES_CMD) ──
# 확인: 호출마다 받은 CLAUDE_CONFIG_DIR을 auth-check.log에 한 줄 남기고, auth-check-ok 파일이 있으면 성공(JSON loggedIn true, exit 0)·없으면 실패(loggedIn false, exit 1).
# 계정 목록: homes.json을 그대로 낸다 — 형식은 account_switch.py homes와 같은 JSON 배열 [{name, home, needs_sign_in, usage}].
cat >"$IA_STUB/auth-check.sh" <<'EOF'
#!/usr/bin/env bash
printf 'CLAUDE_CONFIG_DIR=%s\n' "${CLAUDE_CONFIG_DIR:-}" >>"$IA_STUB/auth-check.log"
if [[ -f "$IA_STUB/auth-check-ok" ]]; then echo '{"loggedIn":true}'; exit 0; fi
echo '{"loggedIn":false}'; exit 1
EOF
cat >"$IA_STUB/homes.sh" <<'EOF'
#!/usr/bin/env bash
if [[ -f "$IA_STUB/homes.json" ]]; then cat "$IA_STUB/homes.json"; else echo '[]'; fi
EOF
chmod +x "$IA_STUB/auth-check.sh" "$IA_STUB/homes.sh"
ia_auth_seam() { # 이음매 env를 켠다(ia_reset이 비운다)
  export HM_ISSUE_AUTO_AUTH_CHECK_CMD="bash $IA_STUB/auth-check.sh"
  export HM_ISSUE_AUTO_HOMES_CMD="bash $IA_STUB/homes.sh"
}
ia_auth_calls() { # 가짜 로그인 확인이 불린 횟수
  local n=0
  [[ ! -f "$IA_STUB/auth-check.log" ]] || n="$(wc -l <"$IA_STUB/auth-check.log" | tr -d ' ')"
  printf '%s\n' "$n"
}
ia_ev_count() { # $1=event [$2=reason] — issue-auto runs.jsonl의 이벤트 수
  [[ -f "$IA_DATA/issue-auto/runs.jsonl" ]] || { echo 0; return; }
  jq -Rn --arg e "$1" --arg r "${2:-}" '[inputs | fromjson? | objects | select(.event == $e and ($r == "" or .reason == $r))] | length' "$IA_DATA/issue-auto/runs.jsonl"
}

# ── 동기화 경쟁(#1335): sync가 목록을 읽거나 판정하는 동안 다른 쪽이 기록을 바꾸는 상황을 gh-hook으로 만든다 ──
IA_RACE_PR="https://github.com/acme/svc/pull/7"
IA_RACE_MC=abcdef1234567890abcdef1234567890abcdef12
IA_RACE_FRONT='pr view */pull/500 *' # ia_race_front 기록의 PR 조회 — 뒤 기록의 목록을 읽은 뒤, 처리하기 전이다
ia_race_record() { # $1=번호 $2=기록 JSON
  local st="$IA_DATA/issue-auto/state.json"
  jq --arg n "$1" --argjson r "$2" '.issues["acme#" + $n] = ({project:"acme", id:$n} + $r)' "$st" >"$st.x" && mv "$st.x" "$st"
}
ia_race_front() { # 시험 대상보다 먼저 처리되는 needs-review 기록(#500). 대상 기록을 넣기 전에 부른다.
  ia_issue 500 alice harness:needs-review "$ACC"
  ia_race_record 500 '{"status":"needs-review","pr":"https://github.com/acme/svc/pull/500"}'
}
ia_race_done() { # 다른 쪽이 병합·검증까지 끝낸 기록
  jq -cn --arg pr "$IA_RACE_PR" --arg mc "$IA_RACE_MC" '{status:"done", result:"merged", pr:$pr, clone:null, merge_commit:$mc, merged_epoch:1,
    post_merge:{target_ci:{status:"passed", reported:"success"}}}'
}
ia_race_hook() { # $1=gh 인자 glob $2=번호 $3=그 기록에 덮어 합칠 JSON — 처음 맞는 gh 호출에서 한 번만 바꾸고 바꾼 기록을 남긴다
  rm -f "$IA_STUB"/{race-fired,race-record.json}
  printf '%s\n' "$3" >"$IA_STUB/race-patch.json"
  {
    printf 'PAT=%q\nKEY=%q\nST=%q\n' "$1" "acme#$2" "$IA_DATA/issue-auto/state.json"
    cat <<'EOF'
[[ "$*" == $PAT && ! -f "$IA_STUB/race-fired" ]] || exit 0
jq --arg k "$KEY" --slurpfile p "$IA_STUB/race-patch.json" '.issues[$k] += $p[0]' "$ST" >"$ST.race" && mv "$ST.race" "$ST" || exit 1
jq -cS --arg k "$KEY" '.issues[$k]' "$ST" >"$IA_STUB/race-record.json"
touch "$IA_STUB/race-fired"
EOF
  } >"$IA_STUB/gh-hook"
}
ia_race_fired() { [[ -f "$IA_STUB/race-fired" ]] && echo yes || echo no; }
ia_issue_events() { # $1=번호 → 그 이슈의 runs.jsonl 이벤트 이름(쉼표, 없으면 빈 줄)
  [[ -f "$IA_DATA/issue-auto/runs.jsonl" ]] || { echo; return; }
  jq -Rrn --arg k "acme#$1" '[inputs | fromjson? | objects | select(.issue == $k) | .event] | join(",")' "$IA_DATA/issue-auto/runs.jsonl"
}
ia_issue_comments() { grep -c "^$1"$'\t' "$IA_STUB/comments.log" || true; }
ia_race_unchanged() { # $1=번호 $2=다른 쪽이 만든 status $3=라벨 JSON $4=설명 — 경쟁이 실제로 일어났고 sync가 그 기록·이슈에 아무것도 쓰지 않았다
  assert_eq yes "$(ia_race_fired)" "$4: the race hook ran"
  assert_eq "$2" "$(ia_rec "$1" .status)" "$4: status is kept"
  assert_eq 0 "$(ia_issue_comments "$1")" "$4: no comment"
  assert_eq "" "$(ia_issue_events "$1")" "$4: no event"
  assert_eq "$3" "$(ia_labels "$1")" "$4: labels are kept"
  assert_eq 0 "$(grep -c "^issue close $1 " "$IA_STUB/gh.log" || true)" "$4: the issue is not closed again"
  assert_eq "$(cat "$IA_STUB/race-record.json")" "$(jq -cS --arg k "acme#$1" '.issues[$k]' "$IA_DATA/issue-auto/state.json")" "$4: record is kept"
}
