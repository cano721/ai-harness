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

# 미완료 러너 실행(#165): run 디렉터리 키가 저장소 경로라 다른 worktree에서 시작한 실행은 이 체크아웃에서 보이지 않는다.
# 같은 저장소(git common-dir 또는 origin, 옛 state는 .repo 경로)의 done이 아닌 실행 중 7일 안에 활동한 것 하나를
# 모델 컨텍스트(additionalContext)에 알린다. 현재 브랜치와 같은 실행이 먼저, 그다음 최근 활동 순이다.
# SessionStart timeout(3초) 안에 들도록 state.json 전체를 jq 한 번으로 훑는다. 깨진 JSON이 섞이면 알리지 않는다.
run_context=""
runs_root="${HM_FEATURE_RUNS_DIR:-$HOME/.ai-harness/runs}"
cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"
[[ -n "$cwd" ]] || cwd="$PWD"
if [[ -d "$runs_root" ]] && git_ids="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir --show-toplevel 2>/dev/null)"; then
  run_states=()
  for f in "$runs_root"/*/*/state.json; do
    [[ -f "$f" ]] && run_states+=("$f")
  done
  if ((${#run_states[@]} > 0)); then
    found="$(jq -rn --arg cd "${git_ids%%$'\n'*}" --arg top "${git_ids#*$'\n'}" \
      --arg origin "$(git -C "$cwd" remote get-url origin 2>/dev/null || true)" \
      --arg br "$(git -C "$cwd" symbolic-ref --short -q HEAD 2>/dev/null || true)" '
      def epoch: try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch null;
      [inputs | objects | select(.status != "done")
        | select((.git_common_dir // "") == $cd or ($origin != "" and (.origin // "") == $origin) or (.repo // "") == $top)
        | {s: ., t: ((([.history[]? | .at? // empty] | last) // .started_at // "") | epoch)}
        | select(.t != null and .t >= (now - 7 * 86400))]
      | sort_by([(if $br != "" and .s.branch == $br then 0 else 1 end), -.t]) | first // empty | .s
      | (.repo // ""), "ai-harness 미완료 러너 실행: run \(.run_id) · node \(.node) · status \(.status) · 남은 finding \((.findings // []) | length)개 · 이어가기: bash .ai-harness/workflows/workflow-driver.sh resume --run \(.run_id) --repo \(.repo) --workflow \(.workflow)"
    ' "${run_states[@]}" 2>/dev/null || true)"
    if [[ "$found" == *$'\n'* ]]; then
      run_repo="${found%%$'\n'*}"
      run_context="${found#*$'\n'}"
      [[ -d "$run_repo" ]] || run_context="$run_context (worktree 경로 없음)"
    fi
  fi
fi

if ((${#messages[@]} > 0)) || [[ -n "$run_context" ]]; then
  joined=""
  ((${#messages[@]} == 0)) || joined="$(IFS=$'\n'; printf '%s' "${messages[*]}")"
  jq -cn --arg systemMessage "$joined" --arg ctx "$run_context" \
    '(if $systemMessage == "" then {} else {systemMessage:$systemMessage} end)
      + (if $ctx == "" then {} else {hookSpecificOutput:{hookEventName:"SessionStart", additionalContext:$ctx}} end)'
fi
