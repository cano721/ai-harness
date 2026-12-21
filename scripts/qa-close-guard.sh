#!/usr/bin/env bash
# PreToolUse(Bash) 가드(#1317): 러너 밖에서 트래커 이슈를 완료로 바꾸는 명령을 /qa 증거 없이 실행하지 않게 한다.
# 감지는 scripts/issue-source.sh가 아는 트래커(github·jira)만: gh issue close, issue-source.sh close, Jira transitions POST 중
# 목표 statusCategory가 done인 것(GET .../transitions 한 번, --max-time 2). 증거는 qa.py board --issue-key가 남긴
# ${HARNESS_METRICS_DIR:-~/.ai-harness}/qa/index.json에서 그 키의 보드 파일이 있는지로 본다. 명령에 HM_QA_SKIP_REASON=<사유>가 있으면
# 통과시키고 qa/skips.jsonl에 남긴다. 무인 세션은 막지 않는다(러너 qa 단계가 맡는다). 끄기: HM_QA_CLOSE_GUARD=0.
# 렉서는 pr-delivery-guard.sh와 같다 — 따옴표·heredoc 안의 문자열은 호출이 아니다. 어떤 오류든 통과(fail-open)한다.
set -uo pipefail
trap 'exit 0' ERR
umask 077

[[ "${AI_HARNESS_HEADLESS:-}" != 1 && "${HM_INTERNAL_SESSION:-}" != 1 ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
input="$(cat)" || exit 0
cmd="$(jq -r '.tool_input.command // "" | if type == "array" then join(" ") else tostring end' <<<"$input" 2>/dev/null)" || exit 0

# 대부분의 Bash 호출은 여기서 끝난다.
[[ "$cmd" == *close* || "$cmd" == *transitions* ]] || exit 0

# 명령을 한 번 렉싱해 단순 명령마다 낱말을 탭으로 이은 한 줄을 낸다(앞의 VAR=값 낱말 포함, 낱말 안 제어 문자는 공백).
command_words() {
  LC_ALL=C awk '
function addc(o, s) {
  if (o == 0) return
  inw[o] = 1
  if (cl[o] < CAP) { cur[o] = cur[o] s; cl[o]++ }
  else if (!cut[o]) { cur[o] = cur[o] "\001"; cut[o] = 1 }
}
function push(t, o) {
  d++; ty[d] = t; ad[d] = 0; pq[d] = 0; own[d] = o
  if (t == "C") { own[d] = d; cur[d] = ""; inw[d] = 0; cl[d] = 0; cut[d] = 0; nw[d] = 0; rs[d] = 0; cd[d] = 0; nj[d] = 0 }
}
function nx(k,   j) {
  j = i + k
  if (j <= n) return ch[j]
  if (j == n + 1) return "\n"
  return ""
}
function endword(f,   w) {
  if (!inw[f]) return
  w = cur[f]; inw[f] = 0; cur[f] = ""; cl[f] = 0; cut[f] = 0
  if (rs[f] == 1) { rs[f] = 0; return }
  if (rs[f] == 3 || rs[f] == 4) { hn++; hd[hn] = w; hdd[hn] = (rs[f] == 4); rs[f] = 0; return }
  nw[f]++; W[f, nw[f]] = w
}
function endseg(f,   w) {
  endword(f)
  rs[f] = 0
  if (nw[f] > 0) {
    w = W[f, 1]
    if (!nj[f]) judge(f)
    if (w == "case") cd[f]++
    else if (w == "esac" && cd[f] > 0) cd[f]--
    nw[f] = 0
  }
}
function redirop(k) {
  if (inw[d] && !cut[d] && cur[d] ~ /^[0-9]+$/) { inw[d] = 0; cur[d] = ""; cl[d] = 0 }
  else endword(d)
  rs[d] = k
}
function skiphd(   k, j, s) {
  for (k = 1; k <= hn; k++) {
    for (j = ln + 1; j <= nl; j++) {
      s = L[j]
      if (hdd[k]) sub(/^\t+/, "", s)
      if (s == hd[k]) break
    }
    ln = (j <= nl) ? j : nl
  }
  hn = 0
}
function sub_open(o) {
  addc(o, "$")
  if (nx(2) == "(") { i += 2; push("R", 0) } else { i++; push("C", 0) }
}
function judge(f,   x, nwf, w, line) {
  nwf = nw[f]; line = ""
  for (x = 1; x <= nwf; x++) {
    w = W[f, x]
    gsub(/[\001-\037]/, " ", w)
    line = line (x > 1 ? "\t" : "") w
  }
  print line
}
{ L[++nl] = $0 }
END {
  CAP = 1024
  d = 0; hn = 0
  push("C", 0)
  for (ln = 1; ln <= nl; ln++) {
    n = split(L[ln], ch, "")
    for (i = 1; i <= n + 1; i++) {
      c = (i <= n) ? ch[i] : "\n"
      t = ty[d]
      if (t == "C") {
        if (c == " " || c == "\t") { endword(d); continue }
        if (c == "\n") {
          endseg(d)
          if (hn > 0) { skiphd(); i = n + 1 }
          continue
        }
        if (c == "#" && !inw[d]) { i = n; continue }
        if (c == ";" || c == "`") { endseg(d); continue }
        if (c == "&") {
          c2 = nx(1)
          if (c2 == ">") { redirop(1); i++; if (nx(1) == ">") i++; continue }
          endseg(d)
          if (c2 == "&") i++
          continue
        }
        if (c == "|") {
          endseg(d)
          c2 = nx(1)
          if (c2 == "|" || c2 == "&") i++
          continue
        }
        if (c == "<" || c == ">") {
          c2 = nx(1)
          if (c2 == "(") { addc(d, "$"); i++; push("C", 0); continue }
          if (c == "<" && c2 == "<") {
            c3 = nx(2)
            if (c3 == "<") { redirop(1); i += 2 }
            else if (c3 == "-") { redirop(4); i += 2 }
            else { redirop(3); i++ }
            continue
          }
          redirop(1)
          if (c2 == "&" || (c == ">" && (c2 == ">" || c2 == "|")) || (c == "<" && c2 == ">")) i++
          continue
        }
        if (c == "\047") { inw[d] = 1; push("S", d); continue }
        if (c == "\"") { inw[d] = 1; push("D", d); continue }
        if (c == "\\") {
          c2 = nx(1)
          if (c2 == "\n") i++
          else if (c2 != "") { addc(d, c2); i++ }
          continue
        }
        if (c == "$") {
          c2 = nx(1)
          if (c2 == "(") { sub_open(d); continue }
          if (c2 == "{") { addc(d, "$"); i++; push("P", 0); continue }
          if (c2 == "\047") { i++; inw[d] = 1; push("A", d); continue }
          if (c2 == "\"") continue
          addc(d, "$")
          continue
        }
        if (c == "(") {
          if (inw[d] && cur[d] ~ /^[A-Za-z_][A-Za-z0-9_]*[+]?=$/) { push("C", 0); nj[d] = 1; continue }
          if (!inw[d] && nw[d] == 0 && nx(1) == "(") { i++; push("R", 0); continue }
          endseg(d)
          push("C", 0)
          continue
        }
        if (c == ")") {
          endseg(d)
          if (cd[d] > 0 || d == 1) continue
          d--
          continue
        }
        addc(d, c)
        continue
      }
      if (t == "D") {
        o = own[d]
        if (c == "\"") { d--; continue }
        if (c == "\\") {
          c2 = nx(1)
          if (c2 == "\"" || c2 == "\\" || c2 == "$" || c2 == "`") { addc(o, c2); i++ }
          else if (c2 == "\n") i++
          else addc(o, "\\")
          continue
        }
        if (c == "$") {
          c2 = nx(1)
          if (c2 == "(") { sub_open(o); continue }
          if (c2 == "{") { addc(o, "$"); i++; push("P", 0); pq[d] = 1; continue }
        }
        addc(o, c)
        continue
      }
      if (t == "S") {
        if (c == "\047") d--
        else addc(own[d], c)
        continue
      }
      if (t == "P") {
        if (c == "}") { d--; continue }
        if (c == "\\") { i++; continue }
        if (c == "\047" && !pq[d]) { push("S", 0); continue }
        if (c == "\"") { push("D", 0); continue }
        if (c == "$") {
          c2 = nx(1)
          if (c2 == "{") { i++; push("P", 0); pq[d] = pq[d - 1]; continue }
          if (c2 == "(") { sub_open(0); continue }
        }
        continue
      }
      if (t == "A") {
        o = own[d]
        if (c == "\\") {
          addc(o, c)
          c2 = nx(1)
          if (c2 != "") { addc(o, c2); i++ }
        } else if (c == "\047") d--
        else addc(o, c)
        continue
      }
      if (t == "R") {
        if (c == "(") ad[d]++
        else if (c == ")") {
          if (ad[d] > 0) ad[d]--
          else { if (nx(1) == ")") i++; d-- }
        }
        else if (c == "\\") i++
        else if (c == "$" && nx(1) == "(") sub_open(0)
        continue
      }
    }
  }
  for (f = d; f >= 1; f--) if (ty[f] == "C") endseg(f)
}
'
}

# 오래 걸리지 않게 64KB(65536바이트)를 넘는 명령은 보지 않는다(fail-open).
size="$(printf '%s' "$cmd" | wc -c)"
(( size <= 65536 )) || exit 0
calls="$(command_words <<<"$cmd")" || exit 0
[[ -n "$calls" ]] || exit 0

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HM_DATA_DIR="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}"
# 설정은 hm_load_config로 읽는다. 데이터 폴더가 아직 없으면 읽을 설정도 없다 — lib.sh가 폴더를 만들지 않게 그때는 source하지 않는다.
if [[ -e "$HM_DATA_DIR/config" || -d "$HM_DATA_DIR/events" ]]; then
  # shellcheck source=scripts/lib.sh
  source "$DIR/lib.sh" 2>/dev/null || exit 0
fi
[[ "${HM_QA_CLOSE_GUARD:-1}" != 0 ]] || exit 0

cwd="$(jq -r '.tool_input.cwd // .cwd // ""' <<<"$input" 2>/dev/null)" || exit 0
[[ -n "$cwd" ]] || cwd="$PWD"

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

origin_repo() { # → cwd 저장소 origin의 owner/repo(소문자). 네트워크를 쓰지 않는다
  local url
  url="$(git -C "$cwd" remote get-url origin 2>/dev/null)" || return 1
  url="${url%/}"; url="${url%.git}"
  [[ "$url" =~ [:/]([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)$ ]] || return 1
  lower "${BASH_REMATCH[1]}"
}

issue_key() { # ref [owner/repo] → 인덱스 키(Jira 대문자 KEY-N · GitHub 소문자 owner/repo#N). 못 정하면 1
  local ref="$1" repo="${2:-}"
  if [[ "$ref" =~ ^https?://[^/]+/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/issues/([0-9]+)/?$ ]]; then
    printf '%s#%s' "$(lower "${BASH_REMATCH[1]}")" "${BASH_REMATCH[2]}"
  elif [[ "$ref" =~ ^([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)#([0-9]+)$ ]]; then
    printf '%s#%s' "$(lower "${BASH_REMATCH[1]}")" "${BASH_REMATCH[2]}"
  elif [[ "$ref" =~ ^https?://[^/]+/browse/([A-Za-z][A-Za-z0-9_]*-[0-9]+)/?$ ]]; then
    upper "${BASH_REMATCH[1]}"
  elif [[ "$ref" =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]]; then
    upper "$ref"
  elif [[ "$ref" =~ ^#?([0-9]+)$ ]]; then
    [[ -n "$repo" ]] || repo="$(origin_repo)" || return 1
    printf '%s#%s' "$(lower "$repo")" "${BASH_REMATCH[1]}"
  else
    return 1
  fi
}

secret() { # KEY → 프로세스 환경 → secrets.env(issue-source.sh와 같은 `export KEY='값'` 줄, source하지 않는다)
  local v="${!1:-}" line re="^export $1='(.*)'\$" q="'"
  if [[ -z "$v" && -f "$HM_DATA_DIR/secrets.env" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ $re ]] || continue
      v="${BASH_REMATCH[1]}"; v="${v//$q\\$q$q/$q}"
      break
    done <"$HM_DATA_DIR/secrets.env"
  fi
  printf '%s' "$v"
}

jira_to_done() { # url key transition-id → 그 전환의 목표 statusCategory가 done이면 0. 조회 실패·판정 불가는 1(통과)
  local base="${1%%/rest/api/*}" ver="" user token resp cat name
  [[ "$1" =~ /rest/api/([0-9]+)/ ]] && ver="${BASH_REMATCH[1]}"
  # "$JIRA_URL/rest/..."처럼 환경변수로 시작하는 주소는 이 프로세스 환경에서 읽는다.
  if [[ "$base" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(.*)$ ]]; then
    name="${BASH_REMATCH[1]}"
    base="${!name:-}${BASH_REMATCH[2]}"
  fi
  [[ "$base" =~ ^https?://[^[:space:]]+$ && -n "$ver" ]] || return 1
  user="$(secret ATLASSIAN_USER)"; token="$(secret ATLASSIAN_API_TOKEN)"
  [[ -n "$user" && -n "$token" ]] || return 1
  # 자격증명은 argv에 싣지 않고 curl 설정(stdin)으로 넘긴다.
  resp="$(printf 'user = "%s"\n' "$(printf '%s:%s' "$user" "$token" | sed 's/[\\"]/\\&/g')" \
    | curl -sS --max-time 2 -K - -H 'Accept: application/json' "${base%/}/rest/api/$ver/issue/$2/transitions" 2>/dev/null)" || return 1
  cat="$(jq -r --arg id "$3" 'first((.transitions // [])[] | select((.id | tostring) == $id) | .to.statusCategory.key) // ""' <<<"$resp" 2>/dev/null)" || return 1
  [[ "$cat" == "done" ]]
}

# 단순 명령마다 완료 전환이면 "<kind>\t<key>"를 targets에 모은다. HM_QA_SKIP_REASON=<사유> 낱말은 어디에 있든 사유로 읽는다.
targets="" reason=""
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  w=()
  IFS=$'\t' read -r -a w <<<"$line"
  n=${#w[@]}
  x=0
  while ((x < n)) && [[ "${w[x]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    [[ "${w[x]}" != HM_QA_SKIP_REASON=* ]] || reason="${w[x]#HM_QA_SKIP_REASON=}"
    x=$((x + 1))
  done
  for ((k = x; k < n; k++)); do
    [[ "${w[k]}" != HM_QA_SKIP_REASON=* ]] || reason="${w[k]#HM_QA_SKIP_REASON=}"
  done
  ((x < n)) || continue
  prog="${w[x]##*/}"
  case "$prog" in
    gh)
      # gh [-R r] issue [-R r] close <ref> [--repo r] [-c 코멘트] [-r 사유]
      repo="" ref="" stage=0
      for ((k = x + 1; k < n; k++)); do
        a="${w[k]}"
        case "$a" in
          -R|--repo) k=$((k + 1)); repo="${w[k]:-}"; continue ;;
          --repo=*) repo="${a#--repo=}"; continue ;;
          -c|--comment|-r|--reason|--hostname) k=$((k + 1)); continue ;;
          -*) continue ;;
        esac
        if ((stage == 0)); then [[ "$a" == issue ]] || break; stage=1
        elif ((stage == 1)); then [[ "$a" == close ]] || break; stage=2
        elif [[ -z "$ref" ]]; then ref="$a"
        fi
      done
      if ((stage != 2)) || [[ -z "$ref" ]]; then continue; fi
      [[ -z "$repo" || "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || repo="${repo#*/}"
      key="$(issue_key "$ref" "$repo")" || continue
      targets+="gh issue close"$'\t'"$key"$'\n' ;;
    curl)
      url="" post="" body=""
      for ((k = x + 1; k < n; k++)); do
        a="${w[k]}"
        case "$a" in
          -X|--request) k=$((k + 1)); if [[ "$(upper "${w[k]:-}")" == POST ]]; then post=1; fi ;;
          -XPOST|--request=POST|--request=post) post=1 ;;
          -d|--data|--data-raw|--data-binary|--data-ascii|--json) k=$((k + 1)); body="${w[k]:-}"; post=${post:-1} ;;
          --data=*|--data-raw=*|--data-binary=*|--json=*) body="${a#*=}"; post=${post:-1} ;;
          -d*) body="${a#-d}"; post=${post:-1} ;;
          *) [[ "$a" != *"/rest/api/"*"/issue/"*"/transitions"* ]] || url="$a" ;;
        esac
      done
      [[ -n "$post" && -n "$url" ]] || continue
      [[ "$url" =~ /rest/api/[0-9]+/issue/([A-Za-z][A-Za-z0-9_]*-[0-9]+)/transitions ]] || continue
      key="$(upper "${BASH_REMATCH[1]}")"
      [[ "$body" =~ \"id\"[[:space:]]*:[[:space:]]*\"?([0-9]+) ]] || continue
      jira_to_done "$url" "$key" "${BASH_REMATCH[1]}" || continue
      targets+="jira transition"$'\t'"$key"$'\n' ;;
    *)
      # bash path/issue-source.sh close <ref> · path/issue-source.sh close <ref>
      for ((k = x; k < n; k++)); do
        [[ "${w[k]##*/}" == issue-source.sh ]] || continue
        [[ "${w[k + 1]:-}" == close && -n "${w[k + 2]:-}" ]] || break
        key="$(issue_key "${w[k + 2]}")" || break
        targets+="issue-source close"$'\t'"$key"$'\n'
        break
      done ;;
  esac
done <<<"$calls"
[[ -n "$targets" ]] || exit 0

has_evidence() { # key → index.json에 그 키 항목이 있고 보드 파일이 있으면 0
  local board
  [[ -f "$HM_DATA_DIR/qa/index.json" ]] || return 1
  while IFS= read -r board; do
    [[ -z "$board" || ! -f "$board" ]] || return 0
  done <<<"$(jq -r --arg k "$1" '(.entries // [])[]? | select(.key == $k) | .board // empty' "$HM_DATA_DIR/qa/index.json" 2>/dev/null)"
  return 1
}

blocked=""
while IFS=$'\t' read -r kind key; do
  [[ -n "$key" ]] || continue
  has_evidence "$key" && continue
  if [[ "$reason" =~ [^[:space:]] ]]; then
    mkdir -p "$HM_DATA_DIR/qa" 2>/dev/null || continue
    jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg k "$key" --arg r "$reason" --arg c "$kind" \
      '{at: $at, key: $k, reason: $r, command_kind: $c}' >>"$HM_DATA_DIR/qa/skips.jsonl" 2>/dev/null || true
    continue
  fi
  blocked+="${blocked:+, }$key"
done <<<"$targets"
[[ -n "$blocked" ]] || exit 0

cat >&2 <<MSG
[QA guard] 이슈 ${blocked}를 완료로 바꾸기 전에 /qa 증거가 필요합니다(${HM_DATA_DIR}/qa/index.json에 이 키의 보드가 없음).
- /qa로 검증하고 보드를 만들 때 키를 잇습니다: python3 <ai-harness>/scripts/qa.py board --dir <작업 폴더> --issues <작업 폴더>/issues.json --issue-key <키>
- 화면·동작 변경이 없는 이슈면 HM_QA_SKIP_REASON="<사유>"를 명령 앞에 붙여 다시 시도합니다(사유는 qa/skips.jsonl에 남습니다).
- 가드 끄기: ~/.ai-harness/config에 HM_QA_CLOSE_GUARD=0
MSG
exit 2
