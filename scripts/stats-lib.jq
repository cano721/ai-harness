# stats.jq·stats-export.jq·stats-runs.jq 공용 정의. 리포트와 export가 같은 세션·같은 코드 편집 판정을 쓰게 한 곳에 둔다.

# 자동 harvest가 띄운 내부 세션은 프로젝트 작업이 아니므로 신호·사용량 통계에서 뺀다.
def report_session($cutoff; $until; $project):
  .kind=="session"
  and ((.internal // false) | not)
  and ($project=="" or .project==$project)
  and ($cutoff=="" or ((.ended // .started // "") >= $cutoff))
  and ($until=="" or ((.ended // .started // "") < $until));

# 기능·버그 워크플로 대상인 구현 작업의 근거. 하네스 생성물·메모·문서·빌드/CI 설정 편집은 코드 변경으로 보지 않는다.
# Claude Code worktree(`.claude/worktrees/<이름>/`) 안은 저장소 상대 경로로 본다. 파일 이름이 없는 target
# (Codex patch 경로가 디렉토리에서 잘린 것)과 대체값 `apply_patch`는 무엇을 고쳤는지 모르므로 세지 않는다.
def code_file:
  sub("^(.*/)?\\.claude/worktrees/[^/]+/"; "") as $p
  | ($p | split("/") | last // "" | ascii_downcase) as $name
  | $p != "apply_patch" and ($name | length) > 0
    and ($p | test("(^|/)(\\.ai-harness|\\.claude|scratchpad|memory)/") | not)
    and ($name | test("\\.(md|yml|yaml|json|toml|properties|gradle|kts|lock)$") | not)
    and ($name | test("^(dockerfile|jenkinsfile)(\\..+)?$|\\.(dockerfile|jenkinsfile)$") | not);

# 짝수 개면 위쪽 값을 고른다.
def median: sort | if length==0 then null else .[length/2 | floor] end;
def ratio_pct($a; $b): if $b==0 then "-" else "\($a*100/$b | round)% (\($a)/\($b))" end;
