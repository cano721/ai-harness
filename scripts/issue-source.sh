#!/usr/bin/env bash
# 이슈 소스 어댑터: GitHub(gh CLI)·Jira(REST v3)·사용자 명령(command) 이슈와 모니터링 에러(monitor, #1197)를 한 계약으로 다룬다.
# 이슈 기반 실행(#712)의 러너·감시 큐가 트래커마다 다른 조회·상태 전환을 몰라도 되게 한다.
# monitor는 트래커에 이슈를 만들지 않는 로컬 가상 소스다: ref monitor:<provider>:<hash>(= autofix 시그니처)는 설정과 상관없이 이 소스로 가고,
#   candidates --source monitor는 autofix 후보(linked 제외)를, fetch는 에러 요약·본문·합성 수용 기준(세 줄)을 낸다.
#   set_state·comment·link_pr은 autofix 상태(~/.ai-harness/autofix/<project>/state.json의 시그니처)만 바꾸고(autofix-auto.sh queue),
#   comments는 그렇게 쌓인 로컬 코멘트를 돌려준다. clear_state·status·states·close·create는 exit 5다.
#   detect <ref>                   ref(번호·키·URL)의 출처 판별 {"source","id"}
#   config                         해석된 설정(개인 로컬 > 기준 브랜치 manifest > origin GitHub 기본값)과 출처(from)
#   fetch <ref>                    공통 이슈 객체 {id,source,url,title,body,type,labels,acceptance,author,author_id,created,updated,depends_on}(시각은 UTC Z)
#                                  acceptance: 본문의 `수용 기준`·`Acceptance (Criteria)` 절(없을 때만 `완료 기준` 절). Jira는 acceptance_field 필드를 더하고,
#                                  설정이 없으면 ?expand=names로 받은 표시 이름이 위 제목인 필드를 더한다(수용 기준 계열에 항목이 없으면 `완료 기준`)
#                                  depends_on: 선행 이슈 참조 — GitHub 본문 `Depends on #N`·`Blocked by #N`(대소문자 무관) → "#N", Jira "is blocked by" 링크 키, command []
#                                  author는 표시용, author_id는 바뀌지 않는 식별자(GitHub login·Jira accountId·command author_id) — 허용 판정은 author_id로
#   candidates [--source monitor] --since <ISO8601> [--by created|updated]
#                                  공통 이슈 객체 배열(--by 시각 오름차순, 기본 created). GitHub는 오름차순 앞 100건
#                                  Jira는 acceptance_field가 없으면 GET /rest/api/3/field 한 번으로 수용 기준 필드를 찾는다(조회 실패는 exit 3)
#                                  --source monitor는 저장소의 monitor 설정으로 autofix 후보를 읽는다(범위는 autofix 규칙이 정해 --since로 거르지 않는다)
#   set_state <ref> <state>        상태 라벨 하나로 맞춘다(Jira working은 statusCategory 전환도). queued·needs-info는 <prefix>retry도 뗀다. 완료 이슈는 done 라벨 맞춤만 한다
#                                  붙일 라벨은 issue_source.state_labels[상태] // <prefix><상태>, 뗄 라벨은 8개 상태의 매핑 이름과 <prefix><상태> 모두
#   clear_state <ref> <state>      그 상태의 라벨(매핑 이름과 <prefix><상태>)만 뗀다. 붙이는 라벨은 없고 닫힌 이슈에도 적용한다(#1144)
#                                  뗄 라벨이 없으면 {changed:false}. command 출처는 exit 5
#   status <ref>                   선행 확인용 {id,source,open}. 읽지 못하면 exit 3, command 출처는 exit 5
#   states <ref>...                GitHub 이슈 여럿의 상태 {"<ref>":"OPEN|CLOSED",...}(#1124). 저장소별 alias로 묶은 gh api graphql 한 번.
#                                  gh 실패·GraphQL 오류·응답 해석 실패는 exit 3, GitHub이 아닌 ref는 gh를 부르기 전에 exit 5
#   close <ref>                    GitHub: 열린 이슈를 completed로 닫는다 {closed:true}, 이미 닫혔으면 {closed:false,reason:"already"}.
#                                  Jira·command 출처는 exit 5 — 완료 전환은 조직 workflow마다 달라 이름 없이 고르지 않는다
#   comment <ref> <file>           파일 본문을 코멘트로 단다
#   comments <ref> [--since <ISO>] [{id,author,author_id,body,created}] — author_id는 fetch와 같은 식별자(허용 작성자 판정용)
#   link_pr <ref> <url>            GitHub: PR 본문용 Closes 줄(쓰기 없음). Jira: 원격 링크 + 커밋·브랜치용 키
#   create <title> <body-file> [--no-queue]  GitHub: 설정 저장소에 이슈를 만들고 감시 큐 auto 라벨(<prefix>auto)과 priority_labels 첫 라벨을 붙인다. --no-queue면 라벨을 붙이지 않는다(러너의 후속 후보, #1326)
#                                  {source,id,url}. Jira·command 출처는 exit 5(#1070)
# 아래 넷은 /issue story-sync(skills/issue/scripts/story_sync.py, #1228)가 쓴다. command·monitor 출처는 모두 exit 5.
#   body <ref>                     원문 본문 {id,source,url,body,attachments:[파일 이름],record}. fetch와 달리 본문을 바꾸지 않는다 —
#                                  Jira는 REST v2(wiki markup)로 읽어 이미지 표기가 남는다. record는 지문 기록(GitHub 본문의 숨은 줄, Jira 이슈 속성), 없으면 null
#   set_body <ref> <file>          본문을 파일 내용으로 바꾼다(Jira는 wiki markup)
#   attach <ref> <file>            파일을 첨부한다 {attached,id,name}. GitHub는 첨부 API가 없어 exit 5
#   set_record <ref> <json-file>   Jira 이슈 속성 ai-harness.story-sync에 지문 기록을 쓴다. GitHub는 본문에 담으므로 exit 5
# 종료 코드(monitor-fetch.sh와 같다): 2 인자 오류, 3 요청 실패, 4 설정·자격증명 오류, 5 설정 없음(그 출처를 쓸 수 없음).
# 라벨 설정(exclude_labels·priority_labels·state_labels)의 형식이 틀리면 모든 동작이 사유 한 줄과 exit 4로 멈춘다(규칙은 issue-labels.jq).
# 자격증명은 설정 파일에 두지 않는다: Jira는 프로세스 환경 → Claude settings.json env → ~/.ai-harness/secrets.env 순.
set -euo pipefail

# dirname 대신 매개변수 확장으로 — 실행마다 exec 하나를 줄인다(#1063). 경로에 /가 없으면 현재 디렉토리.
_hm_src="${BASH_SOURCE[0]}"; [[ "$_hm_src" == */* ]] || _hm_src="./$_hm_src"
DIR="$(cd "${_hm_src%/*}" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

usage() {
  cat >&2 <<'EOF'
usage:
  issue-source.sh detect <ref>
  issue-source.sh config
  issue-source.sh fetch <ref>
  issue-source.sh candidates [--source monitor] --since <ISO8601> [--by created|updated]
  issue-source.sh set_state <ref> <queued|working|pr-open|done|needs-info|needs-decision|needs-review|failed>
  issue-source.sh clear_state <ref> <state>
  issue-source.sh status <ref>
  issue-source.sh states <ref>...
  issue-source.sh close <ref>
  issue-source.sh comment <ref> <file>
  issue-source.sh comments <ref> [--since <ISO8601>]
  issue-source.sh link_pr <ref> <url>
  issue-source.sh create <title> <body-file> [--no-queue]
  issue-source.sh body <ref>
  issue-source.sh set_body <ref> <file>
  issue-source.sh attach <ref> <file>
  issue-source.sh set_record <ref> <json-file>
ref: 123 · #123 (GitHub), ABC-123 (Jira, HM_ISSUE_RE), 이슈 URL, monitor:<provider>:<hash>(모니터링 에러, 설정과 무관).
     command 설정이면 URL·monitor:가 아닌 ref는 모두 command로 간다.
env:
  HM_ISSUE_HTTP   테스트용 HTTP 실행기: "<cmd> <METHOD> <URL> [<body>]" → 응답 본문. 첨부는 <body> 자리에 @<파일>
EOF
  exit 2
}

die() { printf '%s\n' "$1" >&2; exit "${2:-3}"; }

STATES="queued working pr-open done needs-info needs-decision needs-review failed"
is_state() { [[ -n "$1" && "$1" != *" "* && " $STATES " == *" $1 "* ]]; }

ROOT_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
# 라벨 설정 형식 규칙(harness-manifest.sh validate와 같은 정의)
IL_JQ="$(<"$DIR/issue-labels.jq")"

# ── jq 공용 정의 ───────────────────────────────────────────────────────────────
# shellcheck disable=SC2016  # jq 변수($l·$s 등)를 문자 그대로 쓴다
JQ_LIB='
def strip: sub("^\\s+"; "") | sub("\\s+$"; "");
# 수용 기준 제목의 우선순위: "수용 기준"·"Acceptance (Criteria)" 1, "완료 기준" 2, 아니면 null. Markdown·ADF·필드 이름이 같이 쓴다.
def acc_rank: if test("^(수용 기준|acceptance( criteria)?)\\s*:?$"; "i") then 1 elif test("^완료 기준\\s*:?$") then 2 else null end;
# ISO8601(소수 초·Z·+0900·+09:00) → epoch. 못 읽으면 null.
def iso_epoch:
  ((tostring | capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})?$")) // null) as $m
  | if $m == null then null else
      (($m.d + "Z") | fromdateiso8601) - (
        if ($m.z // "Z") == "Z" then 0 else
          ($m.z | sub(":"; "")) as $z
          | (($z[1:3] | tonumber) * 3600 + ($z[3:5] | tonumber) * 60) * (if $z[0:1] == "-" then -1 else 1 end)
        end)
    end;
# UTC Z 문자열(YYYY-MM-DDTHH:MM:SSZ). 못 읽으면 빈 문자열.
def zulu: iso_epoch as $e | if $e == null then "" else ($e | floor | todate) end;
def since_ok($since; f): $since == null or ((f | iso_epoch) as $e | $e != null and $e >= $since);
def uniq_keep: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);
# 본문의 같은 저장소 선행 참조: `Depends on #N`·`Blocked by #N`(대소문자 무관, 여러 개) → ["#N", ...]
def md_depends: [match("\\b(?:depends\\s+on|blocked\\s+by)\\s+#([0-9]+)\\b"; "gi") | "#" + .captures[0].string] | uniq_keep;
# Markdown 본문의 수용 기준 절(# ~ ###) 글머리·번호 목록 항목. 체크박스 표시는 뗀다.
# 1순위 제목의 첫 절을 읽고, 1순위 제목이 없을 때만 2순위("완료 기준")의 첫 절을 읽는다.
def md_acceptance:
  (split("\n") | map(sub("\r$"; ""))) as $l
  | ([$l | to_entries[] | {i: .key, r: ([.value | capture("^#{1,3}\\s*(?<t>.*?)\\s*$") | .t | acc_rank] | first)} | select(.r != null)]
      | sort_by([.r, .i]) | first | .i) as $s
  | if $s == null then [] else
      reduce $l[($s + 1):][] as $x ({stop: false, items: []};
        if .stop then .
        elif ($x | test("^#{1,6}\\s")) then .stop = true
        elif ($x | test("^\\s*([-*]|[0-9]+[.)])\\s+")) then .items += [$x | sub("^\\s*([-*]|[0-9]+[.)])\\s+(\\[[ xX]\\]\\s+)?"; "") | strip]
        else . end)
      | .items | map(select(length > 0))
    end;
# Atlassian Document Format → 평문. 블록 노드 끝에 줄바꿈.
def adf_text:
  if type == "string" then .
  elif type == "array" then map(adf_text) | join("")
  elif type == "object" then
    if .type == "text" then (.text // "")
    elif .type == "hardBreak" then "\n"
    elif .type == "mention" or .type == "emoji" then (.attrs.text // .attrs.shortName // "")
    else ((.content // []) | map(adf_text) | join(""))
      + (if ((.type // "") | test("^(paragraph|heading|codeBlock|taskItem|rule)$")) then "\n" else "" end)
    end
  else "" end;
def adf_acceptance:
  if type == "string" then md_acceptance
  elif type == "object" then
    def rank: adf_text | strip | acc_rank;
    (.content // []) as $all
    # 1순위 제목이 있으면 "완료 기준" 절은 taskItem까지 통째로 뺀다.
    | (if any($all[]; .type == "heading" and rank == 1) then
        reduce $all[] as $n ({skip: false, keep: []};
          (if $n.type == "heading" then .skip = ($n | rank == 2) else . end)
          | if .skip then . else .keep += [$n] end) | .keep
      else $all end) as $c
    | [$c | .. | objects | select(.type == "taskItem") | adf_text | strip]
    + (reduce $c[] as $n ({on: false, items: []};
        if $n.type == "heading" then .on = ($n | rank != null)
        elif .on and ($n.type == "bulletList" or $n.type == "orderedList") then .items += [$n.content[]? | adf_text | strip]
        else . end) | .items)
  else [] end;
def field_items:
  if type == "string" then split("\n") | map(sub("^\\s*([-*]\\s+)?(\\[[ xX]\\]\\s+)?"; "") | strip)
  elif type == "array" then map(if type == "object" then (.text // .name // .value // "") elif type == "string" then . else tostring end | tostring | strip)
  elif type == "object" then adf_text | split("\n") | map(strip)
  else [] end;
def gh_issue: {
  id: (.number | tostring), source: "github", url: (.url // ""), title: (.title // ""), body: (.body // ""),
  type: (if any((.labels // [])[]; .name == "bug") then "bug-fix" else "feature" end),
  labels: [(.labels // [])[] | .name], acceptance: ((.body // "") | md_acceptance), author: (.author.login // ""), author_id: (.author.login // ""),
  created: (.createdAt | zulu), updated: (.updatedAt | zulu), depends_on: ((.body // "") | md_depends)};
# $af(acceptance_field)가 있으면 그 필드만, 없으면 $names(키→표시 이름)의 이름이 수용 기준 제목인 필드를 읽는다(1순위에 항목이 없으면 2순위).
def jira_issue($base; $af; $names):
  .fields as $f | ($f.description // null) as $d
  | def named($r): [$names | to_entries[] | select((.value | tostring | strip | acc_rank) == $r) | $f[.key] | field_items[] | select(length > 0)];
  {
  id: .key, source: "jira", url: ($base + "/browse/" + .key), title: ($f.summary // ""),
  body: ($d | adf_text | sub("\\s+$"; "")),
  type: (if (($f.issuetype.name // "") | ascii_downcase) == "bug" then "bug-fix" else "feature" end),
  labels: ($f.labels // []),
  acceptance: (($d | adf_acceptance)
    + (if $af != "" then ($f[$af] | field_items) else named(1) as $p | if ($p | length) > 0 then $p else named(2) end end)
    | map(select(length > 0)) | uniq_keep),
  author: ($f.reporter.displayName // $f.reporter.accountId // ""), author_id: ($f.reporter.accountId // ""),
  created: ($f.created | zulu), updated: ($f.updated | zulu),
  depends_on: ([($f.issuelinks // [])[]? | select((.type.inward // "") == "is blocked by") | (.inwardIssue.key // empty) | tostring] | uniq_keep)};
def text_of: if type == "object" then (.text // .name // .login // .displayName // "") else (. // "") end | tostring;
def cmd_issue: {
  id: ((.id // "") | tostring), source: "command", url: ((.url // "") | tostring), title: ((.title // "") | tostring),
  body: ((.body // "") | tostring),
  type: (if (((.type // "") | tostring) as $t | $t == "bug-fix" or $t == "bug") then "bug-fix" else "feature" end),
  labels: [(.labels // [])[]? | text_of], acceptance: [(.acceptance // [])[]? | text_of], author: (.author | text_of), author_id: (.author_id | text_of),
  created: (.created | zulu), updated: (.updated | zulu), depends_on: []};
'

# ── 설정 해석 ──────────────────────────────────────────────────────────────────
CONFIG=""; CONFIG_FROM=""; CONFIG_LOADED=0; CFG_SOURCE=""; CFG_GH_READ=0; CFG_REPO=""; CFG_PREFIX=""; ORIGIN_SEEN=""; PROJECT_ID=""; ORIGIN_HOST=""; ORIGIN_REPO=""
URL_HOST=""; URL_PATH=""

split_url() { # $1=URL·scp 주소 → URL_HOST(소문자, 사용자·포트 제외) URL_PATH(앞 / 없음, 쿼리 제외)
  local url="$1" rest=""
  URL_HOST=""; URL_PATH=""
  case "$url" in
    *://*) rest="${url#*://}"; URL_HOST="${rest%%/*}"; if [[ "$rest" == */* ]]; then URL_PATH="${rest#*/}"; fi ;;
    *@*:*) rest="${url#*@}"; URL_HOST="${rest%%:*}"; URL_PATH="${rest#*:}" ;;
    *) return 1 ;;
  esac
  URL_HOST="${URL_HOST##*@}"
  URL_HOST="$(printf '%s' "${URL_HOST%%:*}" | tr '[:upper:]' '[:lower:]')"
  URL_PATH="${URL_PATH%%[?#]*}"
  [[ -n "$URL_HOST" ]]
}

is_github_host() { [[ "$1" == github.com || ( -n "${GH_HOST:-}" && "$1" == "$GH_HOST" ) ]]; }

read_origin() {
  local url="" path=""
  ORIGIN_SEEN=0
  url="$(git -C "$ROOT_DIR" remote get-url origin 2>/dev/null)" || return 0
  ORIGIN_SEEN=1
  split_url "$url" || return 0
  ORIGIN_HOST="$URL_HOST"
  path="${URL_PATH%/}"
  path="${path%.git}"
  if [[ "$path" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then ORIGIN_REPO="$path"; fi
}

# autofix monitor(hm_resolve_monitor)와 같은 우선순위: 개인 로컬 파일 > 기준 브랜치 manifest > origin GitHub 기본값.
# 로컬 파일이 있는데 깨졌으면 manifest로 넘어가지 않고 실패한다 — 고친 줄 알았던 설정이 조용히 바뀌지 않게.
load_config() {
  if (( CONFIG_LOADED )); then return 0; fi
  CONFIG_LOADED=1
  local manifest="" file="" cfg="" viol="" src="" m_cfg="" m_src="" m_viol="" m_repo="" m_prefix="" have_sv=0
  read_origin # origin 주소를 먼저 읽어 hm_base_manifest가 다시 묻지 않게 한다(#1063)
  manifest="$(hm_base_manifest "$ROOT_DIR" "$ORIGIN_SEEN" || cat "$ROOT_DIR/.ai-harness/harness.json" 2>/dev/null || true)"
  # manifest에서 project_id·issue_source(객체만)와 그 출처·라벨 위반·repo·state_label_prefix를 jq 한 번으로 읽는다(#1063).
  # 위반 검사가 오류면 \001을 내고 아래에서 예전과 같은 문구로 바꾼다. manifest를 못 읽으면 모두 빈 값이다.
  # shellcheck disable=SC2016  # jq 변수
  IFS=$'\037' read -r PROJECT_ID m_cfg m_src m_viol m_repo m_prefix <<<"$(jq -r "$IL_JQ"'
    (.issue_source // null | if type == "object" then . else null end) as $c
    | def sv: if type == "string" then . else tojson end;
    [(.project_id // "" | sv),
     (if $c == null then "" else ($c | tojson) end),
     (if $c == null then "" else ($c.source // "" | tostring) end),
     (if $c == null then "" else (try ($c | il_violations | first // "") catch "\u0001") end),
     (if $c == null then "" else (($c.repo // empty | sv) // "") end),
     (if $c == null then "" else (($c.state_label_prefix // empty | sv) // "") end)] | join("\u001f")' <<<"$manifest" 2>/dev/null || true)"
  [[ -n "$PROJECT_ID" ]] || PROJECT_ID="$(project_id_for_cwd "$ROOT_DIR")"
  if [[ "$PROJECT_ID" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && -e "$HM_DATA_DIR/issues/$PROJECT_ID.json" ]]; then
    file="$HM_DATA_DIR/issues/$PROJECT_ID.json"
    # 형식 검사와 출처·라벨 위반·repo·prefix를 jq 한 번으로(#1063). 위반 검사가 오류면 \001(manifest 경로와 같다).
    # shellcheck disable=SC2016  # jq 변수
    IFS=$'\037' read -r cfg m_src m_viol m_repo m_prefix <<<"$(jq -rs "$IL_JQ"'
      def sv: if type == "string" then . else tojson end;
      if length == 1 and (.[0] | type == "object" and (.source | type == "string" and length > 0)) then .[0]
        | [tojson, (.source // "" | tostring), (try (il_violations | first // "") catch "\u0001"),
           ((.repo // empty | sv) // ""), ((.state_label_prefix // empty | sv) // "")] | join("\u001f")
      else empty end' "$file" 2>/dev/null || true)"
    [[ -n "$cfg" ]] || die "로컬 이슈 소스 설정이 올바르지 않습니다(JSON 객체 하나, source 필요): $file" 4
    CONFIG_FROM="local"
    src="$m_src" viol="$m_viol" have_sv=1
    [[ "$viol" != $'\001' ]] || viol="issue_source: 라벨 설정을 읽지 못했습니다"
    CFG_GH_READ=1 CFG_REPO="$m_repo" CFG_PREFIX="$m_prefix"
  else
    cfg="$m_cfg"
    if [[ -n "$cfg" ]]; then
      CONFIG_FROM="manifest"
      src="$m_src" viol="$m_viol" have_sv=1
      [[ "$viol" != $'\001' ]] || viol="issue_source: 라벨 설정을 읽지 못했습니다"
      CFG_GH_READ=1 CFG_REPO="$m_repo" CFG_PREFIX="$m_prefix"
    elif [[ -n "$ORIGIN_REPO" ]] && is_github_host "$ORIGIN_HOST"; then
      cfg="$(jq -cn --arg r "$ORIGIN_REPO" '{source: "github", repo: $r}')"
      CONFIG_FROM="default"
    fi
  fi
  if [[ -n "$cfg" ]]; then
    # 출처와 라벨 설정 위반을 jq 한 번으로 읽는다(#1063). 출처는 CFG_SOURCE에 두어 cfg_source가 jq를 다시 띄우지 않게 한다.
    if (( ! have_sv )); then
      IFS=$'\037' read -r src viol <<<"$(jq -r "$IL_JQ"' [(.source // "" | tostring), (il_violations | first // "")] | join("\u001f")' <<<"$cfg" 2>/dev/null)" \
        || { src="$(jq -r '.source // "" | tostring' <<<"$cfg")"; viol="issue_source: 라벨 설정을 읽지 못했습니다"; }
    fi
    case "$src" in
      github|jira|command) ;;
      *) die "이슈 소스 source는 github·jira·command 중 하나여야 합니다($CONFIG_FROM 설정)" 4 ;;
    esac
    # 라벨 설정이 틀리면 추측으로 진행하지 않는다 — 개인 로컬 설정은 manifest 검증을 거치지 않는다.
    [[ -z "$viol" ]] || die "이슈 소스 라벨 설정 형식 오류($CONFIG_FROM 설정): $viol" 4
    CFG_SOURCE="$src"
  fi
  CONFIG="$cfg"
}

cfg() { # $1=키 → 문자열 값(문자열이 아니면 JSON)
  local c="$CONFIG"
  [[ -n "$c" ]] || c='{}'
  jq -r --arg k "$1" '.[$k] // empty | if type == "string" then . else tojson end' <<<"$c"
}
cfg_json() { # $1=키 → JSON 값(없으면 $2)
  local c="$CONFIG"
  [[ -n "$c" ]] || c='{}'
  jq -c --arg k "$1" --argjson d "$2" '.[$k] // $d' <<<"$c"
}
cfg_source() { printf '%s\n' "$CFG_SOURCE"; } # load_config가 채운다(#1063)
state_map() { # $1=prefix $2=출처 → {상태: 라벨} 실효 매핑. 설정 출처가 다르면(다른 트래커의 ref) 매핑 없이 <prefix><상태>
  local c="{}"
  if [[ -n "$CONFIG" && "$(cfg_source)" == "$2" ]]; then c="$CONFIG"; fi
  jq -c --arg p "$1" "$IL_JQ"' . + {state_label_prefix: $p} | il_state_map' <<<"$c"
}
# set_state 계획: 붙일 라벨은 매핑 이름, 뗄 후보는 8개 상태의 매핑 이름과 <prefix><상태> 모두(매핑을 바꾼 뒤 옛 라벨이 남지 않게).
# 입력 {labels:[이름], ...} → {target, has, cur, remove}
# shellcheck disable=SC2016  # jq 변수
# clear_state 계획: 그 상태의 매핑 이름과 <prefix><상태> 중 지금 붙어 있는 것. 입력 {labels:[이름]} → [뗄 라벨]
# shellcheck disable=SC2016  # jq 변수
CLEAR_PLAN='([$m[$t], $p + $t] | map(select(. != null and . != ""))) as $sl | [.labels[] | select(. as $n | any($sl[]; . == $n))] | unique'
# shellcheck disable=SC2016  # jq 변수
SET_PLAN='(($m | to_entries | map(.value)) + ($states | split(" ") | map($p + .))
    + (if $t == "queued" or $t == "needs-info" then [$p + "retry"] else [] end)) as $sl | $m[$t] as $target
  | [.labels[] | select(. as $n | any($sl[]; . == $n))] as $cur
  | {target: $target, has: any($cur[]; . == $target), cur: $cur, remove: ($cur - [$target])}'

# ── 출처 판별 ──────────────────────────────────────────────────────────────────
REF_SOURCE=""; REF_ID=""; REF_REPO=""

jira_host_ok() { # $1=host — *.atlassian.net 또는 Jira 설정 base_url의 호스트
  local base=""
  if [[ "$1" =~ ^[a-z0-9-]+\.atlassian\.net$ ]]; then return 0; fi
  [[ "$(cfg_source)" == jira ]] || return 1
  base="$(cfg base_url)"
  [[ -n "$base" ]] && split_url "$base" && [[ "$URL_HOST" == "$1" ]]
}

detect_ref() { # $1=ref → REF_SOURCE·REF_ID(·REF_REPO). 판별 못 하면 rc 1
  local ref="$1" path="" host="" key="" key_re="^(${HM_ISSUE_RE})$"
  REF_SOURCE=""; REF_ID=""; REF_REPO=""
  [[ -n "$ref" && "$ref" != -* && "$ref" != *[[:space:]]* ]] || return 1
  # 모니터링 에러(#1197)는 트래커 설정과 상관없다 — 깨진 이슈 소스 설정이 모니터링 실행을 막지 않게 load_config보다 먼저 가른다.
  if [[ "$ref" == monitor:* ]]; then
    [[ "$ref" =~ ^monitor:([A-Za-z0-9_-]+:[A-Za-z0-9._:-]+)$ ]] || return 1
    REF_SOURCE="monitor"; REF_ID="${BASH_REMATCH[1]}"
    return 0
  fi
  load_config
  if [[ "$ref" =~ ^https?:// ]]; then
    split_url "$ref" || return 1
    host="$URL_HOST"
    path="/${URL_PATH%/}"
    if is_github_host "$host" && [[ "$path" =~ ^/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/issues/([0-9]+)$ ]]; then
      REF_SOURCE="github"; REF_REPO="${BASH_REMATCH[1]}"; REF_ID="${BASH_REMATCH[2]}"
      return 0
    fi
    if [[ "$path" =~ ^/browse/([^/]+)$ ]]; then
      key="${BASH_REMATCH[1]}"
      if [[ "$key" =~ $key_re ]] && jira_host_ok "$host"; then
        REF_SOURCE="jira"; REF_ID="$key"
        return 0
      fi
    fi
    if [[ "$(cfg_source)" == command ]] && jq -e --arg h "$host" 'any((.hosts // [])[]?; tostring | ascii_downcase == $h)' <<<"$CONFIG" >/dev/null 2>&1; then
      REF_SOURCE="command"; REF_ID="$ref"
      return 0
    fi
    return 1
  fi
  # command 트래커의 ID 형식은 알 수 없으므로, command 설정이면 URL이 아닌 ref는 모두 그 트래커의 것으로 본다.
  if [[ "$(cfg_source)" == command ]]; then
    REF_SOURCE="command"; REF_ID="${ref#\#}"
    return 0
  fi
  if [[ "$ref" =~ ^#?([0-9]+)$ ]]; then
    REF_SOURCE="github"; REF_ID="${BASH_REMATCH[1]}"
    return 0
  fi
  if [[ "$ref" =~ $key_re ]]; then
    REF_SOURCE="jira"; REF_ID="$ref"
    return 0
  fi
  return 1
}

need_ref() { detect_ref "$1" || die "이슈 출처를 판별할 수 없습니다: $1" 2; }

# STATE는 is_state로 검증한 낱말, reason은 고정 낱말이라 printf로 쓴다 — jq -cn과 같은 출력(#1063).
result_json() { printf '{"changed":%s,"state":"%s","reason":"%s"}\n' "$1" "$STATE" "$2"; }

# ── GitHub (gh CLI) ────────────────────────────────────────────────────────────
GH_REPO=""; GH_PREFIX="harness:"
GH_FIELDS="number,url,title,body,labels,author,state,createdAt,updatedAt"

gh_setup() {
  local configured=""
  if [[ "$(cfg_source)" == github ]]; then
    # repo·state_label_prefix를 jq 한 번으로(#1063). 값 해석은 cfg와 같다(문자열이 아니면 JSON). manifest 설정이면 load_config가 이미 읽었다.
    if (( CFG_GH_READ )); then configured="$CFG_REPO" GH_PREFIX="$CFG_PREFIX"
    else
      IFS=$'\037' read -r configured GH_PREFIX <<<"$(jq -r '[.repo, .state_label_prefix]
        | map((. // empty | if type == "string" then . else tojson end) // "") | join("\u001f")' <<<"$CONFIG")"
    fi
    [[ -n "$GH_PREFIX" ]] || GH_PREFIX="harness:"
  fi
  GH_REPO="${REF_REPO:-$configured}"
  if [[ -z "$GH_REPO" ]] && is_github_host "$ORIGIN_HOST"; then GH_REPO="$ORIGIN_REPO"; fi
  [[ -n "$GH_REPO" ]] || die "GitHub 저장소 설정 없음: issue_source.repo 또는 GitHub origin이 필요합니다" 5
  [[ "$GH_REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "GitHub repo는 <owner>/<name>이어야 합니다: $GH_REPO" 4
}

gh_view() { # $1=--json 필드
  gh issue view "$REF_ID" --repo "$GH_REPO" --json "$1" || die "gh issue view 실패: $GH_REPO#$REF_ID" 3
}

gh_fetch() {
  local raw=""
  raw="$(gh_view "$GH_FIELDS")"
  jq -c "$JQ_LIB gh_issue" <<<"$raw" || die "gh 응답을 읽지 못했습니다: $GH_REPO#$REF_ID" 3
}

# 선행 확인: 없는 이슈는 빈 출력(exit 0)일 수 있어 state가 없으면 읽지 못한 것으로 본다.
gh_status() {
  local raw=""
  raw="$(gh_view state)"
  jq -ce --arg id "$REF_ID" '(.state // "" | tostring | ascii_upcase) as $s | if $s == "" then empty
    else {id: $id, source: "github", open: ($s != "CLOSED")} end' <<<"$raw" 2>/dev/null || die "GitHub 이슈 상태를 읽지 못했습니다: $GH_REPO#$REF_ID" 3
}

# 끝난 일의 런 정리(#1124)가 회차마다 이슈 여럿의 열림·닫힘을 한 번에 읽는다. 저장소마다 rN, 이슈마다 iN alias를 둔다.
# owner·name은 gh_setup이 [A-Za-z0-9._-]로 검증해 질의 문자열에 그대로 넣는다. 이슈 하나라도 읽지 못하면 전체를 실패(3)로 본다.
gh_states() { # $@=ref → {"<ref>":"OPEN|CLOSED"}
  local ref="" rows="" plan="" raw=""
  for ref in "$@"; do
    need_ref "$ref"
    [[ "$REF_SOURCE" == github ]] || die "states는 GitHub 이슈만 읽습니다: $ref ($REF_SOURCE)" 5
    gh_setup
    rows+="$ref"$'\t'"$GH_REPO"$'\t'"$REF_ID"$'\n'
  done
  plan="$(jq -cRn '[inputs | split("\t") | select(length == 3) | {ref: .[0], repo: .[1], n: .[2]}] as $all
    | ($all | map(.repo) | unique) as $repos
    | ($repos | to_entries | map({key: .value, value: ("r" + (.key | tostring))}) | from_entries) as $alias
    | {map: [$all[] | {ref, r: $alias[.repo], i: ("i" + .n)}],
       query: ("query { " + ([$repos[] as $r | ($r | split("/")) as $on
         | "\($alias[$r]): repository(owner: \"\($on[0])\", name: \"\($on[1])\") { "
           + ([$all[] | select(.repo == $r) | .n] | unique | map("i\(.): issue(number: \(.)) { state }") | join(" ")) + " }"] | join(" ")) + " }")}' <<<"$rows")"
  raw="$(gh api graphql -f query="$(jq -r .query <<<"$plan")")" || die "gh api graphql 실패: 이슈 상태를 읽지 못했습니다" 3
  jq -ce --argjson p "$plan" '(if (.errors // []) | length > 0 then error("graphql") else .data end) as $d
    | reduce $p.map[] as $m ({}; .[$m.ref] = ($d[$m.r][$m.i].state // "" | tostring | ascii_upcase
        | if . == "OPEN" or . == "CLOSED" then . else error("state") end))' <<<"$raw" 2>/dev/null \
    || die "GitHub 이슈 상태 응답을 읽지 못했습니다" 3
}

# 기준 브랜치가 기본 브랜치가 아니면(develop 병합) PR 본문의 Closes #N이 이슈를 닫지 않아 감시 큐가 직접 닫는다(#838).
gh_close() {
  local raw=""
  raw="$(gh_view state)"
  if [[ "$(jq -r '(.state // "") | ascii_upcase' <<<"$raw" 2>/dev/null)" == CLOSED ]]; then
    jq -cn '{closed: false, reason: "already"}'; return 0
  fi
  gh issue close "$REF_ID" --repo "$GH_REPO" --reason completed >/dev/null || die "gh issue close 실패: $GH_REPO#$REF_ID" 3
  jq -cn '{closed: true}'
}

gh_candidates() {
  local raw="" c="{}"
  # labels·authors는 아래 jq가 설정에서 바로 읽는다(cfg_json 두 번을 줄인다, #1063).
  if [[ -n "$CONFIG" && "$(cfg_source)" == github ]]; then c="$CONFIG"; fi
  # 오름차순 앞 100건을 받는다 — 100건을 넘으면 호출한 쪽이 커서를 이 페이지의 마지막 시각으로 옮겨 다음 회차에 잇는다.
  raw="$(gh issue list --repo "$GH_REPO" --state open --search "$BY:>=$SINCE sort:$BY-asc" --json "$GH_FIELDS" --limit 100)" \
    || die "gh issue list 실패: $GH_REPO" 3
  # shellcheck disable=SC2016  # jq 변수
  jq -c --argjson since "$SINCE_EPOCH" --argjson c "$c" --arg key "${BY}At" "$JQ_LIB"'
    ($c.labels // []) as $labels | ($c.authors // []) as $authors |
    [ .[]? | select(since_ok($since; .[$key] // ""))
      | select(($labels | length) == 0 or any((.labels // [])[]; .name as $n | any($labels[]; . == $n)))
      | select(($authors | length) == 0 or ((.author.login // "") as $a | any($authors[]; . == $a))) ]
    | sort_by(.[$key] | iso_epoch) | map(gh_issue)' <<<"$raw" || die "gh 응답을 읽지 못했습니다" 3
}

# gh issue edit --add-label은 저장소에 없는 라벨을 붙이지 못한다("'<label>' not found"). 없을 때만 만든다 —
# 있는 라벨에 --force create를 부르면 색이 바뀌므로 먼저 목록을 본다. --force는 동시에 만든 경우를 받는다.
gh_ensure_label() {
  local name="$1" list=""
  list="$(gh label list --repo "$GH_REPO" --json name --limit 1000)" || die "gh label list 실패: $GH_REPO" 3
  # shellcheck disable=SC2016  # jq 변수
  if [[ "$(jq -r --arg n "$name" '($n | ascii_downcase) as $l | any(.[]?; (.name // "" | ascii_downcase) == $l)' <<<"$list")" == true ]]; then return 0; fi
  gh label create "$name" --repo "$GH_REPO" --description "ai-harness 이슈 상태" --force >/dev/null \
    || die "gh label create 실패: $GH_REPO ($name)" 3
}

# 병합 뒤 CI 실패처럼 러너가 고칠 일을 감시 큐에 넣는다(#1070). 라벨이 없으면 붙이지 못하므로 먼저 만든다.
gh_create() {
  local auto prio url
  local -a args=()
  args=(issue create --repo "$GH_REPO" --title "$TITLE" --body-file "$FILE")
  if [[ -z "$NO_QUEUE" ]]; then
    auto="${GH_PREFIX}auto"
    prio="$(cfg_json priority_labels '["priority:high"]' | jq -r 'if type == "array" then (.[0] // "") else "" end')"
    gh_ensure_label "$auto"
    args+=(--label "$auto")
    if [[ -n "$prio" ]]; then
      gh_ensure_label "$prio"
      args+=(--label "$prio")
    fi
  fi
  url="$(gh "${args[@]}")" || die "gh issue create 실패: $GH_REPO" 3
  url="$(printf '%s\n' "$url" | grep -E '^https?://' | tail -n 1)"
  [[ -n "$url" ]] || die "gh issue create가 이슈 주소를 내지 않았습니다: $GH_REPO" 3
  jq -cn --arg u "$url" '{source: "github", id: (($u | capture("/issues/(?<n>[0-9]+)$").n) // ""), url: $u}'
}

# 닫힌 이슈는 done 라벨 맞춤만 한다 — PR 병합으로 닫힌 이슈에 needs-review가 남지 않게.
gh_set_state() {
  local raw="" closed="" already="" target="" r="" c="{}"
  local -a args=() parts=()
  raw="$(gh_view state,labels)"
  # 상태 매핑(state_map)과 계획을 jq 한 번으로 — closed·already·target·뗄 라벨들을 \037로 잇는다(#1063).
  if [[ -n "$CONFIG" && "$(cfg_source)" == github ]]; then c="$CONFIG"; fi
  # shellcheck disable=SC2016  # jq 변수
  IFS=$'\037' read -r -a parts <<<"$(jq -r --arg p "$GH_PREFIX" --arg t "$STATE" --arg states "$STATES" --argjson c "$c" "$IL_JQ"'
    ($c + {state_label_prefix: $p} | il_state_map) as $m
    | ((.state // "") | ascii_upcase == "CLOSED") as $closed
    | {labels: [(.labels // [])[] | .name]} | '"$SET_PLAN"'
    | [($closed | tostring), ((.has and (.remove | length == 0)) | tostring), (.target | tostring)] + .remove | join("\u001f")' <<<"$raw")" \
    || die "gh 응답을 읽지 못했습니다" 3
  closed="${parts[0]:-}"; already="${parts[1]:-}"; target="${parts[2]:-}"
  [[ -n "$closed" ]] || die "gh 응답을 읽지 못했습니다" 3
  if [[ "$STATE" != "done" && "$closed" == true ]]; then result_json false 'done'; return 0; fi
  if [[ "$already" == true ]]; then result_json false already; return 0; fi
  gh_ensure_label "$target"
  args=(issue edit "$REF_ID" --add-label "$target")
  for r in "${parts[@]:3}"; do
    if [[ -n "$r" ]]; then args+=(--remove-label "$r"); fi
  done
  args+=(--repo "$GH_REPO")
  gh "${args[@]}" >/dev/null || die "gh issue edit 실패: $GH_REPO#$REF_ID ($target)" 3
  result_json true applied
}

# 큐에서 뺀 이슈(닫힘 포함)의 상태 라벨을 지운다(#1144) — set_state는 닫힌 이슈를 건드리지 않아 쓰지 않는다.
gh_clear_state() {
  local raw="" plan="" r=""
  local -a args=() rm=()
  raw="$(gh_view labels)"
  # shellcheck disable=SC2016  # jq 변수
  plan="$(jq -r --arg p "$GH_PREFIX" --arg t "$STATE" --argjson m "$(state_map "$GH_PREFIX" github)" '
    {labels: [(.labels // [])[] | .name]} | '"$CLEAR_PLAN"' | join("\u001f")' <<<"$raw")" || die "gh 응답을 읽지 못했습니다" 3
  IFS=$'\037' read -r -a rm <<<"$plan"
  args=(issue edit "$REF_ID")
  for r in "${rm[@]+"${rm[@]}"}"; do
    if [[ -n "$r" ]]; then args+=(--remove-label "$r"); fi
  done
  if [[ ${#args[@]} -eq 3 ]]; then result_json false already; return 0; fi
  args+=(--repo "$GH_REPO")
  gh "${args[@]}" >/dev/null || die "gh issue edit 실패: $GH_REPO#$REF_ID (-$STATE)" 3
  result_json true removed
}

gh_comment() {
  local url=""
  url="$(gh issue comment "$REF_ID" --body-file "$FILE" --repo "$GH_REPO")" || die "gh issue comment 실패: $GH_REPO#$REF_ID" 3
  jq -cn --arg u "$url" '{commented: true, url: $u}'
}

gh_comments() {
  local raw=""
  raw="$(gh_view comments)"
  # shellcheck disable=SC2016  # jq 변수
  jq -c --argjson since "$SINCE_EPOCH" "$JQ_LIB"'
    [(.comments // [])[] | select(since_ok($since; .createdAt // ""))
      | {id: ((.id // "") | tostring), author: (.author.login // ""), author_id: (.author.login // ""), body: (.body // ""), created: (.createdAt // "")}]' <<<"$raw" \
    || die "gh 응답을 읽지 못했습니다" 3
}

gh_link_pr() {
  local line="Closes #$REF_ID"
  if [[ -n "$REF_REPO" && "$REF_REPO" != "$ORIGIN_REPO" ]]; then line="Closes $REF_REPO#$REF_ID"; fi
  jq -cn --arg k "$REF_ID" --arg l "$line" '{key: $k, closes: $l}'
}

gh_body() {
  local raw=""
  raw="$(gh_view number,url,body)"
  jq -c '{id: (.number | tostring), source: "github", url: (.url // ""), body: (.body // ""), attachments: [],
    record: ([(.body // "") | split("\n")[] | capture("^<!-- ai-harness:story-sync (?<j>\\{.*\\}) -->\\s*$") | .j] | last
      | if . == null then null else (try fromjson catch null) end)}' <<<"$raw" || die "gh 응답을 읽지 못했습니다: $GH_REPO#$REF_ID" 3
}

gh_set_body() {
  gh issue edit "$REF_ID" --body-file "$FILE" --repo "$GH_REPO" >/dev/null || die "gh issue edit 실패: $GH_REPO#$REF_ID (본문)" 3
  jq -cn '{updated: true}'
}

# ── Jira (REST v3, Basic 인증) ─────────────────────────────────────────────────
JIRA_BASE=""; JIRA_USER=""; JIRA_TOKEN=""; JIRA_PREFIX="harness-"; JIRA_AF=""

secrets_env_value() { # $1=KEY → setup.sh가 쓴 `export KEY='값'` 줄의 값(source하지 않는다)
  local file="$HM_DATA_DIR/secrets.env" line="" v="" re="^export $1='(.*)'\$" q="'"
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ $re ]]; then
      v="${BASH_REMATCH[1]}"
      printf '%s' "${v//$q\\$q$q/$q}"
      return 0
    fi
  done <"$file"
}

jira_secret() { # $1=KEY → 프로세스 환경 → Claude settings.json env → secrets.env
  local v="${!1:-}"
  if [[ -z "$v" ]]; then
    v="$(jq -r --arg k "$1" '.env[$k] // empty' "${HARNESS_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}" 2>/dev/null || true)"
  fi
  if [[ -z "$v" ]]; then v="$(secrets_env_value "$1")"; fi
  printf '%s' "$v"
}

jira_setup() {
  local base="" cred_base="" cred_host=""
  [[ "$(cfg_source)" == jira ]] || die "Jira 설정 없음: $HM_DATA_DIR/issues/${PROJECT_ID:-<project_id>}.json 또는 .ai-harness/harness.json의 issue_source에 source \"jira\"를 두세요" 5
  JIRA_USER="$(jira_secret ATLASSIAN_USER)"
  JIRA_TOKEN="$(jira_secret ATLASSIAN_API_TOKEN)"
  cred_base="$(jira_secret JIRA_BASE_URL)"
  [[ -n "$JIRA_USER" && -n "$JIRA_TOKEN" ]] || die "Jira 자격증명 없음: ATLASSIAN_USER·ATLASSIAN_API_TOKEN(환경변수·~/.claude/settings.json env·secrets.env)" 4
  base="$(cfg base_url)"
  # 저장소 manifest가 자격증명을 보낼 곳을 정하지 못하게 한다: manifest의 base_url은 *.atlassian.net이나 자격증명과 같은 호스트만.
  if [[ -n "$base" && "$CONFIG_FROM" == manifest ]]; then
    if [[ -n "$cred_base" ]] && split_url "$cred_base"; then cred_host="$URL_HOST"; fi
    split_url "$base" || die "issue_source.base_url이 URL이 아닙니다: $base" 4
    if [[ ! "$base" =~ ^https://[A-Za-z0-9-]+\.atlassian\.net/?$ && "$URL_HOST" != "$cred_host" ]]; then
      die "manifest의 issue_source.base_url은 *.atlassian.net 또는 JIRA_BASE_URL과 같은 호스트만 받습니다: $base" 4
    fi
  fi
  [[ -n "$base" ]] || base="$cred_base"
  [[ -n "$base" ]] || die "Jira 주소 없음: issue_source.base_url 또는 JIRA_BASE_URL" 4
  [[ "$base" =~ ^https?://[^[:space:]]+$ ]] || die "Jira 주소가 URL이 아닙니다: $base" 4
  JIRA_BASE="${base%/}"
  JIRA_PREFIX="$(cfg state_label_prefix)"
  [[ -n "$JIRA_PREFIX" ]] || JIRA_PREFIX="harness-"
  JIRA_AF="$(cfg acceptance_field)"
}

curl_quote() { local s="${1//\\/\\\\}"; printf '%s' "${s//\"/\\\"}"; }

# 자격증명은 프로세스 인자(ps에 보임) 대신 curl -K - 의 stdin 설정으로 넘긴다. $1=METHOD $2=URL [$3=JSON body | @<첨부할 파일>]
http() {
  if [[ -n "${HM_ISSUE_HTTP:-}" ]]; then
    local -a cmd=()
    read -r -a cmd <<<"$HM_ISSUE_HTTP"
    "${cmd[@]}" "$@" || die "요청 실패: $1 $2" 3
    return 0
  fi
  local response="" status="" max_time=30
  local -a data_args=()
  if [[ "${3:-}" == @* ]]; then
    max_time=180
    data_args=(-H 'X-Atlassian-Token: no-check' -F "file=@\"$(curl_quote "${3#@}")\"")
  elif [[ -n "${3:-}" ]]; then data_args=(-H 'Content-Type: application/json' --data-binary "$3"); fi
  response="$(printf 'user = "%s"\n' "$(curl_quote "$JIRA_USER:$JIRA_TOKEN")" \
    | curl -sS --max-time "$max_time" -K - -H 'Accept: application/json' -X "$1" "${data_args[@]+"${data_args[@]}"}" -w '\n%{http_code}' "$2")" \
    || die "요청 실패: $1 $2" 3
  status="${response##*$'\n'}"
  [[ "$status" == 2* ]] || die "HTTP $status: $1 $2 — $(printf '%s' "${response%$'\n'*}" | head -c 200)" 3
  printf '%s\n' "${response%$'\n'*}"
}

jira_json() { # $1=METHOD $2=URL [$3=body] → JSON 객체 응답
  local resp=""
  resp="$(http "$@")"
  jq -e 'type == "object"' <<<"$resp" >/dev/null 2>&1 || die "Jira 응답이 JSON 객체가 아닙니다: $1 $2" 3
  printf '%s\n' "$resp"
}

jira_fetch() {
  local raw="" expand=""
  # acceptance_field가 없으면 필드를 표시 이름으로 찾으려고 names를 함께 받는다.
  [[ -n "$JIRA_AF" ]] || expand="?expand=names"
  raw="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID$expand")"
  jq -c --arg base "$JIRA_BASE" --arg af "$JIRA_AF" "$JQ_LIB"' jira_issue($base; $af; .names // {})' <<<"$raw" || die "Jira 응답을 읽지 못했습니다" 3
}

jira_status() {
  local raw=""
  raw="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID?fields=status")"
  jq -ce --arg id "$REF_ID" '(.fields.status.statusCategory.key // "" | tostring) as $c | if $c == "" then empty
    else {id: $id, source: "jira", open: ($c != "done")} end' <<<"$raw" 2>/dev/null || die "Jira 이슈 상태를 읽지 못했습니다: $REF_ID" 3
}

jira_candidates() {
  local jql="" from="" query="" fields="" body="" resp="" all="[]" token="" page=0 names="{}" failed=""
  jql="$(cfg jql)"
  [[ -n "$jql" ]] || die "Jira candidates에는 issue_source.jql(검색 범위)이 필요합니다" 4
  # JQL 날짜는 Jira 사용자 시간대로 읽힌다. 어느 시간대여도 놓치지 않게 12시간 앞당겨 검색하고, 정확한 경계는 created·updated로 다시 거른다.
  from="$(jq -rn --argjson e "$((SINCE_EPOCH - 43200))" '$e | strftime("%Y-%m-%d %H:%M")')"
  query="($jql) AND $BY >= \"$from\" ORDER BY $BY ASC"
  # 검색 응답에는 names가 없어 필드 목록(배열)을 한 번 읽어 수용 기준 이름의 필드만 추린다.
  if [[ -z "$JIRA_AF" ]]; then
    failed="Jira 필드 목록을 읽지 못했습니다(issue_source.acceptance_field를 설정하면 이 조회를 건너뜁니다)"
    resp="$(http GET "$JIRA_BASE/rest/api/3/field")" || die "$failed" 3
    # shellcheck disable=SC2016  # jq 변수
    names="$(jq -ce "$JQ_LIB"' if type == "array" then
        [.[] | select((.name // "" | tostring | strip | acc_rank) != null) | {key: (.id | tostring), value: (.name | tostring)}] | from_entries
      else empty end' <<<"$resp" 2>/dev/null)" || die "$failed" 3
  fi
  fields="$(jq -cn --arg af "$JIRA_AF" --argjson names "$names" '["summary","description","labels","issuetype","reporter","created","updated","status","issuelinks"]
    + (if $af == "" then [] else [$af] end) + ($names | keys)')"
  while :; do
    # shellcheck disable=SC2016  # jq 변수
    body="$(jq -cn --arg q "$query" --argjson f "$fields" --arg t "$token" \
      '{jql: $q, fields: $f, maxResults: 100} + (if $t == "" then {} else {nextPageToken: $t} end)')"
    resp="$(jira_json POST "$JIRA_BASE/rest/api/3/search/jql" "$body")"
    all="$(jq -c --argjson a "$all" '$a + (.issues // [])' <<<"$resp")"
    token="$(jq -r 'if .isLast == true then "" else (.nextPageToken // "") end' <<<"$resp")"
    page=$((page + 1))
    if [[ -z "$token" || "$page" -ge 50 ]]; then break; fi
  done
  # shellcheck disable=SC2016  # jq 변수
  jq -c --arg base "$JIRA_BASE" --arg af "$JIRA_AF" --argjson names "$names" --argjson since "$SINCE_EPOCH" --arg by "$BY" "$JQ_LIB"'
    [.[] | select(since_ok($since; .fields[$by] // ""))] | sort_by(.fields[$by] | iso_epoch) | map(jira_issue($base; $af; $names))' <<<"$all"
}

jira_put_labels() { # $1=대상 라벨 $2=뗄 라벨 JSON 배열
  local body=""
  # shellcheck disable=SC2016  # jq 변수
  body="$(jq -cn --arg add "$1" --argjson rm "$2" '{update: {labels: ([{add: $add}] + ($rm | map({remove: .})))}}')"
  http PUT "$JIRA_BASE/rest/api/3/issue/$REF_ID" "$body" >/dev/null
}

# working만 statusCategory를 indeterminate로 전환한다(이름 하드코딩 없이). 나머지는 상태 라벨만 — queued도 new로 되돌리지 않는다.
# 완료 category 이슈는 done 라벨 맞춤만 한다(PR 병합으로 닫힌 이슈에 needs-review가 남지 않게).
jira_set_state() {
  local raw="" plan="" category="" target="" remove="" tid="" changed=false
  raw="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID?fields=status,labels")"
  # shellcheck disable=SC2016  # jq 변수
  plan="$(jq -c --arg p "$JIRA_PREFIX" --arg t "$STATE" --arg states "$STATES" --argjson m "$(state_map "$JIRA_PREFIX" jira)" '
    (.fields.status.statusCategory.key // "") as $category
    | {labels: [(.fields.labels // [])[] | tostring]} | '"$SET_PLAN"' | . + {category: $category, label_ok: (.cur == [.target])}' <<<"$raw")" || die "Jira 응답을 읽지 못했습니다" 3
  category="$(jq -r .category <<<"$plan")"
  if [[ "$STATE" != "done" && "$category" == "done" ]]; then result_json false 'done'; return 0; fi
  if [[ "$STATE" == working && "$category" != indeterminate ]]; then
    tid="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID/transitions" \
      | jq -r 'first((.transitions // [])[] | select(.to.statusCategory.key == "indeterminate") | .id | tostring) // empty')"
    [[ -n "$tid" ]] || die "진행 중(indeterminate)으로 가는 Jira 전환이 없습니다: $REF_ID" 3
    http POST "$JIRA_BASE/rest/api/3/issue/$REF_ID/transitions" "$(jq -cn --arg id "$tid" '{transition: {id: $id}}')" >/dev/null
    changed=true
  fi
  if [[ "$(jq -r .label_ok <<<"$plan")" != true ]]; then
    target="$(jq -r .target <<<"$plan")"
    remove="$(jq -c .remove <<<"$plan")"
    jira_put_labels "$target" "$remove"
    changed=true
  fi
  if [[ "$changed" == true ]]; then result_json true applied; else result_json false already; fi
}

jira_clear_state() {
  local raw="" remove=""
  raw="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID?fields=labels")"
  # shellcheck disable=SC2016  # jq 변수
  remove="$(jq -c --arg p "$JIRA_PREFIX" --arg t "$STATE" --argjson m "$(state_map "$JIRA_PREFIX" jira)" '
    {labels: [(.fields.labels // [])[] | tostring]} | '"$CLEAR_PLAN" <<<"$raw")" || die "Jira 응답을 읽지 못했습니다" 3
  if [[ "$remove" == "[]" ]]; then result_json false already; return 0; fi
  # shellcheck disable=SC2016  # jq 변수
  http PUT "$JIRA_BASE/rest/api/3/issue/$REF_ID" "$(jq -cn --argjson rm "$remove" '{update: {labels: ($rm | map({remove: .}))}}')" >/dev/null
  result_json true removed
}

jira_comment() {
  local body="" resp=""
  body="$(jq -cRs '{body: {type: "doc", version: 1, content: (sub("\n+$"; "") | split("\n")
    | map({type: "paragraph", content: (if . == "" then [] else [{type: "text", text: .}] end)}))}}' <"$FILE")"
  resp="$(jira_json POST "$JIRA_BASE/rest/api/3/issue/$REF_ID/comment" "$body")"
  jq -c '{commented: true, id: ((.id // "") | tostring)}' <<<"$resp"
}

jira_comments() {
  local resp="" all="[]" start=0 n=0 total=0
  while :; do
    resp="$(jira_json GET "$JIRA_BASE/rest/api/3/issue/$REF_ID/comment?orderBy=created&startAt=$start&maxResults=100")"
    all="$(jq -c --argjson a "$all" '$a + (.comments // [])' <<<"$resp")"
    n="$(jq '(.comments // []) | length' <<<"$resp")"
    total="$(jq '.total // 0' <<<"$resp")"
    start=$((start + n))
    if [[ "$n" -eq 0 || "$start" -ge "$total" || "$start" -ge 5000 ]]; then break; fi
  done
  # shellcheck disable=SC2016  # jq 변수
  jq -c --argjson since "$SINCE_EPOCH" "$JQ_LIB"'
    [.[] | select(since_ok($since; .created // ""))
      | {id: ((.id // "") | tostring), author: (.author.displayName // .author.accountId // ""), author_id: (.author.accountId // ""),
         body: (.body | adf_text | sub("\\s+$"; "")), created: (.created // "")}]' <<<"$all"
}

jira_link_pr() {
  local body=""
  # shellcheck disable=SC2016  # jq 변수
  body="$(jq -cn --arg u "$PR_URL" '{object: {url: $u, title: ((($u | capture("/pull/(?<n>[0-9]+)") | "PR #" + .n) // "Pull request"))}}')"
  jira_json POST "$JIRA_BASE/rest/api/3/issue/$REF_ID/remotelink" "$body" >/dev/null
  jq -cn --arg k "$REF_ID" '{key: $k, branch_hint: $k, commit_hint: $k}'
}

JIRA_RECORD_KEY="ai-harness.story-sync"

# 이슈 속성은 같은 요청의 properties로 읽는다 — 속성 API는 없을 때 404라 실패와 가르기 어렵다.
jira_body() {
  local raw=""
  raw="$(jira_json GET "$JIRA_BASE/rest/api/2/issue/$REF_ID?fields=description,attachment&properties=$JIRA_RECORD_KEY")"
  # shellcheck disable=SC2016  # jq 변수
  jq -ce --arg base "$JIRA_BASE" --arg k "$JIRA_RECORD_KEY" --arg id "$REF_ID" '(.fields.description // "") as $d
    | if ($d | type) != "string" then error("description") else {id: (.key // $id), source: "jira", url: ($base + "/browse/" + (.key // $id)), body: $d,
        attachments: [(.fields.attachment // [])[] | .filename // empty], record: (.properties[$k]? // null)} end' <<<"$raw" 2>/dev/null \
    || die "Jira 응답을 읽지 못했습니다: $REF_ID" 3
}

jira_set_body() {
  local body=""
  body="$(jq -cRs '{fields: {description: .}}' <"$FILE")"
  http PUT "$JIRA_BASE/rest/api/2/issue/$REF_ID" "$body" >/dev/null
  jq -cn '{updated: true}'
}

jira_attach() {
  local resp=""
  resp="$(http POST "$JIRA_BASE/rest/api/3/issue/$REF_ID/attachments" "@$FILE")"
  jq -ce '.[0] | {attached: true, id: ((.id // "") | tostring), name: (.filename // "")}' <<<"$resp" 2>/dev/null || die "Jira 첨부 응답을 읽지 못했습니다: $REF_ID" 3
}

jira_set_record() {
  http PUT "$JIRA_BASE/rest/api/3/issue/$REF_ID/properties/$JIRA_RECORD_KEY" "$(jq -c . "$FILE")" >/dev/null
  jq -cn '{updated: true}'
}

# ── command (저장소 안 사용자 스크립트, 같은 JSON 계약) ─────────────────────────
CMD_PATH=""

cmd_setup() {
  [[ "$(cfg_source)" == command ]] || die "command 설정 없음: issue_source에 source \"command\"와 command를 두세요" 5
  CMD_PATH="$(cfg command)"
  if [[ -z "$CMD_PATH" || "$CMD_PATH" == /* || "$CMD_PATH" == *..* ]]; then
    die "issue_source.command는 저장소 루트 기준 상대 경로여야 합니다(/로 시작하거나 ..가 든 경로 불가): $CMD_PATH" 4
  fi
  [[ -f "$ROOT_DIR/$CMD_PATH" && -x "$ROOT_DIR/$CMD_PATH" ]] || die "issue_source.command를 실행할 수 없습니다: $CMD_PATH" 4
}

cmd_run() { (cd "$ROOT_DIR" && hm_run_with_timeout 120 "$ROOT_DIR/$CMD_PATH" "$@"); }

cmd_read() { # $1=기대 JSON 타입(object|array) $2...=동작·인자 → 검증한 출력
  local want="$1" out="" rc=0
  shift
  out="$(cmd_run "$@")" || rc=$?
  (( rc == 0 )) || die "command 실패(rc=$rc): $CMD_PATH $1" 3
  jq -se --arg t "$want" 'length == 1 and (.[0] | type) == $t' <<<"$out" >/dev/null 2>&1 \
    || die "command 출력이 JSON $want 하나가 아닙니다: $CMD_PATH $1" 3
  printf '%s\n' "$out"
}

cmd_write() { # 쓰기 동작: 스크립트의 종료 코드를 그대로 돌려준다. JSON 출력은 그대로, 아니면 감싼다
  local out="" rc=0 ok=true
  out="$(cmd_run "$@")" || rc=$?
  if (( rc != 0 )); then ok=false; fi
  if jq -se 'length == 1' <<<"$out" >/dev/null 2>&1; then
    jq -c . <<<"$out"
  else
    jq -cn --argjson ok "$ok" --arg o "$out" '{ok: $ok, output: $o}'
  fi
  exit "$rc"
}

cmd_comments() {
  local out=""
  if [[ -n "$SINCE" ]]; then out="$(cmd_read array comments "$REF_ID" --since "$SINCE")"; else out="$(cmd_read array comments "$REF_ID")"; fi
  # shellcheck disable=SC2016  # jq 변수
  jq -c --argjson since "$SINCE_EPOCH" "$JQ_LIB"'
    [.[] | select(since_ok($since; .created // ""))
      | {id: ((.id // "") | tostring), author: (.author | text_of), author_id: (.author_id | text_of), body: ((.body // "") | tostring), created: ((.created // "") | tostring)}]' <<<"$out"
}

# ── monitor (로컬 가상 소스, #1197) ─────────────────────────────────────────────
# 상태·판정 규칙은 autofix-auto.sh가 갖는다. 여기서는 그 queue 명령으로 잇기만 한다 — 트래커·gh·HTTP를 부르지 않는다(fetch의 에러 본문 조회만 monitor-fetch).
MON_PROJECT=""
mon_setup() {
  MON_PROJECT="$(project_id_for_cwd "$ROOT_DIR")"
  [[ -n "$MON_PROJECT" ]] || die "monitor 소스: 이 저장소의 project_id를 정할 수 없습니다" 5
}
mon_queue() { "$DIR/autofix-auto.sh" queue "$1" --project "$MON_PROJECT" "${@:2}" || die "monitor 소스: autofix-auto.sh queue $1 실패" 3; }
mon_fetch() { mon_queue fetch --root "$ROOT_DIR" --signature "$REF_ID"; }
mon_candidates() {
  local out=""
  out="$(mon_queue candidates --root "$ROOT_DIR")"
  # shellcheck disable=SC2016  # jq 변수
  jq -c --arg key "$BY" 'sort_by(.[$key] // "")' <<<"$out" || die "monitor 후보를 읽지 못했습니다" 3
}
mon_set_state() { mon_queue mark --signature "$REF_ID" --state "$STATE" >/dev/null && result_json true applied; }
mon_comment() { mon_queue comment --signature "$REF_ID" --file "$FILE"; }
mon_comments() {
  if [[ -n "$SINCE" ]]; then mon_queue comments --signature "$REF_ID" --since "$(jq -rn --argjson e "$SINCE_EPOCH" '$e | todate')"
  else mon_queue comments --signature "$REF_ID"; fi
}
mon_link_pr() { mon_queue link --signature "$REF_ID" --pr "$PR_URL"; }

# ── 진입 ───────────────────────────────────────────────────────────────────────
SINCE=""; SINCE_EPOCH="null"; STATE=""; FILE=""; PR_URL=""; BY="created"; TITLE=""; NO_QUEUE=""

parse_since() { # $1=ISO8601
  [[ -n "$1" ]] || usage
  SINCE="$1"
  SINCE_EPOCH="$(iso_to_epoch "$1")"
  [[ "$SINCE_EPOCH" =~ ^[0-9]+$ ]] || die "--since는 ISO8601 시각이어야 합니다: $1" 2
}

dispatch() { # $1=동작 → REF_SOURCE별 함수
  case "$REF_SOURCE" in
    github) gh_setup; "gh_$1" ;;
    jira) jira_setup; "jira_$1" ;;
    command) cmd_setup; "cmd_$1" ;;
    monitor) mon_setup; "mon_$1" ;;
    *) die "알 수 없는 출처: $REF_SOURCE" 2 ;;
  esac
}

cmd_fetch() { cmd_read object fetch "$REF_ID" | jq -c "$JQ_LIB cmd_issue"; }
cmd_candidates() { cmd_read array candidates --since "$SINCE" | jq -c "$JQ_LIB map(cmd_issue)"; }
cmd_set_state() { cmd_write set_state "$REF_ID" "$STATE"; }
cmd_comment() { cmd_write comment "$REF_ID" "$FILE"; }
cmd_link_pr() { cmd_write link_pr "$REF_ID" "$PR_URL"; }

action="${1:-}"
shift || true
case "$action" in
  detect)
    [[ $# -eq 1 ]] || usage
    need_ref "$1"
    jq -cn --arg s "$REF_SOURCE" --arg i "$REF_ID" '{source: $s, id: $i}'
    ;;
  config)
    [[ $# -eq 0 ]] || usage
    load_config
    [[ -n "$CONFIG" ]] || die "이슈 소스 설정 없음: $HM_DATA_DIR/issues/${PROJECT_ID:-<project_id>}.json, .ai-harness/harness.json의 issue_source, GitHub origin 중 어느 것도 없습니다" 5
    # from 키가 없는 compact 객체면 jq 없이 붙인다(#1063) — jq '. + {from}'과 같은 출력. 그 밖에는 jq로.
    if [[ "$CONFIG" == '{'?*'}' && "$CONFIG" != *'"from"'* ]]; then printf '%s,"from":"%s"}\n' "${CONFIG%\}}" "$CONFIG_FROM"
    else jq -c --arg f "$CONFIG_FROM" '. + {from: $f}' <<<"$CONFIG"; fi
    ;;
  fetch)
    [[ $# -eq 1 ]] || usage
    need_ref "$1"
    dispatch fetch
    ;;
  candidates)
    cand_source=""
    if [[ $# -ge 2 && "$1" == --source ]]; then
      [[ "$2" == monitor ]] || die "candidates --source는 monitor만 받습니다(트래커 출처는 설정으로 정한다): $2" 2
      cand_source="$2"
      shift 2
    fi
    [[ $# -ge 2 && "$1" == --since ]] || usage
    parse_since "$2"
    if [[ $# -eq 4 && "$3" == --by && ( "$4" == created || "$4" == updated ) ]]; then BY="$4"; elif [[ $# -ne 2 ]]; then usage; fi
    if [[ -n "$cand_source" ]]; then
      REF_SOURCE="$cand_source"
      dispatch candidates
      exit 0
    fi
    load_config
    [[ -n "$CONFIG" ]] || die "이슈 소스 설정 없음: candidates를 쓸 출처가 없습니다" 5
    REF_SOURCE="$(cfg_source)"
    dispatch candidates
    ;;
  set_state)
    [[ $# -eq 2 ]] || usage
    is_state "$2" || die "알 수 없는 상태: $2 (가능: $STATES)" 2
    STATE="$2"
    need_ref "$1"
    dispatch set_state
    ;;
  clear_state)
    [[ $# -eq 2 ]] || usage
    is_state "$2" || die "알 수 없는 상태: $2 (가능: $STATES)" 2
    STATE="$2"
    need_ref "$1"
    [[ "$REF_SOURCE" != command && "$REF_SOURCE" != monitor ]] || die "$REF_SOURCE 출처는 clear_state를 지원하지 않습니다" 5
    dispatch clear_state
    ;;
  status)
    [[ $# -eq 1 ]] || usage
    need_ref "$1"
    [[ "$REF_SOURCE" != command && "$REF_SOURCE" != monitor ]] || die "$REF_SOURCE 출처는 status(선행 확인)를 지원하지 않습니다" 5
    dispatch status
    ;;
  states)
    [[ $# -ge 1 ]] || usage
    gh_states "$@"
    ;;
  close)
    [[ $# -eq 1 ]] || usage
    need_ref "$1"
    [[ "$REF_SOURCE" == github ]] || die "$REF_SOURCE 출처는 close를 지원하지 않습니다" 5
    dispatch close
    ;;
  comment)
    [[ $# -eq 2 ]] || usage
    [[ -f "$2" && -r "$2" ]] || die "코멘트 파일을 읽을 수 없습니다: $2" 2
    FILE="$2"
    need_ref "$1"
    dispatch comment
    ;;
  comments)
    if [[ $# -eq 3 && "$2" == --since ]]; then parse_since "$3"; elif [[ $# -ne 1 ]]; then usage; fi
    need_ref "$1"
    dispatch comments
    ;;
  link_pr)
    [[ $# -eq 2 ]] || usage
    [[ "$2" =~ ^https?://[^[:space:]]+$ ]] || die "PR URL이 아닙니다: $2" 2
    PR_URL="$2"
    need_ref "$1"
    dispatch link_pr
    ;;
  create)
    [[ $# -ge 1 && "$1" != monitor:* ]] || die "monitor 출처는 create를 지원하지 않습니다(트래커에 이슈를 만들지 않는다)" 5
    [[ -n "$1" && ( $# -eq 2 || ( $# -eq 3 && "$3" == --no-queue ) ) ]] || usage
    [[ -f "$2" && -r "$2" ]] || die "본문 파일을 읽을 수 없습니다: $2" 2
    TITLE="$1" FILE="$2" NO_QUEUE="${3:-}"
    load_config
    [[ -n "$CONFIG" ]] || die "이슈 소스 설정 없음: create를 쓸 출처가 없습니다" 5
    REF_SOURCE="$(cfg_source)"
    [[ "$REF_SOURCE" == github ]] || die "$REF_SOURCE 출처는 create를 지원하지 않습니다" 5
    dispatch create
    ;;
  body)
    [[ $# -eq 1 ]] || usage
    need_ref "$1"
    [[ "$REF_SOURCE" == github || "$REF_SOURCE" == jira ]] || die "$REF_SOURCE 출처는 body를 지원하지 않습니다" 5
    dispatch body
    ;;
  set_body)
    [[ $# -eq 2 ]] || usage
    [[ -f "$2" && -r "$2" ]] || die "본문 파일을 읽을 수 없습니다: $2" 2
    FILE="$2"
    need_ref "$1"
    [[ "$REF_SOURCE" == github || "$REF_SOURCE" == jira ]] || die "$REF_SOURCE 출처는 set_body를 지원하지 않습니다" 5
    dispatch set_body
    ;;
  attach | set_record)
    [[ $# -eq 2 ]] || usage
    [[ -f "$2" && -r "$2" ]] || die "파일을 읽을 수 없습니다: $2" 2
    if [[ "$action" == set_record ]]; then
      jq -se 'length == 1 and (.[0] | type == "object")' "$2" >/dev/null 2>&1 || die "기록 파일이 JSON 객체 하나가 아닙니다: $2" 2
    fi
    FILE="$2"
    need_ref "$1"
    [[ "$REF_SOURCE" == jira ]] || die "$REF_SOURCE 출처는 지원하지 않습니다: $action" 5
    dispatch "$action"
    ;;
  *) usage ;;
esac
