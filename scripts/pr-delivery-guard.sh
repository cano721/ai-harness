#!/usr/bin/env bash
# PreToolUse(Bash) 가드(#701): 개인 자동화 단계가 merge·deploy인 저장소에서 러너 밖 gh pr create를 막고 /review로 이어 가게 한다.
# 러너 밖에서 연 PR은 병합 없이 끝난다(#693). 병합 경로는 러너 merge 노드 하나다 — review 워크플로가 현재 작업 브랜치를 검토한 뒤 PR·병합까지 잇는다.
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

unquote() { # word → 감싼 따옴표를 벗긴다
  local w="$1"
  w="${w#[\"\']}"
  w="${w%[\"\']}"
  printf '%s' "$w"
}

# 조각 하나가 gh [전역 옵션] pr [옵션] create 인가.
is_pr_create() { # segment
  local -a words=()
  local i=0 n w
  read -r -a words <<<"$1"
  n=${#words[@]}
  # 명령 앞 변수 대입(FOO=bar)은 건너뛴다.
  while ((i < n)) && [[ "${words[i]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do i=$((i + 1)); done
  ((i < n)) || return 1
  w="$(unquote "${words[i]}")"
  [[ "$w" == gh || "$w" == */gh ]] || return 1
  i=$((i + 1))
  while ((i < n)); do
    case "${words[i]}" in
      -R | --repo | --hostname) i=$((i + 2)) ;;
      -*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  ((i < n)) && [[ "$(unquote "${words[i]}")" == pr ]] || return 1
  i=$((i + 1))
  while ((i < n)); do
    case "${words[i]}" in
      -R | --repo) i=$((i + 2)) ;;
      -*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  ((i < n)) && [[ "$(unquote "${words[i]}")" == create ]]
}

# ; && || | & 줄바꿈으로 나눈다.
segments="$cmd"
segments="${segments//&&/$'\n'}"
segments="${segments//||/$'\n'}"
segments="${segments//;/$'\n'}"
segments="${segments//|/$'\n'}"
segments="${segments//&/$'\n'}"
hit=""
while IFS= read -r seg; do
  [[ "$seg" == *gh* && "$seg" == *create* ]] || continue
  if is_pr_create "$seg"; then hit=1; break; fi
done <<<"$segments"
[[ -n "$hit" ]] || exit 0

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

cat >&2 <<EOF
[PR delivery guard] 이 저장소(${key})는 개인 자동화 단계가 ${level}이라 병합은 워크플로 러너가 맡습니다. 러너 밖에서 gh pr create로 연 PR은 병합 없이 끝납니다.
- 변경을 커밋한 뒤 /review(review 워크플로)로 이어 가면 리뷰·PR·원격 CI·병합·병합 뒤 검증까지 합니다.
- PR만 필요하면 보드 하네스 설정에서 이 저장소 단계를 pr로 바꿉니다(HM_DELIVERY_LEVEL_REPOS에 ${key}=pr).
- 가드 끄기: ~/.ai-harness/config에 HM_PR_DELIVERY_GUARD=0
EOF
exit 2
