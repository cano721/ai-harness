# events/*.jsonl (slurp) → 마크다운 통계
# 인자: $cutoff (ISO 또는 날짜, ""=전체) / $until (날짜, 그 날 미포함, ""=끝 없음) / $project (""=전체)
def rank(k; top): map(select(.kind==k))
  | group_by(.target) | map({t: .[0].target, n: (map(.n)|add)})
  | sort_by(-.n) | .[0:top];

def coverage_count($sessions; $kind):
  [$sessions[] | select(((.coverage // []) | index($kind)) != null)] | length;

def metric_table($rows; $supported; $total):
  if $supported==0 then
    "_(수집 미지원 — 0회로 해석하면 안 됨)_"
  elif ($rows|length)==0 then
    "_(관측 가능 \($supported)세션에서 없음"
    + (if $supported<$total then "; \($total-$supported)세션 미지원" else "" end)
    + ")_"
  else
    ($rows | map("| \(.t) | \(.n) |") | join("\n"))
    + (if $supported<$total
       then "\n\n_관측 범위: \($supported)/\($total)세션; 나머지는 수집 미지원_"
       else "" end)
  end;

# 1턴짜리 잡세션이 분모를 몇 배로 부풀리므로 비율은 활성 세션만 센다.
def active_min_turns: 5;
# 하네스가 생성하는 워크플로 진입점. 프로젝트가 따로 둔 워크플로는 읽힌 `.ai-harness/workflows/<이름>.md`에서 얻는다.
def harness_workflows: ["implement-feature", "fix-bug", "investigate", "design-polish", "review", "understand-change"];
def has_coverage($k): ((.coverage // []) | index($k)) != null;
# Codex input_tokens는 캐시 읽기를 포함한다. 그 의미로 기록된 예전 이벤트(context 수집 전)는
# 보관 정책상 재추출되지 않으므로 집계 때 캐시 제외 입력으로 맞춘다.
def tok_in_norm: if .src=="codex" and (has_coverage("context") | not)
  then ([(.tok_in // 0) - (.cache_read // 0), 0] | max) else (.tok_in // 0) end;
def median: sort | if length==0 then null else .[length/2 | floor] end;
def ratio_pct($a; $b): if $b==0 then "-" else "\($a*100/$b | round)% (\($a)/\($b))" end;
# 기능·버그 워크플로 대상인 구현 작업의 근거. 하네스 생성물·메모·문서·빌드/CI 설정 편집은 코드 변경으로 보지 않는다.
# 러너 런(state.json) 하나를 표의 한 단위로 줄인다. finished_at이 없으면 resume할 수 있으므로 진행 중으로 본다.
# 판정 칸은 판정 항목이 없으면 null(분모에서 뺌)이고, 첫 판정이 실패면 false다 — `//`는 false를 버리므로 .[0]로 꺼낸다.
def runner_run_unit:
  (.history // []) as $h
  | {workflow: (.workflow // "?"),
     end: (if .finished_at == null then "running"
           elif .status == "done" or .status == "user_decision" then .status
           else "other" end),
     repair: ([$h[] | select(.to == "repair")] | length),
     ci: ([$h[] | select(.from == "remote_ci") | .outcome // ""
           | if . == "remote_ci_passed_or_not_required" or . == "remote_ci_passed_and_merge_policy" then true
             elif . == "remote_ci_failed" or . == "remote_ci_unverified" then false
             else empty end] | .[0]),
     blocking: ([$h[] | select(.from == "review" or .from == "classify") | .outcome // ""
           | if startswith("blocking_findings") then true
             elif startswith("no_blocking_findings") then false
             else empty end] | .[0])};
def runner_run_row($label):
  length as $n
  | "| \($label) | \($n)"
    + " | \(ratio_pct(map(select(.end == "done")) | length; $n))"
    + " | \(ratio_pct(map(select(.end == "user_decision")) | length; $n))"
    + " | \(ratio_pct(map(select(.end == "running")) | length; $n))"
    + " | \(ratio_pct(map(select(.end == "other")) | length; $n))"
    + " | \(map(.repair) | median // "-")"
    + " | \(map(select(.ci != null)) | ratio_pct(map(select(.ci)) | length; length))"
    + " | \(map(select(.blocking != null)) | ratio_pct(map(select(.blocking)) | length; length)) |";

def implementation_persona: test("(developer|implementer|test-engineer)$");
# Claude Code worktree(`.claude/worktrees/<이름>/`) 안은 저장소 상대 경로로 본다. 파일 이름이 없는 target
# (Codex patch 경로가 디렉토리에서 잘린 것)과 대체값 `apply_patch`는 무엇을 고쳤는지 모르므로 세지 않는다.
def code_file:
  sub("^(.*/)?\\.claude/worktrees/[^/]+/"; "") as $p
  | ($p | split("/") | last // "" | ascii_downcase) as $name
  | $p != "apply_patch" and ($name | length) > 0
    and ($p | test("(^|/)(\\.ai-harness|\\.claude|scratchpad|memory)/") | not)
    and ($name | test("\\.(md|yml|yaml|json|toml|properties|gradle|kts|lock)$") | not)
    and ($name | test("^(dockerfile|jenkinsfile)(\\..+)?$|\\.(dockerfile|jenkinsfile)$") | not);

. as $all
# 자동 harvest가 띄운 내부 세션은 프로젝트 작업이 아니므로 신호·사용량 통계에서 뺀다.
| ($all | map(select(.kind=="session"
    and ((.internal // false) | not)
    and ($project=="" or .project==$project)
    and ($cutoff=="" or ((.ended // .started // "") >= $cutoff))
    and ($until=="" or ((.ended // .started // "") < $until))))) as $S
# 배열 index 스캔(세션수×이벤트수)이 아니라 객체 lookup으로 소속 세션을 판정한다.
| ($S | map({(.sid): true}) | add // {}) as $sidset
| ($all | map(select(.kind!="session" and $sidset[.sid // ""] == true))) as $E
| ($S | length) as $total
| ($S | map({(.sid): (.project // "?")}) | add // {}) as $sidProject
# 그래프 러너 노드 세션(runner)은 1턴이라 활성 세션 필터를 통과하지 못한다 — 대화형과 나눠 run 단위로 센다(#771).
| ($S | map(select(.runner == null))) as $I
| ($S | map(select(.runner != null))) as $R
| ($I | map(select((.turns // 0) >= active_min_turns))) as $A
# 워크플로 본문은 슬래시 커맨드 없이 Read·cat으로도 진입한다(workspace 멤버 세션 대부분).
| ($E | map(select(.kind=="doc_read" and (.target | startswith(".ai-harness/workflows/"))))) as $wfReads
# 프로젝트가 둔 워크플로 이름은 그 프로젝트 안에서만 인정한다 — 다른 저장소의 `refactor.md`가 여기의 `/refactor`를 경유로 만들지 않게.
| ($wfReads | map((.target | ltrimstr(".ai-harness/workflows/")) as $f
      | select(($f | endswith(".md")) and ($f | contains("/") | not))
      | {(($sidProject[.sid] // "?") + "\t" + ($f | rtrimstr(".md"))): true}) | add // {}) as $projectWf
| (($wfReads + ($E | map(select(.kind=="workflow"
      and ((.target | ltrimstr("ai-harness:")) as $n
        | (harness_workflows | index($n)) != null or $projectWf[($sidProject[.sid] // "?") + "\t" + $n] == true)))))
   | map({(.sid): true}) | add // {}) as $wfPassed
# 하네스가 없는 프로젝트의 세션은 경유할 워크플로가 없으므로 분모에서 뺀다.
# `~/.ai-harness/` 데이터(config·events)도 같은 접두어로 정규화되므로 docs·workflows만 하네스 근거로 본다.
| ($E | map(select(.kind=="doc_read" and (.target | test("^\\.ai-harness/(docs|workflows)/"))))) as $harnessReads
| ($harnessReads | map({($sidProject[.sid] // "?"): true}) | add // {}) as $harnessProjects
# 러너 run 하나 = 작업 단위 하나. run 표지가 없는 예전 transcript는 프로젝트·워크플로·시작 UTC 날짜로 묶는다(과소 집계 쪽).
| ($R | group_by([.project // "?", .runner.workflow, (.runner.run // ("day:" + ((.started // .ended // "")[0:10])))])) as $runs
# 워크플로 대상 세션: 경유했거나 구현 페르소나에 위임했거나 코드 파일을 고친 세션. 조회·설정만 바꾼 세션을 미경유로 세지 않는다.
| ($wfPassed + ($E | map(select((.kind=="persona" and (.target // "" | implementation_persona))
      or (.kind=="file_edit" and (.target // "" | code_file))) | {(.sid): true}) | add // {})) as $wfTarget
# 저장소 정보 활용: 하네스 docs·워크플로 문서를 Read한 세션. AGENTS.md·CLAUDE.md는 세션 시작 때 자동 로드되므로 근거가 아니다.
| ($harnessReads | map({(.sid): true}) | add // {}) as $infoUsed
# 비율 단위: 대화형 활성 세션 하나, 또는 러너 run 하나(구성원 중 하나라도 경유·대상·정보 활용이면 참).
| (($A | map({project: (.project // "?"), cov: (has_coverage("workflow") and has_coverage("doc_read")),
      passed: ($wfPassed[.sid] == true), target: ($wfTarget[.sid] == true), info: ($infoUsed[.sid] == true)}))
   + ($runs | map({project: (.[0].project // "?"), cov: all(has_coverage("workflow") and has_coverage("doc_read")),
      passed: any($wfPassed[.sid] == true), target: any($wfTarget[.sid] == true), info: any($infoUsed[.sid] == true)}))) as $units
| ($units | map(select($harnessProjects[.project] == true and .cov))) as $WA
| ($WA | map(select(.target))) as $WT

| "# Harness Metrics"
+ "\n\n기간: \(if $until != "" then "\($cutoff) ~ \($until) 전날" | ltrimstr(" ") elif $cutoff=="" then "전체" else $cutoff + " 이후" end)"
+ (if $project=="" then "" else " / 프로젝트: \($project)" end)

+ "\n\n## 세션 (프로젝트별)\n\n서브에이전트 열은 `agent_usage` 수집 세션만 반영한다(메인 열에 포함되지 않음).\n\n| 프로젝트 | 세션 | 턴 | in tok | out tok | cache read | cache write | 서브에이전트 in/out/cache read |\n|---|---|---|---|---|---|---|---|\n"
+ ($S | group_by(.project) | map({p:.[0].project, s:length,
      t:(map(.turns//0)|add), i:(map(tok_in_norm)|add),
      o:(map(.tok_out//0)|add), c:(map(.cache_read//0)|add),
      w:(map(.cache_write//0)|add),
      ai:(map(.agent_tok_in//0)|add), ao:(map(.agent_tok_out//0)|add), ac:(map(.agent_cache_read//0)|add)})
   | sort_by(-.s)
   | if length==0 then "| _(없음)_ | 0 | 0 | 0 | 0 | 0 | 0 | 0/0/0 |"
     else map("| \(.p) | \(.s) | \(.t) | \(.i) | \(.o) | \(.c) | \(.w) | \(.ai)/\(.ao)/\(.ac) |") | join("\n")
     end)

+ "\n\n## 컨텍스트 (프로젝트별)\n\n시작 = 첫 호출의 입력 전체: 시스템 프롬프트·툴 정의와 첫 턴에 함께 실리는 스킬·에이전트 목록·메모리(CLAUDE.md)·MCP 안내·훅 출력, 그리고 첫 요청. `/context`의 고정 항목 합보다 크게 나온다. 값은 세션 중앙값이며 `context` 수집 세션만 센다. 창 대비는 창 크기를 기록하는 소스(Codex)만.\n\n"
+ ($S | map(select(has_coverage("context") and .ctx_peak != null))
   | if length==0 then "_(수집 미지원 — 0회로 해석하면 안 됨)_"
     else "| 프로젝트 | 세션 | 시작 | 최대 | 최대의 최대 | 최대/창 |\n|---|---|---|---|---|---|\n"
       + (group_by(.project) | map({p:.[0].project, s:length,
            f:(map(.ctx_first) | median), m:(map(.ctx_peak) | median), x:(map(.ctx_peak) | max),
            w:(map(select(.ctx_window != null) | .ctx_peak * 100 / .ctx_window) | median)})
          | sort_by(-.s)
          | map("| \(.p) | \(.s) | \(.f) | \(.m) | \(.x) | \(if .w == null then "-" else "\(.w | round)%" end) |") | join("\n"))
     end)

+ "\n\n## 수집 범위\n\n| 소스 | 세션 | 지원 범위 |\n|---|---|---|\n"
+ ($S | group_by(.src) | map({
      src:(.[0].src // "unknown"),
      n:length,
      coverage:([.[].coverage[]?] | unique | join(", "))
    })
   | if length==0 then "| _(없음)_ | 0 | - |"
     else map("| \(.src) | \(.n) | \(if .coverage=="" then "legacy event" else .coverage end) |") | join("\n")
     end)

+ "\n\n## 비율\n\n활성 세션 = 턴 ≥ \(active_min_turns). 러너 실행 = 그래프 러너가 노드마다 띄운 세션을 run 하나로 묶은 단위로, 턴 수와 관계없이 센다(run 표지가 없는 예전 기록은 프로젝트·워크플로·날짜로 묶는다). 워크플로 경유의 분모는 하네스 프로젝트(기간 안에 `.ai-harness/` 문서가 읽힌 프로젝트)의 대화형 활성 세션과 러너 실행이다. 대상 세션은 그중 워크플로를 경유했거나 구현 페르소나(developer·*implementer·test-engineer)에 위임했거나 코드 파일을 고친 세션이다 — `.ai-harness/`·`.claude/`(worktree 안 코드는 제외하지 않음)·scratchpad·memory 아래, 문서(`.md`), 빌드·CI·설정 파일 편집은 코드 변경으로 보지 않는다. 저장소 정보 활용은 대상 세션 중 `.ai-harness/docs/`·`.ai-harness/workflows/` 문서를 읽은 세션이다 — 세션 시작 때 자동 로드되는 AGENTS.md·CLAUDE.md는 세지 않고, 서브에이전트가 읽은 문서도 부모 세션에 잡히지 않는다(구형 Claude transcript 제외).\n\n| 지표 | 값 |\n|---|---|\n"
+ "| 워크플로 경유 세션 | \(ratio_pct([$WA[] | select(.passed)] | length; $WA | length)) |\n"
+ "| 워크플로 대상 세션 경유 | \(ratio_pct([$WT[] | select(.passed)] | length; $WT | length)) |\n"
+ "| 저장소 정보 활용 | \(ratio_pct([$WT[] | select(.info)] | length; $WT | length)) |\n"
+ "| 대화형 활성 세션 | \($A | length) |\n"
+ "| 러너 실행 (노드 세션) | \($runs | length) (\($R | length)) |"
+ (if ($WA|length)==0 then ""
   else "\n\n| 프로젝트 | 워크플로 경유 | 대상 경유 | 정보 활용 |\n|---|---|---|---|\n"
     + ($WA | group_by(.project)
        | map({p:.[0].project, n:length, k:(map(select(.passed)) | length),
            tn:(map(select(.target)) | length),
            ti:(map(select(.target and .info)) | length)})
        | sort_by(-.n)
        | map("| \(.p) | \(ratio_pct(.k; .n)) | \(ratio_pct(.k; .tn)) | \(ratio_pct(.ti; .tn)) |") | join("\n"))
   end)

+ "\n\n## 러너 런 결과\n\n그래프 러너의 `state.json` 기준(위 노드 세션 행과 별개). 기간은 `started_at`, 프로젝트는 저장소 경로의 마지막 이름으로 고른다. 진행 중 = `finished_at`이 없는 런(대기·멈춤 포함), 기타 = done·user_decision이 아닌 종료. 비율의 분모는 각 칸 괄호에 있다 — remote_ci·review 칸은 그 판정을 거친 런만 센다.\n\n"
+ ($state_runs
   | map(select(($cutoff == "" or (.started_at // "") >= $cutoff)
       and ($until == "" or (.started_at // "") < $until)
       and ($project == "" or (.repo // "" | split("/") | last) == $project))
     | runner_run_unit)
   | if length == 0 then "러너 런 없음"
     else "| 워크플로 | 런 | done | user_decision | 진행 중 | 기타 | repair 중앙값 | 첫 remote_ci 통과 | review 첫 라운드 blocking |\n|---|---|---|---|---|---|---|---|---|\n"
       + (group_by(.workflow) | sort_by(-length, .[0].workflow) | map(runner_run_row(.[0].workflow)) | join("\n"))
       + "\n" + runner_run_row("전체")
     end)

+ "\n\n## 워크플로/커맨드\n\n| 대상 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("workflow"; 15)); coverage_count($S; "workflow"); $total)
+ "\n\n## 하네스 docs 읽힘\n\n| 문서 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("doc_read"; 15)); coverage_count($S; "doc_read"); $total)
+ "\n\n## 하네스 docs 컨텍스트 비용 (추정 토큰)\n\n읽힐 때마다 컨텍스트에 실린 크기의 합. 1회당 = 합계 ÷ 크기를 잰 읽힘.\n\n| 문서 | 합계 | 1회당 |\n|---|---|---|\n"
+ ( (coverage_count($S; "doc_ctx")) as $sup
    | ($E | map(select(.kind=="doc_ctx")) | group_by(.target)
       | map({t:.[0].target, n:(map(.n)|add), calls:(map(.calls // 1)|add)}) | sort_by(-.n) | .[0:15]) as $rows
    | if $sup==0 then "_(수집 미지원 — 0회로 해석하면 안 됨)_"
      elif ($rows|length)==0 then "_(관측 가능 \($sup)세션에서 없음)_"
      else $rows | map("| \(.t) | \(.n) | \(.n / .calls | floor) |") | join("\n") end )
+ "\n\n## 툴 결과 크기 (추정 토큰, 상위)\n\n| 툴 | 토큰 |\n|---|---|\n"
+ metric_table(($E | rank("ctx_tool"; 10)); coverage_count($S; "ctx_tool"); $total)
+ "\n\n## 페르소나 위임\n\n| 페르소나 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("persona"; 10)); coverage_count($S; "persona"); $total)
+ "\n\n## Bash 명령 (상위)\n\n| 명령 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("bash_cmd"; 10)); coverage_count($S; "bash_cmd"); $total)
+ "\n\n## 편집 핫스팟 (상위)\n\n| 파일 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("file_edit"; 10)); coverage_count($S; "file_edit"); $total)
+ "\n\n## MCP 툴\n\n| 툴 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("mcp_tool"; 10)); coverage_count($S; "mcp_tool"); $total)
+ "\n\n## Jira 이슈 언급\n\n| 이슈 | 횟수 |\n|---|---|\n"
+ metric_table(($E | rank("jira_issue"; 10)); coverage_count($S; "jira_issue"); $total)

+ "\n\n## 신호\n\n| 종류 | 합계 | 관측 세션 |\n|---|---|---|\n"
+ (["error","guard_block","permission_deny","compact"]
   | map(. as $k
       | (coverage_count($S; $k)) as $supported
       | {k:$k, supported:$supported,
          n:([$E[] | select(.kind==$k) | .n] | add // 0)})
   | map("| \(.k) | \(if .supported==0 then "미지원" else (.n|tostring) end) | \(.supported)/\($total) |")
   | join("\n"))

+ "\n\n## 반복 오류 (발췌, 세션 수 순)\n\n"
+ (
    (coverage_count($S; "error_sample")) as $err_supported
    | if $err_supported==0 then "_(수집 미지원 — 0회로 해석하면 안 됨)_"
      else
        # 줄 번호·포트·해시처럼 매번 달라지는 숫자를 지워 같은 실패끼리 묶는다.
        ($S | map({(.sid): .project}) | add // {}) as $proj
        | ($E | map(select(.kind=="error_sample"))
          | map(. + {key:(.target | gsub("[0-9a-f]{7,}"; "#") | gsub("[0-9]+"; "#"))})
          | group_by(.key)
          | map({sessions:(map(.sid) | unique | length), projects:(map($proj[.sid] // "?") | unique | length),
                 n:(map(.n) | add), sample:.[0].target})
          | sort_by(-.sessions, -.n) | .[0:15]) as $rows
        | if ($rows|length)==0 then "_(관측 가능 \($err_supported)세션에서 없음)_"
          else "| 세션 | 프로젝트 | 횟수 | 발췌 |\n|---|---|---|---|\n"
            + ($rows | map("| \(.sessions) | \(.projects) | \(.n) | \(.sample | gsub("\\|"; "\\|")) |") | join("\n"))
            + (if $err_supported<$total then "\n\n_관측 범위: \($err_supported)/\($total)세션_" else "" end)
          end
      end
  )
+ "\n"
