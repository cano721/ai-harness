#!/usr/bin/env bash
# 기본 스킬 카탈로그(catalog/)를 사용자 전역 스킬 폴더에 선택 설치·관리한다.
# 플러그인 스킬로 두지 않는 이유: 플러그인 스킬은 개별로 끌 수 없어 쓰지 않는 도구(Jira 등)의 설명까지 매 세션에 실린다.
# 설치한 사본은 해시로 추적한다 — 손대지 않은 사본만 자동 갱신하고, 사용자가 고쳤거나 원래 있던 같은 이름 스킬은 건드리지 않는다.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

CATALOG_DIR="${HM_SETUP_CATALOG_DIR:-$ROOT/catalog}"
CATALOG="$CATALOG_DIR/catalog.json"
STATE_DIR="$HM_DATA_DIR/setup"
STATE="$STATE_DIR/state.json"
LOCK="$STATE_DIR/.lock"
CLAUDE_SETTINGS="${HARNESS_CLAUDE_SETTINGS:-$HOME/.claude/settings.json}"
# Codex는 settings.json env가 없으므로 셸 프로파일이 source하는 파일에 둔다.
SECRETS_FILE="$HM_DATA_DIR/secrets.env"
PROFILE_DIR="$HM_DATA_DIR/skills"
# 외부 디자인 스킬은 복사본을 두지 않고 원본 저장소의 고정 커밋에서 받는다.
DESIGN_CATALOG="${HM_SETUP_DESIGN_CATALOG:-$CATALOG_DIR/design-skills.json}"
GIT_BASE="${HM_SETUP_GIT_BASE:-https://github.com}"

usage() {
  cat >&2 <<'EOF'
usage: setup.sh list
       setup.sh install --tool claude|codex|both [--replace] <skill>...
       setup.sh remove --tool claude|codex|both [--force] <skill>...
       setup.sh update [--tool claude|codex|both]
       setup.sh set --tool claude|codex|both <KEY> [VALUE]   (secret 키는 VALUE 없이 숨김 입력)
       setup.sh check <skill>
       setup.sh detect <skill>
       setup.sh design list
       setup.sh design install --tool claude|codex|both [--replace] <skill|core|extra|all>...
       setup.sh design remove --tool claude|codex|both [--force] <skill>...   (이름만, 묶음 core|extra|all 아님)
       setup.sh team source|list [--cwd DIR]
       setup.sh team diff <skill> [--cwd DIR]
       setup.sh team apply <skill> --sha <sha256> [--cwd DIR]
       setup.sh team refresh
       setup.sh gradle-headless status|install|remove
       setup.sh keep-awake status|install|remove   (macOS, scripts/keep-awake.sh로 위임 — install은 sudo 비밀번호 필요)
       setup.sh done
       setup.sh notify < SessionStart input
EOF
  exit 2
}

skills_dir() {
  case "$1" in
    claude) printf '%s\n' "${HM_CLAUDE_SKILLS_DIR:-$HOME/.claude/skills}" ;;
    codex) printf '%s\n' "${HM_CODEX_SKILLS_DIR:-$HOME/.agents/skills}" ;;
  esac
}

tools_for() {
  case "$1" in
    claude | codex) printf '%s\n' "$1" ;;
    both) printf '%s\n' claude codex ;;
    *) printf 'unknown tool: %s\n' "$1" >&2; exit 2 ;;
  esac
}

sha256_stdin() { { shasum -a 256 2>/dev/null || sha256sum; } | awk '{print $1}'; }

# 폴더 내용 해시: 상대 경로와 파일 해시 목록의 해시. .DS_Store 같은 OS 부산물은 뺀다.
# symlink와 빈 디렉터리도 넣는다 — 사용자가 더한 링크를 "손대지 않은 사본"으로 보고 지우지 않게.
# 일반 파일 줄의 형식은 그대로라 파일만 있는 기존 기록 해시는 바뀌지 않는다.
tree_sha() {
  (
    cd "$1"
    find . \( -type f -o -type l -o -type d -empty \) ! -name '.DS_Store' | LC_ALL=C sort | while IFS= read -r f; do
      if [[ -L "$f" ]]; then
        printf '%s -> %s\n' "$f" "$(readlink "$f")"
      elif [[ -d "$f" ]]; then
        printf '%s/\n' "$f"
      else
        printf '%s %s\n' "$f" "$(sha256_stdin <"$f")"
      fi
    done
  ) | sha256_stdin
}

# 스킬 자리에 디렉터리가 아닌 것(파일·symlink·깨진 링크)이 있으면 우리가 깐 사본이 아니다.
foreign_entry() { [[ -L "$1" || (-e "$1" && ! -d "$1") ]]; }

catalog_names() { jq -r '.skills[].name' "$CATALOG"; }
in_catalog() { jq -e --arg n "$1" 'any(.skills[]; .name == $n)' "$CATALOG" >/dev/null; }
catalog_version() { jq -r '.version' "$CATALOG"; }
# 팀 규칙 대상: 카탈로그 스킬 + 카탈로그 밖이지만 ~/.ai-harness/skills/<name>.md를 읽는 플러그인 스킬(기획 스킬 #765·#767, qa·issue #1224).
team_plugin_names() { printf '%s\n' policy-lookup policy-code-check dev-request plan-start policy-sync testcase-write decision-needed meeting-notes catalog prototype-kit persona-ux-check qa-board qa issue; }
team_names() { catalog_names; team_plugin_names; }
is_team_target() { in_catalog "$1" || [[ $'\n'"$(team_plugin_names)"$'\n' == *$'\n'"$1"$'\n'* ]]; }

read_state() {
  if [[ -f "$STATE" ]] && jq -e 'type == "object"' "$STATE" >/dev/null 2>&1; then
    cat "$STATE"
  else
    printf '{}\n'
  fi
}

write_state() { # stdin = new state
  local tmp="$STATE.tmp.$$"
  mkdir -p "$STATE_DIR"
  cat >"$tmp" && mv "$tmp" "$STATE"
}

record_sha() { read_state | jq -r --arg k "$1:$2" '.installed[$k].sha // ""'; }

# absent | current | outdated(관리 사본, 카탈로그가 더 새로움) | modified(관리 사본을 사용자가 고침) | foreign(우리가 깔지 않음)
skill_status() { # tool name
  local target recorded current
  target="$(skills_dir "$1")/$2"
  foreign_entry "$target" && { printf 'foreign\n'; return; }
  [[ -d "$target" ]] || { printf 'absent\n'; return; }
  recorded="$(record_sha "$1" "$2")"
  [[ -n "$recorded" ]] || { printf 'foreign\n'; return; }
  current="$(tree_sha "$target")"
  if [[ "$current" != "$recorded" ]]; then
    printf 'modified\n'
  elif [[ "$current" == "$(tree_sha "$CATALOG_DIR/$2")" ]]; then
    printf 'current\n'
  else
    printf 'outdated\n'
  fi
}

secrets_value() { # KEY → 값 (secrets.env를 source하지 않고 우리가 쓴 형식만 읽는다)
  local line re="^export $1='(.*)'\$" q="'"
  [[ -f "$SECRETS_FILE" ]] || return 1
  while IFS= read -r line; do
    if [[ "$line" =~ $re ]]; then
      local v="${BASH_REMATCH[1]}"
      printf '%s' "${v//$q\\$q$q/$q}"
      return 0
    fi
  done <"$SECRETS_FILE"
  return 1
}

settings_value() { [[ -f "$CLAUDE_SETTINGS" ]] && jq -er --arg k "$1" '.env[$k] // empty | select(. != "")' "$CLAUDE_SETTINGS" 2>/dev/null; }

# 키가 어디에 있는지: 프로세스 환경 → Claude settings.json env → secrets.env.
# 방금 넣은 값은 실행 중인 세션 환경에 없으므로 파일까지 본다.
# *_CMD(키를 꺼내는 명령)는 사용자 파일에서만 읽고 프로세스 환경의 것은 무시한다.
env_source() {
  local key="$1"
  if [[ "$key" != *_CMD* && -n "${!key:-}" ]]; then
    printf 'env\n'
  elif settings_value "$key" >/dev/null; then
    printf 'settings\n'
  elif secrets_value "$key" >/dev/null; then
    printf 'secrets\n'
  else
    printf 'missing\n'
  fi
}

# 값은 이 프로세스 안에서만 쓰고 출력하지 않는다.
resolve_value() {
  local key="$1"
  if [[ -n "${!key:-}" ]]; then printf '%s' "${!key}"; return 0; fi
  settings_value "$key" && return 0
  secrets_value "$key"
}

first_value() { local k; for k in "$@"; do resolve_value "$k" && return 0; done; return 1; }

env_report() { # name → [{keys, required, note, found:<key|null>, source}]
  local entries out='[]' entry key src found source
  entries="$(jq -c --arg n "$1" '.skills[] | select(.name == $n) | .env[]?' "$CATALOG")"
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    found=""; source="missing"
    while IFS= read -r key; do
      src="$(env_source "$key")"
      if [[ "$src" != missing ]]; then found="$key"; source="$src"; break; fi
    done < <(jq -r '.any[]' <<<"$entry")
    if [[ -z "$found" && "$1" == langfuse ]]; then # 기본 키가 없으면 PUBLIC·SECRET이 다 있는 첫 별칭 쌍으로 찾는다(#621)
      case "$(jq -r '.any[0]' <<<"$entry")" in
        LANGFUSE_PUBLIC_KEY) read -r found source _ _ <<<"$(lf_alias_pair)" || true ;;
        LANGFUSE_SECRET_KEY) read -r _ _ found source <<<"$(lf_alias_pair)" || true ;;
      esac
      [[ -n "$found" ]] || source="missing"
    fi
    out="$(jq -c --argjson e "$entry" --arg f "$found" --arg s "$source" \
      '. + [{keys:$e.any, required:($e.required // false), secret:($e.secret // false), note:($e.note // null), issue:($e.issue // null),
             found:(if $f == "" then null else $f end), source:$s}]' <<<"$out")"
  done <<<"$entries"
  printf '%s\n' "$out"
}

command_list() {
  local name tool status
  while IFS= read -r name; do
    local statuses='{}'
    for tool in claude codex; do
      status="$(skill_status "$tool" "$name")"
      statuses="$(jq -c --arg t "$tool" --arg s "$status" '. + {($t):$s}' <<<"$statuses")"
    done
    local profile="$PROFILE_DIR/$name.md"
    jq -cn --arg n "$name" --argjson st "$statuses" --argjson env "$(env_report "$name")" --slurpfile c "$CATALOG" \
      --arg profile "$profile" --argjson has_profile "$([[ -s "$profile" ]] && echo true || echo false)" \
      '($c[0].skills[] | select(.name == $n)) as $s
       | {name:$n, summary:$s.summary, status:$st, env:$env, profile:{path:$profile, exists:$has_profile, questions:($s.profile // [])}}'
  done < <(catalog_names)
}

copy_skill() { # tool name
  local dest tmp
  dest="$(skills_dir "$1")/$2"
  # 중간 사본을 스킬 폴더 밖에 둔다 — 중단돼 남아도 같은 이름 스킬이 둘 로드되지 않게.
  tmp="$STATE_DIR/tmp/$1-$2.$$"
  mkdir -p "$(skills_dir "$1")" "$STATE_DIR/tmp"
  rm -rf "$tmp"
  cp -R "$CATALOG_DIR/$2" "$tmp"
  rm -rf "$dest"
  mv "$tmp" "$dest"
  read_state | jq --arg k "$1:$2" --arg sha "$(tree_sha "$dest")" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '.installed[$k] = {sha:$sha, at:$now}' | write_state
}

backup_skill() { # tool name → 백업 경로 출력
  local src backup
  src="$(skills_dir "$1")/$2"
  backup="$STATE_DIR/backups/$1-$2-$(date +%Y%m%d%H%M%S)"
  mkdir -p "$STATE_DIR/backups"
  mv "$src" "$backup"
  printf '%s\n' "$backup"
}

forget_skill() { read_state | jq --arg k "$1:$2" 'del(.installed[$k])' | write_state; }

result() { jq -cn --arg tool "$1" --arg name "$2" --arg action "$3" --arg detail "${4:-}" \
  '{tool:$tool, name:$name, action:$action} + (if $detail == "" then {} else {detail:$detail} end)'; }

parse_tool_args() { # 공용 인자 파서: TOOL, FLAG, NAMES
  TOOL=""; FLAG=0; NAMES=()
  while (($#)); do
    case "$1" in
      --tool) TOOL="${2:-}"; shift 2 ;;
      --replace | --force) FLAG=1; shift ;;
      -*) usage ;;
      *) NAMES+=("$1"); shift ;;
    esac
  done
}

command_install() {
  parse_tool_args "$@"
  [[ -n "$TOOL" && ${#NAMES[@]} -gt 0 ]] || usage
  local name tool status backup
  for name in "${NAMES[@]}"; do
    in_catalog "$name" || { result "-" "$name" "unknown"; continue; }
    while IFS= read -r tool; do
      status="$(skill_status "$tool" "$name")"
      case "$status" in
        current) result "$tool" "$name" "unchanged" ;;
        absent | outdated) copy_skill "$tool" "$name"; result "$tool" "$name" "$([[ $status == absent ]] && echo installed || echo updated)" ;;
        modified | foreign)
          if ((FLAG)); then
            backup="$(backup_skill "$tool" "$name")"
            copy_skill "$tool" "$name"
            result "$tool" "$name" "replaced" "$backup"
          else
            result "$tool" "$name" "skipped" "$status"
          fi
          ;;
      esac
    done < <(tools_for "$TOOL")
  done
}

command_remove() {
  parse_tool_args "$@"
  [[ -n "$TOOL" && ${#NAMES[@]} -gt 0 ]] || usage
  local name tool status backup dir
  for name in "${NAMES[@]}"; do
    in_catalog "$name" || { result "-" "$name" "unknown"; continue; }
    while IFS= read -r tool; do
      status="$(skill_status "$tool" "$name")"
      case "$status" in
        absent) forget_skill "$tool" "$name"; result "$tool" "$name" "absent" ;;
        current | outdated | superseded)
          dir="$(skills_dir "$tool")"
          rm -rf "${dir:?}/$name"
          forget_skill "$tool" "$name"
          result "$tool" "$name" "removed"
          ;;
        modified)
          if ((FLAG)); then
            backup="$(backup_skill "$tool" "$name")"
            forget_skill "$tool" "$name"
            result "$tool" "$name" "removed" "$backup"
          else
            result "$tool" "$name" "skipped" "modified"
          fi
          ;;
        foreign) result "$tool" "$name" "skipped" "foreign" ;;
      esac
    done < <(tools_for "$TOOL")
  done
}

# 손대지 않은 관리 사본만 카탈로그에 맞춘다. 갱신한 이름을 줄마다 출력.
refresh_outdated() { # tools...
  local key tool name
  while IFS= read -r key; do
    tool="${key%%:*}"; name="${key#*:}"
    [[ "$tool" == claude || "$tool" == codex ]] || continue
    if [[ $# -gt 0 && " $* " != *" $tool "* ]]; then continue; fi
    in_catalog "$name" || continue
    if [[ "$(skill_status "$tool" "$name")" == outdated ]]; then
      copy_skill "$tool" "$name"
      printf '%s\n' "$name"
    fi
  done < <(read_state | jq -r '.installed // {} | keys[]')
}

command_update() {
  parse_tool_args "$@"
  local tools=() name
  if [[ -n "$TOOL" ]]; then
    while IFS= read -r name; do tools+=("$name"); done < <(tools_for "$TOOL")
  fi
  while IFS= read -r name; do
    [[ -n "$name" ]] && result "-" "$name" "updated"
  done < <(refresh_outdated "${tools[@]+"${tools[@]}"}")
  return 0
}

design_entry() { jq -c --arg n "$1" '.skills[] | select(.name == $n)' "$DESIGN_CATALOG"; }

design_names() { # core | extra | all | <name> → 이름 목록
  case "$1" in
    all) jq -r '.skills[].name' "$DESIGN_CATALOG" ;;
    core | extra) jq -r --arg b "$1" '.skills[] | select(.bundle == $b) | .name' "$DESIGN_CATALOG" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

design_path() { # entry tool → 원본 저장소 안 스킬 폴더 경로 (도구마다 다를 수 있다)
  jq -r --arg t "$2" '.source.path // "" | if type == "object" then (.[$t] // "") else . end' <<<"$1"
}

# builtin(그 도구나 ai-harness에 내장) | unavailable(내장이지만 이 도구엔 없음) | manual(원본 미고정 — setup이 설치하지 않음)
# | superseded(setup이 예전에 깐 사본인데 이제 ai-harness에 내장 — 지워도 된다)
# | absent | current | outdated(고정 ref가 바뀜) | modified | foreign
design_status() { # tool entry
  local tool="$1" entry="$2" name target recorded builtin
  name="$(jq -r '.name' <<<"$entry")"
  builtin="$(jq -r '.builtin // ""' <<<"$entry")"
  target="$(skills_dir "$tool")/$name"
  if [[ "$builtin" == ai-harness ]]; then
    # 사용자가 직접 둔 같은 이름 폴더는 foreign으로 남기고, setup이 기록한 사본만 superseded로 알린다.
    foreign_entry "$target" && { printf 'foreign\n'; return; }
    [[ -d "$target" ]] || { printf 'builtin\n'; return; }
    recorded="$(record_sha "$tool" "$name")"
    [[ -n "$recorded" ]] || { printf 'foreign\n'; return; }
    [[ "$(tree_sha "$target")" == "$recorded" ]] && printf 'superseded\n' || printf 'modified\n'
    return
  fi
  if [[ -n "$builtin" ]]; then
    [[ "$builtin" == "$tool" ]] && printf 'builtin\n' || printf 'unavailable\n'
    return
  fi
  if [[ "$(jq -r 'if .installable == false then "false" else "true" end' <<<"$entry")" == false ]]; then
    [[ -e "$target" || -L "$target" ]] && printf 'foreign\n' || printf 'manual\n'
    return
  fi
  foreign_entry "$target" && { printf 'foreign\n'; return; }
  [[ -d "$target" ]] || { printf 'absent\n'; return; }
  recorded="$(record_sha "$tool" "$name")"
  [[ -n "$recorded" ]] || { printf 'foreign\n'; return; }
  if [[ "$(tree_sha "$target")" != "$recorded" ]]; then
    printf 'modified\n'
  elif [[ "$(read_state | jq -r --arg k "$tool:$name" '.installed[$k].ref // ""')" == "$(jq -r '.source.ref' <<<"$entry")" ]]; then
    printf 'current\n'
  else
    printf 'outdated\n'
  fi
}

command_design_list() {
  local entry tool
  while IFS= read -r entry; do
    local statuses='{}'
    for tool in claude codex; do
      statuses="$(jq -c --arg t "$tool" --arg s "$(design_status "$tool" "$entry")" '. + {($t):$s}' <<<"$statuses")"
    done
    # 내장 스킬과 같은 이름으로 사용자가 직접 둔 폴더는 지우지 않지만, 이름이 겹친다는 사실은 알린다.
    jq -c --argjson st "$statuses" '{name, bundle, summary, builtin:(.builtin // null), license:(.license // null), source:(.source // null),
      review:(.review // null), overlaps:(.overlaps // null), absorbed:(.absorbed // null), note:(.note // null), status:$st,
      conflict:(if .builtin == "ai-harness" then ([$st | to_entries[] | select(.value == "foreign") | {key, value:"같은 이름 내장 스킬 있음 — 직접 둔 폴더라 지우지 않음, 필요하면 직접 정리"}] | from_entries | if . == {} then null else . end) else null end)}' <<<"$entry"
  done < <(jq -c '.skills[]' "$DESIGN_CATALOG")
}

# 카탈로그 값이 git 인자·경로로 들어가기 전에 모양을 확인한다(HM_SETUP_DESIGN_CATALOG로 바꿀 수 있으므로).
design_source_error() { # entry → 문제가 있으면 사유 출력
  jq -r '
    # 세그먼트는 허용 문자만: glob(*, [, 선행 !)은 sparse 패턴을 넓히고, "."은 .git까지 복사하며, ".."은 원본 밖을 가리킨다.
    def bad_segments: split("/") | any(. == "" or . == "." or . == ".." or startswith("-"));
    def bad_path: type != "string" or (test("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$") | not) or bad_segments;
    if (.source.repo // "" | (test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") | not) or bad_segments) then "invalid source.repo"
    elif (.source.ref // "" | test("^[0-9a-f]{40}$") | not) then "source.ref must be a 40-character commit"
    elif (.source.path | if type == "object" then ((.claude // "" | bad_path) or (.codex // "" | bad_path)) else bad_path end) then "invalid source.path"
    else empty end' <<<"$1"
}

# 원본 저장소용 git: 자격 증명·SSH 프롬프트에서 멈추지 않고, 느린 연결은 30초 뒤 끊고, 받은 저장소의 hook·LFS 필터를 돌리지 않는다.
design_git() { # work_dir git-args...
  local work="$1"
  shift
  GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -o BatchMode=yes' GIT_LFS_SKIP_SMUDGE=1 \
    git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 -c core.hooksPath=/dev/null \
    -c filter.lfs.smudge= -c filter.lfs.process= -c filter.lfs.required=false -C "$work" "$@"
}

# 원본 저장소의 고정 커밋에서 필요한 폴더와 루트 라이선스만 받는다(부분 클론 + sparse checkout).
fetch_design_source() { # entry work_dir — 실패 사유는 $STATE_DIR/.err
  local entry="$1" work="$2" repo ref p patterns=('/LICENSE*' '/COPYING*' '/NOTICE*')
  repo="$(jq -r '.source.repo' <<<"$entry")"
  ref="$(jq -r '.source.ref' <<<"$entry")"
  while IFS= read -r p; do patterns+=("/$p/"); done < <(jq -r '.source.path | if type == "object" then .[] else . end' <<<"$entry")
  : >"$STATE_DIR/.err"
  rm -rf "$work"
  mkdir -p "$work" \
    && design_git "$work" init -q 2>>"$STATE_DIR/.err" \
    && design_git "$work" remote add origin "$GIT_BASE/$repo" 2>>"$STATE_DIR/.err" \
    && design_git "$work" sparse-checkout set --no-cone "${patterns[@]}" 2>>"$STATE_DIR/.err" \
    || return 1
  design_git "$work" fetch -q --depth 1 --filter=blob:none origin "$ref" 2>"$STATE_DIR/.err" \
    || design_git "$work" fetch -q --depth 1 origin "$ref" 2>"$STATE_DIR/.err" || return 1
  design_git "$work" -c advice.detachedHead=false checkout -q FETCH_HEAD 2>>"$STATE_DIR/.err" || return 1
  [[ "$(design_git "$work" rev-parse HEAD)" == "$ref" ]] || { printf 'fetched commit is not %s\n' "$ref" >"$STATE_DIR/.err"; return 1; }
}

# 설치할 사본을 스킬 폴더 밖에 먼저 만들고 검증한다. 성공하면 그 경로, 실패하면 사유를 출력한다.
# 사용자 폴더는 이 단계가 끝날 때까지 건드리지 않는다.
stage_design_skill() { # tool entry work_dir
  local tool="$1" entry="$2" work="$3" name path src tmp lic
  name="$(jq -r '.name' <<<"$entry")"
  path="$(design_path "$entry" "$tool")"
  src="$work/$path"
  [[ -f "$src/SKILL.md" ]] || { printf 'SKILL.md not found at %s\n' "$path"; return 1; }
  grep -qE "^name:[[:space:]]*['\"]?${name}['\"]?[[:space:]]*\$" "$src/SKILL.md" || { printf 'SKILL.md name is not %s\n' "$name"; return 1; }
  tmp="$STATE_DIR/tmp/$tool-$name.$$"
  rm -rf "$tmp"
  cp -R "$src" "$tmp" || { rm -rf "$tmp"; printf 'copy failed\n'; return 1; }
  # 스킬 폴더에 라이선스가 없으면 원본 저장소 루트의 것을 함께 둔다 — 사용자 PC의 사본도 출처·조건을 안다.
  if ! compgen -G "$tmp/LICENSE*" >/dev/null; then
    for lic in "$work"/LICENSE* "$work"/COPYING* "$work"/NOTICE*; do
      [[ -f "$lic" ]] || continue
      cp "$lic" "$tmp/" || { rm -rf "$tmp"; printf 'copy failed\n'; return 1; }
    done
  fi
  printf '%s\n' "$tmp"
}

# 준비된 사본을 제자리에 둔다. 옮기다 실패하면 원래 폴더(또는 백업)를 되돌린다.
place_design_skill() { # tool entry staged backup → 실패 사유를 stdout
  local tool="$1" entry="$2" staged="$3" backup="$4" name dest old
  name="$(jq -r '.name' <<<"$entry")"
  dest="$(skills_dir "$tool")/$name"
  # 옮겨 둔 기존 폴더는 tmp가 아니라 backups에 둔다 — 중단돼도 with_lock trap이 tmp와 함께 지우지 않는다.
  old="$STATE_DIR/backups/old-$tool-$name-$(date +%Y%m%d%H%M%S).$$"
  mkdir -p "$(skills_dir "$tool")" "$STATE_DIR/backups" || { printf 'cannot create %s\n' "$(skills_dir "$tool")"; return 1; }
  if [[ -e "$dest" || -L "$dest" ]]; then
    rm -rf "$old"
    mv "$dest" "$old" || { rm -rf "$staged"; printf 'cannot move existing %s\n' "$dest"; return 1; }
  fi
  if ! mv "$staged" "$dest"; then
    rm -rf "$staged" "$dest"
    if [[ -e "$old" || -L "$old" ]]; then mv "$old" "$dest"; elif [[ -n "$backup" ]]; then mv "$backup" "$dest"; fi
    printf 'cannot place %s\n' "$dest"
    return 1
  fi
  rm -rf "$old"
  read_state | jq --arg k "$tool:$name" --arg sha "$(tree_sha "$dest")" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg src "$(jq -r '.source.repo' <<<"$entry")" --arg ref "$(jq -r '.source.ref' <<<"$entry")" \
    '.installed[$k] = {sha:$sha, at:$now, source:$src, ref:$ref}' | write_state
}

command_design_install() {
  parse_tool_args "$@"
  [[ -n "$TOOL" && ${#NAMES[@]} -gt 0 ]] || usage
  local arg name entry tool status backup work fetched why staged names=()
  for arg in "${NAMES[@]}"; do
    while IFS= read -r name; do names+=("$name"); done < <(design_names "$arg")
  done
  mkdir -p "$STATE_DIR/tmp"
  for name in "${names[@]+"${names[@]}"}"; do
    entry="$(design_entry "$name")"
    [[ -n "$entry" ]] || { result "-" "$name" "unknown"; continue; }
    work="$STATE_DIR/tmp/src-$name.$$"
    fetched=""
    while IFS= read -r tool; do
      status="$(design_status "$tool" "$entry")"
      # ai-harness에 내장된 스킬은 받지 않는다(--replace여도). 남아 있는 예전 사본은 remove가 지운다.
      if [[ "$(jq -r '.builtin // ""' <<<"$entry")" == ai-harness ]]; then
        result "$tool" "$name" "builtin"
        continue
      fi
      # 원본을 고정할 수 없는 스킬은 사용자가 직접 깐 사본이 있어도(--replace여도) 받지 않는다.
      if [[ "$(jq -r 'if .installable == false then "false" else "true" end' <<<"$entry")" == false ]]; then
        result "$tool" "$name" "skipped" "manual"
        continue
      fi
      case "$status" in
        builtin) result "$tool" "$name" "builtin" ;;
        unavailable) result "$tool" "$name" "skipped" "unavailable" ;;
        current) result "$tool" "$name" "unchanged" ;;
        absent | outdated | modified | foreign)
          if [[ "$status" == modified || "$status" == foreign ]] && ((FLAG == 0)); then
            result "$tool" "$name" "skipped" "$status"
            continue
          fi
          if [[ -z "$fetched" ]]; then
            why="$(design_source_error "$entry")"
            if [[ -n "$why" ]]; then
              printf '%s\n' "$why" >"$STATE_DIR/.err"; fetched=fail
            elif fetch_design_source "$entry" "$work"; then
              fetched=ok
            else
              fetched=fail
            fi
          fi
          if [[ "$fetched" == fail ]]; then
            result "$tool" "$name" "failed" "$(head -n 3 "$STATE_DIR/.err" 2>/dev/null | paste -sd' ' -)"
            continue
          fi
          if ! staged="$(stage_design_skill "$tool" "$entry" "$work")"; then
            result "$tool" "$name" "failed" "$staged"
            continue
          fi
          backup=""
          if [[ "$status" == modified || "$status" == foreign ]]; then
            backup="$(backup_skill "$tool" "$name")"
          fi
          if ! why="$(place_design_skill "$tool" "$entry" "$staged" "$backup")"; then
            result "$tool" "$name" "failed" "$why"
            continue
          fi
          case "$status" in
            absent) result "$tool" "$name" "installed" ;;
            outdated) result "$tool" "$name" "updated" ;;
            *) result "$tool" "$name" "replaced" "$backup" ;;
          esac
          ;;
      esac
    done < <(tools_for "$TOOL")
    rm -rf "$work"
  done
}

command_design_remove() {
  parse_tool_args "$@"
  [[ -n "$TOOL" && ${#NAMES[@]} -gt 0 ]] || usage
  local name entry tool status backup dir
  for name in "${NAMES[@]}"; do
    entry="$(design_entry "$name")"
    [[ -n "$entry" ]] || { result "-" "$name" "unknown"; continue; }
    while IFS= read -r tool; do
      status="$(design_status "$tool" "$entry")"
      case "$status" in
        absent | manual) forget_skill "$tool" "$name"; result "$tool" "$name" "absent" ;;
        builtin | unavailable) result "$tool" "$name" "skipped" "$status" ;;
        current | outdated | superseded)
          dir="$(skills_dir "$tool")"
          rm -rf "${dir:?}/$name"
          forget_skill "$tool" "$name"
          result "$tool" "$name" "removed"
          ;;
        modified)
          if ((FLAG)); then
            backup="$(backup_skill "$tool" "$name")"
            forget_skill "$tool" "$name"
            result "$tool" "$name" "removed" "$backup"
          else
            result "$tool" "$name" "skipped" "modified"
          fi
          ;;
        foreign) result "$tool" "$name" "skipped" "foreign" ;;
      esac
    done < <(tools_for "$TOOL")
  done
}

command_design() {
  local sub="${1:-}"
  (($#)) && shift
  case "$sub" in
    list) command_design_list ;;
    install) with_lock command_design_install "$@" ;;
    remove) with_lock command_design_remove "$@" ;;
    *) usage ;;
  esac
}

key_is_known() {
  [[ "$1" =~ ^GA_PROPERTY_[A-Z0-9][A-Z0-9_]*$ ]] && return 0 # GA 속성 별칭(GA_PROPERTY_<별칭>)
  jq -e --arg k "$1" 'any(.skills[].env[]?; .any | index($k))' "$CATALOG" >/dev/null
}
expand_home() { # 경로 앞의 ~/를 $HOME으로 (set 인자로 따옴표째 받은 경로)
  if [[ "${1:0:1}" == "~" && "${1:1:1}" == / ]]; then printf '%s/%s' "$HOME" "${1:2}"; else printf '%s' "$1"; fi
}
key_file_dest() { jq -er --arg k "$1" 'first(.skills[].env[]? | select(.any | index($k)) | .file // empty)' "$CATALOG" 2>/dev/null; }

# 키 파일(GA 서비스 계정 JSON 등)은 경로를 받아 하네스 데이터 디렉터리의 고정 위치(0600)로 복사하고 그 경로를 저장한다.
# 내용은 형식만 확인하고 출력하지 않는다. 원본은 지우지 않는다 — 복사본이 원본과 같은 내용으로 생긴 것을 확인했을 때만
# 결과에 원본 경로를 내 사용자가 지우게 한다. 이미 저장된 그 파일을 다시 넣으면(~/·상대 경로·링크 포함) 복사하지 않는다.
# '|| exit 1' 문맥에서 불려 set -e가 꺼지므로 단계마다 실패를 직접 확인한다.
import_key_file() { # KEY src → "<copied|same> <저장 경로>"
  local src rel dest tmp
  rel="$(key_file_dest "$1")"
  src="$(expand_home "$2")"
  [[ -f "$src" ]] || { printf 'key file not found: %s\n' "$src" >&2; return 1; }
  jq -e '.type == "service_account" and (.client_email | type == "string") and (.private_key | type == "string") and (.token_uri | type == "string")' \
    "$src" >/dev/null 2>&1 || { printf 'not a service account JSON key (content not shown): %s\n' "$src" >&2; return 1; }
  dest="$HM_DATA_DIR/$rel"
  (umask 077 && mkdir -p "$(dirname "$dest")") || { printf 'cannot create %s\n' "$(dirname "$dest")" >&2; return 1; }
  if [[ -e "$dest" && "$src" -ef "$dest" ]]; then
    chmod 600 "$dest" || return 1
    printf 'same %s' "$dest"
    return 0
  fi
  tmp="$dest.tmp.$$"
  if ! (umask 077 && cp "$src" "$tmp" && chmod 600 "$tmp" && mv "$tmp" "$dest"); then
    rm -f "$tmp"
    printf 'cannot copy the key file to %s (original kept)\n' "$dest" >&2
    return 1
  fi
  if [[ ! -f "$dest" ]] || ! cmp -s "$src" "$dest"; then printf 'copy check failed: %s (original kept)\n' "$dest" >&2; return 1; fi
  printf 'copied %s' "$dest"
}
key_is_secret() { [[ "$1" != *_CMD* ]] && jq -e --arg k "$1" 'any(.skills[].env[]?; (.any | index($k)) and (.secret // false))' "$CATALOG" >/dev/null; }

write_claude_env() { # KEY, 값은 stdin — jq 인자에 값을 싣지 않는다
  local tmp current='{}'
  mkdir -p "$(dirname "$CLAUDE_SETTINGS")"
  if [[ -f "$CLAUDE_SETTINGS" ]]; then
    jq -e 'type == "object"' "$CLAUDE_SETTINGS" >/dev/null 2>&1 || { printf 'not a JSON object, left unchanged: %s\n' "$CLAUDE_SETTINGS" >&2; return 1; }
    current="$(cat "$CLAUDE_SETTINGS")"
  fi
  tmp="$CLAUDE_SETTINGS.tmp.$$"
  (umask 077; jq -Rs --arg k "$1" --argjson cur "$current" '. as $v | $cur | .env = ((.env // {}) + {($k): $v})' >"$tmp")
  [[ -f "$CLAUDE_SETTINGS" ]] && chmod "$(filemode "$CLAUDE_SETTINGS")" "$tmp" 2>/dev/null
  mv "$tmp" "$CLAUDE_SETTINGS"
}

write_secret_env() { # KEY, 값은 stdin
  local value tmp q="'"
  value="$(cat)"
  tmp="$SECRETS_FILE.tmp.$$"
  (
    umask 077
    : >"$tmp"
    if [[ -f "$SECRETS_FILE" ]]; then grep -v "^export $1=" "$SECRETS_FILE" >"$tmp" || true; fi
    printf "export %s='%s'\n" "$1" "${value//$q/$q\\$q$q}" >>"$tmp"
  )
  mv "$tmp" "$SECRETS_FILE"
}

# 접속 정보 저장. secret 키는 명령 인자로 받지 않는다(셸 기록·프로세스 목록·대화 기록에 남지 않게):
# 터미널이면 숨김 입력, 아니면 stdin 한 줄(예: pbpaste | setup.sh set ...).
command_set() {
  local tool="" key="" value="" have_value=0 t
  while (($#)); do
    case "$1" in
      --tool) tool="${2:-}"; shift 2 ;;
      -*) usage ;;
      *) if [[ -z "$key" ]]; then key="$1"; else value="$1"; have_value=1; fi; shift ;;
    esac
  done
  [[ -n "$tool" && "$key" =~ ^[A-Z][A-Z0-9_]*$ ]] || usage
  key_is_known "$key" || { printf 'unknown key: %s\n' "$key" >&2; exit 2; }
  if ((have_value)); then
    key_is_secret "$key" && { printf '%s is a secret: run without VALUE and enter it at the hidden prompt\n' "$key" >&2; exit 2; }
  elif [[ -t 0 ]]; then
    printf '%s (입력이 보이지 않습니다): ' "$key" >&2
    IFS= read -rs value
    printf '\n' >&2
  else
    IFS= read -r value || true
  fi
  [[ -n "$value" ]] || { printf 'empty value, nothing saved\n' >&2; exit 1; }
  local tools imported how
  tools="$(tools_for "$tool")" || exit 2
  if key_file_dest "$key" >/dev/null; then
    imported="$(import_key_file "$key" "$value")" || exit 1
    how="${imported%% *}"
    if [[ "$how" == copied ]]; then
      jq -cn --arg k "$key" --arg d "${imported#* }" --arg s "$(expand_home "$value")" '{key:$k, imported:$d, original:$s, remove_original:true}'
    fi
    value="${imported#* }"
  fi
  while IFS= read -r t; do
    case "$t" in
      claude) printf '%s' "$value" | write_claude_env "$key"; jq -cn --arg k "$key" --arg p "$CLAUDE_SETTINGS" '{key:$k, tool:"claude", saved:$p}' ;;
      codex)
        printf '%s' "$value" | write_secret_env "$key"
        jq -cn --arg k "$key" --arg p "$SECRETS_FILE" '{key:$k, tool:"codex", saved:$p, shell_profile_line:"[ -f \"\($p)\" ] && . \"\($p)\""}'
        ;;
    esac
  done <<<"$tools"
}

# 연결 확인과 자동 감지는 읽기 전용 호출만 한다. 자격 증명은 curl 설정(stdin)으로 넘긴다.
http_get() { # url, curl 설정은 stdin → 본문 출력, 실패 시 "HTTP <code>"를 stderr
  local body code out
  if [[ -n "${HM_SETUP_HTTP:-}" ]]; then
    "$HM_SETUP_HTTP" "$1"
    return
  fi
  out="$(mktemp "${TMPDIR:-/tmp}/ai-harness-setup.XXXXXX")"
  code="$(curl -sS -o "$out" -w '%{http_code}' --connect-timeout 5 --max-time 20 -K - "$1" 2>/dev/null || true)"
  body="$(cat "$out")"; rm -f "$out"
  printf '%s' "$body"
  [[ "$code" =~ ^2 ]] || { printf 'HTTP %s\n' "${code:-000}" >&2; return 1; }
}

dd_conf() { printf 'header = "DD-API-KEY: %s"\nheader = "DD-APPLICATION-KEY: %s"\n' "$(first_value DATADOG_API_KEY DD_API_KEY)" "$(first_value DATADOG_APP_KEY DD_APP_KEY)"; }
dd_base() { printf 'https://api.%s' "$(first_value DATADOG_SITE DD_SITE || echo datadoghq.com)"; }
atl_conf() { printf 'user = "%s:%s"\n' "$(resolve_value ATLASSIAN_USER)" "$(resolve_value ATLASSIAN_API_TOKEN)"; }
bb_conf() { printf 'user = "%s:%s"\n' "$(resolve_value ATLASSIAN_USER)" "$(resolve_value BITBUCKET_API_TOKEN)"; }
bb_base() { printf 'https://api.bitbucket.org/2.0/repositories/%s' "$(resolve_value BITBUCKET_WORKSPACE)"; }
st_conf() { printf 'header = "Authorization: Bearer %s"\n' "$(resolve_value SENTRY_AUTH_TOKEN)"; }
st_base() { local u; u="$(resolve_value SENTRY_URL || echo https://sentry.io)"; printf '%s/api/0/organizations/%s' "${u%/}" "$(resolve_value SENTRY_ORG)"; }
# Langfuse 별칭(#621): 규칙은 lf.py aliases()와 같다. LANGFUSE_PUBLIC_KEY[_CMD][_<S>] 이름을 프로세스 환경·settings.json env·
# secrets.env에서 모으고, _CMD는 사용자 파일에 있을 때만 센다. 기본 키는 default, 별칭은 <S>를 소문자·'-'로 바꾼 이름.
lf_aliases() { # → default 먼저, 나머지는 정렬해 한 줄에 하나
  local src n rest lf_found=""
  while read -r src n; do
    [[ "$n" == LANGFUSE_PUBLIC_KEY* ]] || continue
    rest="${n#LANGFUSE_PUBLIC_KEY}"
    if [[ "$rest" == _CMD || "$rest" == _CMD_* ]]; then
      [[ "$src" == file ]] || continue
      rest="${rest#_CMD}"
    fi
    if [[ -z "$rest" ]]; then lf_found="$lf_found"$'\n'default; continue; fi
    [[ "$rest" =~ ^_[A-Z0-9_]+$ ]] || continue
    rest="$(printf '%s' "${rest#_}" | tr 'A-Z_' 'a-z-')"
    [[ "$rest" =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
    case "$rest" in cmd|cmd-*) continue ;; esac
    lf_found="$lf_found"$'\n'"$rest"
  done <<<"$(
    compgen -e | sed 's/^/env /'
    if [[ -f "$CLAUDE_SETTINGS" ]]; then jq -r '.env // {} | keys[]' "$CLAUDE_SETTINGS" 2>/dev/null | sed 's/^/file /' || true; fi
    if [[ -f "$SECRETS_FILE" ]]; then sed -nE 's/^export (LANGFUSE_PUBLIC_KEY[A-Z0-9_]*)=.*/file \1/p' "$SECRETS_FILE"; fi
  )"
  lf_found="$(printf '%s\n' "$lf_found" | sed '/^$/d' | sort -u)"
  if grep -qx default <<<"$lf_found"; then printf 'default\n'; fi
  grep -vx default <<<"$lf_found" || true
}
lf_suffix() { [[ "$1" == default ]] || printf '_%s' "$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"; }
lf_key_found() { # BASE suffix → "<키 이름> <출처>" (값 또는 사용자 파일의 _CMD)
  local k src
  for k in "$1$2" "$1_CMD$2"; do
    src="$(env_source "$k")"
    if [[ "$src" != missing ]]; then printf '%s %s\n' "$k" "$src"; return 0; fi
  done
  return 1
}
lf_alias_pair() { # → PUBLIC·SECRET이 다 있는 첫 별칭의 "<공개 키 이름> <출처> <비밀 키 이름> <출처>"
  local alias s pub sec
  while IFS= read -r alias; do
    [[ -n "$alias" ]] || continue
    s="$(lf_suffix "$alias")"
    if pub="$(lf_key_found LANGFUSE_PUBLIC_KEY "$s")" && sec="$(lf_key_found LANGFUSE_SECRET_KEY "$s")"; then
      printf '%s %s\n' "$pub" "$sec"; return 0
    fi
  done <<<"$(lf_aliases)"
  return 1
}
# Langfuse 키: 저장된 값, 없으면 사용자 파일의 <KEY>_CMD<S> 명령 출력(SSM·Vault 등). 값은 출력하지 않는다.
lf_key() { # BASE [suffix]
  local cmd value s="${2:-}"
  resolve_value "$1$s" && return 0
  cmd="$(settings_value "$1_CMD$s" || secrets_value "$1_CMD$s")" || return 1
  value="$(/bin/sh -c "$cmd" </dev/null 2>/dev/null)" || return 1
  [[ -n "$value" && "$value" != *$'\n'* ]] || return 1
  printf '%s' "$value"
}
lf_base() { # [suffix] → LANGFUSE_HOST<S> → LANGFUSE_HOST → 기본값
  local u
  u="$(resolve_value "LANGFUSE_HOST${1:-}" || resolve_value LANGFUSE_HOST || echo https://cloud.langfuse.com)"
  printf '%s' "${u%/}"
}
lf_check_one() { # alias → {alias, ok, as} | {alias, ok, error, hint}
  local alias="$1" s pk sk body ok=true who="" err=""
  s="$(lf_suffix "$alias")"
  if ! lf_key_found LANGFUSE_PUBLIC_KEY "$s" >/dev/null; then ok=false; err="missing LANGFUSE_PUBLIC_KEY$s"
  elif ! lf_key_found LANGFUSE_SECRET_KEY "$s" >/dev/null; then ok=false; err="missing LANGFUSE_SECRET_KEY$s"
  elif ! pk="$(lf_key LANGFUSE_PUBLIC_KEY "$s")" || ! sk="$(lf_key LANGFUSE_SECRET_KEY "$s")"; then ok=false; err="key command failed"
  elif body="$(printf 'user = "%s:%s"\n' "$pk" "$sk" | http_get "$(lf_base "$s")/api/public/projects" 2>"$STATE_DIR/.err")"; then
    who="$(jq -r '[.data[]?.name] | join(", ")' <<<"$body")"
  else ok=false; err="$(head -1 "$STATE_DIR/.err")"; fi
  rm -f "$STATE_DIR/.err"
  jq -cn --arg a "$alias" --argjson ok "$ok" --arg who "$who" --arg err "$err" --arg hint "$( [[ $ok == true ]] || check_hint langfuse "$err" "$alias")" \
    '{alias:$a, ok:$ok} + (if $ok then {as:$who} else {error:$err, hint:$hint} end)'
}
# GA(#639): 키 파일 존재·권한은 여기서, 서명·토큰·속성 metadata 조회는 카탈로그의 ga.py check가 한다(같은 설정 파일을 읽는다).
# GA_KEY_FILE이 비어 있으면 gcloud 개인 로그인(ADC) 확인과 '인증 없음' 판정도 ga.py가 한다(#884).
# 별칭(#655): 규칙은 ga.py aliases()와 같다. GA_PROPERTY_ID는 default, GA_PROPERTY_<S>는 <S>를 소문자·'-'로 바꾼 이름. 값이 빈 키는 건너뛴다.
ga_aliases() { # → default 먼저, 나머지는 정렬해 한 줄에 하나
  local n rest ga_found=""
  while read -r n; do
    [[ "$n" =~ ^GA_PROPERTY_[A-Z0-9_]+$ ]] || continue
    resolve_value "$n" >/dev/null || continue
    rest="${n#GA_PROPERTY_}"
    if [[ "$rest" == ID ]]; then ga_found="$ga_found"$'\n'default; continue; fi
    ga_found="$ga_found"$'\n'"$(printf '%s' "$rest" | tr 'A-Z_' 'a-z-')"
  done <<<"$(
    compgen -e
    if [[ -f "$CLAUDE_SETTINGS" ]]; then jq -r '.env // {} | keys[]' "$CLAUDE_SETTINGS" 2>/dev/null || true; fi
    if [[ -f "$SECRETS_FILE" ]]; then sed -nE 's/^export (GA_PROPERTY_[A-Z0-9_]*)=.*/\1/p' "$SECRETS_FILE"; fi
  )"
  ga_found="$(printf '%s\n' "$ga_found" | sed '/^$/d' | sort -u)"
  if grep -qx default <<<"$ga_found"; then printf 'default\n'; fi
  grep -vx default <<<"$ga_found" || true
}
ga_check() { # [alias] → ga.py check --json 한 줄 (default·빈 값은 --prop 없이)
  local cmd="${HM_SETUP_GA:-}" args=(check --json)
  [[ -z "${1:-}" || "$1" == default ]] || args+=(--prop "$1")
  if [[ -z "$cmd" ]]; then
    HARNESS_METRICS_DIR="$HM_DATA_DIR" HARNESS_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" python3 -I "$CATALOG_DIR/ga/scripts/ga.py" "${args[@]}"
  else
    HARNESS_METRICS_DIR="$HM_DATA_DIR" HARNESS_CLAUDE_SETTINGS="$CLAUDE_SETTINGS" "$cmd" "${args[@]}"
  fi
}
ga_check_one() { # alias → {alias, ok, as} | {alias, ok, error, hint}
  local alias="$1" body ok=true who="" err=""
  body="$(ga_check "$alias" 2>/dev/null || true)"
  if [[ "$(jq -r '.ok' <<<"$body" 2>/dev/null)" == true ]]; then who="$(jq -r '"\(.as) (property \(.property))"' <<<"$body")"
  else
    ok=false
    err="$(jq -r '[.error, (.reason // "" | select(. != ""))] | join(" ")' <<<"$body" 2>/dev/null || true)"
    [[ -n "$err" ]] || err="ga.py failed"
    err="$(printf '%s' "$err" | head -1)"
  fi
  jq -cn --arg a "$alias" --argjson ok "$ok" --arg who "$who" --arg err "$err" --arg hint "$( [[ $ok == true ]] || check_hint ga "$err" "$alias")" \
    '{alias:$a, ok:$ok} + (if $ok then {as:$who} else {error:$err, hint:$hint} end)'
}
# Discord 허브(#782): 봇 토큰이 키체인에 있어 env 목록으로는 준비 여부를 알 수 없다 — 카탈로그의 hub.py check가 설정·토큰·서버·채널·에이전트를 본다.
dh_check() { # → hub.py check --json 한 줄
  local cmd="${HM_SETUP_DISCORD_HUB:-}"
  if [[ -z "$cmd" ]]; then
    HARNESS_METRICS_DIR="$HM_DATA_DIR" python3 -I -B "$CATALOG_DIR/discord-hub/scripts/hub.py" check --json
  else
    HARNESS_METRICS_DIR="$HM_DATA_DIR" "$cmd" check --json
  fi
}
mask_email() { sed -E 's/^(.).*@/\1***@/'; }

check_hint() { # skill, http 오류, [langfuse·ga 별칭] → 원인 안내
  local alias="${3:-default}"
  if [[ "$1" == ga && "$alias" != default ]]; then
    case "$2" in
      "HTTP 404"* | "HTTP 400"* | "bad property"*) printf '별칭 %s의 속성 ID가 틀림 — GA 관리 → 속성 세부정보의 숫자 속성 ID를 GA_PROPERTY%s로 set한다 (G-XXXX 측정 ID 아님)' "$alias" "$(lf_suffix "$alias")"; return ;;
    esac
  fi
  if [[ "$1" == langfuse && "$alias" != default ]]; then
    case "$2" in
      "HTTP 401") printf '별칭 %s의 키가 틀렸거나 리전(host)이 다름 — 키를 만든 주소가 us.·jp.cloud.langfuse.com이면 LANGFUSE_HOST%s를 그 주소로 set하거나 scripts/register.py %s로 다시 등록한다' "$alias" "$(lf_suffix "$alias")" "$alias"; return ;;
      missing\ *) printf '별칭 %s의 키 쌍 중 하나가 없음 — scripts/register.py %s로 키 쌍을 다시 등록한다' "$alias" "$alias"; return ;;
    esac
  fi
  case "$1:$2" in
    langfuse:"key command failed") printf 'LANGFUSE_*_KEY_CMD 명령이 실패했거나 키 한 줄을 출력하지 않음 — 별도 터미널에서 그 명령을 직접 실행해 로그인·권한(SSM이면 ssm:GetParameter·kms:Decrypt)을 확인한다' ;;
    ga:*SERVICE_DISABLED*) printf '키를 만든(개인 로그인이면 quota project의) GCP 프로젝트에서 Google Analytics Data API가 사용 설정되지 않음 — API 및 서비스 → 라이브러리에서 사용 설정하고 몇 분 뒤 다시 확인한다' ;;
    ga:*ACCESS_TOKEN_SCOPE_INSUFFICIENT*) printf '개인 로그인에 analytics.readonly scope가 없음 — gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform 로 --scopes를 붙여 다시 로그인한다' ;;
    ga:"HTTP 403"*) printf '서비스 계정이나 로그인한 구글 계정이 이 GA 속성에 없음 — GA 관리 → 속성 액세스 관리에 서비스 계정 이메일(또는 로그인한 구글 계정)을 뷰어로 추가한다 (속성 ID가 맞는지도 확인)' ;;
    ga:"HTTP 404"* | ga:"HTTP 400"* | ga:"bad property"*) printf '속성 ID가 틀림 — GA 관리 → 속성 세부정보의 숫자 속성 ID를 GA_PROPERTY_ID로 set한다 (G-XXXX 측정 ID 아님)' ;;
    ga:"no credentials"*) printf 'GA 인증이 없음 — (a) 서비스 계정 JSON 키: set --tool <도구> GA_KEY_FILE <내려받은 JSON 경로>, 또는 (b) 개인 구글 계정 로그인: gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform' ;;
    ga:"adc token request failed"*) printf 'gcloud 개인 로그인 토큰이 만료·폐기됨 — gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform 로 다시 로그인한다' ;;
    ga:"bad adc file") printf 'gcloud ADC 파일 형식을 쓸 수 없음(authorized_user·service_account만 지원) — gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform 로 다시 로그인한다' ;;
    ga:"adc file not found") printf 'GOOGLE_APPLICATION_CREDENTIALS 경로에 파일이 없음 — 경로를 고치거나 지우고 gcloud auth application-default login --scopes=https://www.googleapis.com/auth/analytics.readonly,https://www.googleapis.com/auth/cloud-platform 로 로그인한다' ;;
    ga:"token request failed"*) printf '키가 폐기됐거나 컴퓨터 시계가 어긋남 — 새 JSON 키를 받아 set --tool <도구> GA_KEY_FILE <경로>로 다시 저장한다' ;;
    ga:"key file not found") printf 'GA_KEY_FILE 경로에 파일이 없음 — set --tool <도구> GA_KEY_FILE <내려받은 JSON 경로>로 다시 저장한다' ;;
    ga:"key file permissions") printf '키 파일을 다른 사용자가 읽을 수 있음 — chmod 600 <GA_KEY_FILE 경로>' ;;
    ga:"HTTP 401"*) printf '토큰이 거부됨 — 키가 폐기됐을 수 있다. 새 JSON 키를 받아 set --tool <도구> GA_KEY_FILE <경로>로 다시 저장한다' ;;
    ga:"openssl failed"*) printf '키로 서명하지 못함 — 키 파일이 손상됐을 수 있다. 새 JSON 키를 받아 set --tool <도구> GA_KEY_FILE <경로>로 다시 저장한다' ;;
    ga:"openssl not available"*) printf 'openssl을 실행하지 못함 — openssl을 설치하고 PATH에서 찾을 수 있는지 확인한다' ;;
    ga:"key temp file failed"*) printf '서명용 임시 키 파일을 쓰지 못함 — 하네스 데이터 폴더(~/.ai-harness)의 cache/ga-sign 폴더 권한과 디스크 공간을 확인한다' ;;
    ga:"bad key file") printf '서비스 계정 JSON 키가 아님 — GCP 서비스 계정 → 키 → JSON으로 새로 받는다' ;;
    ga:"ga.py failed"*) printf 'ga.py를 실행하지 못함 — python3·openssl이 있는지 확인한다' ;;
    discord-hub:"hub.py failed"*) printf 'hub.py를 실행하지 못함 — python3가 있는지 확인한다' ;;
    discord-hub:*) printf '스킬 본문의 설정 단계를 따른다 — 설치한 스킬의 scripts/hub.py check가 항목별 상태를 보여 준다' ;;
    langfuse:"HTTP 401") printf '키가 틀렸거나 리전(host)이 다름 — 키를 만든 주소가 us.·jp.cloud.langfuse.com이면 LANGFUSE_HOST를 그 주소로 set한다' ;;
    bitbucket:"HTTP 401") printf 'Bitbucket용으로 scope를 골라 만든 토큰이 아니거나 만료됨 — Create API token with scopes에서 Bitbucket을 골라 새로 만들고 BITBUCKET_API_TOKEN으로 set한다' ;;
    bitbucket:"HTTP 403") printf '토큰 scope 부족 — read:repository:bitbucket, read:pullrequest:bitbucket' ;;
    bitbucket:"HTTP 404") printf '워크스페이스가 틀림 — https://bitbucket.org/<워크스페이스>/<저장소>의 <워크스페이스>를 BITBUCKET_WORKSPACE로 set한다' ;;
    bitbucket:"no repositories") printf '이 계정에 보이는 저장소가 없음 — BITBUCKET_WORKSPACE와 워크스페이스 권한을 확인한다' ;;
    *:"HTTP 401") printf '자격 증명이 틀렸거나 만료됨 — 토큰을 다시 발급해 set으로 넣는다' ;;
    datadog:"HTTP 403") printf 'Application key scope 부족 — user_access_read 등 읽기 scope를 더한다' ;;
    sentry:"HTTP 403") printf '토큰 scope 부족 — org:read, project:read, event:read' ;;
    *:"HTTP 403") printf '계정 권한 부족' ;;
    *:"HTTP 404") printf '주소가 틀림 — base URL·사이트·조직 slug를 확인한다' ;;
    *:"HTTP 000") printf '연결 실패 — 주소·네트워크·VPN을 확인한다' ;;
    *) printf '%s' "$2" ;;
  esac
}

command_check() {
  local name="${1:-}" body err="" ok=true who="" hint="" projects=""
  in_catalog "$name" || usage
  local missing
  missing="$(env_report "$name" | jq -r '[.[] | select(.required and .found == null) | .keys[0]] | join(",")')"
  if [[ -n "$missing" ]]; then
    jq -cn --arg n "$name" --arg m "$missing" '{name:$n, ok:false, missing:($m | split(",")), hint:"필수 키가 없다 — set으로 넣는다"}'
    return 0
  fi
  case "$name" in
    datadog)
      if body="$(dd_conf | http_get "$(dd_base)/api/v1/validate" 2>"$STATE_DIR/.err")" && [[ "$(jq -r '.valid' <<<"$body" 2>/dev/null)" == true ]]; then
        if body="$(dd_conf | http_get "$(dd_base)/api/v2/current_user" 2>"$STATE_DIR/.err")"; then
          who="$(jq -r '.data.attributes.email // .data.attributes.handle // ""' <<<"$body" | mask_email)"
        else ok=false; err="$(cat "$STATE_DIR/.err")"; fi
      else ok=false; err="$(cat "$STATE_DIR/.err")"; [[ -n "$err" ]] || err="HTTP 403"; fi
      ;;
    sentry)
      if body="$(st_conf | http_get "$(st_base)/" 2>"$STATE_DIR/.err")"; then who="$(jq -r '.name // .slug' <<<"$body")"
      else ok=false; err="$(cat "$STATE_DIR/.err")"; fi
      ;;
    jira)
      if body="$(atl_conf | http_get "$(resolve_value JIRA_BASE_URL | sed 's:/*$::')/rest/api/3/myself" 2>"$STATE_DIR/.err")"; then who="$(jq -r '.displayName // ""' <<<"$body")"
      else ok=false; err="$(cat "$STATE_DIR/.err")"; fi
      ;;
    confluence)
      if body="$(atl_conf | http_get "$(resolve_value CONFLUENCE_BASE_URL | sed 's:/*$::')/rest/api/user/current" 2>"$STATE_DIR/.err")" \
        && [[ "$(jq -r '.type' <<<"$body" 2>/dev/null)" != anonymous ]]; then who="$(jq -r '.displayName // ""' <<<"$body")"
      else ok=false; err="$(cat "$STATE_DIR/.err" 2>/dev/null)"; [[ -n "$err" ]] || err="HTTP 401"; fi
      ;;
    bitbucket) # 권한이 없어도 빈 목록에 200을 주므로, 저장소가 하나라도 보여야 연결로 본다(#1362).
      if body="$(bb_conf | http_get "$(bb_base)?role=member&pagelen=1" 2>"$STATE_DIR/.err")"; then
        who="$(jq -r '.values[0].workspace | .name // .slug // ""' <<<"$body" 2>/dev/null || true)"
        [[ -n "$who" ]] || { ok=false; err="no repositories"; }
      else ok=false; err="$(cat "$STATE_DIR/.err")"; fi
      ;;
    ga) # 키 파일은 모든 속성이 같이 쓰므로 한 번만 먼저 보고, 통과하면 기본 속성과 별칭마다 확인한다(#655).
      local kf mode alias
      kf="$(resolve_value GA_KEY_FILE || true)"
      kf="$(expand_home "$kf")"
      if [[ -n "$kf" && ! -f "$kf" ]]; then ok=false; err="key file not found"
      elif [[ -n "$kf" ]] && mode="$(filemode "$kf")" && [[ ! "$mode" =~ 00$ ]]; then ok=false; err="key file permissions"
      else
        projects='[]'
        while IFS= read -r alias; do
          [[ -n "$alias" ]] || continue
          projects="$(jq -c --argjson p "$(ga_check_one "$alias")" '. + [$p]' <<<"$projects")"
        done <<<"$(ga_aliases)"
        if [[ "$projects" == '[]' ]]; then ok=false; err="missing GA_PROPERTY_ID"
        elif [[ "$(jq -r 'map(.alias) == ["default"]' <<<"$projects")" == true ]]; then
          ok="$(jq -r '.[0].ok' <<<"$projects")"; who="$(jq -r '.[0].as // ""' <<<"$projects")"; err="$(jq -r '.[0].error // ""' <<<"$projects")"
        else
          ok="$(jq -r 'all(.ok)' <<<"$projects")"
          who="$(jq -r '[.[] | select(.ok) | "\(.alias): \(.as)"] | join(", ")' <<<"$projects")"
          err="$(jq -r '[.[] | select(.ok | not) | "\(.alias): \(.error)"] | join(", ")' <<<"$projects")"
          hint="$(jq -r 'first(.[] | select(.ok | not) | .hint) // ""' <<<"$projects")"
        fi
      fi
      ;;
    discord-hub) # env 키가 없다 — 허브의 점검 결과(봇 계정·첫 문제)를 그대로 전한다(#782).
      body="$(dh_check 2>/dev/null || true)"
      if [[ "$(jq -r '.ok' <<<"$body" 2>/dev/null)" == true ]]; then who="$(jq -r '.as // ""' <<<"$body")"
      else
        ok=false
        err="$(jq -r '.error // ""' <<<"$body" 2>/dev/null || true)"
        [[ -n "$err" ]] || err="hub.py failed"
      fi
      ;;
    langfuse) # 기본 키와 별칭마다 확인한다(#621). 기본 키 하나뿐이면 as·error·hint는 예전 형식 그대로.
      local alias
      projects='[]'
      while IFS= read -r alias; do
        [[ -n "$alias" ]] || continue
        projects="$(jq -c --argjson p "$(lf_check_one "$alias")" '. + [$p]' <<<"$projects")"
      done <<<"$(lf_aliases)"
      if [[ "$projects" == '[]' ]]; then ok=false; err="missing LANGFUSE_PUBLIC_KEY"
      elif [[ "$(jq -r 'map(.alias) == ["default"]' <<<"$projects")" == true ]]; then
        ok="$(jq -r '.[0].ok' <<<"$projects")"; who="$(jq -r '.[0].as // ""' <<<"$projects")"; err="$(jq -r '.[0].error // ""' <<<"$projects")"
      else
        ok="$(jq -r 'all(.ok)' <<<"$projects")"
        who="$(jq -r '[.[] | select(.ok) | "\(.alias): \(.as)"] | join(", ")' <<<"$projects")"
        err="$(jq -r '[.[] | select(.ok | not) | "\(.alias): \(.error)"] | join(", ")' <<<"$projects")"
        hint="$(jq -r 'first(.[] | select(.ok | not) | .hint) // ""' <<<"$projects")"
      fi
      ;;
  esac
  rm -f "$STATE_DIR/.err"
  err="$(printf '%s' "$err" | head -1)"
  if [[ $ok == true ]]; then hint=""; else hint="${hint:-$(check_hint "$name" "$err")}"; fi
  jq -cn --arg n "$name" --argjson ok "$ok" --arg who "$who" --arg err "$err" --arg hint "$hint" --argjson p "${projects:-null}" \
    '{name:$n, ok:$ok} + (if $ok then {as:$who} else {error:$err, hint:$hint} end) + (if $p then {projects:$p} else {} end)'
}

# 프로필 질문의 선택지를 계정에서 읽어 온다. 실패하면 빈 값 — 셋업은 사람에게 물어 진행한다.
command_detect() {
  local name="${1:-}" out='{}' project=""
  in_catalog "$name" || usage
  [[ "${2:-}" == --project ]] && project="${3:-}"
  case "$name" in
    datadog)
      out="$(dd_conf | HM_SETUP_POST='{"filter":{"query":"status:error","from":"now-24h","to":"now"},"compute":[{"aggregation":"count"}],"group_by":[{"facet":"service","limit":20}]}' \
        http_post "$(dd_base)/api/v2/logs/analytics/aggregate" 2>/dev/null \
        | jq -c '{error_services:([.data.buckets[]? | {service:.by.service, count:.computes.c0}] | sort_by(-.count))}' 2>/dev/null || echo '{}')"
      ;;
    sentry)
      out="$(st_conf | http_get "$(st_base)/projects/" 2>/dev/null | jq -c '{projects:[.[]? | {slug, platform}]}' 2>/dev/null || echo '{}')"
      ;;
    jira)
      local base fields projects types='[]' issue="" transitions='[]'
      base="$(resolve_value JIRA_BASE_URL | sed 's:/*$::')"
      fields="$(atl_conf | http_get "$base/rest/api/3/field" 2>/dev/null \
        | jq -c '[.[]? | select((.schema.custom // "") | test("gh-sprint$|gh-epic-link$")) | {id, name, type:(.schema.custom | sub(".*:"; ""))}]' 2>/dev/null || echo '[]')"
      projects="$(atl_conf | http_get "$base/rest/api/3/project/recent?maxResults=20" 2>/dev/null | jq -c '[.[]? | {key, name}]' 2>/dev/null || echo '[]')"
      # 이슈 타입 계층·쓰지 않는 상태 질문의 선택지: 기본 프로젝트(없으면 최근 프로젝트)의 생성 가능 타입과 최근 이슈의 전환 목록.
      [[ -n "$project" ]] || project="$(jq -r '.[0].key // empty' <<<"$projects")"
      if [[ "$project" =~ ^[A-Z][A-Z0-9_]+$ ]]; then
        types="$(atl_conf | http_get "$base/rest/api/3/issue/createmeta/$project/issuetypes?maxResults=100" 2>/dev/null \
          | jq -c '[(.issueTypes // .values // [])[]? | {id, name, subtask:(.subtask // false), hierarchy:(.hierarchyLevel // null)}]' 2>/dev/null || echo '[]')"
        issue="$(atl_conf | http_get "$base/rest/api/3/search/jql?jql=project%3D$project%20ORDER%20BY%20updated%20DESC&maxResults=1&fields=status" 2>/dev/null \
          | jq -r '.issues[0].key // empty' 2>/dev/null || true)"
        if [[ "$issue" =~ ^[A-Z][A-Z0-9_]+-[0-9]+$ ]]; then
          transitions="$(atl_conf | http_get "$base/rest/api/3/issue/$issue/transitions" 2>/dev/null \
            | jq -c '[.transitions[]? | {id, name, to:.to.name, category:(.to.statusCategory.key // null)}]' 2>/dev/null || echo '[]')"
        else
          issue=""
        fi
      else
        project=""
      fi
      out="$(jq -cn --argjson f "$fields" --argjson p "$projects" --arg project "$project" --argjson t "$types" --arg issue "$issue" --argjson tr "$transitions" \
        '{fields:$f, recent_projects:$p, project:(if $project == "" then null else $project end), issue_types:$t,
          transitions:{issue:(if $issue == "" then null else $issue end), list:$tr}}')"
      ;;
    confluence)
      out="$(atl_conf | http_get "$(resolve_value CONFLUENCE_BASE_URL | sed 's:/*$::')/api/v2/spaces?limit=50&type=global" 2>/dev/null \
        | jq -c '{spaces:[.results[]? | {key, name}]}' 2>/dev/null || echo '{}')"
      ;;
    bitbucket)
      out="$(bb_conf | http_get "$(bb_base)?role=member&sort=-updated_on&pagelen=20" 2>/dev/null \
        | jq -c '{repos:[.values[]? | {slug, main:(.mainbranch.name // null)}]}' 2>/dev/null || echo '{}')"
      ;;
  esac
  jq -c --arg n "$name" '{name:$n} + .' <<<"$out"
}

http_post() { # url, 본문은 HM_SETUP_POST, curl 설정은 stdin
  if [[ -n "${HM_SETUP_HTTP:-}" ]]; then
    "$HM_SETUP_HTTP" "$1" "$HM_SETUP_POST"
    return
  fi
  curl -sS --fail --connect-timeout 5 --max-time 20 -K - -X POST -H 'Content-Type: application/json' --data-binary "$HM_SETUP_POST" "$1"
}

# 팀 규칙: 조직이 한 곳(git 저장소 또는 로컬 경로)의 skills/<name>.md에 둔 규칙을 사용자 규칙 파일의 팀 블록으로 가져온다.
# 원본은 개인 config(HM_TEAM_RULES) 또는 저장소 표식(harness.json·workspace.json의 team_rules)에서만 찾는다 — 내용이 에이전트 지시가 되므로.
# 자동으로 덮어쓰지 않는다: diff로 보여 주고, 확인한 sha로만 apply한다. 블록 밖(개인 규칙)은 건드리지 않는다.
TEAM_DIR="$STATE_DIR/team"
TEAM_BEGIN='<!-- ai-harness:team-rules:begin'
TEAM_END='<!-- ai-harness:team-rules:end -->'
TEAM_MARK_RE='^<!-- ai-harness:team-rules:begin source="([^"]*)" ref="([^"]*)" sha256="([0-9a-f]{64})" -->$'

team_is_git() { [[ "$1" =~ ^(https://|ssh://|git@|file://) ]]; }

team_normalize() { # source base_dir → 로컬 경로는 절대 경로로
  local src="$1"
  if team_is_git "$src"; then printf '%s\n' "$src"; return; fi
  case "$src" in
    \~) src="$HOME" ;;
    \~/*) src="$HOME/${src#??}" ;;
    /*) ;;
    *) src="$2/$src" ;;
  esac
  if [[ -d "$src" ]]; then (cd "$src" && pwd -P); else printf '%s\n' "$src"; fi
}

team_invalid() { # source ref → 문제가 있으면 사유 출력
  if [[ -z "$1" || "$1" == *[\"\>]* || "$1" == *$'\n'* || "$1" == -* ]]; then
    printf 'invalid team rules source\n'
  elif team_is_git "$1" && [[ "$1" =~ [[:space:]] ]]; then
    printf 'invalid team rules source\n'
  elif [[ "$1" =~ ^https://[^/]*@ ]]; then
    printf 'team rules source must not carry credentials\n'
  elif [[ -n "$2" && ( ! "$2" =~ ^[A-Za-z0-9._/-]+$ || "$2" == -* || "$2" == *..* ) ]]; then
    printf 'invalid team rules ref\n'
  fi
}

# 원본 발견: 개인 config → cwd에서 위로 올라가며 가장 가까운 .ai-harness/harness.json·workspace.json의 team_rules.
team_discover() { # cwd → {source, ref, from} 또는 {source:null}
  local dir m f src
  if [[ -n "${HM_TEAM_RULES:-}" ]]; then
    jq -cn --arg s "$(team_normalize "$HM_TEAM_RULES" "$HOME")" --arg r "${HM_TEAM_RULES_REF:-}" '{source:$s, ref:$r, from:"config"}'
    return
  fi
  dir="$(cd "$1" 2>/dev/null && pwd -P)" || dir=""
  while [[ -n "$dir" ]]; do
    for f in harness.json workspace.json; do
      m="$dir/.ai-harness/$f"
      [[ -f "$m" ]] || continue
      src="$(jq -r '.team_rules.source // empty | strings' "$m" 2>/dev/null || true)"
      [[ -n "$src" ]] || continue
      jq -cn --arg s "$(team_normalize "$src" "$dir")" --arg r "$(jq -r '.team_rules.ref // "" | strings' "$m" 2>/dev/null)" --arg f "$m" \
        '{source:$s, ref:$r, from:$f}'
      return
    done
    [[ "$dir" == / ]] && break
    dir="$(dirname "$dir")"
  done
  printf '{"source":null}\n'
}

team_cache() { printf '%s/%s\n' "$TEAM_DIR" "$(printf '%s\n%s' "$1" "$2" | sha256_stdin | cut -c1-16)"; }

# 원본을 받는다. 로컬 경로는 그 자리를 읽고, git은 skills/만 캐시로 받는다(프롬프트·hook·LFS 없이).
team_fetch() { # source ref — 실패 사유는 stderr
  local src="$1" ref="$2" cache work why
  why="$(team_invalid "$src" "$ref")"
  [[ -z "$why" ]] || { printf '%s\n' "$why" >&2; return 1; }
  team_is_git "$src" || return 0
  cache="$(team_cache "$src" "$ref")"
  work="$TEAM_DIR/work.$$"
  mkdir -p "$cache"
  date +%s >"$cache/attempted_at"
  rm -rf "$work"
  mkdir -p "$work"
  if ! { design_git "$work" init -q \
    && design_git "$work" remote add origin "$src" \
    && design_git "$work" sparse-checkout set --no-cone '/skills/' \
    && design_git "$work" fetch -q --depth 1 origin "${ref:-HEAD}" \
    && design_git "$work" -c advice.detachedHead=false checkout -q FETCH_HEAD; } 2>"$TEAM_DIR/.err"; then
    rm -rf "$work"
    head -n 3 "$TEAM_DIR/.err" >&2
    return 1
  fi
  rm -rf "$cache/src"
  mv "$work" "$cache/src"
  date +%s >"$cache/fetched_at"
}

team_skills_dir() { # source ref → 받아 둔 skills/ 경로 (네트워크 없음)
  local d="$1/skills"
  team_is_git "$1" && d="$(team_cache "$1" "$2")/src/skills"
  [[ -d "$d" ]] || return 1
  printf '%s\n' "$d"
}

# 필드 구분은 US(0x1f) — 탭은 IFS 공백이라 빈 ref가 접힌다.
TEAM_SEP=$'\x1f'

team_marker() { # profile → "source<US>ref<US>sha" (블록이 하나뿐이고 온전할 때만)
  local line
  [[ -f "$1" ]] || return 1
  [[ "$(grep -cF "$TEAM_BEGIN" "$1")" == 1 && "$(grep -cxF "$TEAM_END" "$1")" == 1 ]] || return 1
  line="$(grep -m1 -F "$TEAM_BEGIN" "$1")"
  [[ "$line" =~ $TEAM_MARK_RE ]] || return 1
  awk -v b="$TEAM_BEGIN" -v e="$TEAM_END" 'index($0, b) == 1 {s = NR} $0 == e {t = NR} END {exit !(s && t > s)}' "$1" || return 1
  printf '%s%s%s%s%s\n' "${BASH_REMATCH[1]}" "$TEAM_SEP" "${BASH_REMATCH[2]}" "$TEAM_SEP" "${BASH_REMATCH[3]}"
}

team_broken() { # profile — 마커 흔적은 있는데 온전한 블록 하나가 아니면 참
  [[ -f "$1" ]] && grep -qF 'ai-harness:team-rules:' "$1" && ! team_marker "$1" >/dev/null
}

# 적용 결과 파일 내용: 팀 블록만 새 원본으로 바꾸고 나머지(개인 규칙)는 그대로 둔다.
team_merge() { # name profile team_file source ref sha
  local name="$1" profile="$2" block
  block="$(mktemp "${TMPDIR:-/tmp}/ai-harness-team.XXXXXX")"
  {
    printf '%s source="%s" ref="%s" sha256="%s" -->\n' "$TEAM_BEGIN" "$4" "$5" "$6"
    cat "$3"
    [[ -z "$(tail -c 1 "$3")" ]] || printf '\n'
    printf '%s\n' "$TEAM_END"
  } >"$block"
  if team_marker "$profile" >/dev/null; then
    awk -v b="$TEAM_BEGIN" -v e="$TEAM_END" -v bf="$block" '
      index($0, b) == 1 { while ((getline l < bf) > 0) print l; skip = 1; next }
      skip && $0 == e { skip = 0; next }
      !skip { print }' "$profile"
  elif [[ -s "$profile" ]]; then
    cat "$block"
    printf '\n'
    cat "$profile"
  else
    cat "$block"
    printf '\n# %s 개인 규칙\n<!-- 팀 규칙 블록(위 마커 사이) 밖은 개인 규칙이다. /ai-harness:setup으로 팀 규칙을 다시 가져와도 이 부분은 그대로 남는다. -->\n' "$name"
  fi
  rm -f "$block"
}

team_state() { # profile sha → new | untracked | current | changed | broken
  local recorded
  [[ -s "$1" ]] || { printf 'new\n'; return; }
  team_broken "$1" && { printf 'broken\n'; return; }
  recorded="$(team_marker "$1" | cut -d "$TEAM_SEP" -f3)" || true
  if [[ -z "$recorded" ]]; then printf 'untracked\n'
  elif [[ "$recorded" == "$2" ]]; then printf 'current\n'
  else printf 'changed\n'; fi
}

team_err() { jq -cn --arg e "$1" --argjson d "$2" '$d + {error:$e}'; exit 1; }

# diff·apply가 쓸 원본 한 개를 준비한다: TEAM_NAME·TEAM_FILE·TEAM_SHA·TEAM_SRC·TEAM_REF·TEAM_PROFILE
team_prepare() { # name disc
  local skills
  TEAM_NAME="$1"
  is_team_target "$TEAM_NAME" || team_err "unknown skill" "$2"
  TEAM_SRC="$(jq -r '.source // empty' <<<"$2")"
  TEAM_REF="$(jq -r '.ref // ""' <<<"$2")"
  [[ -n "$TEAM_SRC" ]] || team_err "no team rules source" "$2"
  [[ -z "$(team_invalid "$TEAM_SRC" "$TEAM_REF")" ]] || team_err "$(team_invalid "$TEAM_SRC" "$TEAM_REF")" "$2"
  skills="$(team_skills_dir "$TEAM_SRC" "$TEAM_REF")" || { team_fetch "$TEAM_SRC" "$TEAM_REF" && skills="$(team_skills_dir "$TEAM_SRC" "$TEAM_REF")"; } \
    || team_err "cannot read team rules source" "$2"
  TEAM_FILE="$skills/$TEAM_NAME.md"
  [[ -f "$TEAM_FILE" && ! -L "$TEAM_FILE" ]] || team_err "no skills/$TEAM_NAME.md in source" "$2"
  # 원본이 마커를 품으면 블록 경계가 깨진다.
  ! grep -qF 'ai-harness:team-rules:' "$TEAM_FILE" || team_err "source file contains a team-rules marker" "$2"
  TEAM_SHA="$(sha256_stdin <"$TEAM_FILE")"
  TEAM_PROFILE="$PROFILE_DIR/$TEAM_NAME.md"
  ! team_broken "$TEAM_PROFILE" || team_err "broken team-rules block in $TEAM_PROFILE — fix the markers by hand" "$2"
}

command_team() {
  local sub="${1:-}" cwd="$PWD" name="" sha="" disc src ref skills f n out
  (($#)) && shift
  while (($#)); do
    case "$1" in
      --cwd) cwd="${2:-}"; shift 2 ;;
      --sha) sha="${2:-}"; shift 2 ;;
      -*) usage ;;
      *) name="$1"; shift ;;
    esac
  done
  mkdir -p "$TEAM_DIR"
  case "$sub" in
    source) team_discover "$cwd" ;;
    list)
      disc="$(team_discover "$cwd")"
      src="$(jq -r '.source // empty' <<<"$disc")"
      ref="$(jq -r '.ref // ""' <<<"$disc")"
      [[ -n "$src" ]] || { jq -c '. + {skills:[]}' <<<"$disc"; return 0; }
      if ! team_fetch "$src" "$ref" 2>"$TEAM_DIR/.fetch-err" || ! skills="$(team_skills_dir "$src" "$ref")"; then
        team_err "$(head -n 1 "$TEAM_DIR/.fetch-err" 2>/dev/null || true) (cannot read team rules source)" "$disc"
      fi
      out='[]'
      while IFS= read -r n; do
        f="$skills/$n.md"
        [[ -f "$f" && ! -L "$f" ]] || continue
        sha="$(sha256_stdin <"$f")"
        out="$(jq -c --arg n "$n" --arg sha "$sha" --arg p "$PROFILE_DIR/$n.md" --arg st "$(team_state "$PROFILE_DIR/$n.md" "$sha")" \
          '. + [{name:$n, sha256:$sha, profile:$p, state:$st}]' <<<"$out")"
      done < <(team_names)
      jq -c --argjson s "$out" '. + {skills:$s}' <<<"$disc"
      ;;
    diff)
      disc="$(team_discover "$cwd")"
      team_prepare "$name" "$disc"
      out="$(mktemp "${TMPDIR:-/tmp}/ai-harness-team.XXXXXX")"
      team_merge "$TEAM_NAME" "$TEAM_PROFILE" "$TEAM_FILE" "$TEAM_SRC" "$TEAM_REF" "$TEAM_SHA" >"$out"
      f="$TEAM_PROFILE"
      [[ -f "$f" ]] || f=/dev/null
      diff -u --label "현재 $TEAM_PROFILE" --label "적용 후 (sha256 $TEAM_SHA)" "$f" "$out" || true
      rm -f "$out"
      ;;
    apply)
      disc="$(team_discover "$cwd")"
      team_prepare "$name" "$disc"
      [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || usage
      [[ "$sha" == "$TEAM_SHA" ]] || team_err "source changed since the diff — run diff again (now $TEAM_SHA)" "{\"name\":\"$TEAM_NAME\",\"action\":\"stale\"}"
      mkdir -p "$PROFILE_DIR"
      out="$PROFILE_DIR/.$TEAM_NAME.md.tmp.$$"
      team_merge "$TEAM_NAME" "$TEAM_PROFILE" "$TEAM_FILE" "$TEAM_SRC" "$TEAM_REF" "$TEAM_SHA" >"$out"
      if [[ -f "$TEAM_PROFILE" ]] && cmp -s "$out" "$TEAM_PROFILE"; then
        rm -f "$out"
        jq -cn --arg n "$TEAM_NAME" --arg p "$TEAM_PROFILE" --arg s "$TEAM_SHA" '{name:$n, action:"unchanged", profile:$p, sha256:$s}'
      else
        mv "$out" "$TEAM_PROFILE"
        jq -cn --arg n "$TEAM_NAME" --arg p "$TEAM_PROFILE" --arg s "$TEAM_SHA" '{name:$n, action:"applied", profile:$p, sha256:$s}'
      fi
      ;;
    refresh) team_refresh ;;
    *) usage ;;
  esac
}

# 적용해 둔 팀 블록들의 원본(source·ref 쌍)을 줄마다 출력.
team_applied_sources() {
  local f
  for f in "$PROFILE_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    team_marker "$f" | cut -d "$TEAM_SEP" -f1,2 || true
  done | LC_ALL=C sort -u
}

# 백그라운드: git 원본을 다시 받는다. 동시에 하나만.
team_refresh() {
  local src ref
  mkdir -p "$TEAM_DIR"
  hm_acquire_lock "$TEAM_DIR/.lock" 1 || return 0
  trap 'hm_release_lock "$TEAM_DIR/.lock"' EXIT
  while IFS="$TEAM_SEP" read -r src ref; do
    team_is_git "$src" || continue
    team_fetch "$src" "$ref" 2>/dev/null || true
  done < <(team_applied_sources)
}

# SessionStart: 적용한 팀 블록의 sha와 받아 둔 원본을 비교해 바뀐 것만 알린다(같은 sha는 한 번). 네트워크는 쓰지 않는다 —
# git 원본은 HM_TEAM_RULES_REFRESH_HOURS(기본 24)마다 백그라운드로 다시 받아 다음 세션에서 비교한다.
team_notify() { # cwd setup_cmd → 메시지 줄
  local cwd="$1" setup_cmd="$2" f marker src ref sha name skills new last changed=() stale=0 hours disc
  [[ "${HM_TEAM_RULES_HINT:-1}" != 0 ]] || return 0
  hours="${HM_TEAM_RULES_REFRESH_HOURS:-24}"
  [[ "$hours" =~ ^[0-9]+$ ]] || hours=24
  for f in "$PROFILE_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    marker="$(team_marker "$f")" || continue
    IFS="$TEAM_SEP" read -r src ref sha <<<"$marker"
    name="$(basename "$f" .md)"
    if team_is_git "$src"; then
      last="$(cat "$(team_cache "$src" "$ref")/attempted_at" 2>/dev/null || echo 0)"
      [[ "$last" =~ ^[0-9]+$ ]] || last=0
      ((hours > 0 && $(date +%s) - last >= hours * 3600)) && stale=1
    fi
    skills="$(team_skills_dir "$src" "$ref")" || continue
    [[ -f "$skills/$name.md" ]] || continue
    new="$(sha256_stdin <"$skills/$name.md")"
    [[ "$new" != "$sha" ]] || continue
    [[ "$(read_state | jq -r --arg n "$name" '.team.notified[$n] // ""')" != "$new" ]] || continue
    read_state | jq --arg n "$name" --arg s "$new" '.team.notified[$n] = $s' | write_state
    changed+=("$name")
  done
  if ((stale)); then
    nohup "$DIR/setup.sh" team refresh </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
  fi
  if ((${#changed[@]} > 0)); then
    printf '팀 규칙 원본이 갱신됐습니다: %s. %s team 으로 차이를 확인하고 반영하세요. (자동으로 덮어쓰지 않습니다)\n' \
      "$(IFS=,; printf '%s' "${changed[*]}" | sed 's/,/, /g')" "$setup_cmd"
  fi
  # 이 저장소(또는 config)가 가리키는 원본을 아직 한 번도 적용하지 않았으면 원본마다 한 번 알린다.
  disc="$(team_discover "$cwd")"
  src="$(jq -r '.source // empty' <<<"$disc")"
  [[ -n "$src" ]] || return 0
  team_applied_sources | cut -d "$TEAM_SEP" -f1 | grep -qxF -- "$src" && return 0
  [[ "$(read_state | jq -r --arg s "$src" '.team.offered[$s] // ""')" == "" ]] || return 0
  read_state | jq --arg s "$src" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.team.offered[$s] = $now' | write_state
  printf '팀 규칙 원본이 지정돼 있습니다(%s). %s team 으로 차이를 확인하고 가져오세요.\n' "$src" "$setup_cmd"
}

command_done() {
  read_state | jq --argjson v "$(catalog_version)" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '.catalog_version = $v | .done_at = $now' | write_state
  jq -cn --argjson v "$(catalog_version)" '{catalog_version:$v}'
}

# SessionStart: 관리 사본 갱신 + 셋업 안내. 안내는 카탈로그 버전마다 한 번만.
command_notify() {
  local input transcript seen shown version refreshed="" new_names messages=() setup_cmd board_cmd first_hint=""
  input="$(cat)"
  [[ -f "$CATALOG" ]] || return 0
  mkdir -p "$STATE_DIR"
  hm_acquire_lock "$LOCK" 1 || return 0
  trap 'hm_release_lock "$LOCK"' EXIT

  refreshed="$(refresh_outdated 2>/dev/null | sort -u | paste -sd, - | sed 's/,/, /g' || true)"
  [[ -n "$refreshed" ]] && messages+=("ai-harness 기본 스킬을 새 버전으로 갱신했습니다: $refreshed")

  transcript="$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null || true)"
  setup_cmd="/ai-harness:setup" board_cmd="/ai-harness:board"
  if [[ "$(basename "${transcript:-x}")" == rollout-*.jsonl ]]; then
    setup_cmd="ai-harness setup 스킬" board_cmd="ai-harness board 스킬"
  fi
  version="$(catalog_version)"
  seen="$(read_state | jq -r '.catalog_version // 0')"
  shown="$(sed -n '1p' "$STATE_DIR/hint-shown" 2>/dev/null || true)"
  [[ "$shown" =~ ^[0-9]+$ ]] || shown=0
  if [[ "${HM_SETUP_HINT:-1}" != "0" ]] && ((version > seen && version > shown)); then
    if ((seen == 0)); then
      first_hint=1
      messages+=("ai-harness 기본 스킬($(catalog_names | paste -sd, - | sed 's/,/·/g'))을 골라 설치하려면 $setup_cmd 을 실행하세요. 기능 소개는 보드($board_cmd)의 하네스 안내 화면에서 볼 수 있습니다. (이 안내는 한 번만 표시됩니다)")
    else
      new_names="$(jq -r --argjson s "$seen" '[.skills[] | select((.since // 1) > $s) | .name] | join(", ")' "$CATALOG")"
      [[ -n "$new_names" ]] && messages+=("ai-harness에 새 기본 스킬이 추가됐습니다: $new_names. 설치하려면 $setup_cmd 을 실행하세요.")
    fi
    printf '%s\n' "$version" >"$STATE_DIR/hint-shown"
  fi

  # 플러그인 버전이 확인한 버전(보드와 같은 board/version-seen.json)보다 오르면 그 버전에 대해 한 번(#439).
  # 확인 상태가 없으면 changes.py가 현재 버전으로 기록만 한다 — 첫 설치 안내와 겹치지 않는다. 확인은 보드에서 한다.
  local vh vfrom vto vtodo vto_p lead shown_to
  vh="$(python3 "$DIR/board/changes.py" hint "${HM_PLUGIN_ROOT:-$ROOT}" "$HM_DATA_DIR" 2>/dev/null || true)"
  if [[ -n "$vh" && -z "$first_hint" ]]; then
    vfrom="$(jq -r '.from' <<<"$vh")" vto="$(jq -r '.to' <<<"$vh")" vtodo="$(jq -r '.todo' <<<"$vh")"
    shown_to="$(sed -n '1p' "$STATE_DIR/version-hint-shown" 2>/dev/null || true)"
    if [[ "$shown_to" != "$vto" ]]; then
      case "${vto: -1}" in 0 | 3 | 6) vto_p="으로" ;; *) vto_p="로" ;; esac
      lead="바뀐 점은"
      ((vtodo > 0)) && lead="업데이트 후 해야 할 일 ${vtodo}건과 바뀐 점은"
      messages+=("ai-harness가 v${vfrom}에서 v${vto}${vto_p} 올랐습니다. $lead 보드($board_cmd)의 하네스 안내에서 봅니다.")
      printf '%s\n' "$vto" >"$STATE_DIR/version-hint-shown"
    fi
  fi

  local cwd team_msg
  cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null || true)"
  team_msg="$(team_notify "${cwd:-$PWD}" "$setup_cmd" 2>/dev/null || true)"
  [[ -n "$team_msg" ]] && messages+=("$team_msg")

  if ((${#messages[@]} > 0)); then
    jq -cn --arg m "$(IFS=$'\n'; printf '%s' "${messages[*]}")" '{systemMessage:$m}'
  fi
}

# Gradle 테스트·JavaExec JVM을 headless로 돌리는 전역 init script (#787).
# macOS에서 AWT를 건드리는 테스트 JVM이 Dock 아이콘을 띄우고 포커스를 가져가는 것을 막는다.
# 첫 줄 표식에 본문 sha256을 넣어 파일만 보고 상태를 정한다 — 표식이 없으면 foreign, 본문이 표식과 다르면 modified.
GH_MARK="// ai-harness:managed gradle-headless"
gh_body() {
  cat <<'EOF'
// macOS: Gradle 테스트·JavaExec JVM이 Dock 아이콘을 띄우거나 포커스를 가져가지 않게 headless로 돌린다.
// 지우려면 setup.sh gradle-headless remove — 고친 사본은 ai-harness가 건드리지 않는다.
allprojects {
    tasks.withType(Test).configureEach { systemProperty 'java.awt.headless', 'true' }
    tasks.withType(JavaExec).configureEach { systemProperty 'java.awt.headless', 'true' }
}
EOF
}
gh_home() { printf '%s\n' "${GRADLE_USER_HOME:-$HOME/.gradle}"; }
gh_path() { printf '%s/init.d/ai-harness-headless.gradle\n' "$(gh_home)"; }

gh_status() { # 대상 파일 → absent|foreign|modified|current|outdated
  local f="$1" first sha
  if [[ ! -e "$f" && ! -L "$f" ]]; then echo absent; return; fi
  if [[ -L "$f" || ! -f "$f" ]]; then echo foreign; return; fi
  first="$(head -n 1 "$f")"
  if [[ "$first" != "$GH_MARK"* ]]; then echo foreign; return; fi
  sha="${first#"$GH_MARK sha256="}"
  if [[ ! "$sha" =~ ^[0-9a-f]{64}$ || "$sha" != "$(tail -n +2 "$f" | sha256_stdin)" ]]; then echo modified; return; fi
  if [[ "$sha" == "$(gh_body | sha256_stdin)" ]]; then echo current; else echo outdated; fi
}

gh_java() { # platform → JDK가 있으면 0 (macOS의 /usr/bin/java 스텁은 JDK가 없어도 있으므로 세지 않는다)
  local j
  [[ -n "${JAVA_HOME:-}" && -d "$JAVA_HOME" ]] && return 0
  j="$(command -v java 2>/dev/null || true)"
  [[ -n "$j" && "$j" != /usr/bin/java ]] && return 0
  [[ "$1" == Darwin && -x /usr/libexec/java_home ]] || return 1
  /usr/libexec/java_home >/dev/null 2>&1
}

gh_write() { # 대상 파일 — 같은 디렉터리 임시 파일에 쓰고 mv로 바꾼다
  local f="$1" tmp
  mkdir -p "${f%/*}"
  tmp="$(mktemp "${f%/*}/.ai-harness-headless.XXXXXX")"
  { printf '%s sha256=%s\n' "$GH_MARK" "$(gh_body | sha256_stdin)"; gh_body; } >"$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$f"
}

command_gradle_headless() {
  local sub="${1:-}" f st platform home=false java=false eligible=false
  f="$(gh_path)"
  case "$sub" in
    status)
      st="$(gh_status "$f")"
      platform="${HM_SETUP_PLATFORM:-$(uname -s)}"
      [[ -d "$(gh_home)" ]] && home=true
      gh_java "$platform" && java=true
      [[ "$platform" == Darwin ]] && [[ "$home" == true || "$java" == true ]] && eligible=true
      jq -cn --arg status "$st" --arg path "$f" --arg platform "$platform" \
        --argjson gradle_home "$home" --argjson java "$java" --argjson eligible "$eligible" \
        '{name:"gradle-headless", status:$status, path:$path, platform:$platform, gradle_home:$gradle_home, java:$java, eligible:$eligible}'
      ;;
    install)
      st="$(gh_status "$f")"
      case "$st" in
        absent) gh_write "$f"; result gradle gradle-headless installed ;;
        outdated) gh_write "$f"; result gradle gradle-headless updated ;;
        current) result gradle gradle-headless unchanged ;;
        *) result gradle gradle-headless skipped "$st" ;;
      esac
      ;;
    remove)
      st="$(gh_status "$f")"
      case "$st" in
        current | outdated) rm -f "$f"; result gradle gradle-headless removed ;;
        absent) result gradle gradle-headless absent ;;
        *) result gradle gradle-headless skipped "$st" ;;
      esac
      ;;
    *) usage ;;
  esac
}

with_lock() {
  mkdir -p "$STATE_DIR"
  hm_acquire_lock "$LOCK" || { printf 'setup state busy: %s\n' "$LOCK" >&2; exit 1; }
  # 중간 사본(tmp)은 잠금을 쥔 실행만 쓴다. 중단돼도 다음 실행 전에 남지 않게 지운다.
  trap 'rm -rf "$STATE_DIR/tmp"; hm_release_lock "$LOCK"' EXIT
  "$@"
}

cmd="${1:-}"
(($#)) && shift
case "$cmd" in
  list) command_list ;;
  install) with_lock command_install "$@" ;;
  remove) with_lock command_remove "$@" ;;
  update) with_lock command_update "$@" ;;
  set) command_set "$@" ;;
  check) mkdir -p "$STATE_DIR"; command_check "$@" ;;
  detect) command_detect "$@" ;;
  team) command_team "$@" ;;
  design) command_design "$@" ;;
  gradle-headless)
    case "${1:-}" in
      install | remove) with_lock command_gradle_headless "$@" ;;
      *) command_gradle_headless "$@" ;;
    esac
    ;;
  keep-awake)
    case "${1:-}" in
      install | remove) with_lock "$DIR/keep-awake.sh" "$@" ;;
      *) "$DIR/keep-awake.sh" "$@" ;;
    esac
    ;;
  done) with_lock command_done ;;
  notify) command_notify ;;
  *) usage ;;
esac
