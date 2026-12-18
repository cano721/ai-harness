#!/usr/bin/env bash
# 사용: stats.sh [--days N | --since YYYY-MM-DD] [--until YYYY-MM-DD] [--project 이름] [--analysis-batch]
#       stats.sh [기간·프로젝트 옵션] --export <file>      — 같은 집계 대상을 비식별 JSON 한 파일로 쓴다
#       stats.sh [기간·프로젝트 옵션] --import <file>...   — 여러 export를 합쳐 리포트를 낸다(로컬 데이터는 읽지 않음)
# --until 날짜는 포함하지 않는다(설치일 전후처럼 같은 날을 두 구간에 넣지 않게).
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"
DAYS=""; SINCE=""; UNTIL=""; PROJECT=""; ANALYSIS_BATCH=0; EXPORT=""; IMPORT=0
imports=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --days) DAYS="$2"; shift 2 ;;
    --since) SINCE="$2"; shift 2 ;;
    --until) UNTIL="$2"; shift 2 ;;
    --project) PROJECT="$2"; shift 2 ;;
    --analysis-batch) ANALYSIS_BATCH=1; shift ;;
    --export)
      [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || { echo "--export에는 파일 경로가 필요함" >&2; exit 1; }
      EXPORT="$2"; shift 2 ;;
    --import)
      IMPORT=1; shift
      while [[ $# -gt 0 && "$1" != --* ]]; do imports+=("$1"); shift; done ;;
    *) echo "알 수 없는 옵션: $1" >&2; exit 1 ;;
  esac
done
for d in "$SINCE" "$UNTIL"; do
  [[ -z "$d" || "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "잘못된 날짜: $d (YYYY-MM-DD)" >&2; exit 1; }
done
[[ -n "$DAYS" && -n "$SINCE" ]] && { echo "--days와 --since는 함께 쓸 수 없음" >&2; exit 1; }
[[ -n "$EXPORT" ]] && (( IMPORT == 1 )) && { echo "--export와 --import는 함께 쓸 수 없음" >&2; exit 1; }
if (( ANALYSIS_BATCH == 1 )) && [[ -n "$EXPORT" || $IMPORT -eq 1 ]]; then
  echo "--analysis-batch는 --export·--import와 함께 쓸 수 없음" >&2; exit 1
fi
(( IMPORT == 1 )) && [[ ${#imports[@]} -eq 0 ]] && { echo "--import에는 export 파일이 하나 이상 필요함" >&2; exit 1; }
CUTOFF="$SINCE"
if [[ -n "$DAYS" ]]; then
  [[ "$DAYS" =~ ^[0-9]+$ ]] || { echo "잘못된 --days 값: $DAYS (숫자만)" >&2; exit 1; }
  CUTOFF="$(days_ago_iso "$DAYS")"
fi

if (( IMPORT == 1 )); then
  merged_tmp="$(mktemp "${TMPDIR:-/tmp}/ai-harness-stats-import.XXXXXX")"
  trap 'rm -f "$merged_tmp"' EXIT
  valid=0
  for f in "${imports[@]}"; do
    reason=""
    if [[ ! -f "$f" || ! -r "$f" ]]; then
      reason="읽을 수 없음"
    elif ! jq empty "$f" >/dev/null 2>&1; then
      reason="JSON 아님"
    elif ! jq -e '.format=="ai-harness-stats-export" and .format_version==1 and (.records|type=="array")' "$f" >/dev/null 2>&1; then
      reason="형식 또는 버전이 다름"
    fi
    if [[ -n "$reason" ]]; then
      echo "경고: $f 건너뜀 ($reason)" >&2
      continue
    fi
    valid=$((valid + 1))
    # 파일마다 s1·r1부터 매기므로 파일 순번을 붙여 다른 사람의 세션·run이 하나로 합쳐지지 않게 한다.
    jq -c --arg p "f$valid:" '.records[]
      | if .sid != null then .sid = $p + .sid else . end
      | if .runner.run? != null then .runner.run = $p + .runner.run else . end' "$f" >>"$merged_tmp"
  done
  (( valid > 0 )) || { echo "합칠 export 파일 없음"; exit 1; }
  jq -s -r -L "$DIR" --arg cutoff "$CUTOFF" --arg until "$UNTIL" --arg project "$PROJECT" --arg merged "$valid" \
    -f "$DIR/stats.jq" "$merged_tmp"
  exit 0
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

if [[ -n "$EXPORT" ]]; then
  # 같은 디렉터리에 쓴 뒤 mv로 바꿔 끼워 반쯤 쓴 export가 남지 않게 한다.
  export_tmp="$(mktemp "$(dirname "$EXPORT")/.stats-export.XXXXXX")"
  trap 'rm -f "$export_tmp"' EXIT
  # jq -s는 한 번에 모아야 하므로 xargs로 나눈 cat의 이어진 스트림을 넘긴다(ARG_MAX, #1276).
  printf '%s\0' "${files[@]}" | xargs -0 cat | jq -s -L "$DIR" --arg cutoff "$CUTOFF" --arg until "$UNTIL" --arg project "$PROJECT" \
    --arg home "$(basename "${HOME:-}")" --arg user "${USER:-}" \
    -f "$DIR/stats-export.jq" >"$export_tmp"
  sessions="$(jq '[.records[] | select(.kind=="session")] | length' "$export_tmp")"
  mv "$export_tmp" "$EXPORT"
  echo "export: $EXPORT (세션 $sessions)"
  exit 0
fi

printf '%s\0' "${files[@]}" | xargs -0 cat \
  | jq -s -r -L "$DIR" --arg cutoff "$CUTOFF" --arg until "$UNTIL" --arg project "$PROJECT" --arg merged "" \
    -f "$DIR/stats.jq"

# 그래프 러너 런 결과는 보드와 같은 runs/<러너>/<실행>/state.json에서 읽는다. 깨진 파일은 조용히 건너뛴다.
run_states=""
for state_file in "$HM_DATA_DIR"/runs/*/*/state.json; do
  [[ -f "$state_file" ]] || continue
  run_folder="$(basename "$(dirname "$(dirname "$state_file")")")"
  # macOS 기본 jq 1.6은 잘린 JSON에도 exit 0이라 `jq empty`로 거를 수 없다 — 파싱 오류를 jq 안에서 잡는다.
  run_state="$(jq -nc --arg f "$run_folder" 'try ([inputs] | select(length==1 and (.[0] | type)=="object") | .[0] + {_folder: $f})
    catch empty' "$state_file" 2>/dev/null || true)"
  [[ -n "$run_state" ]] || continue
  if [[ -n "$PROJECT" ]]; then
    # events와 같은 저장소 이름으로 묶는다: worktree 폴더 이름이 아니라 project_id_for_cwd(저장소 ID → origin → common-dir).
    # 지운 worktree는 기록된 origin, 그다음 git_common_dir로 정한다.
    run_repo="" run_origin="" run_common="" run_project=""
    # 빈 칸이 붙어 사라지지 않게 공백이 아닌 구분자(US)로 나눈다.
    IFS=$'\x1f' read -r run_repo run_origin run_common <<<"$(jq -r '[.repo // "", .origin // "", .git_common_dir // ""] | map(tostring) | join("\u001f")' <<<"$run_state")"
    if [[ -n "$run_repo" && ! -d "$run_repo" && -z "$run_origin" && "$run_common" == /*/.git ]]; then
      run_project="${run_common%/.git}"
      run_project="$(hm_nfc "${run_project##*/}")"
    elif [[ -n "$run_repo" ]]; then
      run_project="$(project_id_for_cwd "$run_repo" "$run_origin")"
    fi
    run_state="$(jq -c --arg p "$run_project" 'if $p == "" then . else . + {_project: $p} end' <<<"$run_state")"
  fi
  run_states+="$run_state"$'\n'
done
printf '%s' "$run_states" | jq -s -r -L "$DIR" --arg cutoff "$CUTOFF" --arg until "$UNTIL" --arg project "$PROJECT" \
  -f "$DIR/stats-runs.jq"
