#!/usr/bin/env bash
# `monitor` 설정(개인 로컬 ~/.ai-harness/autofix/monitors/<project_id>.json, 없으면 기준 브랜치 manifest)을 읽어
# 모니터링 도구에서 에러를 가져온다. 어느 출처든 아래 provider별 검증을 똑같이 받는다.
# 도구마다 다른 응답을 한 형식으로 맞춘다 — 자동 버그 수정(autofix-auto.sh)의 감지·검증 단계가 쓴다.
#   list:   기준 시간 안에 min_events 이상 발생한 에러 묶음(JSON lines, 많은 순)
#   detail: 에러 하나의 스택·샘플(비밀값 가림)
#   count:  기준 시각 이후 같은 에러가 다시 나왔는지 — 수정 검증용
#   describe: 보드 준비 상태 — 설정 출처(로컬·manifest·없음)·요약·자격증명 유무. 요청을 보내지 않고 값을 내지 않는다
#   save:   보드 설정 폼이 만든 monitor를 개인 로컬 파일에 쓴다(검증·원자적 쓰기의 단일 작성자)
#   discover: setup 보조 — 저장소 설정 없이 최근 에러를 Datadog service·env / Sentry project·environment별 건수로 보여 준다
# 종료 코드: 2 인자 오류, 3 요청 실패, 4 설정·자격증명 오류, 5 monitor 설정 없음(/autofix가 setup으로 넘어가는 신호).
# 자격증명은 저장소 설정에 두지 않는다: 환경변수 → ~/.ai-harness/config → ~/.claude/settings.json env 순으로 찾는다.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

usage() {
  cat >&2 <<'EOF'
usage:
  monitor-fetch.sh check  --root <repo>                                  # 설정·자격증명·접근 확인
  monitor-fetch.sh describe --root <repo>                                # 설정 출처·요약·자격증명 유무(요청 없음, 값 미출력, JSON)
  monitor-fetch.sh save   --root <repo> --monitor <json>                  # datadog·sentry monitor를 개인 로컬 파일에 쓴다(보드 설정 폼)
  monitor-fetch.sh list   --root <repo> [--hours N]                       # 후보 에러(JSON lines)
  monitor-fetch.sh detail --root <repo> --meta <json>                     # 스택·샘플(JSON)
  monitor-fetch.sh count  --root <repo> --meta <json> --since <iso>       # {seen,count,last_seen}
  monitor-fetch.sh discover --provider datadog [--site S] [--hours N]     # service·env별 최근 에러 수(JSON lines)
  monitor-fetch.sh discover --provider sentry [--org O] [--base-url U] [--hours N]
                                                                         # --org 없으면 org 목록, 있으면 project·environment별 수
env:
  HM_MONITOR_HTTP   테스트용 HTTP 실행기: "<cmd> <METHOD> <URL> [<body>]" → 응답 본문
  HM_SENTRY_URL     자체 호스팅 Sentry 주소(저장소 설정의 base_url은 *.sentry.io만 받는다)
EOF
  exit 2
}

ROOT_DIR=""; HOURS=""; META="{}"; MONITOR_JSON=""; SINCE=""; D_PROVIDER=""; D_ORG=""; D_SITE=""; D_BASE_URL=""
action="${1:-}"; shift || true
while (( $# > 0 )); do
  case "$1" in
    --root) ROOT_DIR="${2:-}"; shift 2 ;;
    --hours) HOURS="${2:-}"; shift 2 ;;
    --meta) META="${2:-}"; shift 2 ;;
    --monitor) MONITOR_JSON="${2:-}"; shift 2 ;;
    --since) SINCE="${2:-}"; shift 2 ;;
    --provider) D_PROVIDER="${2:-}"; shift 2 ;;
    --org) D_ORG="${2:-}"; shift 2 ;;
    --site) D_SITE="${2:-}"; shift 2 ;;
    --base-url) D_BASE_URL="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
jq -e 'type == "object"' <<<"$META" >/dev/null 2>&1 || { echo "--meta는 JSON 객체여야 합니다" >&2; exit 2; }

die() { printf '%s\n' "$1" >&2; exit "${2:-3}"; }

monitor="{}"
cfg() { jq -r --arg k "$1" '.[$k] // empty | tostring' <<<"$monitor"; }

# 사용자 체크아웃이 아니라 하네스가 실제로 들어 있는 기준 브랜치의 설정을 본다(자동 sync와 같은 기준).
MANIFEST=""; PROJECT_ID=""
read_manifest() {
  MANIFEST="$(git -C "$ROOT_DIR" show "$(hm_resolve_base "$ROOT_DIR" --no-fetch):.ai-harness/harness.json" 2>/dev/null \
    || cat "$ROOT_DIR/.ai-harness/harness.json" 2>/dev/null)"
  # 로컬 설정 파일의 키는 sync-auto.sh repos(autofix 대상 목록)와 같은 project_id다.
  PROJECT_ID="$(jq -r '.project_id // empty' <<<"$MANIFEST" 2>/dev/null)"
  [[ -n "$PROJECT_ID" ]] || PROJECT_ID="$(project_id_for_cwd "$ROOT_DIR")"
}

load_monitor() {
  local project_id="" manifest=""
  read_manifest
  project_id="$PROJECT_ID"; manifest="$MANIFEST"
  monitor="$(hm_resolve_monitor "$project_id" "$manifest")" || exit 4
  [[ -n "$monitor" ]] || die "monitor 설정 없음: $(hm_monitor_file "$project_id" || true) 또는 $ROOT_DIR/.ai-harness/harness.json의 monitor — /autofix setup으로 만드세요" 5
}

# 자격증명: 환경변수 → ~/.ai-harness/config의 HM_ 키 → ~/.claude/settings.json의 env. launchd·백그라운드 실행에는
# 셸 환경변수가 없어서, Claude Code 사용자가 이미 settings.json env에 둔 키를 그대로 쓴다.
secret() { # $@=후보 변수 이름 → 첫 값
  local name="" value=""
  for name in "$@"; do
    value="${!name:-}"
    [[ -n "$value" ]] && { printf '%s' "$value"; return; }
  done
  for name in "$@"; do
    value="$(jq -r --arg k "$name" '.env[$k] // empty' "${HARNESS_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}" 2>/dev/null)"
    [[ -n "$value" ]] && { printf '%s' "$value"; return; }
  done
}

# 자격증명은 프로세스 인자(ps에 보임) 대신 stdin 설정으로 넘긴다. $1=METHOD $2=URL [$3=body], 헤더는 HTTP_HEADERS.
HTTP_HEADERS=()
http() {
  if [[ -n "${HM_MONITOR_HTTP:-}" ]]; then
    local -a cmd=()
    read -r -a cmd <<<"$HM_MONITOR_HTTP"
    "${cmd[@]}" "$@"
    return
  fi
  local header="" response="" status=""
  local -a body=()
  [[ -n "${3:-}" ]] && body=(-H 'Content-Type: application/json' --data "$3")
  response="$(for header in "${HTTP_HEADERS[@]}"; do printf 'header = "%s"\n' "$header"; done \
    | curl -sS --max-time 30 -K - -X "$1" "${body[@]+"${body[@]}"}" -w '\n%{http_code}' "$2")" \
    || die "요청 실패: $2"
  status="${response##*$'\n'}"
  [[ "$status" == 2* ]] || die "HTTP $status: $2 — $(printf '%s' "${response%$'\n'*}" | head -c 200)"
  printf '%s\n' "${response%$'\n'*}"
}

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# ── Sentry: 이미 이슈로 묶여 있으므로 이슈 ID가 시그니처다 ──────────────────────────
sentry_setup() {
  org="$(cfg org)"; project="$(cfg project)"; environment="$(cfg environment)"
  [[ "$org" =~ ^[A-Za-z0-9._-]+$ && "$project" =~ ^[A-Za-z0-9._-]+$ ]] || die "monitor.org·monitor.project가 필요합니다" 4
  sentry_auth "$(cfg base_url)"
}

sentry_auth() { # $1=설정의 base_url(선택)
  local token="" base=""
  # 저장소 설정이 자격증명을 보낼 곳을 정하지 못하게 한다 — 자체 호스팅 주소는 개인 config에서만 받는다.
  base="${HM_SENTRY_URL:-${1:-}}"
  [[ -n "$base" ]] || base="https://sentry.io"
  base="${base%/}"
  if [[ -z "${HM_SENTRY_URL:-}" && ! "$base" =~ ^https://([a-z0-9-]+\.)?sentry\.io$ ]]; then
    die "monitor.base_url은 *.sentry.io만 받습니다. 자체 호스팅은 ~/.ai-harness/config의 HM_SENTRY_URL로 지정하세요" 4
  fi
  SENTRY_BASE="$base"
  token="$(secret HM_SENTRY_TOKEN SENTRY_AUTH_TOKEN)"
  [[ -n "$token" || -n "${HM_MONITOR_HTTP:-}" ]] || die "Sentry 토큰 없음: SENTRY_AUTH_TOKEN(또는 HM_SENTRY_TOKEN)" 4
  HTTP_HEADERS=("Authorization: Bearer $token")
}

sentry_list() {
  # 24시간 창은 시간 단위 통계, 그보다 길면 14일 일 단위 통계에서 창만큼 더한다.
  local period="24h" buckets="$HOURS"
  (( HOURS > 24 )) && { period="14d"; buckets=$(( (HOURS + 23) / 24 )); }
  local url="$SENTRY_BASE/api/0/projects/$org/$project/issues/?query=is:unresolved&statsPeriod=$period&sort=freq&limit=50"
  [[ -n "$environment" ]] && url+="&environment=$(jq -rn --arg v "$environment" '$v|@uri')"
  http GET "$url" | jq -c --argjson min "$MIN_EVENTS" --argjson n "$buckets" --arg period "$period" '
    .[]? | {
      signature: ("sentry:" + (.id|tostring)), provider: "sentry",
      title: (.title // ""), culprit: (.culprit // ""),
      count: ([(.stats[$period] // [])[-$n:][]?[1]] | add // 0),
      first_seen: (.firstSeen // null), last_seen: (.lastSeen // null),
      link: (.permalink // null), meta: {id: (.id|tostring)}
    } | select(.count >= $min)'
}

sentry_detail() {
  local id=""
  id="$(jq -r '.id // empty' <<<"$META")"
  [[ "$id" =~ ^[0-9]+$ ]] || die "meta.id가 필요합니다" 2
  http GET "$SENTRY_BASE/api/0/organizations/$org/issues/$id/events/latest/" | jq -c '
    {
      message: (.message // .title // ""),
      exception: [(.entries // [])[] | select(.type == "exception") | .data.values[]? | {
        type, value,
        frames: [(.stacktrace.frames // [])[-15:] | reverse[] | {
          file: (.filename // .module // ""), function: (.function // ""), line: .lineNo, in_app: (.inApp // false)
        }]
      }],
      tags: [(.tags // [])[] | select(.key | test("^(environment|release|transaction|url|server_name)$")) | {(.key): .value}] | add,
      release: (.release.version? // null), date: (.dateCreated // null)
    }'
}

sentry_count() {
  local id=""
  id="$(jq -r '.id // empty' <<<"$META")"
  [[ "$id" =~ ^[0-9]+$ ]] || die "meta.id가 필요합니다" 2
  local url=""
  url="$SENTRY_BASE/api/0/organizations/$org/issues/$id/events/?start=$(jq -rn --arg v "$SINCE" '$v|@uri')&end=$(jq -rn --arg v "$(now_iso)" '$v|@uri')&per_page=100"
  # 다른 환경(스테이징 등)의 같은 이슈를 재발로 세지 않는다.
  [[ -n "$environment" ]] && url+="&environment=$(jq -rn --arg v "$environment" '$v|@uri')"
  http GET "$url" \
    | jq -c --arg since "$SINCE" '
      [.[]? | select((.dateCreated // "") >= $since)] as $e
      | {seen: ($e | length > 0), count: ($e | length), last_seen: ([$e[].dateCreated] | max)}'
}

# ── Datadog: 로그를 직접 묶는다. 같은 버그가 수정 커밋 뒤 줄 번호만 바뀌어도 같은 묶음이 되게 줄 번호를 지운다 ──
# 프레임워크 디스패치 래퍼(jq 정규식 접두어). 스택 맨 앞에 연달아 나오면 건너뛰고 그 다음 프레임으로 묶는다 — 래퍼로 묶으면
# 원인이 다른 에러가 한 시그니처로 합쳐진다. Java "at" 프레임에만 적용한다.
DD_WRAPPER_FRAMES='[
  "org\\.springframework\\.kafka\\.listener\\.",
  "org\\.springframework\\.web\\.servlet\\.DispatcherServlet",
  "org\\.springframework\\.web\\.method\\.support\\.InvocableHandlerMethod",
  "org\\.springframework\\.web\\.servlet\\.mvc\\.method\\.annotation\\.ServletInvocableHandlerMethod",
  "jdk\\.internal\\.reflect\\.",
  "java\\.lang\\.reflect\\."
]'
# 키 규칙: key(rule 2)는 마지막 "Caused by:"의 예외 클래스와 그 구간의 첫 비래퍼 프레임으로 묶고, 원인 체인이 없으면
# service|kind|frame-or-headline(래퍼 건너뜀)이다. legacy_key(rule 1)는 이전 규칙 그대로다 — 이미 추적 중인 시그니처의
# 해시를 이 키로 다시 찾는다. root는 근본 예외 "단순 클래스명: 메시지 첫 줄"(제목에만 쓴다).
# shellcheck disable=SC2016  # jq 변수($l·$h)를 문자 그대로 쓴다
DD_GROUP='
  def wrappers: '"$DD_WRAPPER_FRAMES"';
  def isframe: test("^\\s*(at |File \")");
  def wrapper: test("^\\s*at (" + (wrappers | join("|")) + ")");
  def clean: gsub("^\\s+"; "") | gsub(":[0-9]+(:[0-9]+)?\\)"; ")") | gsub(", line [0-9]+"; "");
  def frames: split("\n") | map(select(isframe));
  def pick: if length == 0 then "" else ((map(select(wrapper | not)) | first) // .[0]) end;
  def frame: (.stack // "") | frames | (first // "") | clean;
  def frame2: (.stack // "") | frames | pick | clean;
  def norm: gsub("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"; "<uuid>")
    | gsub("0x[0-9a-fA-F]+"; "<hex>") | gsub("\\b[0-9a-fA-F]{16,}\\b"; "<id>") | gsub("[0-9]+"; "<n>") | .[0:200];
  # 로그 패턴을 message에 통째로 싣는 앱(#460): 첫 줄에서 시각·레벨·"key:value ... - " 꼴 추적 값 앞머리를 걷어 낸다.
  # 걷어 내고 남는 게 없으면 원래 줄을 쓴다.
  def headline: ((. // "") | split("\n") | first // "") as $l
    | ($l | sub("^\\s*\\[?[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9:.,]+(Z|[+-][0-9]{2}:?[0-9]{2})?\\]?\\s*"; "")
        | sub("^\\[?(TRACE|DEBUG|INFO|WARN|WARNING|ERROR|FATAL|CRITICAL|SEVERE)\\]?\\s+"; "")
        | sub("^([A-Za-z_][A-Za-z0-9_.]*:\\S*\\s+)+-\\s+"; "")) as $h
    | if ($h | test("\\S")) then $h else $l end;
  # 마지막 "Caused by:" 구간 → {class, message, frame}. 없으면 null. error.stack이 비면 message 안의 스택을 본다.
  def cause: (if (.stack // "") != "" then .stack else (.message // "") end) | split("\n") as $ls
    | ([range($ls | length)] | map(select($ls[.] | test("^\\s*Caused by:"))) | last) as $i
    | if $i == null then null else
        ($ls[$i] | sub("^\\s*Caused by:\\s*"; "") | capture("^(?<class>[^:\\s]+)(:\\s*(?<message>.*))?$") // {class: ., message: null}) as $c
        | {class: $c.class, message: ($c.message // ""),
           frame: ($ls[($i + 1):] | map(select(isframe)) | pick | clean | norm)}
      end;
  [.data[]?.attributes | {
      service: (.service // ""), ts: (.timestamp // ""),
      kind: (.attributes.error.kind // ""), message: (.attributes.error.message // .message // ""),
      stack: (.attributes.error.stack // "")
    }
    | cause as $c
    | (if (.|frame2) != "" then (.|frame2) else (.message|headline|norm) end) as $f2
    | . + {legacy_key: ([.service, .kind, (if (.|frame) != "" then (.|frame) else (.message|headline|norm) end)] | join("|")),
           key: (if $c == null then [.service, .kind, $f2] else [.service, .kind, "cause:" + $c.class, $c.frame] end | join("|")),
           root: (if $c == null then null
                  else ($c.class | split(".") | last) + (if $c.message == "" then "" else ": " + $c.message end) end)}]'

datadog_setup() {
  query="$(cfg query)"
  [[ -n "$query" ]] || die "monitor.query가 필요합니다 (예: service:api env:prod status:error)" 4
  datadog_auth "$(cfg site)"
}

datadog_auth() { # $1=site(선택)
  local site="${1:-}" api="" app=""
  [[ -n "$site" ]] || site="datadoghq.com"
  # 자격증명을 보낼 곳은 공개 Datadog 사이트로만 한정한다.
  case "$site" in
    datadoghq.com|us3.datadoghq.com|us5.datadoghq.com|datadoghq.eu|ap1.datadoghq.com|ap2.datadoghq.com|ddog-gov.com) ;;
    *) die "지원하지 않는 monitor.site: $site" 4 ;;
  esac
  DD_BASE="https://api.$site"
  api="$(secret HM_DATADOG_API_KEY DATADOG_API_KEY DD_API_KEY)"
  app="$(secret HM_DATADOG_APP_KEY DATADOG_APP_KEY DD_APP_KEY)"
  [[ ( -n "$api" && -n "$app" ) || -n "${HM_MONITOR_HTTP:-}" ]] || die "Datadog 키 없음: DATADOG_API_KEY·DATADOG_APP_KEY" 4
  HTTP_HEADERS=("DD-API-KEY: $api" "DD-APPLICATION-KEY: $app")
}

datadog_search() { # $1=query $2=from
  http POST "$DD_BASE/api/v2/logs/events/search" \
    "$(jq -cn --arg q "$1" --arg from "$2" '{filter:{query:$q,from:$from,to:"now"},sort:"-timestamp",page:{limit:1000}}')"
}

hash16() { { shasum 2>/dev/null || sha1sum; } | cut -c1-16; }

# 묶음 키(정규화한 메시지·프레임)는 저장하지 않는다 — 사용자 데이터가 섞일 수 있어 해시만 상태·에이전트 입력에 남긴다.
datadog_list() {
  datadog_search "$query" "now-${HOURS}h" | jq -c --argjson min "$MIN_EVENTS" "$DD_GROUP"'
    | group_by(.key)[] | select(length >= $min)
    | {provider: "datadog", key: .[0].key, legacy_key: .[0].legacy_key,
       title: (((.[0].kind | if . == "" then "" else . + ": " end) + (.[0].message | headline)) as $head
         | (if .[0].root == null then "" else " → " + (.[0].root | split("\n") | first | .[0:150]) end) as $tail
         | ($head | .[0:(200 - ($tail | length))]) + $tail),
       culprit: .[0].service, count: length, first_seen: (map(.ts) | min), last_seen: (map(.ts) | max), link: null,
       meta: {kind: .[0].kind, service: .[0].service, rule: 2}}' \
    | while IFS= read -r row; do
        local h="" lh=""
        h="$(jq -r '.key' <<<"$row" | hash16)"
        lh="$(jq -r '.legacy_key' <<<"$row" | hash16)"
        jq -c --arg h "$h" --arg lh "$lh" '{signature: ("datadog:" + $h)}
          + (del(.key, .legacy_key) | .meta.hash = $h | if $lh == $h then . else .meta.legacy_hash = $lh end)' <<<"$row"
      done
}

# meta.rule에 맞는 키 필드: rule 2는 key, 없거나 1(규칙을 바꾸기 전에 상태에 들어간 시그니처)은 legacy_key.
# 옛 시그니처는 옛 묶음 전체로 재발을 본다 — 새 규칙으로 갈라진 묶음 중 하나라도 다시 나오면 재발이다.
datadog_key_field() {
  case "$(jq -r '.rule // 1' <<<"$META")" in
    1) printf 'legacy_key' ;;
    2) printf 'key' ;;
    *) die "지원하지 않는 meta.rule" 2 ;;
  esac
}

# 검색 결과에서 meta.hash에 맞는 묶음 키를 찾는다(없으면 빈 출력). $1=키 필드(datadog_key_field)
datadog_key_for_hash() { # stdin=검색 응답
  local field="$1" want="" key=""
  want="$(jq -r '.hash // empty' <<<"$META")"
  [[ "$want" =~ ^[0-9a-f]{16}$ ]] || die "meta.hash가 필요합니다" 2
  while IFS= read -r key; do
    [[ "$(printf '%s\n' "$key" | hash16)" == "$want" ]] && { printf '%s' "$key"; return; }
  done < <(jq -r --arg f "$field" "$DD_GROUP"' | map(.[$f]) | unique[]')
}

datadog_scoped_query() { # meta의 kind·service로 검색을 좁힌다(1000건 한도 안에 같은 에러가 들게)
  local q="$query" kind="" service=""
  kind="$(jq -r '.kind // empty' <<<"$META")"; service="$(jq -r '.service // empty' <<<"$META")"
  [[ -n "$kind" ]] && q+=" @error.kind:$(jq -rn --arg v "$kind" '$v|@json')"
  [[ -n "$service" ]] && q+=" service:$(jq -rn --arg v "$service" '$v|@json')"
  printf '%s' "$q"
}

datadog_detail() {
  local resp="" key="" field=""
  field="$(datadog_key_field)"
  resp="$(datadog_search "$(datadog_scoped_query)" "now-${HOURS}h")" || return
  key="$(datadog_key_for_hash "$field" <<<"$resp")"
  jq -c --arg key "$key" --arg f "$field" "$DD_GROUP"'
    | map(select(.[$f] == $key)) | first // {} | {message, kind, service, stack: (.stack // "" | .[0:6000]), date: .ts}' <<<"$resp"
}

datadog_count() {
  local resp="" key="" field=""
  field="$(datadog_key_field)"
  resp="$(datadog_search "$(datadog_scoped_query)" "$SINCE")" || return
  key="$(datadog_key_for_hash "$field" <<<"$resp")"
  jq -c --arg key "$key" --arg f "$field" --arg since "$SINCE" "$DD_GROUP"'
    | map(select($key != "" and .[$f] == $key and .ts >= $since)) | {seen: (length > 0), count: length, last_seen: (map(.ts) | max)}' <<<"$resp"
}

# ── command: 저장소 안의 어댑터 스크립트가 같은 형식을 낸다 ──────────────────────────
command_setup() {
  local rel=""
  rel="$(cfg command)"
  # 저장소 밖 실행 파일을 가리키지 못하게 상대 경로만 받는다.
  [[ -n "$rel" && "$rel" != /* && "$rel" != *..* ]] || die "monitor.command는 저장소 안 상대 경로여야 합니다" 4
  ADAPTER="$ROOT_DIR/$rel"
  [[ -x "$ADAPTER" ]] || die "실행할 수 없는 monitor.command: $ADAPTER" 4
}
adapter() { (cd "$ROOT_DIR" && hm_run_with_timeout 120 "$ADAPTER" "$@"); }

# ── discover: setup이 사용자에게 고를 값을 실제 데이터로 보여 준다. 이름·건수만 내고 로그 본문은 내지 않는다 ──
# 값에 공백·특수문자가 있으면 query에 따옴표로 넣는다.
# shellcheck disable=SC2016  # jq 함수 정의의 $k·$v를 문자 그대로 쓴다
DD_TERM='def term($k; $v): $k + ":" + (if ($v | test("^[A-Za-z0-9._/-]+$")) then $v else ($v | @json) end);'

datadog_discover() {
  http POST "$DD_BASE/api/v2/logs/analytics/aggregate" \
    "$(jq -cn --arg from "now-${HOURS}h" '{filter:{query:"status:error",from:$from,to:"now"},
      compute:[{aggregation:"count",type:"total"}],
      group_by:[{facet:"service",limit:200,sort:{aggregation:"count",order:"desc",type:"measure"}},{facet:"env",limit:20,sort:{aggregation:"count",order:"desc",type:"measure"}}]}')" \
    | jq -c "$DD_TERM"' [.data.buckets[]? | {service: (.by.service // "" | tostring), env: (.by.env // "" | tostring),
        count: ((.computes.c0 // 0) | tonumber? // 0)}
        | select(.service != "")] | sort_by(-.count)[]
      | {provider: "datadog", service, env, count,
         query: ([term("service"; .service)] + (if .env == "" then [] else [term("env"; .env)] end) + ["status:error"] | join(" "))}'
}

sentry_discover() {
  if [[ -z "$D_ORG" ]]; then
    http GET "$SENTRY_BASE/api/0/organizations/" | jq -c '.[]? | {provider: "sentry", org: .slug, name: (.name // "")}'
    return
  fi
  [[ "$D_ORG" =~ ^[A-Za-z0-9._-]+$ ]] || die "--org가 올바르지 않습니다: $D_ORG" 2
  http GET "$SENTRY_BASE/api/0/organizations/$D_ORG/events/?dataset=errors&field=project&field=environment&field=count()&field=count_unique(issue)&sort=-count()&per_page=100&statsPeriod=${HOURS}h" \
    | jq -c --arg org "$D_ORG" '.data[]? | {provider: "sentry", org: $org, project: (.project // ""), environment: (.environment // ""),
        events: (.["count()"] // 0), issues: (.["count_unique(issue)"] // 0)}'
}

command_discover() {
  [[ -n "$HOURS" ]] || HOURS=24
  [[ "$HOURS" =~ ^[1-9][0-9]*$ ]] || usage
  case "$D_PROVIDER" in
    datadog) datadog_auth "$D_SITE"; datadog_discover ;;
    sentry) sentry_auth "$D_BASE_URL"; sentry_discover ;;
    *) usage ;;
  esac
}

# 시그니처·meta는 검증 때 그대로 비교하는 키라 가리지 않는다(Datadog 키는 숫자를 이미 지운 정규화 문자열이다).
redact_json() {
  jq -c -L "$DIR" 'include "redact";
    with_entries(if .key == "signature" or .key == "meta" then . else .value |= walk(if type == "string" then redact else . end) end)'
}

if [[ "$action" == discover ]]; then
  command_discover
  exit $?
fi

# describe: 보드 '자동 수정' 화면의 준비 상태. 네트워크 없이 설정 출처·provider·요약·자격증명 유무만 낸다 — 값은 내지 않는다.
# code는 check와 같은 뜻(0 준비됨, 4 설정·자격증명 문제, 5 설정 없음)이고, 답이 출력에 있으므로 종료 코드는 0이다.
command_describe() {
  local file="" source="none" code=0 problem="" provider="" summary="" creds="not_needed"
  read_manifest
  file="$(hm_monitor_file "$PROJECT_ID")"
  if [[ -n "$file" && -e "$file" ]]; then
    source="local"
  elif jq -e '.monitor | type == "object"' <<<"$MANIFEST" >/dev/null 2>&1; then
    source="manifest"
  fi
  if [[ "$source" == none ]]; then
    code=5
  elif ! monitor="$(hm_resolve_monitor "$PROJECT_ID" "$MANIFEST" 2>/dev/null)"; then
    code=4; problem="로컬 monitor 설정이 올바르지 않습니다(JSON 객체 하나, provider 필요): $file"
  else
    provider="$(cfg provider)"
    case "$provider" in
      sentry)
        summary="$(cfg org)/$(cfg project)"; [[ -z "$(cfg environment)" ]] || summary="$summary ($(cfg environment))"
        creds="missing"; [[ -z "$(secret HM_SENTRY_TOKEN SENTRY_AUTH_TOKEN)" ]] || creds="present" ;;
      datadog)
        summary="$(cfg query)"; [[ -z "$(cfg site)" ]] || summary="$summary · $(cfg site)"
        creds="missing"
        [[ -z "$(secret HM_DATADOG_API_KEY DATADOG_API_KEY DD_API_KEY)" || -z "$(secret HM_DATADOG_APP_KEY DATADOG_APP_KEY DD_APP_KEY)" ]] || creds="present" ;;
      command) summary="$(cfg command)" ;;
    esac
    # provider별 검증(전송처·어댑터 경로·자격증명)은 실제 실행과 같은 함수로 본다. 요청은 보내지 않는다.
    case "$provider" in
      sentry|datadog|command) problem="$( ( HM_MONITOR_HTTP=""; "${provider}_setup" ) 2>&1 >/dev/null)" || code=4 ;;
      "") code=4; problem="monitor.provider가 필요합니다 (sentry | datadog | command)" ;;
      *) code=4; problem="지원하지 않는 monitor.provider: $provider" ;;
    esac
    (( code == 4 )) || problem=""
  fi
  jq -cn --arg p "$PROJECT_ID" --arg s "$source" --arg f "$file" --arg pv "$provider" --arg sum "$summary" --arg c "$creds" \
    --argjson code "$code" --arg pr "$problem" \
    '{project:$p, source:$s, file:(if $s == "local" then $f else null end), provider:$pv, summary:$sum, credentials:$c,
      code:$code, problem:(if $pr == "" then null else $pr end)}'
}

# save: 보드 설정 폼이 만든 monitor 객체를 개인 로컬 파일에 쓴다 — 이 파일의 단일 작성자. 저장소 manifest는 건드리지 않는다.
# 모양 검증은 여기서, provider별 전송처 규칙은 읽을 때와 같은 *_setup으로 본다(자격증명이 없어도 저장은 된다).
# command 어댑터는 저장소 안 실행 파일을 정하는 일이라 폼 대상이 아니다(/autofix setup).
command_save() {
  local file="" dir="" tmp="" bad="" problem=""
  # 입력은 JSON 객체 하나만. macOS jq 1.6은 깨진 입력에도 0으로 끝날 수 있어 결과가 비었는지로 본다.
  monitor="$(jq -cs 'if length == 1 and (.[0] | type == "object") then .[0] else empty end' <<<"$MONITOR_JSON" 2>/dev/null)"
  [[ -n "$monitor" ]] || die "monitor는 JSON 객체 하나여야 합니다" 2
  bad="$(jq -r '
    def int_ok: type == "number" and . == floor and . >= 0 and . <= 100000;
    def str_ok($re): type == "string" and test($re);
    if (.provider | IN("datadog", "sentry") | not) then "보드에서는 datadog·sentry만 저장합니다 (command는 /autofix setup)"
    else
      (if .provider == "datadog" then ["query", "site"] else ["org", "project", "environment", "base_url"] end
        + ["provider", "min_events", "window_hours", "deploy_branch", "grace_hours", "quiet_hours"]) as $allowed
      | ([keys[] | select(IN($allowed[]) | not)] | first) as $extra
      | if $extra then "알 수 없는 monitor 필드: \($extra)"
        elif .provider == "datadog" and ((.query | type == "string" and length > 0 and length <= 2000) | not) then "monitor.query가 필요합니다"
        elif .provider == "sentry" and ((.org | str_ok("^[A-Za-z0-9._-]+$")) and (.project | str_ok("^[A-Za-z0-9._-]+$")) | not)
          then "monitor.org·monitor.project가 필요합니다"
        elif .provider == "sentry" and has("environment") and ((.environment | type == "string" and length <= 200) | not)
          then "monitor.environment가 올바르지 않습니다"
        elif any([.min_events, .window_hours, .grace_hours, .quiet_hours][]; . != null and (int_ok | not))
          then "min_events·window_hours·grace_hours·quiet_hours는 0 이상의 정수여야 합니다"
        elif has("deploy_branch") and ((.deploy_branch | str_ok("^[A-Za-z0-9._/-]{1,200}$")) | not) then "deploy_branch가 올바르지 않습니다"
        else empty end
    end' <<<"$monitor" 2>/dev/null)" || bad="monitor를 읽지 못했습니다"
  [[ -z "$bad" ]] || die "$bad" 2
  case "$(cfg provider)" in
    sentry) problem="$( ( sentry_setup ) 2>&1 >/dev/null)" ;;
    datadog) problem="$( ( datadog_setup ) 2>&1 >/dev/null)" ;;
  esac
  # 자격증명이 없다는 것만 저장을 막지 않는다. 전송처(site·base_url) 같은 설정 오류는 막는다.
  case "$problem" in
    ""|*"토큰 없음"*|*"키 없음"*) ;;
    *) die "$problem" 4 ;;
  esac
  read_manifest
  file="$(hm_monitor_file "$PROJECT_ID")"
  [[ -n "$file" ]] || die "저장소의 project_id를 파일 이름으로 쓸 수 없습니다: $PROJECT_ID" 4
  dir="$(dirname "$file")"
  mkdir -p "$dir" || die "설정 폴더를 만들지 못했습니다: $dir" 3
  tmp="$(mktemp "$dir/.monitor.XXXXXX")" || die "설정 파일을 쓰지 못했습니다: $dir" 3
  { jq . <<<"$monitor" >"$tmp" && chmod 600 "$tmp" && mv "$tmp" "$file"; } || { find "$tmp" -delete 2>/dev/null; die "설정 파일을 쓰지 못했습니다: $file" 3; }
  jq -cn --arg p "$PROJECT_ID" --arg f "$file" --argjson m "$monitor" '{project:$p, file:$f, monitor:$m}'
}

[[ -n "$ROOT_DIR" && -d "$ROOT_DIR" ]] || usage
if [[ "$action" == describe ]]; then
  command_describe
  exit 0
fi
if [[ "$action" == save ]]; then
  [[ -n "$MONITOR_JSON" ]] || usage
  command_save
  exit $?
fi
load_monitor
provider="$(cfg provider)"
[[ -n "$HOURS" ]] || HOURS="$(cfg window_hours)"
[[ "$HOURS" =~ ^[1-9][0-9]*$ ]] || HOURS=24
MIN_EVENTS="$(cfg min_events)"; [[ "$MIN_EVENTS" =~ ^[0-9]+$ ]] || MIN_EVENTS=10

case "$provider" in
  sentry) sentry_setup ;;
  datadog) datadog_setup ;;
  command) command_setup ;;
  "") die "monitor.provider가 필요합니다 (sentry | datadog | command)" 4 ;;
  *) die "지원하지 않는 monitor.provider: $provider" 4 ;;
esac

case "$action" in
  check)
    case "$provider" in
      sentry) sentry_list >/dev/null ;;
      datadog) datadog_search "$query" "now-1h" >/dev/null ;;
      command) adapter list 1 >/dev/null || die "어댑터 실행 실패: $ADAPTER" ;;
    esac || exit $?
    printf 'ok %s\n' "$provider"
    ;;
  list)
    case "$provider" in
      command) adapter list "$HOURS" | jq -c --argjson min "$MIN_EVENTS" 'select(.signature and (.count // 0) >= $min) | .meta //= {}' ;;
      *) "${provider}_list" ;;
    esac | jq -sc 'sort_by(-.count)[]' | redact_json
    ;;
  detail)
    case "$provider" in
      command) adapter detail "$META" ;;
      *) "${provider}_detail" ;;
    esac | redact_json
    ;;
  count)
    [[ -n "$SINCE" ]] || usage
    case "$provider" in
      command) adapter count "$META" "$SINCE" | jq -c '{seen: (.seen // ((.count // 0) > 0)), count: (.count // 0), last_seen: (.last_seen // null)}' ;;
      *) "${provider}_count" ;;
    esac
    ;;
  *) usage ;;
esac
