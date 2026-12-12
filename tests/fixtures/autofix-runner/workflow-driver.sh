#!/usr/bin/env bash
# shellcheck disable=SC2016  # write에 넘기는 작은따옴표 인자는 jq 식이다($pr는 jq 변수)
# autofix-runner 영역의 가짜 프로젝트 러너. 받은 인자·환경·후보·guard를 $AF_STUB에 남기고,
# FAKE_RUNNER_MODE(pr·merged·approval·waitdec·norepro·decision·fail30·fail40·tracked·old)대로 state.json과 exit를 낸다.
set -uo pipefail
cmd="${1:-}"
shift || true
n=$(( $(find "$AF_STUB" -maxdepth 1 -name 'runner-args-*' | wc -l) + 1 ))
[[ "$cmd" != start ]] || printf '%s\n' "$cmd" "$@" >"$AF_STUB/runner-args-$n"
repo="" run="" monitor="" guard="" request="" reason=""
while (($#)); do
  case "$1" in
    --repo) repo="$2"; shift 2 ;;
    --run) run="$2"; shift 2 ;;
    --monitor-error) monitor="$2"; shift 2 ;;
    --guard) guard="$2"; shift 2 ;;
    --request) request="$2"; shift 2 ;;
    --reason) reason="$2"; shift 2 ;;
    *) shift ;;
  esac
done
# stop·abandon 호출은 순서를 단언할 수 있게 runner-calls에 `<cmd> <run>` 한 줄씩 남긴다(start는 runner-args-*에만 쓴다).
[[ "$cmd" != stop && "$cmd" != abandon ]] || printf '%s %s\n' "$cmd" "$run" >>"$AF_STUB/runner-calls"
if [[ "$cmd" == stop ]]; then
  st="$AF_RUNNER_RUNS/$run/state.json"
  jq '.status = "stopped"' "$st" >"$st.tmp" && mv "$st.tmp" "$st"
  exit 0
fi
# abandon: 끝 상태(done·fix_list·abandoned)는 거절(exit 2), 그 밖은 abandoned로 바꾸고 사유·직전 상태를 남긴다.
if [[ "$cmd" == abandon ]]; then
  st="$AF_RUNNER_RUNS/$run/state.json"
  case "$(jq -r '.status // ""' "$st" 2>/dev/null)" in done|fix_list|abandoned) exit 2 ;; esac
  jq --arg r "$reason" '.abandoned = {reason:$r, from_status:.status} | .status = "abandoned"' "$st" >"$st.tmp" && mv "$st.tmp" "$st"
  exit 0
fi
[[ "$cmd" == start ]] || exit 2
env >"$AF_STUB/runner-env"
mode="${FAKE_RUNNER_MODE:-pr}"
if [[ "$mode" == old ]]; then
  printf 'unknown option: --guard\n' >&2
  exit 2
fi
printf '%s\n' "$monitor" >"$AF_STUB/runner-monitor-path"
cp "$monitor" "$AF_STUB/runner-error.json"
cp "$guard" "$AF_STUB/runner-guard.json"
printf '%s\n' "$request" >"$AF_STUB/runner-request"
id="20261203T000000Z-fake$n"
dir="$AF_RUNNER_RUNS/$id"
mkdir -p "$dir"
st="$dir/state.json"
printf '%s\n' "$st" >"$AF_STUB/runner-state-path"
# FAKE_RUNNER_BRIEF: 실제 러너처럼 state.json 옆에 승인된 Brief(brief.json)를 남긴다(#729 후속 항목).
[[ -z "${FAKE_RUNNER_BRIEF:-}" ]] || printf '%s\n' "$FAKE_RUNNER_BRIEF" >"$dir/brief.json"
printf '[workflow-driver] run %s · progress: %s/progress.log · follow with: bash x watch --workflow bug-fix --repo %s\n' "$id" "$dir" "$repo" >&2
pr="https://github.com/acme/svc/pull/77"
write() { jq -n --arg id "$id" --arg repo "$repo" --arg pr "$pr" "{run_id:\$id, repo:\$repo, workflow:\"bug-fix\"} + ($1)" >"$st"; }
case "$mode" in
  pr) write '{status:"done", publish:{pr_url:$pr, branch:"fix/x"}}'; exit 0 ;;
  merged) write '{status:"done", publish:{pr_url:$pr, branch:"fix/x"}, merge:{commit:"abc1234", merged_at:"2026-12-01T00:00:00Z"}}'; exit 0 ;;
  approval) write '{status:"waiting_approval", node:"approval"}'; exit 10 ;;
  waitdec) write '{status:"waiting_decision", node:"brief"}'; exit 10 ;;
  norepro) write '{status:"user_decision", node:"user_decision", history:[{from:"triage",to:"reproduce"},{from:"reproduce",to:"user_decision"}]}'; exit 20 ;;
  decision) write '{status:"user_decision", node:"user_decision", history:[{from:"review",to:"repair"},{from:"repair",to:"user_decision"}]}'; exit 20 ;;
  fail30) write '{status:"incomplete", node:"fix", message:"fix session failed"}'; exit 30 ;;
  fail40) write '{status:"invariant_violation", node:"verify"}'; exit 40 ;;
  tracked)
    # 실제 러너의 post_merge monitor처럼 실행 ID를 넘겨 track한다. autofix가 실행 ID를 시그니처에 남길 때까지 기다린다.
    for _ in $(seq 1 50); do
      [[ "$(jq -r '.signatures["sentry:101"].runner.run_id // ""' "$HARNESS_METRICS_DIR/autofix/p-af-svc/state.json" 2>/dev/null)" == "$id" ]] && break
      sleep 0.1
    done
    rc=0
    HM_WORKFLOW_RUN_ID="$id" bash "$AF_ROOT/scripts/autofix-auto.sh" track --project af-svc --candidate "$(jq -c 'del(.detail, .previous)' "$monitor")" --pr "$pr" >/dev/null 2>&1 || rc=$?
    printf '%s\n' "$rc" >"$AF_STUB/runner-track-rc"
    write '{status:"done", publish:{pr_url:$pr, branch:"fix/x"}, merge:{commit:"abc1234", merged_at:"2026-12-01T00:00:00Z"},
      post_merge:{monitor:{status:"tracked", signature:"sentry:101"}}}'
    exit 0 ;;
esac
exit 1
