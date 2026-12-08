#!/usr/bin/env bash
# PreToolUse(Bash) 가드(opt-in): 스키마 조건 없는 information_schema 정의·메타 테이블 조회를 실행 전에 막는다.
# 켜기: HM_DB_SCAN_GUARD=1. 판정 기준은 docs/guards-and-data.md "DB 스캔 가드". 어떤 오류든 통과(fail-open)한다.
set -uo pipefail
trap 'exit 0' ERR
# 길이·위치는 바이트로 센다. 멀티바이트 문자에서도 위치 계산이 일정하다.
LC_ALL=C
# 검사할 명령 길이 상한(바이트). 넘으면 lex·jq 전에 통과한다(명시적 fail-open) — hook timeout(3초) 안에
# 끝난다고 장담할 수 없는 입력의 안전망이다. 50KB heredoc까지는 이 아래라 실제로 판정한다.
MAX_CMD_BYTES=65536

command -v jq >/dev/null 2>&1 || exit 0
input="$(cat)" || exit 0
cmd="$(jq -r '.tool_input.command // "" | if type == "array" then join(" ") else tostring end' <<<"$input" 2>/dev/null)" || exit 0
((${#cmd} <= MAX_CMD_BYTES)) || exit 0

# 대부분의 Bash 호출은 여기서 끝난다.
shopt -s nocasematch
[[ "$cmd" == *information_schema* ]] || exit 0
shopt -u nocasematch

# 설정은 다른 HM_* 값처럼 hm_load_config로 읽는다 — config를 셸로 실행하지 않는다.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh" 2>/dev/null || exit 0
[[ "${HM_DB_SCAN_GUARD:-0}" == 1 ]] || exit 0

# 명령을 따옴표·주석·heredoc을 지켜 나눠 REC에 쌓는다.
# 레코드: "w<단어>"(따옴표 제거), "|"(같은 파이프라인의 다음 명령), "h<heredoc 본문>", "p"(; && || & ( ) ` 줄바꿈 — 파이프라인 끝)
REC=()
flush() {
  if ((has_word)); then REC+=("w$word"); fi
  word="" has_word=0
}
# heredoc 하나를 rest(줄바꿈으로 시작하는 남은 명령)에서 떼어 REC에 쌓고 rest를 구분자 줄 뒤 줄바꿈으로 옮긴다.
# 본문은 줄마다 남은 문자열을 복사하지 않고 구분자 위치를 패턴 연산으로 찾아 통째로 자른다.
cut_heredoc() {
  local strip="$1" delim="$2" tail="$rest" pre="" head="" base=0
  if [[ -z "$delim" ]]; then REC+=("h"); return; fi
  while :; do
    pre="${tail%%"$delim"$'\n'*}"
    if [[ "$pre" == "$tail" ]]; then
      # 구분자 줄이 없으면 끝까지가 본문이다.
      REC+=("h${rest#$'\n'}"); rest=""; return
    fi
    head="$pre"
    if [[ "$strip" == 1 ]]; then
      while [[ "$head" == *$'\t' ]]; do head="${head%$'\t'}"; done
    fi
    if [[ "$head" == *$'\n' ]]; then
      REC+=("h${rest:1:base + ${#head} - 1}")
      rest="${rest:base + ${#pre} + ${#delim}}"
      return
    fi
    # 줄 중간에 나온 구분자 문자열이다. 그 뒤 줄바꿈부터 다시 찾는다.
    base=$((base + ${#pre} + ${#delim}))
    tail="${tail:${#pre} + ${#delim}}"
  done
}
lex() {
  local s="$1" n=${#1} i=0 c="" nx="" q="" word="" has_word=0 rest="" doc="" strip="" delim="" ndocs=0
  local -a docs=()
  while ((i < n)); do
    c="${s:i:1}"
    if [[ -n "$q" ]]; then
      if [[ "$c" == "$q" ]]; then
        q=""
      elif [[ "$q" == '"' && "$c" == "\\" ]]; then
        i=$((i + 1)); nx="${s:i:1}"
        case "$nx" in '"' | "\\" | '$' | '`') word+="$nx" ;; $'\n') ;; *) word+="\\$nx" ;; esac
      else
        word+="$c"
      fi
      i=$((i + 1)); continue
    fi
    case "$c" in
      "'" | '"') q="$c"; has_word=1 ;;
      "\\")
        i=$((i + 1)); nx="${s:i:1}"
        if [[ "$nx" != $'\n' ]]; then word+="$nx"; has_word=1; fi ;;
      ' ' | $'\t') flush ;;
      '#')
        if ((has_word)); then
          word+="$c"
        else
          rest="${s:i}"; rest="${rest%%$'\n'*}"; i=$((i + ${#rest} - 1))
        fi ;;
      ';' | '(' | ')' | '`') flush; REC+=("p") ;;
      '&')
        nx="${s:i+1:1}"
        if [[ "$nx" == '>' ]] || { ((i > 0)) && [[ "${s:i-1:1}" == [\<\>] ]]; }; then
          word+="$c"; has_word=1
        else
          flush; REC+=("p")
          if [[ "$nx" == '&' ]]; then i=$((i + 1)); fi
        fi ;;
      '|')
        flush
        nx="${s:i+1:1}"
        if [[ "$nx" == '|' ]]; then
          REC+=("p"); i=$((i + 1))
        else
          REC+=("|")
          if [[ "$nx" == '&' ]]; then i=$((i + 1)); fi
        fi ;;
      $'\n')
        flush
        # heredoc 본문은 선언한 줄의 다음 줄부터 구분자 줄 앞까지다. 남은 명령을 본문 뒤부터 다시 읽는다.
        if ((ndocs)); then
          rest="${s:i}"$'\n'
          for doc in "${docs[@]}"; do
            cut_heredoc "${doc%% *}" "${doc#* }"
          done
          s="${rest%$'\n'}" n=${#s} i=0 docs=() ndocs=0
        fi
        REC+=("p") ;;
      '<')
        if [[ "${s:i:3}" == '<<<' ]]; then
          word+='<<<'; has_word=1; i=$((i + 2))
        elif [[ "${s:i:2}" == '<<' ]]; then
          flush
          i=$((i + 2)); strip=0
          if [[ "${s:i:1}" == '-' ]]; then strip=1; i=$((i + 1)); fi
          while [[ "${s:i:1}" == [' '$'\t'] ]]; do i=$((i + 1)); done
          delim=""
          while ((i < n)); do
            c="${s:i:1}"
            case "$c" in
              ' ' | $'\t' | $'\n' | ';' | '|' | '&' | '<' | '>' | '(' | ')') break ;;
              "'" | '"' | "\\") ;;
              *) delim+="$c" ;;
            esac
            i=$((i + 1))
          done
          docs+=("$strip $delim"); ndocs=$((ndocs + 1))
          continue
        else
          word+="$c"; has_word=1
        fi ;;
      *) word+="$c"; has_word=1 ;;
    esac
    i=$((i + 1))
  done
  flush
  REC+=("p")
}
lex "$cmd"

hit="$(jq -rn '
  def pipelines:
    reduce $ARGS.positional[] as $r ({cur: {cmds: [[]], docs: []}, out: []};
      if $r == "p" then .out += [.cur] | .cur = {cmds: [[]], docs: []}
      elif $r == "|" then .cur.cmds += [[]]
      elif $r[0:1] == "h" then .cur.docs += [$r[1:]]
      else .cur.cmds |= (.[:-1] + [.[-1] + [$r[1:]]]) end)
    | .out[];
  # 명령 위치의 프로그램: 변수 대입·리다이렉션·래퍼(sudo·env·uv run 등)와 그 옵션을 건너뛴 첫 단어의 basename
  def program:
    reduce .[] as $w ({name: null, wrap: false, skip: false};
      if .name then .
      elif .skip then .skip = false
      elif ($w | test("^[A-Za-z_][A-Za-z0-9_]*=|^[0-9]*[<>]")) then .
      elif .wrap and ($w | test("^-")) then .skip = ($w | test("^-[ugCnks]$"))
      elif .wrap and ($w | test("^([0-9.]+[smhd]?|run)$")) then .
      elif ($w | sub(".*/"; "") | test("^(sudo|doas|env|command|exec|time|nice|nohup|timeout|stdbuf|uv|poetry|pipenv|pdm|hatch|rye)$")) then .wrap = true
      else .name = ($w | sub(".*/"; "")) end)
    | .name // "";
  # 인터프리터 코드 안의 문자열 리터럴 내용 — 쿼리는 여기에 있다.
  def literals:
    scan("\"\"\"([\\s\\S]*?)\"\"\"|'"'''"'([\\s\\S]*?)'"'''"'|\"((?:\\\\.|[^\"\\\\])*)\"|'"'"'((?:\\\\.|[^'"'"'\\\\])*)'"'"'|`((?:\\\\.|[^`\\\\])*)`")
    | map(values) | .[0];
  # SQL 주석을 지우고 문자열 리터럴은 자리표시 __lit__로 바꾼다 — 리터럴 안 텍스트는 조건이 되지 않고, 우변이 리터럴인지는 판정할 수 있다.
  # PostgreSQL의 큰따옴표는 식별자라 따옴표만 벗긴다. 이름 붙은 바인드 %(name)s는 %s로 맞춘다.
  def strip($pg):
    gsub("(?<l>'"'"'(?:'"''"'|\\\\.|[^'"'"'\\\\])*'"'"')|--[^\\n]*|#[^\\n]*|/\\*[\\s\\S]*?\\*/"
         + (if $pg then "|(?<d>\\$\\$[\\s\\S]*?\\$\\$)" else "|(?<d>\"(?:\"\"|\\\\.|[^\"\\\\])*\")" end);
         if .l != null or .d != null then " __lit__ " else " " end)
    | gsub("[`\"]"; "")
    | gsub("%\\(\\w+\\)s"; "%s");
  # 스키마 조건의 우변으로 인정하는 값: 문자열 리터럴, 현재 스키마 함수, 드라이버 바인드 자리표시(%s ? $1 :name)
  def rhs: "(?:__lit__|(?:database|schema|current_schema)\\s*\\{\\}|current_schema|%s|\\?|\\$[0-9]+|:[A-Za-z_]\\w*)";
  # 안쪽 괄호가 이미 접힌 괄호 하나의 자리표시: 서브쿼리 {q}, 리터럴·자리표시 목록(빈 괄호 포함) {}, 그 밖 {e}
  def fold_paren:
    if test("^\\s*select\\b"; "i") then "{q}"
    elif test("^\\s*(?:" + rhs + "(?:\\s*,\\s*" + rhs + ")*)?\\s*$"; "i") then "{}"
    else "{e}" end;
  def alias: "(?:\\s+(?:as\\s+)?(?!(?:where|join|inner|left|right|cross|natural|straight_join|full|outer|on|using|union|group|order|limit|having|window|for|lock|into|as|select|from|and|procedure)\\b)(?<a>[A-Za-z_]\\w*))?";
  # 괄호가 접힌 SELECT 범위 하나에서 WHERE 최상위 스키마 조건으로 제한되지 않은 대상 테이블을 낸다.
  # 테이블이 둘 이상이면(JOIN·콤마) 테이블마다 <별칭|테이블>.<x>_schema 조건이 있어야 하고, 한정자 없는 조건은 테이블이 하나일 때만 인정한다.
  def unscoped($names; $ctx):
    splits("\\bunion\\b"; "i") as $b
    | [ ($b | capture("information_schema\\s*\\.\\s*(?<t>" + $names + ")\\b(?!\\s*\\.)" + alias; "gi")),
        (if $ctx then $b | capture("\\b(?:from|join)\\s+(?<t>" + $names + ")\\b(?!\\s*\\.)" + alias; "gi") else empty end)
        | {t: (.t | ascii_downcase), a: (.a // "" | ascii_downcase)} ] as $refs
    | select($refs | length > 0)
    | (($b | capture("\\bwhere\\b(?<w>[\\s\\S]*)"; "i") | .w) // "") as $w
    | (if $w | test("\\bor\\b|\\|\\|"; "i") then []
       else [$w | capture("(?:^|[^\\w.])(?:(?:\\w+\\s*\\.\\s*)*(?<q>\\w+)\\s*\\.\\s*)?\\w*_schema\\b\\s*(?:(?:<=>|=)\\s*" + rhs + "(?![\\w.{])|in\\s*\\{\\}(?![\\w.]))"; "gi")
             | .q // "" | ascii_downcase]
       end) as $conds
    | $refs[]
    | select(. as $r | $conds | any(. == $r.t or (. != "" and . == $r.a) or (. == "" and ($refs | length) == 1)) | not)
    | .t;
  # 가장 안쪽 괄호부터 접는다. 서브쿼리 괄호는 접기 전에 독립 범위로 판정한다. 괄호를 다 접은 문장이 바깥 범위다.
  def judge($names; $ctx):
    def go:
      if test("\\([^()]*\\)") then
        ([match("\\(([^()]*)\\)"; "g") | .captures[0].string | select(test("^\\s*select\\b"; "i"))][] | unscoped($names; $ctx)),
        (gsub("\\((?<in>[^()]*)\\)"; .in | fold_paren) | go)
      else unscoped($names; $ctx) end;
    go;
  "^(mysql|mariadb|mysqlsh|mycli)$" as $my_cli
  | "^(psql|pgcli)$" as $pg_cli
  | "pymysql|mysql\\.connector|MySQLdb|aiomysql|mysql2|(mysql|mariadb)://|jdbc:(mysql|mariadb)" as $my_drv
  | "psycopg|asyncpg|pg8000|postgres(ql)?://|jdbc:postgresql" as $pg_drv
  | ($my_drv + "|" + $pg_drv + "|sqlalchemy|create_engine|jdbc:") as $drv
  | [ pipelines
      | ([.cmds[] | program]) as $progs
      | ([.cmds[][]] + .docs) as $texts
      | ($texts | join("\n")) as $all
      | ($progs | any(test($my_cli) or test($pg_cli) or test("^usql$"))) as $is_cli
      | (($progs | any(test("^(python[0-9.]*|pypy[0-9.]*|node|nodejs|deno|bun|ruby|perl|php)$")))
          and ($all | test($drv; "i"))) as $is_drv
      | select($is_cli or $is_drv)
      | ((($progs | any(test($pg_cli))) or ($all | test($pg_drv; "i")))
          and ((($progs | any(test($my_cli))) or ($all | test($my_drv; "i"))) | not)) as $pg
      | ((if $is_cli then $texts | map(sub("^--?[A-Za-z][A-Za-z0-9-]*="; "")) else [] end)
          + (if $is_drv then [$texts[] | literals] else [] end)
          | map(strip($pg))) as $sqls
      | (["views", "routines", "triggers", "events", "parameters"]
         + (if $pg then [] else
              ["tables", "columns", "statistics", "key_column_usage", "referential_constraints",
               "table_constraints", "check_constraints", "partitions",
               "view_table_usage", "view_routine_usage"] end)
         | join("|")) as $names
      # information_schema가 테이블 한정자가 아닌 자리(USE·DB 인자)에 나오면 비한정 이름도 대상이다.
      | ($sqls | any(test("information_schema(?!\\s*\\.)"; "i"))) as $in_ctx
      | $sqls[] | split(";")[]
      | judge($names; $in_ctx)
      | ascii_upcase ]
  | first // empty
' --args ${REC[@]+"${REC[@]}"} 2>/dev/null)" || exit 0

[[ -n "$hit" ]] || exit 0

reason="[DB scan guard] information_schema.${hit}를 스키마 조건 없이 조회하면 모든 스키마를 훑습니다. 각 SELECT(서브쿼리 포함)와 UNION 분기의 WHERE 최상위에 table_schema = 'app' 같은 리터럴 조건을 OR 없이 넣고, JOIN이면 테이블마다 별칭을 붙인 조건(c.table_schema = 'app' and t.table_schema = 'app')을 넣으세요. 전체 조회가 꼭 필요하면 사용자에게 직접 실행을 요청하세요."
jq -cn --arg reason "$reason" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse", permissionDecision:"deny", permissionDecisionReason:$reason}}'
