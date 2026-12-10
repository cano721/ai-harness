# runs/*/*/state.json (slurp, 각 객체에 러너 폴더 이름 `_folder`를 붙여 넘긴다) → `## 러너 런` 마크다운 절.
# stats.sh가 `-L scripts`로 stats-lib.jq를 찾게 부른다.
# 인자: $cutoff / $until / $project — stats.jq와 같은 기간(started_at 문자열 비교)·프로젝트(저장소 이름) 의미.
include "stats-lib";

# done·user_decision 밖에서 재개할 수 있는 상태는 진행 중, 포기·불변식 위반·모르는 값은 기타로 둔다.
def run_category:
  (.status // "") as $s
  | if $s=="done" then "done"
    elif $s=="user_decision" then "user_decision"
    elif ["", "running", "waiting_approval", "waiting_decision", "stopped", "incomplete"] | index($s) != null then "progress"
    else "other" end;

# stats.sh가 --project일 때 events와 같은 저장소 이름을 `_project`로 붙인다. 없으면 `.repo` 끝 폴더, 그것도 없으면 러너 폴더 이름 `<repo>-<hash8>`에서 해시를 뗀다.
def run_project:
  if (._project // "") != "" then ._project
  elif (.repo // "") != "" then .repo | rtrimstr("/") | split("/") | last
  else (._folder // "") | sub("-[0-9a-f]{8}$"; "") end;

def first_outcome($nodes): [(.history // [])[] | select(.from as $f | $nodes | index($f) != null)][0].outcome;

# 첫 라운드 판정은 feature·bug-fix의 review, review 워크플로의 classify에 남는다. outcome 접두로 blocking 여부를 가른다.
def first_review_blocking:
  (first_outcome(["review", "classify"]) // "") as $o
  | if $o | startswith("blocking_findings") then true
    elif $o | startswith("no_blocking_findings") then false
    else null end;

def run_row:
  {
    wf: (.workflow // "feature"),
    cat: run_category,
    repairs: ([(.history // [])[] | select(.to=="repair")] | length),
    # push가 없어 CI를 거치지 않은 런(not_required)은 통과율을 부풀리므로 분모에서 뺀다.
    ci: (first_outcome(["remote_ci"]) as $o
      | if $o == null or .remote_ci.status? == "not_required" then null
        else (["remote_ci_passed_or_not_required", "remote_ci_passed_and_merge_policy"] | index($o)) != null end),
    review: first_review_blocking
  };

def cat_n($c): [.[] | select(.cat==$c)] | length;

def table_row($name):
  length as $n
  | ([.[] | select(.ci != null)]) as $ci
  | ([.[] | select(.review != null)]) as $rv
  | "| \($name) | \($n) | \(ratio_pct(cat_n("done"); $n)) | \(ratio_pct(cat_n("user_decision"); $n))"
    + " | \(ratio_pct(cat_n("progress"); $n)) | \(ratio_pct(cat_n("other"); $n))"
    + " | \(map(.repairs) | median // "-")"
    + " | \(ratio_pct([$ci[] | select(.ci)] | length; $ci | length))"
    + " | \(ratio_pct([$rv[] | select(.review)] | length; $rv | length)) |";

map(select(type=="object"
  and ($cutoff=="" or ((.started_at // "") >= $cutoff))
  and ($until=="" or ((.started_at // "") < $until))
  and ($project=="" or run_project==$project))
  | run_row) as $runs
| "## 러너 런\n\n"
+ if ($runs | length)==0 then "러너 런 없음"
  else
    "그래프 러너 런(`runs/*/*/state.json`, 기간은 시작 시각 기준)을 워크플로별로 센다. 상태는 done·user_decision, 재개할 수 있는 진행 중(running·waiting_*·stopped·incomplete), 나머지 기타(abandoned 등)로 나눈다. "
    + "첫 remote_ci 통과는 remote_ci를 거친 런 중 push가 없던 런(not_required)을 빼고, review 첫 라운드 blocking은 첫 review(review 워크플로는 classify)가 blocking 여부를 판정한 런만 분모로 센다.\n\n"
    + "| 워크플로 | 런 | done | user_decision | 진행 중 | 기타 | repair 중앙값 | 첫 remote_ci 통과 | review 첫 라운드 blocking |\n"
    + "|---|---|---|---|---|---|---|---|---|\n"
    + ($runs | group_by(.wf) | sort_by(-length, .[0].wf) | map(table_row(.[0].wf)) | join("\n"))
    + "\n" + ($runs | table_row("전체"))
  end
