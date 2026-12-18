#!/usr/bin/env bash
# 하네스 도입 효과 (읽기 전용 집계 + 리포트).
#   impact.sh compare [--root <dir>] [--project <id>] [--at YYYY-MM-DD] [--window <days>] [--today YYYY-MM-DD] [--author <pattern>] [--control]
#       최근 window일(후)과 설치일 직전 같은 길이(전)를 비교한 JSON을 낸다.
#       설치일: --at → <root>/.ai-harness/harness.json initialized → AGENTS.md 첫 커밋 날짜. 셋 다 없으면 exit 3.
#       --control: 같은 "후" 기간의 하네스 없는 다른 프로젝트 세션을 대조군으로 모아 모델별 차이를 control에 덧붙인다.
#   impact.sh render --data <json> [--highlights <json>] [--ab <json>] [--out <html>]
#       compare JSON과 (에이전트가 교정을 묶은) 하이라이트 JSON을 오프라인 HTML 한 파일로 만든다. 경로를 출력한다.
#       --data와 하이라이트를 함께 받으면 그 매칭을 프로젝트별로 보관한다(highlights_path). 보드가 같은 판정을 다시 낸다.
#   impact.sh view --data <json>
#       compare JSON에 보관된 마지막 매칭으로 개선별 판정을 붙여 낸다(후보 목록은 뺀다). 보드가 쓴다.
#   impact.sh notify   (SessionStart stdin JSON)
#       설치 후 HM_IMPACT_HINT_DAYS(기본 30)일이 지난 하네스 프로젝트에서 한 번만 안내한다. HM_IMPACT_HINT=0이면 끈다.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$DIR/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh" || { [[ "${1:-}" == "notify" ]] && exit 0; exit 1; }

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

valid_date() { [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; }

git_root() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || true; }

prev_day() { jq -rn --arg d "$1" '$d + "T00:00:00Z" | fromdateiso8601 - 86400 | todate[0:10]'; }

rework_json() { # repo author since until(포함) → JSON 또는 null
  local out=""
  out="$("$DIR/rework.sh" --repo "$1" --author "$2" --since "$3" --until "$4" 2>/dev/null)" || out=""
  if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then printf '%s\n' "$out"; else printf 'null\n'; fi
}

need_value() { (($# >= 2)) || usage; }

# render가 보관하는 마지막 매칭. 보드(scripts/board/impact.py)도 같은 경로를 읽는다.
highlights_path() { printf '%s/reports/highlights/%s.json\n' "$HM_DATA_DIR" "$(hm_short_key "$1")"; }

keep_highlights() { # hl_json data_file — 매칭을 그 compare의 --today와 함께 보관한다
  local keep=""
  jq -e '(.improvements | type) == "array" and (.project | type) == "string"' "$2" >/dev/null 2>&1 || return 0
  keep="$(highlights_path "$(jq -r '.project' "$2")")"
  mkdir -p "${keep%/*}"
  if jq -c --slurpfile d "$2" '. + {project: $d[0].project, matched_through: ($d[0].today // ($d[0].generated_at // "")[0:10])}' <<<"$1" >"$keep.tmp"; then
    mv "$keep.tmp" "$keep"
  else
    rm -f "$keep.tmp"
  fi
}

# 하네스가 없는 프로젝트 루트인가: harness.json도, .ai-harness/를 가리키는 AGENTS.md도 없다.
no_harness_root() {
  [[ ! -f "$1/.ai-harness/harness.json" ]] || return 1
  if [[ -f "$1/AGENTS.md" ]] && grep -q '\.ai-harness/' "$1/AGENTS.md" 2>/dev/null; then return 1; fi
  return 0
}

# 대조군으로 볼 세션 cwd: [{cwd, root}]. jq는 파일시스템을 못 보므로 cwd마다 한 번씩 여기서 판정한다.
control_json() { # events project root since until
  local cwds="" cwd="" croot="" target="" rows=""
  target="$(cd "$3" 2>/dev/null && pwd -P)" || target="$3"
  cwds="$(jq -r --arg p "$2" --arg s "$4" --arg u "$5" '
    select(.kind == "session" and ((.internal // false) | not) and .project != $p)
    | ((.ended // .started // "")[0:10]) as $d | select($d >= $s and $d < $u)
    | .cwd // empty | strings | select(. != "")' "$1" | sort -u)"
  while IFS= read -r cwd; do
    [[ -n "$cwd" && -d "$cwd" ]] || continue
    croot="$(git_root "$cwd")"
    [[ -n "$croot" ]] || croot="$cwd"
    [[ "$(cd "$croot" && pwd -P)" != "$target" ]] || continue
    no_harness_root "$croot" || continue
    rows+="$cwd"$'\t'"$croot"$'\n'
  done <<<"$cwds"
  jq -cRn '[inputs | select(. != "") | split("\t") | {cwd: .[0], root: .[1]}]' <<<"$rows"
}

# 명령마다 임시 디렉토리 하나를 쓰고, 종료 때 한 trap으로 지운다(함수마다 trap을 걸면 앞의 것을 덮는다).
IMPACT_TMP=""
impact_tmp() {
  [[ -n "$IMPACT_TMP" ]] && return 0
  IMPACT_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ai-harness-impact.XXXXXX")"
  trap 'find "$IMPACT_TMP" -depth -delete 2>/dev/null || true' EXIT
}

command_compare() {
  local root="" project="" at="" window=30 today="" author="" control=0 installed="" inst_date="" inst_src=""
  while (($#)); do
    case "$1" in
      --root) root="${2:-}"; need_value "$@"; shift 2 ;;
      --project) project="${2:-}"; need_value "$@"; shift 2 ;;
      --at) at="${2:-}"; need_value "$@"; shift 2 ;;
      --window) window="${2:-}"; need_value "$@"; shift 2 ;;
      --today) today="${2:-}"; need_value "$@"; shift 2 ;;
      --author) author="${2:-}"; need_value "$@"; shift 2 ;;
      --control) control=1; shift ;;
      *) usage ;;
    esac
  done
  [[ "$window" =~ ^[1-9][0-9]*$ ]] || { echo "잘못된 --window: $window" >&2; exit 2; }
  for d in "$at" "$today"; do
    [[ -z "$d" ]] || valid_date "$d" || { echo "잘못된 날짜: $d (YYYY-MM-DD)" >&2; exit 2; }
  done
  [[ -n "$today" ]] || today="$(date -u +%Y-%m-%d)"
  if [[ -z "$root" ]]; then
    root="$(git_root "$PWD")"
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
  inst_date="${installed%%$'\t'*}"
  inst_src="${installed#*$'\t'}"

  # 구간: 후 = 최근 window일(설치일보다 앞서지 않게), 전 = 설치일 직전 같은 길이. 지금 체감과 설치 전을 맞댄다.
  local range=""
  range="$(jq -rn --arg at "$inst_date" --arg today "$today" --argjson w "$window" '
    def ep: . + "T00:00:00Z" | fromdateiso8601;
    def day: todate[0:10];
    ($at | ep) as $a
    | (($today | ep) + 86400) as $u
    | ([($u - $w * 86400), $a] | max) as $asince
    | ([((($u - $asince) / 86400) | floor), 0] | max) as $len
    | [($a - $len * 86400 | day), ($asince | day), ($u | day), ($len | tostring)] | join("\t")')"
  local before_since="" after_since="" after_until="" len=""
  IFS=$'\t' read -r before_since after_since after_until len <<<"$range"

  shopt -s nullglob
  local files=("$HM_DATA_DIR"/events/*.jsonl) rollup=""
  for rollup in "$HM_DATA_DIR"/rollups/*.jsonl; do
    [[ -f "$HM_DATA_DIR/events/$(basename "$rollup")" ]] || files+=("$rollup")
  done
  local digests=("$HM_DATA_DIR"/digests/*.json)
  local history="" qkey=""
  qkey="$(hm_project_key "$project")"
  history="$HM_DATA_DIR/harvest-queue/$qkey/review-history.jsonl"
  local applied="$HM_DATA_DIR/applied/applied.jsonl"
  impact_tmp
  local tmp="$IMPACT_TMP"

  # 세션별 이벤트 파일 이름(확장자 뺀 것)이 digest 파일 이름과 같다.
  if ((${#files[@]} > 0)); then
    # 기록 중인 파일의 잘린 마지막 줄 같은 깨진 줄은 건너뛴다.
    # 파일 목록은 xargs로 나눠 넘긴다 — 수천 개를 인자 하나로 넘기면 ARG_MAX를 넘는다(#1276).
    printf '%s\0' "${files[@]}" | xargs -0 jq -cRn 'inputs | (fromjson? // empty) | select(type == "object" and .kind != null)
      | . + {_f: (input_filename | split("/") | last | rtrimstr(".jsonl"))}' >"$tmp/events.jsonl"
  else
    : >"$tmp/events.jsonl"
  fi
  if ((${#digests[@]} > 0)); then
    # LLM이 쓴 JSON이라 파일 단위로 읽고, 깨진 파일은 건너뛴다(-R 줄 단위 → 파일별로 다시 붙여 파싱).
    # xargs가 나눈 묶음마다 객체가 하나씩 나오므로(파일은 묶음을 넘지 않는다) 마지막에 하나로 합친다.
    # shellcheck disable=SC2016  # xargs가 실행하는 jq 식이라 $k·$j는 jq 변수다
    printf '%s\0' "${digests[@]}" | xargs -0 jq -cRn '[inputs | {f: input_filename, l: .}] | group_by(.f)
      | map((.[0].f | split("/") | last | rtrimstr(".json")) as $k
        | (map(.l) | join("\n") | fromjson? // null) as $j
        | select($j | type == "object" and (((.v // 0) | numbers) >= 2))
        | [($j.findings // [])[]? | objects] as $fs
        | {($k): {c: [$fs[] | select(.category == "correction") | {summary, evidence}],
                  m: [$fs[] | select(.category == "missing_context") | {summary, evidence}],
                  f: [$fs[] | {category, summary}]}})
      | add // {}' | jq -cs 'add // {}' >"$tmp/digests.json"
  else
    printf '{}\n' >"$tmp/digests.json"
  fi
  { [[ -f "$history" ]] && jq -cR 'fromjson?' "$history"; true; } | jq -s . >"$tmp/history.json"
  { [[ -f "$applied" ]] && jq -cR 'fromjson?' "$applied"; true; } | jq -s . >"$tmp/applied.json"

  # rework.sh의 --until은 그 날을 포함하므로 미포함 끝의 전날을 넘긴다.
  local rework_before="null" rework_after="null"
  if [[ -n "$author" && -n "$(git_root "$root")" ]]; then
    rework_before="$(rework_json "$root" "$author" "$before_since" "$(prev_day "$inst_date")")"
    rework_after="$(rework_json "$root" "$author" "$after_since" "$(prev_day "$after_until")")"
  fi

  if ((control)); then
    control_json "$tmp/events.jsonl" "$project" "$root" "$after_since" "$after_until" >"$tmp/control.json"
  else
    printf 'null\n' >"$tmp/control.json"
  fi

  jq -n \
    --arg project "$project" --arg root "$root" --arg inst "$inst_date" --arg src "$inst_src" \
    --arg bs "$before_since" --arg asince "$after_since" --arg au "$after_until" --argjson len "$len" --arg today "$today" \
    --slurpfile digests "$tmp/digests.json" --slurpfile history "$tmp/history.json" --slurpfile applied "$tmp/applied.json" \
    --slurpfile control "$tmp/control.json" --argjson rb "$rework_before" --argjson ra "$rework_after" \
    -L "$DIR" -f "$DIR/impact.jq" "$tmp/events.jsonl"
}

command_render() {
  local data="" highlights="" ab="" out=""
  while (($#)); do
    case "$1" in
      --data) data="${2:-}"; need_value "$@"; shift 2 ;;
      --highlights) highlights="${2:-}"; need_value "$@"; shift 2 ;;
      --ab) ab="${2:-}"; need_value "$@"; shift 2 ;;
      --out) out="${2:-}"; need_value "$@"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$data" || -n "$ab" ]] || { echo "--data 또는 --ab가 필요함" >&2; exit 2; }
  [[ -z "$data" || -f "$data" ]] || { echo "데이터 파일 없음: $data" >&2; exit 2; }
  [[ -z "$highlights" || -f "$highlights" ]] || { echo "하이라이트 파일 없음: $highlights" >&2; exit 2; }
  [[ -z "$ab" || -f "$ab" ]] || { echo "A/B 결과 파일 없음: $ab" >&2; exit 2; }
  if [[ -z "$out" ]]; then
    local name="ab"
    [[ -n "$data" ]] && name="$(jq -r '.project // "project"' "$data")"
    out="$HM_DATA_DIR/reports/impact-$(hm_short_key "$name")-$(date -u +%Y-%m-%d).html"
  fi
  mkdir -p "$(dirname "$out")"
  local hl_json="null"
  # 객체가 아닌 하이라이트(배열·문자열)는 없는 것으로 본다. 깨진 JSON은 jq가 오류로 알린다.
  if [[ -n "$highlights" ]]; then
    hl_json="$(jq -c 'if type == "object" then . else null end' "$highlights")" || { echo "하이라이트 JSON을 읽지 못함: $highlights" >&2; exit 2; }
    [[ "$hl_json" != "null" ]] || echo "하이라이트가 JSON 객체가 아니라 무시함: $highlights" >&2
  fi
  local ab_file="/dev/null"
  [[ -n "$ab" ]] && ab_file="$ab"
  # 개선별 재발 판정은 에이전트가 고른 finding id로 여기서 계산한다(scripts/impact-evidence.jq).
  local data_file="/dev/null"
  if [[ -n "$data" ]]; then
    impact_tmp
    data_file="$IMPACT_TMP/render.json"
    jq -L "$DIR" --argjson h "$hl_json" 'include "impact-evidence"; evidence($h)' "$data" >"$data_file"
    # 매칭은 그 compare의 --today까지 본 것이다. 날짜를 붙여 두면 더 새 compare에 다시 써도 그날까지로만 판정한다.
    # 보드가 보관된 매칭으로 다시 그릴 때(matched_through가 이미 있음)는 덮어쓰지 않는다.
    if [[ "$hl_json" != "null" ]] && ! jq -e 'has("matched_through")' <<<"$hl_json" >/dev/null; then
      keep_highlights "$hl_json" "$data"
    fi
  fi
  # 데이터 속 '<'를 <로 바꿔 </script>·<!-- 가 페이지 구조를 깨지 못하게 한다.
  jq -rn -L "$DIR" --rawfile t "$ROOT_DIR/skills/harness-impact/report-template.html" \
    --slurpfile d "$data_file" --argjson h "$hl_json" --slurpfile ab "$ab_file" '
    include "impact-evidence";
    def safe: tojson | gsub("<"; "\\u003c");
    $t | split("/*__IMPACT_DATA__*/null") | join(($d[0] // null) | safe)
       | split("/*__IMPACT_HIGHLIGHTS__*/null") | join($h | safe)
       | split("/*__IMPACT_AB__*/null") | join(($ab[0] // null) | safe)
       | split("/*__IMPACT_CONTROL__*/null") | join(($d[0] // {}) | control_view | safe)' >"$out"
  printf '%s\n' "$out"
}

command_view() {
  local data="" keep="" hl_json="null"
  while (($#)); do
    case "$1" in
      --data) data="${2:-}"; need_value "$@"; shift 2 ;;
      *) usage ;;
    esac
  done
  [[ -n "$data" && -f "$data" ]] || { echo "데이터 파일 없음: ${data:-(없음)}" >&2; exit 2; }
  keep="$(highlights_path "$(jq -r '.project // ""' "$data")")"
  if [[ -f "$keep" ]]; then
    hl_json="$(jq -c 'if type == "object" then . else null end' "$keep" 2>/dev/null)" || hl_json="null"
  fi
  jq -L "$DIR" --argjson h "$hl_json" --arg keep "$keep" '
    include "impact-evidence";
    evidence($h) + {highlights: (if $h == null then null else {file: $keep, matched_through: ($h.matched_through // null)} end)}' "$data"
}

command_notify() {
  local input="" cwd="" root="" inst="" today="" days="" key="" marker=""
  input="$(cat)"
  [[ "${HM_IMPACT_HINT:-1}" == "0" ]] && return 0
  cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"
  [[ -n "$cwd" && -d "$cwd" ]] || return 0
  root="$(git_root "$cwd")"
  [[ -n "$root" ]] || root="$cwd"
  [[ -f "$root/.ai-harness/harness.json" ]] || return 0
  inst="$(jq -r '.initialized // empty' "$root/.ai-harness/harness.json" 2>/dev/null || true)"
  valid_date "$inst" || return 0
  today="${HM_IMPACT_TODAY:-$(date -u +%Y-%m-%d)}"
  days="$(jq -rn --arg a "$inst" --arg b "$today" '(($b + "T00:00:00Z" | fromdateiso8601) - ($a + "T00:00:00Z" | fromdateiso8601)) / 86400 | floor' 2>/dev/null)" || return 0
  [[ "$days" =~ ^-?[0-9]+$ ]] || return 0
  (( days >= ${HM_IMPACT_HINT_DAYS:-30} )) || return 0
  key="$(jq -r '.project_id // empty' "$root/.ai-harness/harness.json" 2>/dev/null || true)"
  [[ -n "$key" ]] || key="$(project_id_for_cwd "$root")"
  key="$(hm_short_key "$key")"
  marker="$HM_DATA_DIR/impact-hint-shown/$key"
  [[ -e "$marker" ]] && return 0
  mkdir -p "${marker%/*}" 2>/dev/null && : >"$marker" 2>/dev/null || return 0
  jq -cn --arg d "$days" '{systemMessage:("하네스 도입 \($d)일째예요. \"하네스 효과 보여줘\"라고 하면 도입 전후 비교 리포트를 볼 수 있어요. (이 안내는 한 번만 표시됩니다)")}'
}

cmd="${1:-}"
shift || true
case "$cmd" in
  compare) command_compare "$@" ;;
  render) command_render "$@" ;;
  view) command_view "$@" ;;
  # SessionStart hook: 어떤 실패도 세션을 막거나 오류로 보이지 않게 한다.
  notify) command_notify "$@" 2>/dev/null || true; exit 0 ;;
  *) usage ;;
esac
