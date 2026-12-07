#!/usr/bin/env bash
# 세션 transcript를 저비용 모델로 읽어, 접두어·정규식 신호가 놓친 마찰(교정, 반복 실패, 빠진 프로젝트 지식 등)을
# 구조화된 findings로 남긴다 (opt-in: HM_DIGEST=1). 결과는 harvest 큐의 insights 신호와 /harvest 근거가 된다.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

DIGEST_DIR="$HM_DATA_DIR/digests"
RUNS_FILE="$DIGEST_DIR/runs.jsonl"
MODEL="${HM_DIGEST_MODEL:-haiku}"
DAILY_MAX="${HM_DIGEST_DAILY_MAX:-20}"; [[ "$DAILY_MAX" =~ ^[0-9]+$ ]] || DAILY_MAX=20
MIN_TURNS="${HM_DIGEST_MIN_TURNS:-3}"; [[ "$MIN_TURNS" =~ ^[0-9]+$ ]] || MIN_TURNS=3
LOOKBACK_DAYS="${HM_DIGEST_LOOKBACK_DAYS:-14}"; [[ "$LOOKBACK_DAYS" =~ ^[0-9]+$ ]] || LOOKBACK_DAYS=14
BUDGET_USD="${HM_DIGEST_BUDGET_USD:-0.2}"
BASELINE_MAX="${HM_DIGEST_BASELINE_MAX:-50}"; [[ "$BASELINE_MAX" =~ ^[0-9]+$ ]] || BASELINE_MAX=50
INPUT_MAX_CHARS=40000
mkdir -p "$DIGEST_DIR"

usage() {
  cat >&2 <<'EOF'
usage:
  digest.sh run                     # 정리 대상 세션을 최근 순으로 HM_DIGEST_DAILY_MAX까지 처리
  digest.sh one <event-file>        # 세션 1개 정리
  digest.sh show --project <name>   # 현재 analysis batch(없으면 대기 세션)의 findings
  digest.sh baseline [--root <dir>] [--project <id>] [--at YYYY-MM-DD] [--days N] [--max N] [--yes]
                                    # 설치 전 N일(기본 30) 세션의 정리 대상·비용 상한을 내고, --yes면 --max까지 정리
EOF
  exit 2
}

SCHEMA='{
  "type":"object",
  "properties":{"findings":{"type":"array","items":{"type":"object","properties":{
    "category":{"type":"string","enum":["correction","repeated_failure","missing_context","wrong_approach","wasted_effort","workflow_gap","other"]},
    "summary":{"type":"string"},
    "evidence":{"type":"string"},
    "harness_fix":{"type":"string"},
    "confidence":{"type":"string","enum":["high","medium","low"]}
  },"required":["category","summary","evidence","harness_fix","confidence"]}}},
  "required":["findings"]
}'

SYSTEM_PROMPT='너는 코딩 에이전트 세션 기록을 읽고, 프로젝트 하네스(AGENTS.md 규칙, 프로젝트 문서, 워크플로)를 고쳤다면 막을 수 있었던 마찰만 골라내는 분석가다.
입력의 [U]는 사용자 발화, [A]는 에이전트 응답, [E]는 도구 오류다.
뽑을 것:
- correction: 사용자가 에이전트의 방향·결과를 바로잡음 (접두어가 없어도 의미상 교정이면 포함)
- repeated_failure: 같은 종류의 실패·재시도가 반복됨
- missing_context: 에이전트가 프로젝트 사실(구조, 명령, 규칙, 환경)을 몰라 틀리거나 사용자에게 물음
- wrong_approach: 프로젝트 관례와 다른 방식으로 진행하다 되돌림
- wasted_effort: 불필요한 탐색·루프로 시간·토큰을 크게 씀
- workflow_gap: 매번 같은 다단계 절차를 사람이 지시해야 함
버릴 것: 일회성 오타, 정상적인 요구사항 전달·추가 요청, 외부 장애, 하네스로 막을 수 없는 것.
evidence는 입력에서 그대로 인용(160자 이내), summary·harness_fix는 한국어 한 문장(120자 이내).
근거가 분명한 것만, 없으면 빈 배열을 돌려라.'

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

digest_path() { # $1=event_file → digests/<같은 stem>.json
  local base="${1##*/}"
  printf '%s/%s.json\n' "$DIGEST_DIR" "${base%.jsonl}"
}

# transcript → 압축 대화 텍스트. 사용자 발화를 우선 보존하고 응답·오류는 짧게 자른다.
build_input() { # $1=src $2=transcript
  local text=""
  if [[ "$1" == "codex" ]]; then
    text="$(jq -Rr 'fromjson? // empty
      | if .type=="response_item" and .payload.type=="message" then
          (.payload.role) as $r
          | ([.payload.content[]? | (.text // "")] | join(" ")) as $t
          | if ($t | length) == 0 or ($t | startswith("<")) then empty
            elif $r == "user" then "[U] " + ($t | gsub("\\s+"; " ") | .[0:600])
            elif $r == "assistant" then "[A] " + ($t | gsub("\\s+"; " ") | .[0:300])
            else empty end
        elif .type=="response_item" and (.payload.type=="function_call_output") then
          ((.payload.output // "") | tostring) as $o
          | if ($o | test("\"exit_code\":[1-9]|Process exited with code [1-9]")) then "[E] " + ($o | gsub("\\s+"; " ") | .[0:200]) else empty end
        else empty end' "$2" 2>/dev/null)"
  else
    text="$(jq -Rr 'fromjson? // empty
      | if .type=="user" and (.message.content | type) == "string" then
          if (.message.content | startswith("<")) and ((.message.content | test("<command-args>")) | not) then empty
          else "[U] " + (.message.content | gsub("\\s+"; " ") | .[0:600]) end
        elif .type=="user" then
          (.message.content[]? | select(type=="object")
            | if .type=="text" then "[U] " + (.text | gsub("\\s+"; " ") | .[0:600])
              elif .type=="tool_result" and .is_error == true then
                "[E] " + ((.content | if type=="string" then . elif type=="array" then (map(.text? // "") | join(" ")) else "" end)
                  | gsub("\\s+"; " ") | .[0:200])
              else empty end)
        elif .type=="assistant" then
          ([.message.content[]? | select(type=="object" and .type=="text") | .text] | join(" ")) as $t
          | if ($t | length) > 0 then "[A] " + ($t | gsub("\\s+"; " ") | .[0:300]) else empty end
        else empty end' "$2" 2>/dev/null)"
  fi
  # 외부 모델로 보내기 전에 비밀값을 가린다(오류 발췌와 같은 규칙).
  text="$(printf '%s' "$text" | jq -Rr -L "$DIR" 'include "redact"; redact' 2>/dev/null || printf '%s' "$text")"
  # 길면 앞부분 일부와 뒷부분을 남긴다 — 교정은 대개 작업이 진행된 뒤에 나온다.
  if (( ${#text} > INPUT_MAX_CHARS )); then
    text="${text:0:8000}"$'\n[...중략...]\n'"${text: -$((INPUT_MAX_CHARS - 8000))}"
  fi
  printf '%s' "$text"
}

run_model() { # stdin=입력 → structured_output JSON
  if [[ -n "${HM_DIGEST_CMD:-}" ]]; then
    "$HM_DIGEST_CMD"
    return
  fi
  # 우리 hook이 이 내부 세션을 수집·알림하지 않게 표시하고, transcript도 남기지 않는다.
  (cd "$DIGEST_DIR" && hm_run_with_timeout 300 env HM_INTERNAL_SESSION=1 AI_HARNESS_HEADLESS=1 claude -p "아래 세션 기록에서 findings를 뽑아라." \
    --model "$MODEL" --no-session-persistence --tools "" \
    --system-prompt "$SYSTEM_PROMPT" --json-schema "$SCHEMA" \
    --max-budget-usd "$BUDGET_USD" --output-format json) \
    | jq -c 'select(.is_error != true) | {findings:(.structured_output.findings // []), cost_usd:(.total_cost_usd // null)}'
}

command_one() { # $1=event_file [$2=mode]
  local ev="$1" mode="${2:-}" session="" src="" transcript="" input="" out="" dest="" tmp=""
  session="$(jq -c 'select(.kind=="session")' "$ev" 2>/dev/null | head -n 1)"
  [[ -n "$session" ]] || return 1
  src="$(jq -r '.src' <<<"$session")"
  transcript="$(jq -r '.transcript // empty' <<<"$session")"
  [[ -f "$transcript" ]] || return 1
  input="$(build_input "$src" "$transcript")"
  [[ -n "$input" ]] || return 1
  out="$(printf '%s' "$input" | run_model)" || out=""
  if [[ -z "$out" ]] || ! jq -e '.findings | type == "array"' <<<"$out" >/dev/null 2>&1; then
    # 실패도 기록한다 — 하루 상한에 포함되고, 같은 세션을 24시간 안에 다시 고르지 않는다.
    jq -cn --arg at "$(now_iso)" --arg event "${ev##*/}" --arg mode "$mode" \
      '{at:$at,event:$event,failed:true} + (if $mode == "" then {} else {mode:$mode} end)' >>"$RUNS_FILE"
    return 1
  fi
  dest="$(digest_path "$ev")"
  tmp="$(mktemp "$DIGEST_DIR/.digest.XXXXXX")"
  jq -cn -L "$DIR" --argjson s "$session" --argjson out "$out" --arg model "$MODEL" --arg at "$(now_iso)" 'include "redact"; {
    v:2, src:$s.src, sid:$s.sid, project:$s.project, ended:$s.ended, turns:$s.turns,
    model:$model, created_at:$at, cost_usd:$out.cost_usd,
    findings:($out.findings | map(.summary |= (redact | .[0:200]) | .evidence |= (redact | .[0:240])
      | .harness_fix |= (redact | .[0:200])))
  }' >"$tmp" && mv "$tmp" "$dest"
  jq -cn --arg at "$(now_iso)" --arg event "${ev##*/}" --argjson out "$out" --arg mode "$mode" \
    '{at:$at,event:$event,findings:($out.findings|length),cost_usd:$out.cost_usd}
      + (if $mode == "" then {} else {mode:$mode} end)' >>"$RUNS_FILE"
  # 큐의 insights 신호를 갱신한다.
  "$DIR/harvest-queue.sh" record "$ev" >/dev/null 2>&1 || true
}

# baseline 줄은 세지 않는다 — 설치 전 일괄 정리는 자기 상한(--max)만 쓰고 예약 run의 하루 상한을 먹지 않는다.
done_today() {
  [[ -f "$RUNS_FILE" ]] || { printf '0\n'; return; }
  jq -s --arg day "$(date -u +%Y-%m-%d)" '[.[] | select((.at | startswith($day)) and .mode != "baseline")] | length' \
    "$RUNS_FILE" 2>/dev/null || printf '0\n'
}

# 최근 24시간 안에 실패한 이벤트 파일 이름 목록(JSON). 같은 세션이 매번 상한을 먹지 않게 다시 고르지 않는다.
recent_failures() {
  [[ -f "$RUNS_FILE" ]] || { printf '[]\n'; return; }
  jq -sc --arg since "$(days_ago_iso 1)" '[.[] | select(.failed == true and .at >= $since) | .event] | unique' \
    "$RUNS_FILE" 2>/dev/null || printf '[]\n'
}

settle_iso() { date -u -v-30M +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -d '30 minutes ago' +%Y-%m-%dT%H:%M:%S; }

# 이미 정리됐나: 같은 ended의 digest가 v2이거나 findings가 있다.
# v1 중 findings가 빈 것은 입력 없이 만든 것일 수 있어(hm_run_with_timeout 표준입력 유실) 다시 정리한다.
is_digested() { # $1=event_file $2=ended
  local dest=""
  dest="$(digest_path "$1")"
  [[ -f "$dest" ]] && jq -e --arg ended "$2" \
    '.ended == $ended and ((.v // 1) >= 2 or (.findings | length) > 0)' "$dest" >/dev/null 2>&1
}

failed_recently() { # $1=event_file $2=recent_failures JSON
  jq -e --arg e "${1##*/}" 'index($e) != null' <<<"$2" >/dev/null 2>&1
}

# 정리 대상: 내부 세션 아님, 턴 수 충분, 끝난 지 30분 이상, 최근 N일, digest 없음 또는 세션이 재개됨.
due_events() {
  local cutoff="" settle="" ev="" failures="[]"
  cutoff="$(days_ago_iso "$LOOKBACK_DAYS")"
  failures="$(recent_failures)"
  settle="$(settle_iso)"
  shopt -s nullglob
  for ev in "$HM_DATA_DIR"/events/*.jsonl; do
    jq -c --arg cutoff "$cutoff" --arg settle "$settle" --argjson min "$MIN_TURNS" --arg ev "$ev" '
      select(.kind=="session" and ((.internal // false) | not) and (.turns // 0) >= $min
        and (.ended // "") >= $cutoff and (.ended // "") < $settle)
      | {ev:$ev, ended:.ended}' "$ev" 2>/dev/null
  done | jq -sr --arg dir "$DIGEST_DIR" '
      sort_by(.ended) | reverse | .[] | [.ev, .ended] | @tsv' \
    | while IFS=$'\t' read -r ev ended; do
        is_digested "$ev" "$ended" && continue
        failed_recently "$ev" "$failures" && continue
        printf '%s\n' "$ev"
      done
  shopt -u nullglob
}

command_run() {
  local remaining=0 ev="" ok=0 fail=0
  remaining=$(( DAILY_MAX - $(done_today) ))
  (( remaining > 0 )) || { echo "digest: 오늘 상한($DAILY_MAX) 도달"; return 0; }
  while IFS= read -r ev; do
    (( remaining > 0 )) || break
    if command_one "$ev"; then ok=$((ok + 1)); else fail=$((fail + 1)); fi
    remaining=$((remaining - 1))
  done < <(due_events)
  if (( fail > 0 && ok == 0 )); then
    "$DIR/health.sh" failure digest "failed_$fail" >/dev/null 2>&1 || true
  else
    "$DIR/health.sh" success digest >/dev/null 2>&1 || true
  fi
  echo "digest 완료: 정리 $ok, 실패 $fail"
}

command_show() { # --project P
  [[ "${1:-}" == "--project" && -n "${2:-}" ]] || usage
  local ev=""
  while IFS= read -r ev; do
    [[ -n "$ev" ]] || continue
    local dest
    dest="$(digest_path "$ev")"
    [[ -f "$dest" ]] || continue
    jq -c '{sid:(.sid[0:8]), ended, findings:[.findings[] | select(.confidence != "low")]}
      | select(.findings | length > 0)' "$dest"
  done < <("$DIR/harvest-queue.sh" events --project "$2" 2>/dev/null)
}

need_value() { (($# >= 2)) || usage; }

# 설치 전 [설치일 - N일, 설치일) 구간 세션을 한 번 정리한다. 사용자가 확인한 뒤 부르는 일회성 명령이라
# HM_DIGEST·하루 상한·LOOKBACK과 무관하고 health에 기록하지 않는다. --yes 없이는 추정만 내고 모델을 부르지 않는다.
command_baseline() {
  local root="" project="" at="" days=30 max="$BASELINE_MAX" yes=0 installed="" inst="" since="" until=""
  while (($#)); do
    case "$1" in
      --root) need_value "$@"; root="$2"; shift 2 ;;
      --project) need_value "$@"; project="$2"; shift 2 ;;
      --at) need_value "$@"; at="$2"; shift 2 ;;
      --days) need_value "$@"; days="$2"; shift 2 ;;
      --max) need_value "$@"; max="$2"; shift 2 ;;
      --yes) yes=1; shift ;;
      *) usage ;;
    esac
  done
  [[ "$days" =~ ^[1-9][0-9]*$ ]] || { echo "잘못된 --days: $days (양의 정수)" >&2; exit 2; }
  [[ "$max" =~ ^[0-9]+$ ]] || { echo "잘못된 --max: $max (0 이상의 정수)" >&2; exit 2; }
  if [[ -n "$at" ]] && { [[ ! "$at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] \
      || ! jq -en --arg d "$at" '$d + "T00:00:00Z" | fromdateiso8601' >/dev/null 2>&1; }; then
    echo "잘못된 --at: $at (YYYY-MM-DD)" >&2; exit 2
  fi
  if [[ -z "$root" ]]; then
    root="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null || true)"
    [[ -n "$root" ]] || root="$PWD"
  fi
  if [[ -z "$project" && -f "$root/.ai-harness/harness.json" ]]; then
    project="$(jq -r '.project_id // empty' "$root/.ai-harness/harness.json" 2>/dev/null || true)"
  fi
  [[ -n "$project" ]] || project="$(project_id_for_cwd "$root")"
  installed="$(hm_install_date "$root" "$at")" || {
    echo "설치일을 찾지 못함: $root 에 .ai-harness/harness.json(initialized)·AGENTS.md 커밋이 없음. --at YYYY-MM-DD 로 지정" >&2
    exit 3
  }
  inst="${installed%%$'\t'*}"
  since="$(jq -rn --arg d "$inst" --argjson n "$days" '$d + "T00:00:00Z" | fromdateiso8601 - $n * 86400 | todate')" \
    || { echo "잘못된 설치일: $inst" >&2; exit 3; }
  until="${inst}T00:00:00Z"

  local settle="" failures="" ev="" ended="" transcript="" already=0 missing=0 targets=()
  settle="$(settle_iso)"
  failures="$(recent_failures)"
  shopt -s nullglob
  while IFS=$'\t' read -r ev ended transcript; do
    [[ -n "$ev" ]] || continue
    if is_digested "$ev" "$ended"; then already=$((already + 1)); continue; fi
    failed_recently "$ev" "$failures" && continue
    if [[ -z "$transcript" || ! -f "$transcript" ]]; then missing=$((missing + 1)); continue; fi
    targets+=("$ev")
  done < <(for ev in "$HM_DATA_DIR"/events/*.jsonl; do
      jq -c --arg since "$since" --arg until "$until" --arg settle "$settle" --arg project "$project" \
        --argjson min "$MIN_TURNS" --arg ev "$ev" '
        select(.kind=="session" and .project == $project and ((.internal // false) | not) and (.turns // 0) >= $min
          and (.ended // "") >= $since and (.ended // "") < $until and (.ended // "") < $settle)
        | {ev:$ev, ended:.ended, transcript:(.transcript // "")}' "$ev" 2>/dev/null
    done | jq -sr 'sort_by(.ended) | reverse | .[] | [.ev, .ended, .transcript] | @tsv')
  shopt -u nullglob

  local count=${#targets[@]} planned=0 estimate=""
  planned=$(( count < max ? count : max ))
  estimate="$(jq -cn --arg project "$project" --arg inst "$inst" --arg since "${since:0:10}" --argjson days "$days" \
    --argjson targets "$count" --argjson planned "$planned" --argjson max "$max" --argjson already "$already" \
    --argjson missing "$missing" --arg model "$MODEL" --arg budget "$BUDGET_USD" '
    ($budget | tonumber? // null) as $b
    | {mode:"baseline", project:$project, installed:$inst, since:$since, until:$inst, days:$days,
       targets:$targets, planned:$planned, max:$max, already_digested:$already, transcript_missing:$missing,
       model:$model, budget_usd_per_session:$b,
       est_max_usd:(if $b == null then null else ($planned * $b * 10000 | round) / 10000 end)}')"
  printf '%s\n' "$estimate"
  {
    printf 'digest baseline: 설치 전 %s일 대상 %s개 중 %s개 정리 예정, 비용 상한 약 $%s (세션당 $%s)' \
      "$days" "$count" "$planned" "$(jq -r '.est_max_usd // "?"' <<<"$estimate")" "$BUDGET_USD"
    (( missing > 0 )) && printf ', transcript가 지워져 정리할 수 없는 세션 %s개' "$missing"
    (( yes )) || printf '. 실행하려면 --yes'
    printf '\n'
  } >&2
  (( yes )) || return 0

  local ok=0 fail=0 i=0
  while (( i < planned )); do
    if command_one "${targets[$i]}" baseline; then ok=$((ok + 1)); else fail=$((fail + 1)); fi
    i=$((i + 1))
  done
  echo "digest baseline 완료: 정리 $ok, 실패 $fail"
}

command="${1:-}"
shift || true
case "$command" in
  run) command_run ;;
  one) [[ -f "${1:-}" ]] || usage; command_one "$1" ;;
  show) command_show "$@" ;;
  baseline) command_baseline "$@" ;;
  *) usage ;;
esac
