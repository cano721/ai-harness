#!/usr/bin/env bash
# PreToolUse(Bash) 가드(#701): 개인 자동화 단계가 merge·deploy인 저장소에서 러너 밖 gh pr create를 막고 /review로 이어 가게 한다.
# 러너 밖에서 연 PR은 병합 없이 끝난다(#693). 병합 경로는 러너 merge 노드 하나다 — review 워크플로가 현재 작업 브랜치를 검토한 뒤 PR·병합까지 잇는다.
# 예외 둘: release_policy의 동기화 쌍(--base <source> --head <base>)과 heredoc 본문·따옴표 인자 안의 문자열(실행되지 않는다).
# 기본 켬, 끄기: HM_PR_DELIVERY_GUARD=0. 판정 기준은 docs/guards-and-data.md "PR delivery guard". 어떤 오류든 통과(fail-open)한다.
set -uo pipefail
trap 'exit 0' ERR

# 러너·무인 실행(harvest-auto·autofix-auto·auto-merge 등)이 띄운 세션은 막지 않는다 — 러너 publish 노드가 바로 이 명령을 쓴다.
[[ "${AI_HARNESS_HEADLESS:-}" != 1 && "${HM_INTERNAL_SESSION:-}" != 1 ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
input="$(cat)" || exit 0
cmd="$(jq -r '.tool_input.command // "" | if type == "array" then join(" ") else tostring end' <<<"$input" 2>/dev/null)" || exit 0

# 대부분의 Bash 호출은 여기서 끝난다.
[[ "$cmd" == *gh* && "$cmd" == *pr* && "$cmd" == *create* ]] || exit 0

# 명령을 한 번 렉싱해 gh pr create 호출마다 "base<TAB>head" 한 줄을 낸다. 글자 순회는 bash 3.2에서 느려 awk 한 번으로 한다.
# 따옴표·heredoc·$(…)·주석을 알아야 해서 문자열 치환 분할로는 인자 안 문자열과 실제 호출을 가를 수 없다.
detect_pr_creates() {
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
function judge(f,   x, w, k, a, p, s, rl, v, nm, eq, hasv, nwf, base, head) {
  nwf = nw[f]; x = 1
  while (x <= nwf && W[f, x] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) x++
  if (x > nwf) return
  w = W[f, x]
  if (!(w == "gh" || (length(w) >= 3 && substr(w, length(w) - 2) == "/gh"))) return
  x++
  while (x <= nwf) {
    w = W[f, x]
    if (w == "-R" || w == "--repo" || w == "--hostname") x += 2
    else if (substr(w, 1, 1) == "-") x++
    else break
  }
  if (x > nwf || W[f, x] != "pr") return
  x++
  while (x <= nwf) {
    w = W[f, x]
    if (w == "-R" || w == "--repo") x += 2
    else if (substr(w, 1, 1) == "-") x++
    else break
  }
  if (x > nwf || W[f, x] != "create") return
  base = ""; head = ""
  k = x + 1
  while (k <= nwf) {
    a = W[f, k]
    if (a == "--") break
    if (substr(a, 1, 2) == "--") {
      nm = substr(a, 3); eq = index(nm, "="); hasv = 0; v = ""
      if (eq > 0) { v = substr(nm, eq + 1); nm = substr(nm, 1, eq - 1); hasv = 1 }
      if (index(LONGV, " " nm " ") > 0) {
        if (!hasv) { k++; v = (k <= nwf) ? W[f, k] : "" }
        if (nm == "base") base = v
        else if (nm == "head") head = v
      }
    } else if (substr(a, 1, 1) == "-" && length(a) > 1) {
      rl = length(a)
      for (p = 2; p <= rl; p++) {
        s = substr(a, p, 1)
        if (index("BHtbFlmpraTR", s) > 0) {
          if (rl - p + 1 > 2 && substr(a, p + 1, 1) == "=") v = substr(a, p + 2)
          else if (rl - p + 1 > 1) v = substr(a, p + 1)
          else { k++; v = (k <= nwf) ? W[f, k] : "" }
          if (s == "B") base = v
          else if (s == "H") head = v
          break
        }
      }
    }
    k++
  }
  gsub(/[^ -~]/, "?", base); gsub(/[^ -~]/, "?", head)
  printf "%s\t%s\n", base, head
}
{ L[++nl] = $0 }
END {
  CAP = 1024
  LONGV = " title body body-file base head label milestone project reviewer assignee template repo recover "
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
calls="$(detect_pr_creates <<<"$cmd")" || exit 0
[[ -n "$calls" ]] || exit 0

# 설정은 다른 HM_* 값처럼 hm_load_config로 읽는다 — config를 셸로 실행하지 않는다.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh" 2>/dev/null || exit 0
[[ "${HM_PR_DELIVERY_GUARD:-1}" != 0 ]] || exit 0

cwd="$(jq -r '.tool_input.cwd // .cwd // ""' <<<"$input" 2>/dev/null)" || exit 0
[[ -n "$cwd" ]] || cwd="$PWD"
root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || exit 0
[[ -n "$root" ]] || exit 0

# 이어 갈 러너 경로(review 전달 단계)가 있는 저장소만 막는다. 없으면 PR을 만들 다른 길이 없다.
[[ -f "$root/.ai-harness/workflows/workflow-driver.sh" ]] || exit 0
jq -e '.nodes | has("publish")' "$root/.ai-harness/workflows/review-graph.json" >/dev/null 2>&1 || exit 0

# project key: 러너 project_key()와 같은 순서 — harness.json project_id → origin URL 끝 이름 → git common dir 이름 → 루트 디렉터리 이름.
key=""
[[ ! -f "$root/.ai-harness/harness.json" ]] || key="$(jq -r '.project_id // empty' "$root/.ai-harness/harness.json" 2>/dev/null || true)"
if [[ -z "$key" ]]; then
  key="$(git -C "$root" remote get-url origin 2>/dev/null || true)"
  key="${key%/}"; key="${key##*/}"; key="${key##*:}"; key="${key%.git}"
fi
if [[ -z "$key" ]]; then
  common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  [[ "${common##*/}" != .git ]] || { key="${common%/.git}"; key="${key##*/}"; }
fi
key="${key:-${root##*/}}"

# 단계: 러너 delivery_level()과 같은 순서 — HM_DELIVERY_LEVEL_REPOS의 <key>=<값>(쉼표·공백 구분, 같은 키는 마지막 값) → HM_DELIVERY_LEVEL.
level=""
entries=()
IFS=$', \t' read -r -a entries <<<"${HM_DELIVERY_LEVEL_REPOS:-}"
for entry in "${entries[@]+"${entries[@]}"}"; do
  [[ "$entry" == *=* && "${entry%%=*}" == "$key" ]] || continue
  level="${entry#*=}"
done
[[ -n "$level" ]] || level="${HM_DELIVERY_LEVEL:-}"
[[ "$level" == merge || "$level" == deploy ]] || exit 0

# 릴리스 뒤 동기화 PR(release_policy의 source ← base)만 연다면 통과한다. 모든 호출이 그 쌍과 정확히 같아야 하고, 정책을 못 읽으면 예외 없음.
hj="$root/.ai-harness/harness.json"
if [[ -f "$hj" && "$(jq -r '.release_policy | type' "$hj" 2>/dev/null || true)" == object ]]; then
  rp_base="$(jq -r '.release_policy.base // "" | tostring' "$hj" 2>/dev/null || true)"
  rp_source="$(jq -r '.release_policy.source // "" | tostring' "$hj" 2>/dev/null || true)"
  want="${rp_source:-develop}"$'\t'"${rp_base:-main}"
  all_sync=1
  while IFS= read -r line; do
    [[ "$line" == "$want" ]] || { all_sync=0; break; }
  done <<<"$calls"
  if [[ "$all_sync" == 1 ]]; then exit 0; fi
fi

cat >&2 <<EOF
[PR delivery guard] 이 저장소(${key})는 개인 자동화 단계가 ${level}이라 병합은 워크플로 러너가 맡습니다. 러너 밖에서 gh pr create로 연 PR은 병합 없이 끝납니다.
- 변경을 커밋한 뒤 /review(review 워크플로)로 이어 가면 리뷰·PR·원격 CI·병합·병합 뒤 검증까지 합니다.
- PR만 필요하면 보드 하네스 설정에서 이 저장소 단계를 pr로 바꿉니다(HM_DELIVERY_LEVEL_REPOS에 ${key}=pr).
- 가드 끄기: ~/.ai-harness/config에 HM_PR_DELIVERY_GUARD=0
EOF
exit 2
