#!/usr/bin/env bash
# SessionStart 알림을 한 응답으로 합친다. 각 확인은 실패해도 세션을 막지 않는다.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
input="$(cat)"
[[ "${HM_INTERNAL_SESSION:-}" == "1" ]] && exit 0
messages=()

update_result="$(printf '%s' "$input" | "$ROOT/scripts/check-update.sh" notify 2>/dev/null || true)"
update_message="$(jq -r '.systemMessage // empty' <<<"$update_result" 2>/dev/null || true)"
[[ -n "$update_message" ]] && messages+=("$update_message")

skew_result="$("$ROOT/scripts/check-update.sh" skew 2>/dev/null || true)"
skew_message="$(jq -r '.systemMessage // empty' <<<"$skew_result" 2>/dev/null || true)"
[[ -n "$skew_message" ]] && messages+=("$skew_message")

# 플러그인에는 설치 시점 hook이 없으므로 첫 세션에 한 번만 자동 업데이트를 켜는 법을 안내한다.
# 서드파티 마켓플레이스는 auto-update 기본값이 꺼져 있고 사용자만 켤 수 있다. Codex(rollout-*)에는 해당 설정이 없다.
hint_file="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/auto-update-hint-shown"
transcript="$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null || true)"
if [[ -n "$transcript" && "$(basename "$transcript")" != rollout-*.jsonl && ! -e "$hint_file" ]]; then
  if mkdir -p "${hint_file%/*}" 2>/dev/null && : >"$hint_file" 2>/dev/null; then
    messages+=("ai-harness 새 버전을 자동으로 받으려면 /plugin → Marketplaces → ai-harness → Enable auto-update 를 켜세요. (이 안내는 한 번만 표시됩니다)")
  fi
fi

setup_result="$(printf '%s' "$input" | "$ROOT/scripts/setup.sh" notify 2>/dev/null || true)"
setup_message="$(jq -r '.systemMessage // empty' <<<"$setup_result" 2>/dev/null || true)"
[[ -n "$setup_message" ]] && messages+=("$setup_message")

"$ROOT/scripts/backfill-due.sh" >/dev/null 2>&1 || true

sync_result="$(printf '%s' "$input" | "$ROOT/scripts/sync-auto.sh" notify 2>/dev/null || true)"
sync_message="$(jq -r '.systemMessage // empty' <<<"$sync_result" 2>/dev/null || true)"
[[ -n "$sync_message" ]] && messages+=("$sync_message")

applied_result="$("$ROOT/scripts/auto-apply.sh" notify 2>/dev/null || true)"
applied_message="$(jq -r '.systemMessage // empty' <<<"$applied_result" 2>/dev/null || true)"
[[ -n "$applied_message" ]] && messages+=("$applied_message")

impact_result="$(printf '%s' "$input" | "$ROOT/scripts/impact.sh" notify 2>/dev/null || true)"
impact_message="$(jq -r '.systemMessage // empty' <<<"$impact_result" 2>/dev/null || true)"
[[ -n "$impact_message" ]] && messages+=("$impact_message")

# 무인 실행이 로그인 만료로 멈췄으면 사람이 다시 로그인해야 한다 — 보드를 열지 않아도 알 수 있게 한 줄 알린다(#315).
auth_result="$("$ROOT/scripts/harvest-auto.sh" notify 2>/dev/null || true)"
auth_message="$(jq -r '.systemMessage // empty' <<<"$auth_result" 2>/dev/null || true)"
[[ -n "$auth_message" ]] && messages+=("$auth_message")

merge_result="$("$ROOT/scripts/auto-merge.sh" notify 2>/dev/null || true)"
merge_message="$(jq -r '.systemMessage // empty' <<<"$merge_result" 2>/dev/null || true)"
[[ -n "$merge_message" ]] && messages+=("$merge_message")

# 이슈 감시 큐가 결정을 기다리거나 실패한 이슈가 있으면 다음 세션에서 알 수 있게 한 줄 알린다.
issue_result="$("$ROOT/scripts/issue-auto.sh" notify 2>/dev/null || true)"
issue_message="$(jq -r '.systemMessage // empty' <<<"$issue_result" 2>/dev/null || true)"
[[ -n "$issue_message" ]] && messages+=("$issue_message")

# 자동 수정이 연 PR이 기준 기간 넘게 리뷰를 받지 못했으면 모아서 알린다(새로 생겼거나 24시간이 지났을 때만).
autofix_result="$("$ROOT/scripts/autofix-auto.sh" notify 2>/dev/null || true)"
autofix_message="$(jq -r '.systemMessage // empty' <<<"$autofix_result" 2>/dev/null || true)"
[[ -n "$autofix_message" ]] && messages+=("$autofix_message")

queue_result="$(printf '%s' "$input" | "$ROOT/scripts/harvest-queue.sh" notify 2>/dev/null || true)"
queue_message="$(jq -r '.systemMessage // empty' <<<"$queue_result" 2>/dev/null || true)"
[[ -n "$queue_message" ]] && messages+=("$queue_message")

# 러너 요약 상태 표시줄(#810)을 켠 사용자만: 업데이트로 바뀐 설치 경로로 고정 shim을 다시 쓴다.
if [[ -f "${HM_DATA_DIR:-${HARNESS_METRICS_DIR:-$HOME/.ai-harness}}/runner-statusline/bin/statusline" ]]; then
  bash "$ROOT/scripts/runner-statusline.sh" refresh >/dev/null 2>&1 || true
fi
# 자체 계정 제공자(#780)를 설치한 사용자만: 같은 이유로 claude·상태 표시줄 shim을 지금 설치 경로로 다시 쓴다.
if [[ -d "${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/account-local/bin" ]]; then
  bash "$ROOT/scripts/account-local.sh" refresh >/dev/null 2>&1 || true
fi
# 폴더별 계정 고정(#913)을 켠 사용자만: 같은 이유로 고정 shim을 지금 설치 경로로 다시 쓴다.
if [[ -d "${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/account-pin/bin" ]]; then
  bash "$ROOT/scripts/account-pin.sh" refresh >/dev/null 2>&1 || true
fi
# 고정 캐시가 남긴 경고 파일 — 계정 제공자는 부르지 않는다. kind unusable은 쓸 수 없는 고정 계정(#1236), 그 밖에는 자동 전환기가
# 활성 계정이 계정 묶음(#1054) 밖으로 직접 바뀐 것을 감지해 남긴 기록이다.
pin_outside="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/account-pin/outside.json"
if [[ -f "$pin_outside" ]]; then
  pin_kind="$(jq -r '.kind // empty' "$pin_outside" 2>/dev/null || true)"
  if [[ "$pin_kind" == unusable ]]; then
    pin_paths="$(jq -r '[(.paths // [])[] | strings] | join(", ")' "$pin_outside" 2>/dev/null || true)"
    messages+=("고정 계정을 쓸 수 없음: ${pin_paths:-알 수 없는 폴더}. 그 폴더에서는 claude가 실행되지 않습니다. 다시 로그인하거나 규칙을 고치십시오.")
  else
    pin_to="$(jq -r '.to // empty' "$pin_outside" 2>/dev/null || true)"
    messages+=("활성 계정이 묶음 밖(${pin_to:-알 수 없는 계정})으로 바뀌었습니다. 묶음 규칙을 건 경로(회사 경로 등)는 계속 묶음 계정으로 돕니다.")
  fi
fi

# 미완료 러너 실행(#165): run 디렉터리 키가 저장소 경로라 다른 worktree에서 시작한 실행은 이 체크아웃에서 보이지 않는다.
# 같은 저장소(git common-dir 또는 origin, 두 식별자가 없는 옛 state만 .repo 경로)의 끝나지 않은 실행 중 7일 안에 활동한 것 하나를
# 모델 컨텍스트(additionalContext)에 알린다. 현재 브랜치와 같은 실행이 먼저, 그다음 최근 활동 순이다.
# 끝난 상태는 러너 exit 0(done·fix_list)과 보드 완료(abandoned)와 같은 묶음이고, issue-auto 무인 실행(policy.unattended)은 큐가 이어 가므로 뺀다.
# running은 러너가 살아 있으면 wait를, 죽었으면 ps_runs처럼 stale로 보고 resume을 안내한다.
# SessionStart timeout(3초) 안에 들도록 state.json 전체를 jq 한 번으로 훑는다. 깨진 JSON이 섞이면 알리지 않는다.
run_context=""
runs_root="${HM_FEATURE_RUNS_DIR:-$HOME/.ai-harness/runs}"
cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"
[[ -n "$cwd" ]] || cwd="$PWD"
if [[ -d "$runs_root" ]] && git_ids="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir --show-toplevel 2>/dev/null)"; then
  run_cd="${git_ids%%$'\n'*}"
  # --path-format을 모르는 옛 git은 옵션을 그대로 찍는다 — 절대경로가 아니면 common-dir 비교를 하지 않는다.
  [[ "$run_cd" == /* ]] || run_cd=""
  run_states=()
  for f in "$runs_root"/*/*/state.json; do
    [[ -f "$f" ]] && run_states+=("$f")
  done
  if ((${#run_states[@]} > 0)); then
    found="$(jq -rn --arg cd "$run_cd" --arg top "${git_ids##*$'\n'}" \
      --arg origin "$(git -C "$cwd" remote get-url origin 2>/dev/null || true)" \
      --arg br "$(git -C "$cwd" symbolic-ref --short -q HEAD 2>/dev/null || true)" '
      def epoch: try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch null;
      [inputs | objects | select((.status // "") | IN("done", "abandoned", "fix_list") | not)
        | select((.policy.unattended // false) | not)
        | select(($cd != "" and (.git_common_dir // "") == $cd) or ($origin != "" and (.origin // "") == $origin)
            or (.git_common_dir == null and .origin == null and (.repo // "") == $top))
        | {s: ., t: ((([.history[]? | .at? // empty] | last) // .started_at // "") | epoch)}
        | select(.t != null and .t >= (now - 7 * 86400))]
      | sort_by([(if $br != "" and .s.branch == $br then 0 else 1 end), -.t]) | first // empty | .s
      | [(.repo // ""), (.run_id // ""), (.node // ""), (.status // ""), ((.findings // []) | length), (.workflow // "feature"),
         (.process.pid // ""), (.process.lstart // "")] | map(tostring) | join("\u001f")
    ' "${run_states[@]}" 2>/dev/null || true)"
    if [[ -n "$found" ]]; then
      IFS=$'\037' read -r run_repo run_id run_node run_status run_findings run_wf run_pid run_lstart <<<"$found"
      run_next="resume"
      if [[ "$run_status" == running ]]; then
        if [[ -n "$run_pid" ]] && kill -0 "$run_pid" 2>/dev/null \
          && [[ "$(LC_ALL=C TZ=UTC ps -o lstart= -p "$run_pid" 2>/dev/null)" == "$run_lstart" ]]; then
          run_next="wait"
        else
          run_status=stale
        fi
      fi
      run_context="ai-harness 미완료 러너 실행: run $run_id · node $run_node · status $run_status · 남은 finding ${run_findings}개 · "
      if [[ "$run_next" == wait ]]; then
        run_context+="실행 중 — 끝날 때까지 기다리기: bash .ai-harness/workflows/workflow-driver.sh wait --run $run_id --repo $run_repo --workflow $run_wf"
      else
        run_context+="이어가기: bash .ai-harness/workflows/workflow-driver.sh resume --run $run_id --repo $run_repo --workflow $run_wf"
      fi
      [[ -d "$run_repo" ]] || run_context="$run_context (worktree 경로 없음)"
    fi
  fi
fi

# run 보관 정리(#1304): runs 루트의 도장이 없거나 24시간 넘게 낡았으면 러너 prune-runs를 분리 실행한다.
# 도장을 먼저 찍어 겹쳐 띄우지 않고, SessionStart timeout(3초) 안에 기다리지 않는다.
prune_stamp="$runs_root/.prune-runs.stamp"
if [[ -d "$runs_root" ]] && [[ ! -e "$prune_stamp" || -z "$(find "$prune_stamp" -mmin -1440 2>/dev/null)" ]]; then
  if touch "$prune_stamp" 2>/dev/null; then
    (cd / && nohup bash "$ROOT/templates/workflow-driver/workflow-driver.sh" prune-runs >/dev/null 2>&1 </dev/null &) || true
  fi
fi

if ((${#messages[@]} > 0)) || [[ -n "$run_context" ]]; then
  joined=""
  ((${#messages[@]} == 0)) || joined="$(IFS=$'\n'; printf '%s' "${messages[*]}")"
  jq -cn --arg systemMessage "$joined" --arg ctx "$run_context" \
    '(if $systemMessage == "" then {} else {systemMessage:$systemMessage} end)
      + (if $ctx == "" then {} else {hookSpecificOutput:{hookEventName:"SessionStart", additionalContext:$ctx}} end)'
fi
