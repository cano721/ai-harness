#!/usr/bin/env bash
# 사용: stats.sh [--days N | --since YYYY-MM-DD] [--until YYYY-MM-DD] [--project 이름] [--analysis-batch]
# --until 날짜는 포함하지 않는다(설치일 전후처럼 같은 날을 두 구간에 넣지 않게).
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"
DAYS=""; SINCE=""; UNTIL=""; PROJECT=""; ANALYSIS_BATCH=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --days) DAYS="$2"; shift 2 ;;
    --since) SINCE="$2"; shift 2 ;;
    --until) UNTIL="$2"; shift 2 ;;
    --project) PROJECT="$2"; shift 2 ;;
    --analysis-batch) ANALYSIS_BATCH=1; shift ;;
    *) echo "알 수 없는 옵션: $1" >&2; exit 1 ;;
  esac
done
for d in "$SINCE" "$UNTIL"; do
  [[ -z "$d" || "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "잘못된 날짜: $d (YYYY-MM-DD)" >&2; exit 1; }
done
[[ -n "$DAYS" && -n "$SINCE" ]] && { echo "--days와 --since는 함께 쓸 수 없음" >&2; exit 1; }
CUTOFF="$SINCE"
if [[ -n "$DAYS" ]]; then
  [[ "$DAYS" =~ ^[0-9]+$ ]] || { echo "잘못된 --days 값: $DAYS (숫자만)" >&2; exit 1; }
  CUTOFF="$(days_ago_iso "$DAYS")"
fi
shopt -s nullglob
files=()
if (( ANALYSIS_BATCH == 1 )); then
  [[ -n "$PROJECT" ]] || { echo "--analysis-batch에는 --project가 필요함" >&2; exit 1; }
  while IFS= read -r event_file; do
    case "$event_file" in
      "$HM_DATA_DIR/events/"*.jsonl) [[ -f "$event_file" ]] && files+=("$event_file") ;;
    esac
  done < <("$DIR/harvest-queue.sh" events --project "$PROJECT")
else
  files=("$HM_DATA_DIR"/events/*.jsonl)
  for rollup_file in "$HM_DATA_DIR"/rollups/*.jsonl; do
    # 명시적인 session 조회 등으로 상세 이벤트가 복원됐으면 원본을 우선해 중복 집계를 막는다.
    [[ -f "$HM_DATA_DIR/events/$(basename "$rollup_file")" ]] || files+=("$rollup_file")
  done
fi
[[ ${#files[@]} -eq 0 ]] && { echo "집계할 이벤트 없음"; exit 1; }
# 러너 런 결과 표의 입력: 그래프 러너가 남긴 state.json에서 필요한 필드만 모은다. 깨진 파일은 건너뛴다.
RUNS_DIR="${HM_FEATURE_RUNS_DIR:-$HM_DATA_DIR/runs}"
RUN_STATES="$(mktemp "${TMPDIR:-/tmp}/ai-harness-stats-runs.XXXXXX")"
trap 'rm -f "$RUN_STATES"' EXIT
for state_file in "$RUNS_DIR"/*/*/state.json; do
  run_state="$(jq -c '{workflow, status, repo, started_at, finished_at, history}' "$state_file" 2>/dev/null)" || continue
  printf '%s\n' "$run_state" >>"$RUN_STATES"
done
jq -s -r --arg cutoff "$CUTOFF" --arg until "$UNTIL" --arg project "$PROJECT" --slurpfile state_runs "$RUN_STATES" \
  -f "$DIR/stats.jq" "${files[@]}"
