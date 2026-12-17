#!/usr/bin/env bash
# shellcheck disable=SC2034  # source되는 공용 변수
# 공용: 데이터 디렉토리·설정 결정. 스크립트는 플러그인에, 데이터는 홈에.
# 도구 중립 경로 — Claude/Codex 어느 쪽 사용자든 자기 도구 폴더 밖(~/.ai-harness)에 쌓인다.
umask 077
# 문자열 비교·정렬은 바이트 순서로 한다(#1108): macOS 27의 en_US.UTF-8 정렬 규칙은 서로 다른 한글 문자열을 같게
# 비교해 awk ==·sort가 깨진다. 글자 처리(LC_CTYPE)는 그대로 두고 LC_COLLATE만 C로 — LC_ALL이 있으면 그 값을 항목별로 옮긴다.
if [[ -n "${LC_ALL:-}" ]]; then
  export LANG="$LC_ALL" LC_CTYPE="$LC_ALL" LC_MESSAGES="$LC_ALL" LC_NUMERIC="$LC_ALL" LC_TIME="$LC_ALL" LC_MONETARY="$LC_ALL"
  unset LC_ALL
fi
export LC_COLLATE=C
# v4 정정: Claude·Codex doc_read가 셸 명령의 읽기 동사 구간만 센다(scripts/doc-read.jq, #139).
# backfill이 .v가 다른 기존 이벤트를 다시 추출해 부풀려진 doc_read를 고친다.
HM_EVENT_VERSION=4
HM_DATA_DIR="${HARNESS_METRICS_DIR:-$HOME/.ai-harness}"
HM_CLAUDE_PROJECTS_DIR="${HARNESS_CLAUDE_PROJECTS_DIR:-$HOME/.claude/projects}"
# 구 경로 자동 마이그레이션 (구버전 순서대로)
if [[ ! -e "$HM_DATA_DIR" ]]; then
  for old in "$HOME/.claude/ai-harness" "$HOME/.claude/harness-metrics"; do
    [[ -d "$old" ]] && { mv "$old" "$HM_DATA_DIR"; break; }
  done
fi
# source마다 mkdir·chmod 두 번 exec하지 않게 없을 때만 만든다(#1063).
if [[ ! -d "$HM_DATA_DIR/events" ]]; then
  mkdir -p "$HM_DATA_DIR/events"
  chmod 700 "$HM_DATA_DIR" "$HM_DATA_DIR/events" 2>/dev/null || true
fi

# 사용자 설정 (있으면 로드): HM_ISSUE_RE 등 override 가능
# 셸로 source하지 않고 HM_·HARNESS_ 변수의 KEY=VALUE만 읽는다. 이 파일이 바뀌어도(예: 자동 실행 중인
# 에이전트) 이후 모든 스크립트에서 임의 코드가 돌지 않게. 값은 따옴표로 감싸거나, 공백 전까지(줄 끝 # 주석 허용).
hm_load_config() {
  local file="$1" line="" key="" value="" re_quoted='^"([^"]*)"' re_single="^'([^']*)'"
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?((HM|HARNESS)_[A-Z0-9_]*)=(.*)$ ]] || continue
    key="${BASH_REMATCH[2]}"
    value="${BASH_REMATCH[4]}"
    if [[ "$value" =~ $re_quoted || "$value" =~ $re_single ]]; then
      value="${BASH_REMATCH[1]}"
    else
      value="${value%%[[:space:]]*}"
    fi
    printf -v "$key" '%s' "$value"
    export "${key?}"
  done <"$file"
}
hm_load_config "$HM_DATA_DIR/config"

# 이슈 트래커 키 패턴 (Jira 등). 필요 시 config에서 좁혀서 override (예: "(NJ|JDA|OP)-[0-9]+")
# 기본: 대문자 2자 이상 프리픽스 — 1자 허용 시 본문 속 정규식 텍스트([A-Z0-9]+ 등)를 오인함
# 주의: ${VAR:-기본값} 안에 {2,}를 넣으면 안의 `}`가 확장을 조기 종료시켜 패턴이 찢어진다 (실측) → if 할당
if [[ -z "${HM_ISSUE_RE:-}" ]]; then
  HM_ISSUE_RE='[A-Z]{2,}[0-9]*-[0-9]+'
fi

# OS 호환 헬퍼 (macOS=BSD / Linux=GNU)
# 순서 주의: GNU 먼저 — BSD에서 `stat -c`는 깨끗이 실패하지만, GNU에서 `stat -f %m`은
# exit 1이면서도 stdout에 파일시스템 정보를 뱉어 출력을 오염시킨다 (실측).
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
filesize() { stat -c %s "$1" 2>/dev/null || stat -f %z "$1" 2>/dev/null; }
filemode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1" 2>/dev/null; }
days_ago_iso() { date -u -d "$1 days ago" +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -v-"$1"d +%Y-%m-%dT%H:%M:%S; }
iso_to_epoch() {
  local value="${1:-}" normalized=""
  [[ -n "$value" ]] || return 0
  date -u -d "$value" +%s 2>/dev/null && return
  normalized="${value%%.*}"
  normalized="${normalized%Z}"
  date -j -u -f '%Y-%m-%dT%H:%M:%S' "$normalized" +%s 2>/dev/null || true
}

# 무인 실행(launchd·백그라운드)에서 git이 자격증명·passphrase 입력을 기다리며 lock을 쥔 채 멈추지 않게 한다.
export GIT_TERMINAL_PROMPT=0
[[ -n "${GIT_SSH_COMMAND:-}" ]] || export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=20"

# 명령을 최대 $1초만 실행한다(macOS에는 timeout이 없다). 시간이 지나면 TERM, 10초 뒤 KILL. 종료 코드를 돌려준다.
hm_run_with_timeout() {
  local secs="$1" pid=0 watchdog=0 rc=0
  shift
  # 스크립트(작업 제어 없음)의 백그라운드 명령은 표준입력이 /dev/null로 바뀐다. 명시적으로 이어 줘야
  # 파이프로 받은 입력이 그대로 간다(실측: LLM 정리가 10-12부터 빈 입력을 받아 findings가 늘 0건).
  "$@" <&0 &
  pid=$!
  # sleep을 백그라운드로 띄워 wait한다 — foreground sleep은 서브셸에 보낸 kill을 받지 못해 고아로 남는다(#1044).
  # 감시 서브셸은 sleep을 띄운 뒤 대상이 살아 있는지 보고, 대상이 없으면 그 sleep을 끄고 끝난다. 본 셸은 대상을
  # 회수한 뒤 서브셸의 sleep만 끈다 — 그 전에 뜬 sleep은 본 셸이 끄고, 그 뒤에 뜬 sleep은 서브셸이 대상이 없음을
  # 보고 끈다. 그래서 신호 시점 경합(#1076) 없이 남는 sleep이 없다. 서브셸을 SIGSTOP으로 멈추지 않는다 — 멈춘
  # 프로세스가 있는 프로세스 그룹이 고아가 되면 커널이 그룹 전체에 SIGHUP을 보낸다(macOS CI에서 호출자가 죽었다, #1029).
  (
    nap() { sleep "$1" & kill -0 "$pid" 2>/dev/null || { kill $! 2>/dev/null; return 1; }; wait $! && kill -0 "$pid" 2>/dev/null; }
    nap "$secs" || exit 0
    kill -TERM "$pid" 2>/dev/null
    nap 10 || exit 0
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  watchdog=$!
  wait "$pid" || rc=$?
  pkill -KILL -P "$watchdog" 2>/dev/null || true
  wait "$watchdog" 2>/dev/null || true
  return "$rc"
}

# 하네스를 고칠 기준 브랜치. origin/HEAD가 하네스 없는 초기 브랜치(master)이고 실제 개발은 develop인
# 저장소가 많아서(실측 사내 저장소들), 하네스 파일이 실제로 들어 있는 브랜치를 고른다.
# 순서: harness.json의 base_branch → develop → origin/HEAD → main → master. origin이 없으면 HEAD.
# ASCII 대소문자 바꾸기(#1063): bash 3.2에는 ${s,,}가 없어 tr를 띄우던 자리를 exec 없이 바꾼다. ASCII 밖 글자는 그대로 둔다.
hm_lower() { # 문자열 → 소문자
  local s="$1"
  s="${s//A/a}"; s="${s//B/b}"; s="${s//C/c}"; s="${s//D/d}"; s="${s//E/e}"; s="${s//F/f}"; s="${s//G/g}"; s="${s//H/h}"; s="${s//I/i}"
  s="${s//J/j}"; s="${s//K/k}"; s="${s//L/l}"; s="${s//M/m}"; s="${s//N/n}"; s="${s//O/o}"; s="${s//P/p}"; s="${s//Q/q}"; s="${s//R/r}"
  s="${s//S/s}"; s="${s//T/t}"; s="${s//U/u}"; s="${s//V/v}"; s="${s//W/w}"; s="${s//X/x}"; s="${s//Y/y}"; s="${s//Z/z}"
  printf '%s\n' "$s"
}
hm_upper() { # 문자열 → 대문자
  local s="$1"
  s="${s//a/A}"; s="${s//b/B}"; s="${s//c/C}"; s="${s//d/D}"; s="${s//e/E}"; s="${s//f/F}"; s="${s//g/G}"; s="${s//h/H}"; s="${s//i/I}"
  s="${s//j/J}"; s="${s//k/K}"; s="${s//l/L}"; s="${s//m/M}"; s="${s//n/N}"; s="${s//o/O}"; s="${s//p/P}"; s="${s//q/Q}"; s="${s//r/R}"
  s="${s//s/S}"; s="${s//t/T}"; s="${s//u/U}"; s="${s//v/V}"; s="${s//w/W}"; s="${s//x/X}"; s="${s//y/Y}"; s="${s//z/Z}"
  printf '%s\n' "$s"
}

hm_resolve_base() { # $1=repo_root [$2=--no-fetch] → "origin/<branch>" 또는 "HEAD"
  local repo_root="$1" candidate="" head="" configured=""
  git -C "$repo_root" remote get-url origin >/dev/null 2>&1 || { printf 'HEAD\n'; return; }
  # 응답 없는 원격이 무인 실행의 lock을 쥔 채 멈추지 않게 시간을 제한한다.
  [[ "${2:-}" == "--no-fetch" ]] || hm_run_with_timeout "${HM_FETCH_TIMEOUT_SEC:-60}" git -C "$repo_root" fetch -q origin >/dev/null 2>&1 || true
  configured="$(jq -r '.base_branch // empty' "$repo_root/.ai-harness/harness.json" 2>/dev/null)"
  # 저장소가 정한 값이 무인 에이전트의 지시문(--base)까지 가므로 브랜치 이름 형태만 받는다.
  [[ "$configured" =~ ^[A-Za-z0-9._/-]+$ && "$configured" != -* && "$configured" != *..* ]] || configured=""
  head="$(git -C "$repo_root" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  for candidate in ${configured:+"origin/$configured"} origin/develop ${head:+"$head"} origin/main origin/master; do
    if git -C "$repo_root" cat-file -e "$candidate:.ai-harness/harness.json" 2>/dev/null; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  printf '%s\n' "${head:-HEAD}"
}

# `git show "$(hm_resolve_base <repo> --no-fetch):.ai-harness/harness.json"`과 같은 내용(#1063). 후보를 cat-file로 고른 뒤
# show로 다시 읽지 않고 후보마다 show를 바로 시도하며, origin/HEAD는 그 후보에 닿을 때만 읽어 git 실행을 줄인다.
# 후보 순서는 hm_resolve_base와 같다. $2=origin 유무를 이미 아는 호출자는 1(있음)·0(없음)을 넘겨 확인을 건너뛴다.
hm_base_manifest() { # $1=repo_root [$2=1|0] → 기준 브랜치의 .ai-harness/harness.json
  local repo_root="$1" has_origin="${2:-}" candidate="" head="" configured="" local_manifest=""
  if [[ -z "$has_origin" ]]; then
    has_origin=0
    git -C "$repo_root" remote get-url origin >/dev/null 2>&1 && has_origin=1
  fi
  [[ "$has_origin" == 1 ]] || { git -C "$repo_root" show "HEAD:.ai-harness/harness.json" 2>/dev/null; return; }
  local_manifest="$repo_root/.ai-harness/harness.json"
  # base_branch 낱말이 없는 manifest는 jq를 띄우지 않는다(값은 jq가 읽은 것만 쓴다).
  if [[ -f "$local_manifest" && "$(<"$local_manifest")" == *'"base_branch"'* ]]; then
    configured="$(jq -r '.base_branch // empty' "$local_manifest" 2>/dev/null)"
  fi
  [[ "$configured" =~ ^[A-Za-z0-9._/-]+$ && "$configured" != -* && "$configured" != *..* ]] || configured=""
  for candidate in ${configured:+"origin/$configured"} origin/develop @HEAD origin/main origin/master; do
    if [[ "$candidate" == @HEAD ]]; then
      head="$(git -C "$repo_root" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
      [[ -n "$head" ]] || continue
      candidate="$head"
    fi
    git -C "$repo_root" show "$candidate:.ai-harness/harness.json" 2>/dev/null && return
  done
  git -C "$repo_root" show "${head:-HEAD}:.ai-harness/harness.json" 2>/dev/null
}

# 최근 $1분 안에 Claude·Codex 대화 기록에 시각이 찍힌 줄이 남았으면 사용자가 작업 중이다.
# 파일 수정 시각만 보면 안 된다: 열려 있는 Claude 세션은 사용자가 쉬어도 시각 없는 줄(last-prompt·cost-state)을
# 덧붙여, 세션 탭이 여럿이면 하루 내내 작업 중으로 보여 LLM 단계가 대기 상한까지 기다리다 넘어간다.
# 수정 시각으로 후보만 좁히고, 끝부분의 마지막 "timestamp"로 판정한다. 끝 200줄이 전부 시각 없는 줄이면 유휴로 본다
# (실측: 활성 세션 끝 200줄 중 시각 없는 줄 75개).
# Claude 무인 실행(자동 harvest·sync·정리)은 --no-session-persistence로 transcript를 남기지 않아 여기에 섞이지 않는다.
# Codex 무인 실행(codex exec)은 rollout을 남겨 작업 중으로 보인다 — 연쇄·LLM 단계가 늦춰지는 안전한 쪽이다.
hm_recently_active() { # $1=minutes
  local mins="${1:-20}" since="" f="" last=""
  [[ "$mins" =~ ^[0-9]+$ ]] || mins=20
  (( mins > 0 )) || return 1
  since="$(date -u -v-"${mins}"M +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -d "$mins minutes ago" +%Y-%m-%dT%H:%M:%S)"
  while IFS= read -r f; do
    last="$(tail -n 200 "$f" 2>/dev/null | grep -o '"timestamp":"[0-9T:.-]*' | tail -n 1)"
    last="${last#\"timestamp\":\"}"
    [[ -n "$last" && "${last:0:19}" > "$since" ]] && return 0
  done < <({
      find "$HM_CLAUDE_PROJECTS_DIR" -maxdepth 2 -name '*.jsonl' -mmin "-$mins" 2>/dev/null
      codex_session_roots | while IFS= read -r root; do
        [[ -d "$root" ]] && find "$root" -name 'rollout-*.jsonl' -mmin "-$mins" 2>/dev/null
      done
    })
  return 1
}

# 정기 실행 주기(분). HM_AUTO_INTERVAL_MINUTES(기본 10)가 있으면 그 값, 없고 예전 HM_BACKFILL_INTERVAL_HOURS가 있으면 그 시간.
# 0이면 정기 실행을 끈다. 앞자리 0(08)은 10진수로 읽는다.
hm_dec() { [[ "${1:-}" =~ ^[0-9]{1,6}$ ]] && printf '%s\n' "$((10#$1))"; }
hm_auto_interval_minutes() {
  local v=""
  if [[ -n "${HM_AUTO_INTERVAL_MINUTES:-}" ]]; then v="$(hm_dec "$HM_AUTO_INTERVAL_MINUTES")"
  elif [[ -n "${HM_BACKFILL_INTERVAL_HOURS:-}" ]]; then v="$(hm_dec "$HM_BACKFILL_INTERVAL_HOURS")"; [[ -z "$v" ]] || v=$(( v * 60 ))
  fi
  printf '%s\n' "${v:-10}"
}
# 세션 수집(backfill) 주기(분): 전체 transcript를 훑어 무거우므로 LLM 단계보다 길게 둔다.
# HM_COLLECT_INTERVAL_MINUTES(기본 60). 예전 HM_BACKFILL_INTERVAL_HOURS만 있으면 그 시간(예전 동작). 정기 주기보다 짧지 않다.
hm_collect_interval_minutes() {
  local v="" tick=""
  tick="$(hm_auto_interval_minutes)"
  if [[ -n "${HM_COLLECT_INTERVAL_MINUTES:-}" ]]; then v="$(hm_dec "$HM_COLLECT_INTERVAL_MINUTES")"
  elif [[ -z "${HM_AUTO_INTERVAL_MINUTES:-}" && -n "${HM_BACKFILL_INTERVAL_HOURS:-}" ]]; then v="$tick"
  fi
  v="${v:-60}"
  (( v >= tick )) || v="$tick"
  printf '%s\n' "$v"
}

# 무인 실행 종류별 실행 기록(harvest·sync / autofix / 이슈 감시). 종류마다 lock은 따로지만 사용량 한도·로그인은 같이 쓴다.
hm_unattended_runs_files() {
  printf '%s\n' "$HM_DATA_DIR/harvest-auto/runs.jsonl" "$HM_DATA_DIR/autofix/runs.jsonl" "$HM_DATA_DIR/issue-auto/runs.jsonl"
}

# 사용량 한도에 막힌 뒤에는 LLM 단계를 쉰다 — 사용자의 작업 한도를 같이 쓰기 때문이다.
# 세 종류 기록 중 가장 최근 usage_limit 하나로 판정한다(#924). 쉼 끝은 기록의 resets_at(at+192h 이하일 때), 없으면 at+$1시간.
# 계정 자동 전환이 켜져 있고 쓸 수 있는 계정(재로그인 불필요·사용량 100% 미만)이 남아 있으면 쉬지 않는다 —
# 러너 limit_next_account와 같은 목록(account_switch.py homes, 이음매 HM_USAGE_BACKOFF_HOMES_CMD)과 규칙이다.
hm_in_usage_backoff() { # $1=hours
  local hours="${1:-5}" f="" homes="" d="${BASH_SOURCE[0]}"
  local -a homes_cmd=()
  [[ "$hours" =~ ^[0-9]+$ ]] || hours=5
  (( hours > 0 )) || return 1
  while IFS= read -r f; do
    [[ ! -f "$f" ]] || cat "$f"
  done < <(hm_unattended_runs_files) | jq -Rn -e --argjson h "$hours" '
    def epoch: if type == "string" then (sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) else null end;
    [inputs | fromjson? | objects | select(.event == "finished" and .reason == "usage_limit" and (.at | type) == "string")]
    | max_by(.at) // null | if . == null then false else
        (.at | epoch) as $at | (.resets_at | epoch) as $r
        | if $at == null then false
          else (if $r != null and $r <= $at + 192 * 3600 then $r else $at + $h * 3600 end) > now end
      end' >/dev/null 2>&1 || return 1
  jq -e '.enabled == true' "$HM_DATA_DIR/account-switch.json" >/dev/null 2>&1 || return 0
  if [[ -n "${HM_USAGE_BACKOFF_HOMES_CMD:-}" ]]; then
    read -r -a homes_cmd <<<"$HM_USAGE_BACKOFF_HOMES_CMD"
  else
    [[ "$d" == */* ]] || d="./$d"
    homes_cmd=(python3 "${d%/*}/board/account_switch.py" homes)
  fi
  homes="$("${homes_cmd[@]}" 2>/dev/null)" || return 0
  jq -e 'type == "array" and length >= 2
    and any(.[]; type == "object" and .needs_sign_in != true and (.usage | type) == "number" and .usage < 100)' \
    <<<"$homes" >/dev/null 2>&1 && return 1
  return 0
}

# 무인 실행 로그의 실패 이유(usage_limit·auth_expired·api_error·agent_error, 실패가 아니면 빈 값). 분류는 fail-reason.jq 하나다.
hm_log_fail_reason() { # $1=log
  [[ -n "${1:-}" && -f "$1" ]] || return 0
  local d="${BASH_SOURCE[0]}"
  [[ "$d" == */* ]] || d="./$d"
  jq -Rrn -L "$(cd "${d%/*}" && pwd)" 'include "fail-reason"; log_fail_reason' "$1" 2>/dev/null || true
}

# 무인 실행(harvest·sync·autofix·이슈 감시)이 $1 이후 로그인 만료(auth_expired)로 끝난 적이 있으면 참.
# 같은 회차의 남은 LLM 실행은 같은 이유로 실패하므로 띄우지 않는다(#315).
hm_auth_expired_since() { # $1=ISO 시각
  local since="${1:-}" f=""
  [[ -n "$since" ]] || return 1
  while IFS= read -r f; do
    [[ -f "$f" ]] || continue
    jq -Rn -e --arg since "$since" '[inputs | fromjson? | objects | select(.event == "finished" and .reason == "auth_expired" and (.at // "") >= $since)] | length > 0' \
      "$f" >/dev/null 2>&1 && return 0
  done < <(hm_unattended_runs_files)
  return 1
}

# MAJOR.MINOR.PATCH 비교(접두 v·pre-release 꼬리 무시). $1이 $2보다 낮으면 참.
hm_version_lt() {
  local a="${1#v}" b="${2#v}" i
  local -a pa pb
  IFS=. read -r -a pa <<<"${a%%[-+]*}"
  IFS=. read -r -a pb <<<"${b%%[-+]*}"
  for i in 0 1 2; do
    [[ "${pa[i]:-0}" =~ ^[0-9]+$ && "${pb[i]:-0}" =~ ^[0-9]+$ ]] || return 1
    (( 10#${pa[i]:-0} < 10#${pb[i]:-0} )) && return 0
    (( 10#${pa[i]:-0} > 10#${pb[i]:-0} )) && return 1
  done
  return 1
}

# claude가 로드할 ai-harness 설치본 경로. --plugin-dir과 같은 이름의 설치본이 있으면 claude는 버전이 높은 쪽을
# 로드하므로(#366), 무인 worker는 가장 높은 설치본을 --plugin-dir·스크립트 허용 목록에 같이 써서 경로를 맞춘다.
hm_claude_plugin_root() { # $1=찾지 못했을 때 쓸 경로
  local state="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" best="" best_version="" version path
  while IFS=$'\t' read -r version path; do
    [[ -n "$path" && -d "$path/scripts" ]] || continue
    if [[ -z "$best" ]] || hm_version_lt "$best_version" "$version"; then
      best="$path"; best_version="$version"
    fi
  done < <(jq -r '(.plugins // {}) | to_entries[] | select(.key | startswith("ai-harness@")) | .value[]?
    | [(.version // ""), (.installPath // "")] | @tsv' "$state" 2>/dev/null || true)
  printf '%s\n' "${best:-$1}"
}

# shim fallback(plugin-root)에 기록할 경로(#1211). 플러그인 캐시 설치본이면 Orca 같은 프로필 home의 symlink 경로 대신
# 검색 home(${HM_PLUGIN_SEARCH_HOME:-$HOME}) 아래 같은 설치본 경로를 쓴다. 그쪽에 없거나 캐시 밖(개발 체크아웃)이면 그대로 둔다.
hm_plugin_root_record() { # $1=플러그인 루트
  local root="${1%/}" tool rest home="${HM_PLUGIN_SEARCH_HOME:-$HOME}"
  case "$root" in
    */.claude/plugins/cache/ai-harness/ai-harness/*) tool=.claude ;;
    */.codex/plugins/cache/ai-harness/ai-harness/*) tool=.codex ;;
    *) printf '%s\n' "$root"; return 0 ;;
  esac
  rest="${root##*/"$tool"/plugins/cache/ai-harness/ai-harness/}"
  if [[ -n "$rest" && "$rest" != */* && -d "$home/$tool/plugins/cache/ai-harness/ai-harness/$rest" ]]; then
    printf '%s\n' "$home/$tool/plugins/cache/ai-harness/ai-harness/$rest"
  else
    printf '%s\n' "$root"
  fi
}

# 무인 실행이 플러그인 스크립트를 부르는 고정 경로. 허용 규칙(Bash(<경로>/*))은 문자열 앞부분 일치라
# 설치 경로가 버전·프로필로 바뀌거나 공백이 있으면(에이전트가 따옴표로 감싼다) 일치하지 않는다(#400).
# 데이터 디렉토리 아래 링크 하나가 이번에 로드할 설치본을 가리키게 해 규칙과 호출 경로를 그것으로 통일한다.
hm_auto_plugin_link() { # $1=플러그인 루트 → 링크 경로 출력
  local link="$HM_DATA_DIR/run/plugin"
  mkdir -p "${link%/*}"
  ln -sfn "$1" "$link"
  printf '%s\n' "$link"
}

# 무인 실행(#1054)이 폴더별 계정 고정을 따르게 한다: 작업 clone은 규칙 폴더 밖이라 원본 저장소 경로를 HM_ACCOUNT_PIN_PATH로 넘기고
# (shim이 세 번째 후보로 본다), pin shim이 설치돼 있으면 그 폴더를 PATH 맨 앞에 둔다 — LaunchAgent PATH에는 rc 블록이 없다.
hm_account_pin_env() { # $1=원본 저장소 경로
  local bin="$HM_DATA_DIR/account-pin/bin"
  [[ -z "${1:-}" ]] || export HM_ACCOUNT_PIN_PATH="$1"
  if [[ -x "$bin/claude" && "${PATH%%:*}" != "$bin" ]]; then
    export PATH="$bin:$PATH"
  fi
  return 0
}

# 하네스 설치일과 그 출처를 "date<TAB>source"로 낸다: at → harness.json initialized → AGENTS.md 첫 커밋. 없으면 1.
# impact.sh compare와 digest.sh baseline이 같은 설치일을 쓰게 하는 단일 출처다.
hm_install_date() { # $1=root $2=at
  local root="$1" at="${2:-}" d="" re='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  if [[ -n "$at" ]]; then printf '%s\tat\n' "$at"; return 0; fi
  if [[ -f "$root/.ai-harness/harness.json" ]]; then
    d="$(jq -r '.initialized // empty' "$root/.ai-harness/harness.json" 2>/dev/null || true)"
    if [[ "$d" =~ $re ]]; then printf '%s\tharness.json\n' "$d"; return 0; fi
  fi
  if [[ -n "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null || true)" ]]; then
    d="$(git -C "$root" log --diff-filter=A --format=%as -- AGENTS.md 2>/dev/null | tail -1)"
    if [[ "$d" =~ $re ]]; then printf '%s\tagents_md_commit\n' "$d"; return 0; fi
  fi
  return 1
}

# 프로젝트 이름 → 파일시스템 안전 키. prefix가 '.', '..' 같은 인자의 경로 탈출을 막는다.
hm_project_key() {
  printf 'p-%s\n' "$(printf '%s' "$1" | jq -sRr '@uri')"
}

# 파일·폴더 이름용 짧은 키. 한글 프로젝트명은 퍼센트 인코딩으로 글자당 9바이트가 되어 255바이트 한도를 넘을 수 있다.
hm_short_key() { # $1=project
  local key=""
  key="$(hm_project_key "$1")"
  (( ${#key} <= 60 )) || key="${key:0:40}-$(printf '%s' "$key" | { shasum 2>/dev/null || sha1sum; } | cut -c1-12)"
  printf '%s\n' "$key"
}

# 무인 자동화가 만드는 작업 clone(issue-auto issue-·issue-verify-, autofix-, harvest <key>-<epoch>)의 경로면
# 폴더 이름에 든 원본 프로젝트 키(hm_short_key)를 출력한다. clone 아래 하위 폴더도 같다.
hm_auto_clone_key() { # $1=cwd
  local dir="${HM_AUTO_WORKTREE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/ai-harness/worktrees}" rest="${1%/}/" name=""
  dir="${dir%/}"
  case "$rest" in
    "$dir"/?*) rest="${rest#"$dir"/}" ;;
    */ai-harness/worktrees/?*) rest="${rest#*/ai-harness/worktrees/}" ;;
    *) return 1 ;;
  esac
  name="${rest%%/*}"
  if [[ "$name" =~ ^issue-verify-(p-.+)-[0-9]{9,}-[0-9]+$ ]] || [[ "$name" =~ ^issue-(p-.+)-[0-9]{9,}-[0-9]+$ ]] \
    || [[ "$name" =~ ^autofix-(p-.+)-[0-9]{9,}-[A-Za-z0-9]{6}$ ]] || [[ "$name" =~ ^(p-.+)-[0-9]{9,}$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

# 무인 clone 경로의 원본 프로젝트 ID. clone이 아니면 1, 키가 해시로 줄어 되돌릴 수 없으면 2.
hm_auto_clone_project() { # $1=cwd
  local key="" enc="" project=""
  key="$(hm_auto_clone_key "$1")" || return 1
  # hm_short_key가 60자를 넘는 키를 줄인 형태(앞 40자-해시 12자)는 원래 이름을 알 수 없다.
  [[ ${#key} -eq 53 && "$key" =~ -[0-9a-f]{12}$ ]] && return 2
  enc="${key#p-}"
  [[ -n "$enc" && "$enc" =~ ^[A-Za-z0-9._~%-]+$ ]] || return 2
  project="$(printf '%b' "${enc//%/\\x}")"
  [[ -n "$project" && "$(hm_project_key "$project")" == "$key" ]] || return 2
  printf '%s\n' "$project"
}

# 지워진 Orca 이슈 worktree(<x>/<repo>/<숫자>-<슬러그>)의 저장소 이름. 아니면 1(#1192).
# 살아 있는 경로는 보지 않는다 — git 아닌 폴더(~/projects/2024-notes)가 부모 이름으로 바뀌지 않게.
# 부모가 컨테이너(worktrees·workspaces·tmp)면 저장소 이름을 알 수 없어 판정하지 않는다.
hm_orca_worktree_project() { # $1=cwd
  local cwd="${1%/}" leaf="" parent=""
  [[ "$cwd" == */* && ! -d "$cwd" ]] || return 1
  leaf="${cwd##*/}"
  parent="${cwd%/*}"
  parent="${parent##*/}"
  [[ "$leaf" =~ ^[0-9]+-.+$ && -n "$parent" ]] || return 1
  [[ "$parent" =~ ^(worktrees|workspaces|tmp)$ ]] && return 1
  printf '%s\n' "$parent"
}

# project_id_for_cwd가 cwd 자체(workspace.json·git 저장소)로 정하는 경우 0 — 경로 휴리스틱이면 1.
hm_project_from_cwd() { # $1=cwd
  local cwd="${1:-}" id=""
  [[ -n "$cwd" ]] || return 1
  if [[ -f "$cwd/.ai-harness/workspace.json" ]]; then
    id="$(jq -r '.workspace_id // empty' "$cwd/.ai-harness/workspace.json" 2>/dev/null || true)"
    [[ -n "$id" ]] && return 0
  fi
  [[ -d "$cwd" ]] && [[ -n "$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)" ]]
}

# 다시 추출할 때 cwd가 사라졌으면, 살아 있을 때 cwd로 정해 둔(project_source=="cwd") project를 이어 쓴다(#1192).
# 출처 표시가 없는 옛 이벤트는 보존하지 않는다 — 옛 휴리스틱 결과가 굳지 않게.
# prune은 rollup에서 cwd를 지우므로(#1204) rollup에서는 cwd를 비교하지 않는다 — 파일 이름이 세션 단위라 같은 세션임이 보장된다.
hm_preserved_project() { # $1=이벤트 파일 이름 $2=cwd
  local name="$1" cwd="$2" ev="" project="" rollup=0
  [[ -n "$name" && -n "$cwd" && ! -d "$cwd" ]] || return 1
  ev="$HM_DATA_DIR/events/$name"
  [[ -f "$ev" ]] || { ev="$HM_DATA_DIR/rollups/$name"; rollup=1; }
  [[ -f "$ev" ]] || return 1
  project="$(jq -r --arg cwd "$cwd" --arg rollup "$rollup" \
    'select(.kind=="session" and ($rollup=="1" or .cwd==$cwd) and .project_source=="cwd") | .project // empty' \
    "$ev" 2>/dev/null | head -n 1 || true)"
  [[ -n "$project" ]] || return 1
  printf '%s\n' "$project"
}

# 개인 설정(~/.ai-harness/config)의 키만 바꾼다: 그 키의 기존 줄을 지우고 끝에 KEY="VALUE"를 단다(빈 값은 지우기만).
# 다른 줄·주석·권한은 그대로 두고 임시 파일로 바꿔 쓴다 — 보드 settings.py write_user_config와 같은 규칙.
# 값은 hm_load_config가 그대로 읽을 수 있어야 하므로 큰따옴표·줄바꿈을 받지 않는다.
hm_config_set() { # KEY VALUE [KEY VALUE ...]
  local file="$HM_DATA_DIR/config" tmp="" line="" key="" skip="" mode="600" keys=$'\n'
  local -a pairs=("$@")
  local i=0
  (( ${#pairs[@]} > 0 && ${#pairs[@]} % 2 == 0 )) || { echo "hm_config_set: KEY VALUE 쌍이 필요합니다" >&2; return 2; }
  for (( i = 0; i < ${#pairs[@]}; i += 2 )); do
    [[ "${pairs[i]}" =~ ^(HM|HARNESS)_[A-Z0-9_]+$ ]] || { printf 'hm_config_set: 잘못된 키: %s\n' "${pairs[i]}" >&2; return 2; }
    [[ "${pairs[i+1]}" != *[\"$'\n']* ]] || { printf 'hm_config_set: %s 값에 큰따옴표·줄바꿈을 쓸 수 없습니다\n' "${pairs[i]}" >&2; return 2; }
    keys+="${pairs[i]}"$'\n'
  done
  mkdir -p "$HM_DATA_DIR"
  [[ -f "$file" ]] && mode="$(filemode "$file")"
  tmp="$(mktemp "$HM_DATA_DIR/.config.XXXXXX")" || return 1
  {
    if [[ -f "$file" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        skip=""
        if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Z0-9_]+)= ]]; then
          key="${BASH_REMATCH[2]}"
          [[ "$keys" == *$'\n'"$key"$'\n'* ]] && skip=1
        fi
        [[ -n "$skip" ]] || printf '%s\n' "$line"
      done <"$file"
    fi
    for (( i = 0; i < ${#pairs[@]}; i += 2 )); do
      [[ -z "${pairs[i+1]}" ]] || printf '%s="%s"\n' "${pairs[i]}" "${pairs[i+1]}"
    done
  } >"$tmp" || { find "$tmp" -delete 2>/dev/null; return 1; }
  chmod "$mode" "$tmp" 2>/dev/null || true
  mv "$tmp" "$file"
}

# /autofix monitor 설정의 개인 로컬 파일. 켜기·상태가 로컬이므로 설정도 저장소에 커밋하지 않고 둘 수 있다.
# project_id는 경로에 들어가므로 파일 이름으로 안전한 값만 받는다(아니면 빈 출력 — 로컬 파일 없음으로 본다).
hm_monitor_file() { # $1=project_id
  [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 0
  printf '%s/autofix/monitors/%s.json\n' "$HM_DATA_DIR" "$1"
}

# monitor 설정 해석의 단일 출처: 로컬 파일 > 기준 브랜치 manifest의 monitor. 출력은 monitor 객체 한 줄(없으면 빈 출력).
# 로컬 파일이 있는데 JSON 객체 하나가 아니거나 provider가 없으면 manifest로 넘어가지 않고 실패한다(rc 1) — 고친 줄 알았던
# 설정이 조용히 다른 설정으로 바뀌지 않게. provider별 규칙(자격증명 전송처·어댑터 경로)은 출처와 상관없이 monitor-fetch.sh가 본다.
hm_resolve_monitor() { # $1=project_id $2=manifest json
  local file="" monitor=""
  file="$(hm_monitor_file "${1:-}")"
  if [[ -n "$file" && -e "$file" ]]; then
    monitor="$(jq -cs 'if length == 1 and (.[0] | type == "object" and (.provider | type == "string" and length > 0))
      then .[0] else empty end' "$file" 2>/dev/null)"
    [[ -n "$monitor" ]] || { printf '로컬 monitor 설정이 올바르지 않습니다(JSON 객체 하나, provider 필요): %s\n' "$file" >&2; return 1; }
    printf '%s\n' "$monitor"
    return 0
  fi
  jq -c '.monitor // empty' <<<"${2:-}" 2>/dev/null || true
}

# 표준 입력을 그대로 낸다 — cat <<EOF 대신 써서 exec를 띄우지 않는다(#1063).
hm_heredoc() { local l=""; while IFS= read -r l || [[ -n "$l" ]]; do printf '%s\n' "$l"; l=""; done; }
# 파일 첫 줄(없으면 빈 줄). sed -n 1p와 같은 값을 exec 없이 읽는다(#1063).
hm_first_line() { local l=""; IFS= read -r l 2>/dev/null <"$1" || true; printf '%s\n' "$l"; }
# 디렉토리 lock. 소유는 lock 디렉토리 안 pid 파일의 배타 생성으로 정하고, 소유 pid가 죽었으면 stale로 회수한다.
hm_acquire_lock() { # $1=lock_dir $2=max_attempts(기본 50)
  local lock_dir="$1" max_attempts="${2:-50}" attempt=0 reclaimed_unowned=0 owner="" lock_mt=""
  while (( attempt < max_attempts )); do
    # uutils mkdir(Ubuntu 26.04 기본)는 확인 후 생성이라 동시 호출이 둘 다 성공한다. mkdir 성공만으로
    # 소유로 보지 않고, pid 파일 배타 생성(noclobber = O_EXCL)을 이긴 쪽만 소유자로 확정한다.
    if mkdir "$lock_dir" 2>/dev/null && (set -C; printf '%s\n' "$$" >"$lock_dir/pid") 2>/dev/null; then
      return 0
    fi
    if [[ -f "$lock_dir/pid" ]]; then
      owner="$(hm_first_line "$lock_dir/pid")"
    else
      owner=""
    fi
    if [[ ! "$owner" =~ ^[0-9]+$ ]]; then
      # mkdir 직후 pid 파일을 쓰기 전인 정상 소유자를 stale lock으로 오인하지 않는다. 저우선순위(nice)
      # 실행에서는 pid 기록이 늦을 수 있어, pid 없는 lock은 5초 넘게 지났을 때만 버려진 것으로 본다.
      # 버려진 lock은 max_attempts와 상관없이 회수한다(1번만 시도하는 호출이 영구히 막히지 않게, #1243).
      # 회수는 호출당 한 번만 attempt를 쓰지 않는다 — 삭제가 계속 실패해도 반복이 끝난다.
      lock_mt="$(mtime "$lock_dir" 2>/dev/null || echo 0)"
      if [[ "$lock_mt" =~ ^[0-9]+$ ]] && (( lock_mt > 0 && $(date +%s) - lock_mt > 5 )); then
        find "$lock_dir" -depth -delete 2>/dev/null || true
        if (( reclaimed_unowned )); then
          attempt=$((attempt + 1))
        fi
        reclaimed_unowned=1
      else
        sleep 0.02
        attempt=$((attempt + 1))
      fi
      continue
    fi
    if ! kill -0 "$owner" 2>/dev/null; then
      # owner가 정상 release 뒤 끝났으면 그 사이 다른 프로세스가 새 lock을 잡았을 수 있다.
      # pid가 여전히 죽은 owner일 때만 지운다 — 아니면 남의 살아 있는 lock을 지워 둘이 동시에 들어간다.
      if [[ "$(hm_first_line "$lock_dir/pid")" == "$owner" ]]; then
        find "$lock_dir" -depth -delete 2>/dev/null || true
      fi
      continue
    fi
    sleep 0.02
    attempt=$((attempt + 1))
  done
  return 1
}

hm_release_lock() {
  find "$1" -depth -delete 2>/dev/null || true
}

# 에이전트 작업 디렉토리: 기준 커밋을 checkout한 독립 저장소(로컬 clone, 같은 디스크면 객체는 하드링크).
# git worktree는 .git이 원본 저장소의 .git/worktrees/를 가리키는데, launchd가 띄운 claude의 셸은 macOS 보호 폴더
# (~/Desktop·~/Documents 등) 접근이 막혀 그 경로를 못 읽는다 — git 명령 전체가 "not a git repository"로 실패한다(#272).
make_work_dir() { # $1=repo $2=base(origin/<branch> 또는 HEAD) $3=work_dir
  local repo="$1" base="$2" dir="$3" sha="" url="" ref="" key="" value=""
  sha="$(git -C "$repo" rev-parse --verify --quiet "$base^{commit}")" || return 1
  git clone -q --no-checkout "$repo" "$dir" || return 1
  # clone의 origin/*는 원본의 로컬 브랜치다. 실제 원격 주소와 기준 브랜치만 원본과 같게 맞춘다.
  # origin/HEAD는 원본의 현재 브랜치를 가리키는 symref라 --no-deref로 symref 자체를 지운다(가리키는 ref를 지우지 않는다).
  while IFS= read -r ref; do [[ -z "$ref" ]] || git -C "$dir" update-ref --no-deref -d "$ref"; done <<<"$(git -C "$dir" for-each-ref --format='%(refname)' refs/remotes/origin/)"
  if url="$(git -C "$repo" config --get remote.origin.url 2>/dev/null)"; then
    git -C "$dir" remote set-url origin "$url"
  else
    git -C "$dir" remote remove origin
  fi
  # 러너는 merge_policy.base가 없으면 origin/HEAD로 기준 브랜치(병합·리뷰 diff·sync_base)를 정한다 — autofix의 기준과 같게 둔다.
  if [[ "$base" == origin/* ]]; then
    git -C "$dir" update-ref "refs/remotes/$base" "$sha"
    git -C "$dir" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/$base"
  fi
  # 저장소에만 둔 커밋 신원(user.name·user.email 등)은 clone에 따라오지 않는다.
  while read -r key value; do
    [[ -z "$key" ]] || git -C "$dir" config "$key" "$value"
  done <<<"$(git -C "$repo" config --local --get-regexp '^user\.' 2>/dev/null)"
  git -C "$dir" checkout -q --detach "$sha"
}

# Codex는 실행 환경에 따라 CODEX_HOME과 ~/.codex 양쪽에 세션을 둘 수 있다.
# 테스트/특수 환경은 HARNESS_CODEX_SESSIONS_DIR로 단일 루트를 명시한다.
codex_session_roots() {
  if [[ -n "${HARNESS_CODEX_SESSIONS_DIR:-}" ]]; then
    printf '%s\n' "$HARNESS_CODEX_SESSIONS_DIR"
    return
  fi

  if [[ -n "${CODEX_HOME:-}" && -d "$CODEX_HOME/sessions" ]]; then
    printf '%s\n' "$CODEX_HOME/sessions"
  fi
  if [[ -d "$HOME/.codex/sessions" && "${CODEX_HOME:-}/sessions" != "$HOME/.codex/sessions" ]]; then
    printf '%s\n' "$HOME/.codex/sessions"
  fi
}

# macOS 파일명은 NFD로 올 수 있어 같은 한글 이름이 NFC와 다른 프로젝트 키로 갈라진다.
hm_nfc() {
  local value="$1" LC_ALL=C
  if [[ "$value" == *[$'\x80'-$'\xff']* ]] && command -v perl >/dev/null 2>&1; then
    perl -CSA -MUnicode::Normalize -e 'print NFC($ARGV[0])' "$value" 2>/dev/null && return
  fi
  printf '%s' "$value"
}

repo_name_from_url() {
  local url="${1%/}" name=""
  name="${url##*/}"
  name="${name##*:}"
  printf '%s' "${name%.git}"
}

# worktree·하위 디렉토리에서도 같은 저장소는 하나의 프로젝트로 집계한다.
# 우선순위: harness 명시 ID → origin 저장소명 → git common-dir → 기록된 저장소 URL → 경로 휴리스틱.
# $2(선택): transcript가 기록한 저장소 URL. 삭제된 worktree처럼 cwd를 더 볼 수 없을 때 쓴다.
project_id_for_cwd() {
  local project_id=""
  project_id="$(project_id_for_cwd_raw "$@")"
  [[ -n "$project_id" ]] || return 0
  printf '%s\n' "$(hm_nfc "$project_id")"
}

project_id_for_cwd_raw() {
  local cwd="${1:-}" recorded_url="${2:-}" root="" manifest="" project_id="" remote_url="" common_dir=""
  local leaf="" parent="" key_re='[A-Z]{2,}[0-9]*-[0-9]+'
  [[ -n "$cwd" ]] || return 0

  # workspace 루트(여러 저장소를 담는 폴더)는 git 저장소가 아니므로 git 판정보다 먼저 본다.
  if [[ -f "$cwd/.ai-harness/workspace.json" ]]; then
    project_id="$(jq -r '.workspace_id // empty' "$cwd/.ai-harness/workspace.json" 2>/dev/null || true)"
    if [[ -n "$project_id" ]]; then
      printf '%s\n' "$project_id"
      return
    fi
  fi

  if [[ -d "$cwd" ]]; then
    root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -n "$root" ]]; then
      manifest="$root/.ai-harness/harness.json"
      if [[ -f "$manifest" ]]; then
        project_id="$(jq -r '.project_id // empty' "$manifest" 2>/dev/null || true)"
        if [[ -n "$project_id" ]]; then
          printf '%s\n' "$project_id"
          return
        fi
      fi

      remote_url="$(git -C "$cwd" remote get-url origin 2>/dev/null || true)"
      if [[ -n "$remote_url" ]]; then
        project_id="$(repo_name_from_url "$remote_url")"
        if [[ -n "$project_id" ]]; then
          printf '%s\n' "$project_id"
          return
        fi
      fi

      common_dir="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
      if [[ -n "$common_dir" && "${common_dir##*/}" == ".git" ]]; then
        project_id="${common_dir%/.git}"
        project_id="${project_id##*/}"
        if [[ -n "$project_id" ]]; then
          printf '%s\n' "$project_id"
          return
        fi
      fi

      project_id="${root##*/}"
      if [[ -n "$project_id" ]]; then
        printf '%s\n' "$project_id"
        return
      fi
    fi
  fi

  if [[ -n "$recorded_url" ]]; then
    project_id="$(repo_name_from_url "$recorded_url")"
    if [[ -n "$project_id" ]]; then
      printf '%s\n' "$project_id"
      return
    fi
  fi

  # 지워진 무인 작업 clone은 폴더 이름에 원본 프로젝트 키가 들어 있다 — 임시 이름을 새 프로젝트로 만들지 않는다(#1053).
  if project_id="$(hm_auto_clone_project "$cwd")"; then
    printf '%s\n' "$project_id"
    return
  fi

  leaf="${cwd%/}"
  leaf="${leaf##*/}"
  parent="${cwd%/}"
  parent="${parent%/*}"
  parent="${parent##*/}"
  # 이슈별 worktree 컨테이너 이름은 저장소명이 아니다.
  [[ "$parent" =~ ^(worktrees|workspaces|tmp)$ ]] && parent=""
  if [[ "$leaf" =~ ^(.+)-wt-[0-9]+$ ]]; then
    leaf="${BASH_REMATCH[1]}"
  elif [[ "$leaf" =~ ^(feature|feat|fix|bugfix|hotfix|chore|refactor|release|docs|test)-${key_re}(-.*)?$ && -n "$parent" ]]; then
    # <repo>/feature-NJ-612: 브랜치 유형 접두어는 저장소명이 아니다.
    leaf="$parent"
  elif [[ "$leaf" =~ ^(.+)-${key_re}$ ]]; then
    leaf="${BASH_REMATCH[1]}"
  elif [[ "$leaf" =~ ^${key_re}(-.+)?$ && -n "$parent" ]]; then
    # <repo>/NJ-290, <repo>/NJ-1866-embedding
    leaf="$parent"
  elif project_id="$(hm_orca_worktree_project "$cwd")"; then
    # 지워진 Orca 이슈 worktree: <repo>/1040-fix-thing (#1192)
    leaf="$project_id"
  fi
  printf '%s\n' "$leaf"
}

# workspace 멤버를 절대경로로 돌려준다. workspace가 아니면 빈 배열.
# 계측이 편집 경로를 멤버 project_id로 귀속할 때 prefix 매칭에 쓴다.
workspace_members_for_cwd() {
  local cwd="${1:-}" manifest=""
  cwd="${cwd%/}"
  manifest="$cwd/.ai-harness/workspace.json"
  if [[ -z "$cwd" || ! -f "$manifest" ]]; then
    printf '[]\n'
    return 0
  fi
  jq -c --arg root "$cwd" '[.members[]? | {path: ($root + "/" + .path), project_id}]' "$manifest" 2>/dev/null \
    || printf '[]\n'
}
