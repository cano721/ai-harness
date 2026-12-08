# events/*.jsonl (slurp) → 팀 집계용 비식별 export 문서 하나. stats.sh --export가 `-L scripts`로 부른다.
# 인자: $cutoff / $until / $project — stats.jq와 같은 세션을 고른다.
#       $home / $user — 홈 디렉터리 basename과 OS 사용자명. 이 값과 같은 project는 사용자 식별자라 `(home)`으로 바꾼다.
# 화이트리스트 방식: 아래에 적은 필드·이벤트 종류만 남긴다. 경로·발화·오류 문구·세션 id·이슈 키는 빠진다.
include "stats-lib";

def session_keys: ["kind", "v", "src", "project", "started", "ended", "turns", "tok_in", "tok_out",
  "cache_read", "cache_write", "agents", "agent_tok_in", "agent_tok_out", "agent_cache_read",
  "agent_cache_write", "ctx_first", "ctx_peak", "ctx_last", "ctx_window", "internal", "coverage"];
# coverage에도 export에 남는 이벤트 종류와 세션 필드 묶음만 둔다 — 빠진 종류는 리포트에서 "수집 미지원"으로 보인다.
def coverage_keys: ["workflow", "persona", "doc_read", "doc_ctx", "file_edit", "bash_cmd", "mcp_tool",
  "ctx_tool", "error", "guard_block", "permission_deny", "compact", "agent_usage", "context"];
# 이름 target 종류: 이름 형태가 아니면 `?`로 바꾼다 — Codex 추출의 workflow target에는 자유 텍스트 조각이 섞인다.
def name_kinds: ["workflow", "persona", "mcp_tool", "ctx_tool"];
# 신호 종류는 횟수(n)만 쓰므로 target을 남기지 않는다.
def signal_kinds: ["error", "guard_block", "permission_deny", "compact"];
def name_like: if type=="string" and test("^[A-Za-z0-9:_.-]+$") then . else "?" end;
def pathlike: type=="string" and test("^([/~]|[A-Za-z]:[\\\\/]|\\.\\.?/)");
def basename: sub("/+$"; "") | split("/") | last // "";
# 명령 첫 토큰은 화이트리스트로 줄인다: 변수 대입은 `<assign>`, 경로는 basename, 그 밖에 평범한 이름이 아니면 `?`.
def command_name:
  if type != "string" then .
  else gsub("^[\"']+|[\"']+$"; "")
    | if test("^[A-Za-z_][A-Za-z0-9_]*=") then "<assign>"
      elif test("://") then "?"
      else (if test("/") then basename else . end)
        | if test("^[A-Za-z0-9._+-]+$") then . else "?" end
      end
  end;
# 하네스 문서 이름만: docs·workflows·agents 아래와 `.ai-harness/` 바로 아래 파일. 데이터 폴더(events 등)의 파일 이름에는 세션 id가 든다.
def home_project: if type=="string" and . != "" and (. == $home or . == $user) then "(home)" else . end;
def harness_doc: type=="string" and test("^\\.ai-harness/((docs|workflows|agents)/[^/]|[^/]+$)");

. as $all
| ($all | map(select(report_session($cutoff; $until; $project)))) as $S
| ($S | to_entries | map({(.value.sid // ""): "s\(.key + 1)"}) | add // {}) as $sidMap
| ([$S[] | .runner.run? // empty | select(type=="string")] | unique
   | to_entries | map({(.value): "r\(.key + 1)"}) | add // {}) as $runMap
| {
    format: "ai-harness-stats-export",
    format_version: 1,
    period: {cutoff: $cutoff, until: $until, project: ($project | home_project)},
    records: (
      [ $S[]
        | with_entries(select(.key as $k | session_keys | index($k)))
          + {sid: $sidMap[.sid // ""]}
          + (if .project == null then {} else {project: (.project | if pathlike then basename else . end | home_project)} end)
          + (if .coverage == null then {} else {coverage: [.coverage[]? | select(. as $c | coverage_keys | index($c))]} end)
          + (if .runner == null then {}
             else {runner: {workflow: .runner.workflow, run: (if .runner.run == null then null else $runMap[.runner.run] end)}} end)
      ]
      + [ $all[]
        | select(.kind != "session" and $sidMap[.sid // ""] != null)
        | {kind, sid: $sidMap[.sid], target, n} + (if .calls == null then {} else {calls} end)
        | if (.kind as $k | name_kinds | index($k)) then (if .target == null then . else .target |= name_like end)
          elif (.kind as $k | signal_kinds | index($k)) then del(.target)
          elif .kind == "bash_cmd" then .target |= command_name
          elif .kind == "doc_read" or .kind == "doc_ctx" then select(.target | harness_doc)
          elif .kind == "file_edit" then
            (.target // "" | code_file) as $code
            | (.target // "" | basename | capture("^.+\\.(?<e>[^.]+)$").e // null) as $ext
            | .target = (if $ext == null then "*" else "*.\($ext)" end) | .code = $code
          else empty end
      ]
    )
  }
