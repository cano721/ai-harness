#!/usr/bin/env bash
# 프레임워크 함정 감지(#885, #858 하위 1). 읽기 전용 스캐너라 파일을 쓰지 않는다.
#   framework-traps.sh --root <dir> : 감지한 함정을 [{id, file}] JSON 배열로 낸다(id·file 순 정렬, 없으면 []).
# 함정 정의는 함정마다 JSON 하나(scripts/framework-traps/<id>.json, HM_FRAMEWORK_TRAPS_DIR로 바꿀 수 있다)이고
# detect.kind로 감지기를 고른다. 지금 감지기는 bean 하나다: detect.paths(모듈 하위 */<path> 포함) 아래 detect.extensions 파일에서
# @Bean 선언 하나(주석 묶음·시그니처·다음 @Bean까지의 본문)를 단위로, detect.type을 반환·생성하고 when_any
# (primary = @Primary, name:<이름> = 빈 이름)를 하나라도 만족하면 감지한다. 줄·정규식 휴리스틱이고 완전한 파서가 아니다.
# convention·review_check 문구는 harness-init §4(처음 생성할 때)와 harness-sync-state.sh plan(framework_trap 제안)이 쓴다(#886).
set -euo pipefail

usage() {
  printf 'usage: %s --root <dir>\n' "$0" >&2
  exit 2
}

root=""
(($#)) || usage
while (($#)); do
  case "$1" in
    --root) (($# >= 2)) || usage; root="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$root" && -d "$root" ]] || usage
root="$(cd "$root" && pwd -P)"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
traps_dir="${HM_FRAMEWORK_TRAPS_DIR:-$DIR/framework-traps}"

# 파일 하나 단위로 @Bean 선언을 나눠 판정하고, 감지한 파일의 상대 경로를 한 번씩 낸다.
# 입력 파일은 root 기준 ./ 상대 경로다. -v type, primary(1|0), names(공백 구분 빈 이름).
# shellcheck disable=SC2016  # awk 프로그램이라 $는 셸이 아니라 awk 필드다
BEAN_AWK='
function ws(c) { return c == " " || c == "\t" || c == "\r" || c == "\n" }
# 주석을 지운다. 문자열·문자 리터럴 안의 // /* 는 그대로 둔다.
function strip_comments(s,   out, i, n, rest, c, d, q, j, e) {
  out = ""; n = length(s); i = 1
  while (i <= n) {
    rest = substr(s, i)
    if (!match(rest, /["\047\/]/)) { out = out rest; break }
    out = out substr(rest, 1, RSTART - 1); i += RSTART - 1; c = substr(s, i, 1)
    if (c == "\"" || c == "\047") {
      q = c; j = i + 1
      while (j <= n) { d = substr(s, j, 1); if (d == "\\") { j += 2; continue } if (d == q || d == "\n") break; j++ }
      out = out substr(s, i, j - i + 1); i = j + 1; continue
    }
    d = substr(s, i + 1, 1)
    if (d == "/") { e = index(substr(s, i), "\n"); i = e ? i + e - 1 : n + 1; continue }
    if (d == "*") { e = index(substr(s, i + 2), "*/"); out = out " "; i = e ? i + e + 3 : n + 1; continue }
    out = out c; i++
  }
  return out
}
# s의 q 위치 여는 괄호에 맞는 닫는 괄호 위치(없으면 길이).
function close_paren(s, q,   d, n, j, c) {
  d = 0; n = length(s)
  for (j = q; j <= n; j++) {
    c = substr(s, j, 1)
    if (c == "\"") { j++; while (j <= n && substr(s, j, 1) != "\"") { if (substr(s, j, 1) == "\\") j++; j++ } continue }
    if (c == "(") d++
    else if (c == ")") { d--; if (d == 0) return j }
  }
  return n
}
# 맨 앞 값("..." 또는 {...}·[...] 배열)을 떼어 낸다.
function lead_value(s,   c, e) {
  sub(/^[ \t\r\n]+/, "", s); c = substr(s, 1, 1)
  if (c == "\"") { return match(s, /^"[^"]*"/) ? substr(s, 1, RLENGTH) : s }
  if (c == "{") { e = index(s, "}"); return e ? substr(s, 1, e) : s }
  if (c == "[") { e = index(s, "]"); return e ? substr(s, 1, e) : s }
  return ""
}
# @Bean 인자에서 빈 이름들(위치 인자 또는 name=·value=)을 " a b" 꼴로.
function bean_names(args,   v, out) {
  v = lead_value(args)
  if (v == "" && match(" " args, /[^A-Za-z0-9_](name|value)[ \t\r\n]*=/)) v = lead_value(substr(args, RSTART + RLENGTH - 1))
  out = ""
  while (match(v, /"[^"]*"/)) { out = out " " substr(v, RSTART + 1, RLENGTH - 2); v = substr(v, RSTART + RLENGTH) }
  return out
}
function has_word(s, w) { return match(" " s " ", "[^A-Za-z0-9_]" w "[^A-Za-z0-9_]") }
function analyze(file, src,   t, n, pos, rest, gs, p, nm, q, args, hasargs, isbean, prim, K, bs, be, bp, ba, bh, e, k, body, mname, mstart, popen, pre, after, hit, names, i, cnt, arr) {
  t = strip_comments(src); n = length(t); pos = 1; K = 0
  while (pos <= n) {
    rest = substr(t, pos)
    if (!match(rest, /@[A-Za-z_][A-Za-z0-9_.]*/)) break
    gs = pos + RSTART - 1; p = gs; isbean = 0; prim = 0; args = ""; hasargs = 0
    # 공백만 사이에 둔 연속 주석(annotation)을 한 묶음으로 본다.
    while (match(substr(t, p), /^@[A-Za-z_][A-Za-z0-9_.]*/)) {
      nm = substr(t, p + 1, RLENGTH - 1); p += RLENGTH; sub(/.*\./, "", nm)
      q = p; while (ws(substr(t, q, 1))) q++
      if (substr(t, q, 1) == "(") { e = close_paren(t, q); if (nm == "Bean") { args = substr(t, q + 1, e - q - 1); hasargs = 1 } p = e + 1 }
      if (nm == "Bean") isbean = 1
      if (nm == "Primary") prim = 1
      q = p; while (ws(substr(t, q, 1))) q++
      if (substr(t, q, 1) != "@") break
      p = q
    }
    if (isbean) { K++; bs[K] = gs; be[K] = p; bp[K] = prim; ba[K] = args; bh[K] = hasargs }
    pos = p > gs ? p : gs + 1
  }
  for (k = 1; k <= K; k++) {
    body = substr(t, be[k], (k < K ? bs[k + 1] : n + 1) - be[k])
    mname = ""; pre = body; after = ""
    if (match(body, /[A-Za-z_][A-Za-z0-9_]*[ \t\r\n]*\(/)) {
      mstart = RSTART; popen = RSTART + RLENGTH - 1
      mname = substr(body, RSTART, RLENGTH); sub(/[ \t\r\n]*\($/, "", mname)
      pre = substr(body, 1, mstart - 1)
      after = substr(body, close_paren(body, popen) + 1)
    }
    # 반환 타입(Java 앞자리, Kotlin ": Type") 또는 본문의 Type( / new Type( 생성.
    hit = has_word(pre, type) \
      || match(after, "^[ \t\r\n]*:[ \t\r\n]*([A-Za-z0-9_]+\\.)*" type "([^A-Za-z0-9_]|$)") \
      || match(" " body, "[^A-Za-z0-9_]" type "[ \t\r\n]*\\(")
    if (!hit) continue
    if (primary && bp[k]) { print substr(file, 3); return }
    names = bh[k] ? bean_names(ba[k]) : ""
    if (names == "") names = " " mname
    cnt = split(names, arr, " ")
    for (i = 1; i <= cnt; i++) if (arr[i] != "" && index(" " want " ", " " arr[i] " ")) { print substr(file, 3); return }
  }
}
FNR == 1 { if (NR > 1) analyze(prev, text); prev = FILENAME; text = "" }
{ text = text $0 "\n" }
END { if (NR > 0) analyze(prev, text) }
'

# root 아래(숨김·node_modules 제외)에서 경로에 <path>/ 구간이 있고 확장자가 맞는 파일을 ./ 상대 경로로.
source_files() { # "paths..." "exts..."
  (cd "$root" && find . -mindepth 1 \( -name '.*' -o -name node_modules \) -prune -o -type f -print) \
    | awk -v paths="$1" -v exts="$2" '
        BEGIN { np = split(paths, P, " "); ne = split(exts, E, " ") }
        {
          rel = substr($0, 2); ok = 0
          for (i = 1; i <= np; i++) if (index(rel, "/" P[i] "/")) ok = 1
          if (!ok) next
          for (i = 1; i <= ne; i++) if (length(rel) > length(E[i]) + 1 && substr(rel, length(rel) - length(E[i])) == "." E[i]) { print; next }
        }'
}

detect_bean() { # def-file id
  local def="$1" id="$2" type paths exts cond primary=0 names="" files cands
  type="$(jq -r '.detect.type // empty' "$def")"
  [[ "$type" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { printf 'framework-traps: %s: detect.type이 식별자가 아니다\n' "$def" >&2; return 0; }
  paths="$(jq -r '(.detect.paths // []) | join(" ")' "$def")"
  exts="$(jq -r '(.detect.extensions // []) | join(" ")' "$def")"
  while IFS= read -r cond; do
    case "$cond" in
      "") ;;
      primary) primary=1 ;;
      name:*) names="$names ${cond#name:}" ;;
      *) printf 'framework-traps: %s: 모르는 when_any 조건 %s\n' "$def" "$cond" >&2 ;;
    esac
  done <<<"$(jq -r '(.detect.when_any // [])[]' "$def")"
  files="$(source_files "$paths" "$exts")"
  [[ -n "$files" ]] || return 0
  cands="$(cd "$root" && tr '\n' '\0' <<<"$files" | xargs -0 grep -l -F -w -- "$type" || true)"
  [[ -n "$cands" ]] || return 0
  (cd "$root" && tr '\n' '\0' <<<"$cands" | xargs -0 awk -v type="$type" -v primary="$primary" -v want="$names" "$BEAN_AWK") \
    | while IFS= read -r file; do printf '%s\t%s\n' "$id" "$file"; done
}

scan_traps() {
  local def id kind
  for def in "$traps_dir"/*.json; do
    [[ -f "$def" ]] || continue
    id="$(jq -r '.id // empty' "$def")"
    [[ -n "$id" ]] || { printf 'framework-traps: %s: id가 없다\n' "$def" >&2; continue; }
    kind="$(jq -r '.detect.kind // empty' "$def")"
    case "$kind" in
      bean) detect_bean "$def" "$id" ;;
      *) printf 'framework-traps: %s: 모르는 detect.kind %s\n' "$def" "$kind" >&2 ;;
    esac
  done
}

results="$(scan_traps)"

printf '%s\n' "$results" | LC_ALL=C sort -u \
  | jq -cR -s 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], file: .[1]})'
