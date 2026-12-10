#!/usr/bin/env bash
set -euo pipefail
SYNC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  printf 'usage: %s <status|record|plan|forget|exclude|include> --root <project-root> [--catalog <catalog.json>] [--version <version>] [--reason <text>] [--keep-version] [--file <relative-path>]...\n' "$0" >&2
  exit 2
}

sha256_file() {
  shasum -a 256 "$1" 2>/dev/null | awk '{print $1}' && return
  sha256sum "$1" | awk '{print $1}'
}

# 저장소 파일 목록(상대 경로). git이면 추적·미추적(ignore 제외), 아니면 find. 화면이 아닌 디렉터리(테스트·fixture·
# vendor·빌드 산출물·예시·하네스 생성물)는 뺀다 — 그 안의 HTML은 사용자가 보는 화면이 아니다.
screen_files() {
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$root" ls-files --cached --others --exclude-standard 2>/dev/null
  else
    (cd "$root" && find . \( -name .git -o -name node_modules \) -prune -o -type f -print | sed 's#^\./##')
  fi | grep -vE '(^|/)(tests?|__tests__|spec|fixtures?|vendor|node_modules|dist|build|coverage|examples?|evals?|\.ai-harness|\.claude|\.agents|\.codex)/' || true
}

# 켜지 않은 stack 중 저장소 파일이 근거가 되는 것(ui·design-system)을 근거와 함께 낸다. 제안일 뿐 manifest를 바꾸지 않는다 —
# 규칙 문서·기준 화면·단일 HTML 화면은 init 뒤에 생기는 일이 많아, sync 보고가 그 사실을 알리는 유일한 경로다.
stack_candidates() { # stacks-json
  local stacks="$1" files ui="" doc="" ref="" pkg value
  files="$(screen_files)"
  if ! jq -e 'index("ui")' <<<"$stacks" >/dev/null; then
    # 서버 렌더링 템플릿, 단일 HTML 화면(서버·빌드 없이 여는 보드·리포트 등), 웹 프론트 의존성.
    # 서버 메일·알림·보고서 템플릿은 화면이 아니다 — head 앞에서 빼야 화면 근거가 잘리지 않는다.
    ui="$(grep -E '(^|/)templates/.*\.(html?|jinja2?|j2)$|(^|/)src/main/resources/templates/|\.jsp$|(^|/)app/views/.*\.erb$|(^|/)resources/views/.*\.blade\.php$|\.html?$' <<<"$files" \
      | { grep -viE '(^|/)templates/(mails?|emails?|notifications?|sms|reports?)/|(^|/)[^/]*mail[^/]*$' || true; } | LC_ALL=C sort | head -n 5 || true)"
    while IFS= read -r pkg; do
      [[ -n "$pkg" && -f "$root/$pkg" ]] || continue
      jq -e '((.dependencies // {}) + (.devDependencies // {})) as $d
        | ($d | has("react") or has("vue") or has("svelte") or has("@angular/core") or has("solid-js") or has("preact"))
          and ((($d | has("react-native") or has("expo")) | not) or ($d | has("react-native-web")))' "$root/$pkg" >/dev/null 2>&1 \
        && ui="$(printf '%s\n%s' "$ui" "$pkg" | sed '/^$/d')"
    done <<<"$(grep -E '(^|/)package\.json$' <<<"$files" || true)"
    [[ -z "$ui" ]] || jq -cn --arg e "$ui" '{stack:"ui", evidence:($e | split("\n") | map(select(length > 0)) | unique),
      detail:"user-facing screens exist but the ui-review contract is off; enable it with /harness-init --reconfigure (adds the ui stack). Never enabled automatically"}'
  fi
  if ! jq -e 'index("design-system")' <<<"$stacks" >/dev/null; then
    # design-audit은 디자인 규칙 문서와 기준 화면(열어 조작할 수 있는 예시)이 둘 다 있어야 채점할 수 있다.
    for value in DESIGN.md docs/design-system.md docs/DESIGN.md design-system.md; do
      [[ -f "$root/$value" ]] && { doc="$value"; break; }
    done
    if [[ -n "$doc" ]]; then
      ref="$(grep -E '^\.storybook/|(^|/)design-system[^/]*/.*\.html?$|(^|/)design-system[^/]*\.html?$' <<<"$files" | LC_ALL=C sort | head -n 3 || true)"
      if [[ -z "$ref" ]]; then
        value="$(sed -nE 's/^[-*][[:space:]]*기준 화면:[[:space:]]*//p' "$root/$doc" | head -n 1)"
        [[ -z "$value" || "$value" == \<* ]] || ref="$doc: 기준 화면: $value"
      fi
      [[ -z "$ref" ]] || jq -cn --arg d "$doc" --arg r "$ref" '{stack:"design-system", evidence:([$d] + ($r | split("\n") | map(select(length > 0)))),
        detail:"a design rule document and a reference screen exist but design-audit scoring is off; enable it with /harness-init --reconfigure (adds the design-system stack). Never enabled automatically"}'
    fi
  fi
}

# 감지된 프레임워크 함정(#886)을 보호 파일(code-conventions.md·reviewer 페르소나)에 넣을 제안으로 낸다. 파일은 쓰지 않는다 —
# init만 처음 생성할 때 직접 쓰고, sync는 승인 뒤 반영하도록 제안만 한다. 절 제목·타입명이 이미 있는 대상은 사람이 반영하거나
# 고친 것으로 보고 건너뛴다. 스캐너가 없거나 실패해도 plan은 멈추지 않는다 — 함정 제안은 부가 정보다.
# manifest framework_traps.acknowledged(#1008)에 비어 있지 않은 reason과 함께 있는 함정은 제안하지 않고
# {type:"acknowledged_trap"} 한 건으로 낸다(호출부가 acknowledged_traps로 옮긴다). 형식이 틀린 인정 항목은 인정으로 보지 않는다 —
# 위반 보고는 harness-manifest.sh validate가 맡는다.
framework_trap_suggestions() {
  local detected defs_dir id def_json trap_type found_files target kind names name reason
  if ! detected="$("$SYNC_DIR/framework-traps.sh" --root "$root")"; then
    printf 'warning: framework-traps scan failed; skipping framework_trap suggestions\n' >&2
    return 0
  fi
  defs_dir="${HM_FRAMEWORK_TRAPS_DIR:-$SYNC_DIR/framework-traps}"
  # reviewer 역할을 기존 에이전트나 스택 역할 세트에 넘겼으면 그 이름들이, 아니면 reviewer가 대상이다.
  names="$(jq -r '((.roles // {}).reviewer // {}) as $r
    | if (($r.source // "") | . == "existing" or . == "stack") then ($r.agents // [])[] else "reviewer" end' "$manifest")"
  while IFS= read -r id; do
    [[ "$id" =~ ^[a-z0-9][a-z0-9-]*$ && -f "$defs_dir/$id.json" ]] || continue
    def_json="$(jq -c . "$defs_dir/$id.json" 2>/dev/null)" || continue
    trap_type="$(jq -r '.detect.type // ""' <<<"$def_json")"
    found_files="$(jq -c --arg id "$id" '[.[] | select(.id == $id) | .file] | unique' <<<"$detected")"
    reason="$(jq -r --arg id "$id" '(.framework_traps? // {}) | (if type == "object" then .acknowledged else null end)
      | (if type == "array" then . else [] end)
      | [.[] | objects | select(.id == $id and (.reason | type) == "string" and (.reason | gsub("\\s"; "") | length) > 0)]
      | first.reason // ""' "$manifest")"
    if [[ -n "$reason" ]]; then
      jq -cn --arg trap "$id" --argjson files "$found_files" --arg reason "$reason" --argjson def "$def_json" \
        '{type:"acknowledged_trap", trap:$trap, title:($def.title // ""), reason:$reason, files:$files}'
      continue
    fi
    while IFS=$'\t' read -r kind target; do
      [[ -n "$target" && -f "$root/$target" ]] || continue
      [[ -z "$trap_type" ]] || ! grep -qF -- "$trap_type" "$root/$target" || continue
      [[ "$kind" != convention ]] || ! grep -qE '^#{1,6}[[:space:]]*트랜잭션' "$root/$target" || continue
      jq -cn --arg trap "$id" --argjson files "$found_files" --arg target "$target" --arg kind "$kind" --argjson def "$def_json" '
        {type:"framework_trap", trap:$trap, title:($def.title // ""), files:$files, target:$target, section:"트랜잭션",
         text:((if $kind == "convention" then $def.convention else $def.review_check end) // ""),
         detail:((if $kind == "convention"
             then "add a \"트랜잭션\" section with this text, citing the detected files"
             else "add this as a Critical (blocking) check that refers to code-conventions.md \"트랜잭션\"" end)
           + "; protected file — propose a diff and edit only after user approval")}'
    done <<<"$(
      printf 'convention\t.ai-harness/docs/code-conventions.md\n'
      while IFS= read -r name; do
        [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
        ! jq -e 'index("claude")' <<<"$integrations" >/dev/null || printf 'review_check\t.claude/agents/%s.md\n' "$name"
        ! jq -e 'index("codex")' <<<"$integrations" >/dev/null || printf 'review_check\t.codex/agents/%s.toml\n' "$name"
      done <<<"$names"
    )"
  done <<<"$(jq -r '[.[].id] | unique | .[]' <<<"$detected" 2>/dev/null)"
}

command_name="${1:-}"
[[ -n "$command_name" ]] || usage
shift

root=""
version=""
catalog=""
reason=""
keep_version=false
files=()
while (($#)); do
  case "$1" in
    --root) root="${2:-}"; shift 2 ;;
    --version) version="${2:-}"; shift 2 ;;
    --catalog) catalog="${2:-}"; shift 2 ;;
    --reason) reason="${2:-}"; shift 2 ;;
    --file) files+=("${2:-}"); shift 2 ;;
    --keep-version) keep_version=true; shift ;;
    *) usage ;;
  esac
done

[[ -n "$root" && -d "$root" ]] || usage
root="$(cd "$root" && pwd -P)"
manifest="$root/.ai-harness/harness.json"
[[ -f "$manifest" ]] || {
  printf 'harness manifest not found: %s\n' "$manifest" >&2
  exit 2
}

case "$command_name" in
  status)
    ((${#files[@]} == 0)) || usage
    jq -r '.managed_files // {} | to_entries[] | [.key, (.value.content_sha256 // ""), (.value.template_version // "")] | @tsv' "$manifest" \
      | while IFS=$'\t' read -r path baseline_sha template_version; do
          case "$path" in
            ""|/*|*'..'*) continue ;;
          esac
          target="$root/$path"
          if [[ ! -f "$target" ]]; then
            jq -cn --arg path "$path" --arg template_version "$template_version" \
              '{path:$path,state:"missing",template_version:$template_version}'
            continue
          fi
          current_sha="$(sha256_file "$target")"
          state="modified"
          [[ "$current_sha" == "$baseline_sha" ]] && state="unchanged"
          jq -cn --arg path "$path" --arg state "$state" --arg template_version "$template_version" \
            --arg current_sha "$current_sha" '{path:$path,state:$state,template_version:$template_version,current_sha256:$current_sha}'
        done | jq -s '.'
    ;;
  plan)
    ((${#files[@]} == 0)) || usage
    [[ -n "$catalog" && -f "$catalog" ]] || {
      printf 'catalog not found: %s\n' "$catalog" >&2
      exit 2
    }
    # 카탈로그(templates/managed-files.json)의 source 경로는 플러그인 루트 기준이다.
    plugin_root="$(cd "$(dirname "$catalog")/.." && pwd -P)"
    level="$(jq -r '.level // ""' "$manifest")"
    integrations="$(jq -c '.integrations // []' "$manifest")"
    stacks="$(jq -c '.stacks // []' "$manifest")"
    # 저장소 종류 게이트(#766): artifact kind "product"는 기획 저장소에서만, "code"는 코드 저장소(kind 없음 포함)이거나
    # code_paths가 있는 기획 저장소에서만 대상이다. kind가 없는 artifact는 언제나 대상이다.
    repo_kind="$(jq -r 'if .kind == "product" then "product" else "code" end' "$manifest")"
    code_gate=true
    [[ "$repo_kind" != product ]] || jq -e '(.code_paths // []) | length > 0' "$manifest" >/dev/null || code_gate=false
    # 진입점 위치(#799): entrypoints.claude "none"이면 .claude/commands/ 카탈로그 항목(모두 Claude 진입점)을 만들지도,
    # drift로 잡지도 않는다. 이전에 관리하던 것은 orphaned(entrypoints_disabled)로 올린다.
    claude_entrypoints="$(jq -r '.entrypoints.claude? // ".claude/commands"' "$manifest")"
    plan_items="$(
      while IFS= read -r artifact; do
        path="$(jq -r '.path' <<<"$artifact")"
        artifact_level="$(jq -r '.level // ""' <<<"$artifact")"
        integration="$(jq -r '.integration // ""' <<<"$artifact")"
        # stack은 문자열 또는 배열이다. 배열이면 전부 manifest stacks에 있어야 한다(예: fe-designer = frontend-team + design-system).
        required_stacks="$(jq -c '[.stack // empty] | flatten | map(select(. != ""))' <<<"$artifact")"
        [[ "$artifact_level" == "$level" ]] || continue
        [[ "$claude_entrypoints" != none || "$path" != .claude/commands/* ]] || continue
        case "$(jq -r '.kind // ""' <<<"$artifact")" in
          (product) [[ "$repo_kind" == product ]] || continue ;;
          (code) [[ "$code_gate" == true ]] || continue ;;
        esac
        if [[ -n "$integration" ]] && ! jq -e --arg integration "$integration" 'index($integration)' <<<"$integrations" >/dev/null; then
          continue
        fi
        if ! jq -e --argjson required "$required_stacks" '. as $have | $required | all(. as $s | $have | index($s) != null)' <<<"$stacks" >/dev/null; then
          continue
        fi
        target="$root/$path"
        if jq -e --arg path "$path" '(.excluded // {}) | has($path)' "$manifest" >/dev/null; then
          # 사람이 뺀 생성물은 다시 제안하지 않는다. 되돌리기는 include로만.
          jq -cn --arg path "$path" --arg reason "$(jq -r --arg path "$path" '.excluded[$path].reason // ""' "$manifest")" \
            --arg workflow "$(jq -r '.workflow // ""' <<<"$artifact")" \
            '{path:$path,state:"excluded",action:"excluded",reason:$reason}
              + (if $workflow == "" then {} else {workflow: $workflow} end)'
          continue
        fi
        baseline="$(jq -r --arg path "$path" '.managed_files[$path].content_sha256 // ""' "$manifest")"
        state="missing"
        action="add"
        if [[ -f "$target" ]]; then
          current_sha="$(sha256_file "$target")"
          if [[ -z "$baseline" ]]; then
            state="untracked"
            action="approval_required"
          elif [[ "$current_sha" == "$baseline" ]]; then
            state="unchanged"
            action="refresh"
          elif [[ "$(jq -r '.mode' <<<"$artifact")" == copy && -f "$plugin_root/$(jq -r '.source' <<<"$artifact")" \
            && "$current_sha" == "$(sha256_file "$plugin_root/$(jq -r '.source' <<<"$artifact")")" ]]; then
            # 기록 해시가 낡았어도 원본과 바이트가 같은 copy 생성물은 사람이 고친 것이 아니다(#1030). 생성물을 고치는 PR이
            # harness.json 해시 줄을 함께 쓰지 않아도 되게 해, 같은 생성물을 고친 PR끼리 그 줄에서 충돌하지 않게 한다.
            state="unchanged"
            action="refresh"
          else
            state="modified"
            action="approval_required"
          fi
        fi
        jq -cn --arg path "$path" --arg state "$state" --arg action "$action" \
          --arg source "$(jq -r '.source' <<<"$artifact")" --arg mode "$(jq -r '.mode' <<<"$artifact")" \
          --arg workflow "$(jq -r '.workflow // ""' <<<"$artifact")" \
          '{path:$path,state:$state,action:$action,source:$source,mode:$mode}
            + (if $workflow == "" then {} else {workflow: $workflow} end)'
      done < <(jq -c '.artifacts[]' "$catalog") | jq -s '.'
    )"
    # 새 진입점(add)이 생기면 보호 파일 쪽 후속 조치를 제안한다: 참조되는
    # 워크플로 본문 부재, AGENTS.md 커맨드 표 미등재. 제안일 뿐 자동 편집 근거가 아니다.
    suggestions="$(
      jq -r '([.[] | select(.action == "excluded") | .workflow // empty] | unique) as $opted_out | [.[] | select(.action == "add") | .workflow // empty | select(. as $w | $opted_out | index($w) | not)] | unique | .[]' <<<"$plan_items" \
        | while IFS= read -r workflow_name; do
            body_path=".ai-harness/workflows/$workflow_name.md"
            if [[ ! -f "$root/$body_path" ]]; then
              jq -cn --arg workflow "$workflow_name" --arg target "$body_path" \
                '{type:"workflow_body_missing",workflow:$workflow,target:$target,detail:"new entry point references a workflow body that does not exist yet; generate it from project policy (not tracked as managed)"}'
            fi
            # 진입점이 없으면 AGENTS.md 표는 러너 시작 명령이라 /<workflow>가 없다 — 본문 경로도 등재로 본다.
            if [[ -f "$root/AGENTS.md" ]] && ! grep -qF -- "/$workflow_name" "$root/AGENTS.md" \
              && { [[ "$claude_entrypoints" != none ]] || ! grep -qF -- ".ai-harness/workflows/$workflow_name.md" "$root/AGENTS.md"; }; then
              jq -cn --arg workflow "$workflow_name" \
                '{type:"agents_md_reference",workflow:$workflow,target:"AGENTS.md",detail:"AGENTS.md does not reference the new entry point; propose a command-table row and edit only after user approval"}'
            fi
          done | jq -s '.'
    )"
    trap_results="$(framework_trap_suggestions | jq -s '.')"
    suggestions="$(jq -c --argjson traps "$trap_results" '. + [$traps[] | select(.type == "framework_trap")]' <<<"$suggestions")"
    acknowledged_traps="$(jq -c '[.[] | select(.type == "acknowledged_trap") | del(.type)]' <<<"$trap_results")"
    # 템플릿에서 내린 생성물은 카탈로그를 순회하는 items에 나타나지 않아 낡은 사본이 방치된다.
    # 카탈로그에 없다는 사실만으로는 판단할 수 없다 — .codex/agents/*.toml처럼 init이 관리하지만
    # 카탈로그가 선언한 적 없는 생성물이 있어 살아 있는 파일을 삭제 후보로 올리게 된다.
    # 그래서 내려간 경로는 카탈로그의 `retired`에 명시된 것만 인정한다.
    retired="$(
      jq -r '.retired // [] | .[] | .path
        | select(type == "string" and . != "" and (startswith("/") | not) and (contains("..") | not))' "$catalog" \
        | while IFS= read -r path; do
            present="false"
            if [[ -f "$root/$path" ]]; then
              present="true"
            fi
            tracked="$(jq --arg path "$path" '(.managed_files // {}) | has($path)' "$manifest")"
            [[ "$present" == "true" || "$tracked" == "true" ]] || continue
            jq -cn --arg path "$path" --argjson present "$present" --argjson tracked "$tracked" \
              --arg reason "$(jq -r --arg path "$path" '.retired[] | select(.path == $path) | .reason // ""' "$catalog")" \
              '{path:$path,present:$present,tracked:$tracked,reason:$reason,
                detail:("retired by the template catalog; confirm removal of the file with the user, then drop the manifest entry with `forget`"
                  + (if $tracked then "" else " — not recorded as a managed file, so it may be user-owned with the same name; review its content before proposing removal" end))}'
          done | jq -s '.'
    )"
    # 설정이 바뀌어(level·integration·stack 제거, 저장소 종류 변경(kind_changed), 진입점 끔(entrypoints_disabled), 역할을 기존 에이전트나 스택 역할 세트에 넘김) 더는 생성 대상이 아닌
    # 관리 생성물. 카탈로그나 역할 agent 경로로 출처를 확인할 수 있는 것만 올린다 — retired와 같은 이유로
    # "카탈로그에 없음"만으로는 추론하지 않는다.
    orphaned="$(
      jq -r '(.managed_files // {}) | keys[]' "$manifest" \
        | while IFS= read -r path; do
            case "$path" in (""|/*|*'..'*) continue ;; esac
            jq -e --arg path "$path" '(.retired // []) | any(.path == $path)' "$catalog" >/dev/null && continue
            orphan_reason=""
            artifact="$(jq -c --arg path "$path" 'first(.artifacts[] | select(.path == $path)) // empty' "$catalog")"
            if [[ -n "$artifact" ]]; then
              orphan_reason="$(jq -r --arg level "$level" --argjson integrations "$integrations" --argjson stacks "$stacks" \
                --arg repo_kind "$repo_kind" --argjson code_gate "$code_gate" --arg entrypoints "$claude_entrypoints" '
                (.integration // "") as $integration | ([.stack // empty] | flatten | map(select(. != ""))) as $required
                | if (.level // "") != $level then "level_changed"
                  elif $integration != "" and ($integrations | index($integration) | not) then "integration_removed"
                  elif ($required | any(. as $s | $stacks | index($s) | not)) then "stack_removed"
                  elif (.kind == "product" and $repo_kind != "product") or (.kind == "code" and ($code_gate | not)) then "kind_changed"
                  elif $entrypoints == "none" and (.path | startswith(".claude/commands/")) then "entrypoints_disabled"
                  else "" end' <<<"$artifact")"
            else
              role_integration=""
              case "$path" in
                (.claude/agents/*.md) role_integration="claude"; slot="${path#.claude/agents/}"; slot="${slot%.md}" ;;
                (.codex/agents/*.toml) role_integration="codex"; slot="${path#.codex/agents/}"; slot="${slot%.toml}" ;;
              esac
              if [[ -n "$role_integration" ]]; then
                orphan_reason="$(jq -r --arg slot "$slot" --arg integration "$role_integration" '
                  if ((.integrations // []) | index($integration) | not) then "integration_removed"
                  elif ((.roles // {})[$slot] // {} | ((.source // "") | . == "existing" or . == "stack")
                        and ((.integrations // ["claude"]) | index($integration) != null)) then "role_adopted"
                  else "" end' "$manifest")"
              fi
            fi
            [[ -n "$orphan_reason" ]] || continue
            present="false"
            [[ -f "$root/$path" ]] && present="true"
            jq -cn --arg path "$path" --arg reason "$orphan_reason" --argjson present "$present" \
              '{path:$path,reason:$reason,present:$present,
                detail:"no longer generated for the current configuration; confirm removal with the user, delete the file, then `forget` (or `exclude` to keep it out of future plans)"}'
          done | jq -s '.'
    )"
    candidates="$(stack_candidates "$stacks" | jq -s '.')"
    jq -n --argjson items "$plan_items" --argjson suggestions "$suggestions" --argjson retired "$retired" \
      --argjson orphaned "$orphaned" --argjson candidates "$candidates" --argjson acknowledged_traps "$acknowledged_traps" \
      '{items: $items,
        counts: ($items | group_by(.action) | map({key: .[0].action, value: length}) | from_entries),
        suggestions: $suggestions,
        acknowledged_traps: $acknowledged_traps,
        retired: $retired,
        orphaned: $orphaned,
        stack_candidates: $candidates}'
    ;;
  exclude|include)
    ((${#files[@]} > 0)) || usage
    temp_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
    trap 'rm -f "$temp_manifest"' EXIT
    cp "$manifest" "$temp_manifest"
    today="$(date +%Y-%m-%d)"
    for path in "${files[@]}"; do
      case "$path" in
        ""|/*|*'..'*) printf 'invalid managed path: %s\n' "$path" >&2; exit 2 ;;
      esac
      next_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
      if [[ "$command_name" == "exclude" ]]; then
        # 파일은 지우지 않는다(삭제는 사용자 확인 뒤 호출자가). 해시 기록은 함께 내린다.
        jq --arg path "$path" --arg reason "$reason" --arg today "$today" '
          .managed_files = ((.managed_files // {}) | del(.[$path]))
          | .excluded = ((.excluded // {}) + {($path): {reason: $reason, since: $today}})
        ' "$temp_manifest" >"$next_manifest"
      else
        jq --arg path "$path" '
          .excluded = ((.excluded // {}) | del(.[$path]))
          | if .excluded == {} then del(.excluded) else . end
        ' "$temp_manifest" >"$next_manifest"
      fi
      mv "$next_manifest" "$temp_manifest"
    done
    mv "$temp_manifest" "$manifest"
    trap - EXIT
    ;;
  forget)
    ((${#files[@]} > 0)) || usage
    temp_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
    trap 'rm -f "$temp_manifest"' EXIT
    cp "$manifest" "$temp_manifest"
    for path in "${files[@]}"; do
      case "$path" in
        ""|/*|*'..'*) printf 'invalid managed path: %s\n' "$path" >&2; exit 2 ;;
      esac
      next_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
      jq --arg path "$path" '
        .managed_files = ((.managed_files // {}) | del(.[$path]))
      ' "$temp_manifest" >"$next_manifest"
      mv "$next_manifest" "$temp_manifest"
    done
    mv "$temp_manifest" "$manifest"
    trap - EXIT
    ;;
  record)
    [[ -n "$version" && ${#files[@]} -gt 0 ]] || usage
    mkdir -p "$(dirname "$manifest")"
    temp_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
    trap 'rm -f "$temp_manifest"' EXIT
    cp "$manifest" "$temp_manifest"
    for path in "${files[@]}"; do
      case "$path" in
        ""|/*|*'..'*) printf 'invalid managed path: %s\n' "$path" >&2; exit 2 ;;
      esac
      target="$root/$path"
      [[ -f "$target" ]] || {
        printf 'managed file not found: %s\n' "$target" >&2
        exit 2
      }
      checksum="$(sha256_file "$target")"
      # 워크플로 진입점(render)은 스크립트 결과와 바이트 같을 때만 renderer 표시를 남긴다(#316). 표시가 없는 기록은
      # 예전에 손으로 렌더한 것이라 저장소 맞춤이 들어 있을 수 있다 — 첫 결정적 render는 사람이 본다(place-managed-file.sh·auto-merge.sh).
      # render 항목이 아니거나 렌더가 실패하면 출력이 비어 빈 파일이 아닌 대상과 같아질 수 없다.
      renderer=false
      if [[ -s "$target" ]] && cmp -s "$target" <("$SYNC_DIR/render-managed-file.sh" --path "$path" 2>/dev/null); then
        renderer=true
      fi
      next_manifest="$(mktemp "${TMPDIR:-/tmp}/ai-harness-sync-state.XXXXXX")"
      # 일부만 적용한 무인 sync는 harness_version을 올리지 않는다 — 올리면 다음 sync가 나머지를 다시 잡지 않는다.
      jq --arg version "$version" --arg path "$path" --arg checksum "$checksum" --argjson keep "$keep_version" \
        --argjson renderer "$renderer" '
        .harness_version = (if $keep and has("harness_version") then .harness_version else $version end)
        | .managed_files = (.managed_files // {})
        | .managed_files[$path] = ({
            content_sha256: $checksum,
            template_version: $version
          } + (if $renderer then {renderer: 1} else {} end))
      ' "$temp_manifest" >"$next_manifest"
      mv "$next_manifest" "$temp_manifest"
    done
    mv "$temp_manifest" "$manifest"
    trap - EXIT
    ;;
  *) usage ;;
esac
