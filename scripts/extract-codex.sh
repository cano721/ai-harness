#!/usr/bin/env bash
# Codex CLI rollout 1개 → events/codex-<sid>.jsonl (덮어쓰기 = 멱등)
set -euo pipefail
T="${1:-}"
[[ -f "$T" ]] || exit 0
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"
FILE_SID="$(basename "$T" .jsonl | sed 's/^rollout-//')"
# macOS 기본 jq(1.6)는 first(inputs | fromjson? | …)에서 멈추지 않아 여러 줄을 돌려준다 — 줄 단위로 읽고 첫 줄만.
SID="$(jq -Rr 'fromjson? | select(.type=="session_meta") | .payload.id // empty' "$T" 2>/dev/null | head -n 1 || true)"
[[ -n "$SID" ]] || SID="$FILE_SID"
CWD="$(jq -Rr 'fromjson? | select(.type=="session_meta") | .payload.cwd // empty' "$T" 2>/dev/null | head -n 1 || true)"
REPO_URL="$(jq -Rr 'fromjson? | select(.type=="session_meta") | .payload.git.repository_url // empty' "$T" 2>/dev/null | head -n 1 || true)"
PROJECT="$(project_id_for_cwd "$CWD" "$REPO_URL")"
OUT="$HM_DATA_DIR/events/codex-${FILE_SID}.jsonl"
# cwd로 정한 project는 출처를 남기고, cwd가 사라진 뒤 다시 추출하면 그 값을 잇는다(#1192).
PROJECT_SOURCE=""
if hm_project_from_cwd "$CWD"; then
  PROJECT_SOURCE="cwd"
elif PRESERVED="$(hm_preserved_project "${OUT##*/}" "$CWD")"; then
  PROJECT="$PRESERVED"; PROJECT_SOURCE="cwd"
fi
SOURCE_MTIME="$(mtime "$T")"; SOURCE_MTIME="${SOURCE_MTIME:-0}"
SOURCE_SIZE="$(filesize "$T")"; SOURCE_SIZE="${SOURCE_SIZE:-0}"
# 임시파일을 대상과 같은 디렉토리에 — cross-device mv 방지
TMP="$(mktemp "$HM_DATA_DIR/events/.tmp.XXXXXX")"
# -R + fromjson?: 손상 라인은 그 줄만 스킵
if jq -c -R -n -L "$DIR" --argjson event_version "$HM_EVENT_VERSION" \
  --arg sid "$SID" --arg path "$T" --arg issue_re "$HM_ISSUE_RE" \
  --arg project "$PROJECT" --arg project_source "$PROJECT_SOURCE" --argjson source_mtime "$SOURCE_MTIME" --argjson source_size "$SOURCE_SIZE" '
  include "redact";
  include "doc-read";
  def counted(k): group_by(.) | map({kind:k, target:.[0], n:length}) | .[];
  def tool_calls($r): $r[] | select(.payload.type=="function_call" or .payload.type=="custom_tool_call");
  # Codex CLI records native function calls as JSON arguments, while the
  # desktop/runtime bridge records its JavaScript source in `input`.
  def tool_input:
    if .payload.type=="function_call" then (.payload.arguments // "")
    else (.payload.input // "") end;
  def command_input:
    if .payload.type=="function_call" then
      ((.payload.arguments // "{}") | (try fromjson catch {})
       | (.cmd // .command // "")
       | if type=="array" then map(tostring) | join(" ") else tostring end)
    elif .payload.name=="exec" then
      (tool_input | [match("\\\"cmd\\\"\\s*:\\s*\\\"(?<cmd>(?:\\\\\\\\.|[^\\\"])*)\\\""; "g").captures[].string] | join("\n"))
    else "" end;
  # doc_read 판정용 셸 명령 목록(호출 하나당 명령 0개 이상). function_call은 cmd/command 하나,
  # 브리지 exec는 "cmd":"…" 캡처마다 하나 — 캡처는 JS 문자열 이스케이프 상태라 JSON 문자열로 풀어
  # \n·\"를 실제 문자로 바꾼다(실패하면 원문). shell 배열은 이어 붙이면 "bash -lc cat …"이 되므로
  # 앞의 (ba|z)?sh -l?c와 바깥 따옴표 한 겹을 벗긴다. apply_patch·검색은 읽기 동사가 없어 걸리지 않는다.
  def shell_commands:
    ( if .payload.type=="function_call" then
        ((.payload.arguments // "{}") | (try fromjson catch {})
         | (.cmd // .command // "")
         | if type=="array" then map(tostring) | join(" ") else tostring end)
      elif .payload.name=="exec" then
        (tool_input | match("\"cmd\"\\s*:\\s*\"(?<cmd>(?:\\\\.|[^\"\\\\])*)\""; "g").captures[0].string
         | . as $c | (("\"" + $c + "\"") | fromjson?) // $c)
      else empty end )
    | select(type=="string" and length>0)
    | sub("^\\s*(ba|z)?sh\\s+-l?c\\s+"; "")
    | if test("^\u0027[^\u0027]*\u0027$") or test("^\"(?:\\\\.|[^\"\\\\])*\"$") then .[1:-1] else . end;
  def tool_outputs($r):
    $r[] | select(.payload.type=="function_call_output" or .payload.type=="custom_tool_call_output");
  def output_text:
    .payload.output
    | if type=="string" then . elif type=="array" then (map(.text? // "") | join("\n")) else tostring end;
  # 오류 발췌 — Claude 어댑터와 같은 규칙. 비밀값은 scripts/redact.jq로 가린다.
  # 출력 앞부분이 일반 출력(헤더·grep 결과)일 수 있어, 오류 낱말이 든 첫 줄을 우선한다.
  def error_focus: (split("\n") | map(select(test("(?i)error|fail|fatal|exception|not found|denied|cannot|refused|invalid|timed? ?out|no such|unexpected"))) | first) // .;
  def error_excerpt: sub("^Exit code [0-9]+\\s*"; "") | error_focus | gsub("\\s+"; " ") | ltrimstr(" ") | redact | .[0:160];
  def error_samples($k): group_by(.) | map({kind:$k, target:.[0], n:length}) | sort_by(-.n) | .[0:10] | .[];
  # Claude 어댑터와 같은 내부 세션 판정 — 자동 harvest(--auto)가 띄운 headless 세션.
  def is_internal_prompt: test("^ai-harness harvest skill을 인자 \".*--auto");
  # Claude 어댑터와 같은 그래프 러너 노드 세션 판정 — 첫 사용자 텍스트가 러너 CONTEXT 고정 문장(끝에 run 표지 선택).
  def runner_prompt:
    capture("^Read AGENTS\\.md, \\.ai-harness/workflows/(?<wf>[A-Za-z0-9_-]+)\\.md, \\.ai-harness/workflows/[A-Za-z0-9_.-]+\\.json and the project docs they select before anything else\\.( \\(workflow run (?<run>[0-9]{8}T[0-9]{6}Z-[0-9]+)\\))?")
    | {workflow: .wf, run: .run};
  # 발췌는 한 줄로 접는다 — Claude 어댑터와 같은 이유(마크다운 불릿 렌더).
  [inputs | fromjson? // empty] as $L
  | (first($L[] | select(.type=="session_meta")) // {}) as $meta
  | ($meta.payload.cwd // "") as $cwd
  | {v:$event_version, src:"codex", sid:$sid, project:$project} as $base
  | ($L | map(select(.type=="response_item"))) as $R
  # 실제 사용자 발화만 — environment_context 등 주입 컨텍스트(<로 시작)는 제외
  | ([ $R[] | select(.payload.type=="message" and .payload.role=="user")
       | .payload.content[]? | (.text // "") | select(type=="string" and length>0)
       | select(startswith("<") | not) ]) as $userTexts
  | ([ $L[] | select(.type=="event_msg" and .payload.type=="user_message")
       | (.payload.message // "" | tostring) | select(startswith("<") | not) ]) as $eventUserTexts
  # 같은 발화가 response_item/event_msg 양쪽에 중복되므로 한쪽만 집계한다.
  | (if ($userTexts|length)>0 then $userTexts else $eventUserTexts end) as $texts
  | ([$L[] | select(.type=="event_msg" and .payload.type=="user_message")] | length) as $t2
  | (if ($userTexts|length) > $t2 then ($userTexts|length) else $t2 end) as $turns
  | ([$L[] | select(.type=="event_msg" and .payload.type=="token_count")
       | .payload.info.total_token_usage // empty] | last // {}) as $tok
  # 호출 한 번의 컨텍스트 = 그 호출의 입력 전체(캐시 포함). 창 크기도 Codex가 함께 기록한다.
  | ([$L[] | select(.type=="event_msg" and .payload.type=="token_count")
       | .payload.info.last_token_usage.input_tokens // empty]) as $ctx
  # 세션 중 모델이 바뀌면 창 크기도 바뀐다 — 최대치가 나온 호출의 창으로 비율을 낸다.
  | ([$L[] | select(.type=="event_msg" and .payload.type=="token_count")
       | .payload.info | select(.last_token_usage.input_tokens != null)
       | {n:.last_token_usage.input_tokens, w:.model_context_window}] | max_by(.n) // {} | .w // null) as $window
  # 실제 모델명은 turn_context에 있다. provider를 모델명으로 대신 쓰지 않는다.
  | ([$L[] | select(.type=="turn_context") | .payload.model // empty] | last // null) as $model
  | (select(($L|length) > 0) | $base + {
      kind:"session",
      started: ($meta.payload.timestamp // ($L[0].timestamp // null)),
      ended:   ([$L[] | .timestamp // empty] | last // null),
      turns:   $turns,
      # OpenAI usage의 input_tokens는 cached_input_tokens를 포함한다(total = input + output).
      # Claude와 같은 의미(캐시 제외 입력)로 맞춰야 in과 cache read가 이중으로 잡히지 않는다.
      tok_in:  ([($tok.input_tokens // 0) - ($tok.cached_input_tokens // 0), 0] | max),
      tok_out: ($tok.output_tokens // 0),
      cache_read: ($tok.cached_input_tokens // 0),
      cache_write: ($tok.cache_write_input_tokens // 0),
      ctx_first: ($ctx | first // null), ctx_peak: ($ctx | max // null), ctx_last: ($ctx | last // null),
      ctx_window: $window,
      model:   $model,
      provider: ($meta.payload.model_provider // null),
      internal: (($texts | first // "") | is_internal_prompt),
      cwd: $cwd, transcript: $path, source_mtime:$source_mtime, source_size:$source_size,
      coverage: [
        "workflow", "persona", "doc_read", "file_edit", "bash_cmd", "mcp_tool",
        "jira_issue", "error", "guard_block", "guard_sample", "permission_deny", "compact",
        "error_sample", "context"
      ]
    }
    + (if $project_source != "" then {project_source: $project_source} else {} end)
    + ([($texts | first // "") | runner_prompt] | if length > 0 then {runner: .[0]} else {} end)),
  # Workflow commands are explicit in user prompts for both slash commands
  # and the Codex `$skill` invocation syntax.
  ( [ ( $texts[] | select(test("^/[a-z]")) | capture("^/(?<c>[a-z0-9:_-]+)").c ),
      ( $texts[] | select(contains("$")) | split("$")[1] | split(" ")[0] )
    ] | counted("workflow") | $base + . ),
  # Agent delegation is exposed by the desktop bridge as tools.spawn_agent.
  ( [ tool_calls($R)
      | if .payload.type=="function_call" and .payload.name=="spawn_agent" then
          ((.payload.arguments // "{}") | (try fromjson catch {}) | .task_name // "general-purpose")
        elif .payload.type=="custom_tool_call" and .payload.name=="exec" then
          (tool_input | [match("tools\\.spawn_agent\\s*\\(\\s*\\{[^}]*\\\"task_name\\\"\\s*:\\s*\\\"(?<p>[^\\\"]+)\\\""; "g").captures[].string] | .[])
        else empty end
    ] | counted("persona") | $base + . ),
  # 셸 명령의 읽기 동사 구간만 센다 — Claude 어댑터와 같은 scripts/doc-read.jq 판정.
  # 하네스 문서만 보고하는 것도 Claude 어댑터의 개인정보 경계와 같다.
  ( [ tool_calls($R) | shell_commands | doc_paths_from_command[] ] | counted("doc_read") | $base + . ),
  ( [ tool_calls($R)
      | if .payload.type=="function_call" and (.payload.name=="apply_patch" or .payload.name=="edit_file") then
          ((.payload.arguments // "{}") | (try fromjson catch {}) | .file_path // "apply_patch")
        elif .payload.type=="custom_tool_call" and .payload.name=="exec" then
          (tool_input | [match("\\*\\*\\* (?:Update|Add|Delete) File: (?<p>[A-Za-z0-9_./-]+)"; "g").captures[].string] | .[])
        else empty end
    ] | counted("file_edit") | $base + . ),
  ( [ tool_calls($R) | .payload.name // empty
      | select(startswith("mcp__")),
      tool_calls($R) | tool_input | [match("tools\\.(?<m>mcp__[A-Za-z0-9_]+)"; "g").captures[].string] | .[]
    ] | counted("mcp_tool") | $base + . ),
  ( [ tool_calls($R) | command_input
      | select(type=="string" and length>0)
      | split("\n")[] | capture("^\\s*(?<cmd>\\S+)").cmd ]
    | counted("bash_cmd") | $base + . ),
  ( [ $texts[] | [match($issue_re;"g").string] | .[] ]
    | counted("jira_issue") | $base + . ),
  # 실패한 호출만: 브리지 JSON 봉투({"is_error":true,...})로 시작하거나 Codex CLI 셸 푸터의
  # 0이 아닌 종료 코드. 출력 본문 속 isError/is_error 단어(소스 코드, cat한 스크립트)는 오류가 아니다.
  # 셸 실패는 출력 본문이 있을 때만 센다 — `grep -q`·`test`처럼 종료코드를 판정문으로 쓴 호출은
  # 진단할 내용이 없다. 실측: nonzero exit 1714건 중 347건(20%)이 본문 없음.
  ( [ tool_outputs($R) | output_text
      | select(test("^\\s*\\{\\s*\"(is_error|isError)\"\\s*:\\s*true")
               or (test("(^|\\n)Process exited with code [1-9]")
                   and ((split("Output:") | if length > 1 then (.[1:] | join("Output:")) else "" end)
                        | gsub("\\s";"")) != "")) ] | length
    | select(.>0) | $base + {kind:"error", n:.} ),
  # 실패 출력의 본문(Output: 뒤, 브리지 봉투는 전체)에서 발췌한다. 호출 이름은 call_id로 찾는다.
  ( ([ $R[] | select(.payload.type=="function_call" or .payload.type=="custom_tool_call")
       | {key:(.payload.call_id // ""), value:(.payload.name // "?")} ] | from_entries) as $callNames
    | [ tool_outputs($R)
        | ($callNames[.payload.call_id // ""] // "?") as $tool
        | output_text
        | select(test("^\\s*\\{\\s*\"(is_error|isError)\"\\s*:\\s*true")
                 or (test("(^|\\n)Process exited with code [1-9]")
                     and ((split("Output:") | if length > 1 then (.[1:] | join("Output:")) else "" end)
                          | gsub("\\s";"")) != ""))
        | select(test("doesn.t want to proceed|user rejected|\\[Direct edit guard\\]") | not)
        | (if test("Output:") then (split("Output:") | .[1:] | join("Output:")) else . end) as $body
        | $tool + ": " + ($body | error_excerpt) ]
    | error_samples("error_sample") | $base + . ),
  # 훅 차단 메시지는 줄 시작이 "[Direct edit guard]"다. git log·PR 본문처럼 줄 중간에 섞인 문구는 차단이 아니다.
  ( [ tool_outputs($R) | output_text
      | select(test("(^|\\n)\\[Direct edit guard\\]")) ] | length
    | select(.>0) | $base + {kind:"guard_block", n:.} ),
  # 가드 차단 사례: 무엇을 막았는지 리포트가 보여줄 수 있게 같은 출력에서 툴 이름과 차단 문구를 발췌한다.
  ( ([ $R[] | select(.payload.type=="function_call" or .payload.type=="custom_tool_call")
       | {key:(.payload.call_id // ""), value:(.payload.name // "?")} ] | from_entries) as $callNames
    | [ tool_outputs($R)
        | ($callNames[.payload.call_id // ""] // "?") as $tool
        | output_text
        | select(test("(^|\\n)\\[Direct edit guard\\]"))
        | $tool + ": " + guard_excerpt($cwd) ]
    | error_samples("guard_sample") | $base + . ),
  # 권한 거부도 실패한 호출에서만 센다: 브리지 JSON 봉투가 is_error인 출력에 거부 문구가 있을 때.
  # 추출기 소스·PR 본문·커밋 메시지에 인용된 같은 문구는 거부가 아니다.
  # AskUserQuestion에서 사용자가 "clarify"를 고르면 같은 문구가 오지만 권한 거부가 아니다.
  ( [ tool_outputs($R) | output_text
      | select(test("^\\s*\\{\\s*\"(is_error|isError)\"\\s*:\\s*true"))
      | select(test("doesn.t want to proceed|user rejected"; "i"))
      | select(test("wants to clarify these questions") | not) ] | length
    | select(.>0) | $base + {kind:"permission_deny", n:.} ),
  ( [$L[] | select(.type=="summary" or .payload.type=="compaction_summary" or .isCompactSummary==true)] | length
    | select(.>0) | $base + {kind:"compact", n:.} )
' "$T" > "$TMP"; then
  mv "$TMP" "$OUT"
else
  rm -f "$TMP"
  echo "extract 실패: $T" >&2
  exit 1
fi
