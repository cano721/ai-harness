#!/usr/bin/env bash
# GitHub Actions 실패가 코드 실패인지 실행기 미배정(환경 미배정)인지 가른다(#1218, #1366).
# issue-auto.sh·auto-merge.sh·open-pr.sh는 source하고, 그래프 러너(workflow-driver.sh)는 플러그인 경로로 이 파일을 CLI로 부른다.
# 판정:
#   env      실패한 run이 모두 끝났고 환경 미배정뿐이다. runs는 다시 돌릴 run id다
#   waiting  지금까지의 실패는 환경 미배정뿐이지만 아직 끝나지 않은 run이 있다
#   code     그 밖의 모든 경우(실제 실패가 섞임·조회 실패·판단 불가)

# run 하나의 job 목록 → 실패가 환경 미배정뿐이면 true. 환경 미배정 = runner를 배정받지 못한 cancelled job(runner_name null·"")과,
# 그 때문에 실패한 집계 job이다. REST에는 needs가 없어 집계 job은 개수와 시각으로 가린다: 실패 job은 run마다 많아야 하나이고,
# 미배정 job과 자기보다 먼저 시작한 job(skipped·neutral 제외)이 모두 끝난 뒤 시작했어야 한다.
# $ended_run이 false(끝나지 않은 run)면 결론이 없는 job은 보지 않고, 미배정 job이 아직 없어도 된다.
# shellcheck disable=SC2016  # jq 식이다($j·$u는 jq 변수)
CI_ENV_JOBS_JQ='(.jobs // []) as $j
  | def ended: (.conclusion // "") as $c | $c != "" or $ended_run;
    def unassigned: (.conclusion // "") == "cancelled" and (.runner_name // "") == "";
    [$j[] | select(unassigned)] as $u
  | [$j[] | select(ended and ((.conclusion // "") | IN("success", "skipped", "neutral") | not) and (unassigned | not))] as $f
  | ([$u[] | .completed_at // ""] | max // "") as $uc
  | ((.total_count // ($j | length)) <= ($j | length))
    and (if ($u | length) > 0 then $uc != "" else (($ended_run | not) and ($f | length) == 0) end)
    and ($f | length) <= 1
    and all($f[]; (.started_at // "") as $s
      | (.conclusion // "") == "failure" and (.runner_name // "") != "" and $s >= $uc
        and all($j[] | select(((.conclusion // "") | IN("skipped", "neutral") | not) and (.started_at // "") < $s);
          (.completed_at // "") != "" and .completed_at <= $s))'

CI_ENV_VERDICT=code CI_ENV_RUNS=""
ci_env_judge() { # $1=저장소 디렉토리 $2=commit [$3=owner/repo] → CI_ENV_VERDICT, CI_ENV_RUNS(env일 때 run id 줄)
  local runs="" rows="" kind="" id="" jobs="" ok="" open="" ids="" slug="{owner}/{repo}"
  local -a repo_arg=()
  CI_ENV_VERDICT=code CI_ENV_RUNS=""
  [[ "$2" =~ ^[0-9a-f]{7,40}$ ]] || return 0
  [[ -z "${3:-}" ]] || slug="$3" repo_arg=(--repo "$3")
  runs="$(cd "$1" && gh run list ${repo_arg[@]+"${repo_arg[@]}"} --commit "$2" --limit 100 --json databaseId,status,conclusion 2>/dev/null)" || return 0
  rows="$(jq -r 'if type == "array" then .[] else error("not an array") end | (.conclusion // "") as $c
    | (if (.status // "") != "completed" then "open" elif ($c | IN("failure", "cancelled")) then "failed"
       elif ($c | IN("timed_out", "startup_failure", "action_required", "stale")) then "code" else empty end)
      + " " + (.databaseId // "" | tostring)' <<<"$runs" 2>/dev/null)" || return 0
  while read -r kind id; do
    [[ -n "$kind" ]] || continue
    [[ "$kind" != code && "$id" =~ ^[0-9]+$ ]] || return 0
    if ! jobs="$(cd "$1" && gh api "repos/$slug/actions/runs/$id/jobs?per_page=100" 2>/dev/null)"; then
      # 끝나지 않은 run의 job을 읽지 못한 것은 실패가 아니다 — 끝난 뒤 다시 본다.
      [[ "$kind" == open ]] || return 0
      open=1
      continue
    fi
    ok="$(jq -r --argjson ended_run "$([[ "$kind" == failed ]] && echo true || echo false)" "$CI_ENV_JOBS_JQ" <<<"$jobs" 2>/dev/null)" || ok=""
    [[ "$ok" == true ]] || return 0
    if [[ "$kind" == open ]]; then open=1; else ids+="${ids:+$'\n'}$id"; fi
  done <<<"$rows"
  if [[ -n "$open" ]]; then CI_ENV_VERDICT=waiting; return 0; fi
  [[ -n "$ids" ]] || return 0
  # shellcheck disable=SC2034  # CI_ENV_RUNS는 source한 스크립트도 읽는다
  CI_ENV_VERDICT=env CI_ENV_RUNS="$ids"
}
ci_env_json() { # 마지막 판정 → {"verdict":…,"runs":[…]}
  jq -Rcn --arg v "$CI_ENV_VERDICT" '{verdict:$v, runs:[inputs | select(. != "") | tonumber]}' <<<"$CI_ENV_RUNS"
}

# 환경 미배정 재실행의 상한과 간격(분). 병합 대기열·관문 전은 PR head당, 기준 브랜치는 head 커밋당 센다.
ci_env_limits() {
  CI_ENV_RERUN_MAX="${HM_ISSUE_AUTO_CI_ENV_RERUN_MAX:-}"
  [[ "$CI_ENV_RERUN_MAX" =~ ^(0|[1-9][0-9]{0,8})$ ]] || CI_ENV_RERUN_MAX=2
  CI_ENV_RERUN_INTERVAL_MIN="${HM_ISSUE_AUTO_CI_ENV_RERUN_INTERVAL_MIN:-}"
  [[ "$CI_ENV_RERUN_INTERVAL_MIN" =~ ^(0|[1-9][0-9]{0,8})$ ]] || CI_ENV_RERUN_INTERVAL_MIN=15
}

ci_env_main() {
  local sha="" slug=""
  while (( $# > 0 )); do
    case "$1" in
      --commit) sha="${2:-}"; shift 2 || break ;;
      --repo) slug="${2:-}"; [[ "$slug" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { sha=""; break; }; shift 2 ;;
      *) sha=""; break ;;
    esac
  done
  if [[ ! "$sha" =~ ^[0-9a-f]{7,40}$ ]]; then
    printf 'usage: ci-env.sh --commit <sha> [--repo <owner/repo>]   # {"verdict":"env|waiting|code","runs":[<run id>…]}\n' >&2
    return 2
  fi
  ci_env_judge . "$sha" "$slug"
  ci_env_json
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  ci_env_main "$@"
fi
