#!/usr/bin/env bash
# 이슈 감시 큐의 겹침 미루기(#1150): 실행 중 런의 변경 예정 파일(승인된 Brief의 경로, 없으면 런 clone의 diff)과 후보 이슈의 예상 범위
# (본문 경로·area_labels 영역)가 겹치면 시작을 미루고(wait_reason overlap:<run>, skipped는 사유가 바뀔 때만) 다음 후보를 띄운다.
# 범위를 모르면 막지 않고, 모든 후보가 겹친 회차가 HM_ISSUE_AUTO_OVERLAP_MAX_TICKS번 이어지면 가장 오래된 후보를 띄운다(0이면 끔).
# 실행 중 런은 working 기록(살아 있는 worker_pid = 테스트 셸 $$)과 테스트가 만든 runner_dir·clone으로 흉내 낸다. 공용 준비는 tests/lib-issue-auto.sh.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

IA_ST="$IA_DATA/issue-auto/state.json"
RUNS_ROOT="$TEST_TMP/ov-runs"

ov_reset() { # 기본 준비 + 동시 실행 2칸 + 추가 설정 줄
  ia_reset
  rm -rf "$RUNS_ROOT"
  mkdir -p "$RUNS_ROOT"
  ia_conf 'HM_ISSUE_AUTO_CONCURRENCY=2' "$@"
}
# 실행 중 런 기록: $1=run_id $2=Brief 텍스트(빈 값이면 brief.json 없음) [$3=approved|unapproved, 기본 approved]
# runner_dir/state.json의 start_head는 런 clone의 첫 커밋이다(diff 대체가 이 기준으로 본다).
ov_run() {
  local run="$1" brief="$2" appr="${3:-approved}" dir="$RUNS_ROOT/$1/run" clone="$RUNS_ROOT/$1/clone" head=""
  mkdir -p "$dir"
  make_repo "$clone"
  printf 'x\n' >"$clone/README.md"
  git -C "$clone" add -A && git -C "$clone" commit -q -m base
  head="$(git -C "$clone" rev-parse HEAD)"
  jq -n --arg h "$head" --arg a "$appr" '{brief_hash:"h1", start_head:$h} + (if $a == "approved" then {approval:{brief_hash:"h1"}} else {approval:{brief_hash:"old"}} end)' >"$dir/state.json"
  [[ -z "$brief" ]] || jq -n --arg b "$brief" '{brief:$b, design:{reuse:[], new:[]}}' >"$dir/brief.json"
  jq --arg r "$run" --arg d "$dir" --arg c "$clone" --argjson pid "$$" \
    '.issues["acme#1"] = {project:"acme", id:"1", status:"working", run_id:$r, runner_dir:$d, clone:$c, worker_pid:$pid, started_at:"2026-11-01T00:00:00Z"}' \
    "$IA_ST" >"$IA_ST.tmp" && mv "$IA_ST.tmp" "$IA_ST"
}
starts_of() { grep -Ec "^start --issue $1( |$)" "$IA_STUB/runner.log" || true; }
overlap_ticks() { jq -r '.overlap_wait.ticks // "none"' "$IA_ST"; }

# AC1 같은 파일 → 건너뜀·다음 후보 시작. 사유는 overlap:R, skipped는 사유가 이어지는 동안 한 번만.
ov_reset
ov_run R $'## 범위\n- \x60scripts/issue-auto.sh\x60(launch_next)를 고친다.'
ia_issue 2 alice "" "$ACC"$'\n고칠 곳: `scripts/issue-auto.sh:1018`' 2026-11-02T00:00:00Z
ia_issue 3 alice "" "$ACC"$'\n문서 docs/x.md만 고친다.' 2026-11-02T00:00:01Z
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "only one issue starts"
assert_eq 1 "$(starts_of 3)" "the non-overlapping issue starts"
assert_eq queued "$(ia_rec 2 .status)" "the overlapping issue stays queued"
assert_eq '["scripts/issue-auto.sh"]' "$(ia_rec 2 '.scope | tojson')" "the queued record keeps the body paths as its scope"
assert_eq overlap:R "$(ia_rec 2 .wait_reason)" "the wait reason names the run"
assert_eq 1 "$(ia_ev_count skipped overlap:R)" "one skipped overlap event"
assert_eq R "$(jq -Rrn '[inputs | fromjson? | objects | select(.event == "skipped" and .reason == "overlap:R")][0].run' "$IA_DATA/issue-auto/runs.jsonl")" "the event names the run"
assert_eq overlap:R "$(ia status | jq -r '.queue[] | select(.key == "acme#2") | .wait_reason')" "status shows the overlap wait"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_ev_count skipped overlap:R)" "the skipped event is not repeated while the reason stays"
assert_eq 0 "$(starts_of 2)" "the overlapping issue still waits"
pass "issue-auto defers an issue that touches a running run's files and starts the next one"

# AC5 겹치는 런이 working에서 벗어나면 다음 회차에 다시 후보가 되고 사유가 지워진다.
jq '.issues["acme#1"].status = "pr-open"' "$IA_ST" >"$IA_ST.tmp" && mv "$IA_ST.tmp" "$IA_ST"
ia run >/dev/null 2>&1
assert_eq 1 "$(starts_of 2)" "the deferred issue starts once the run stops working"
assert_eq null "$(ia_rec 2 .wait_reason)" "the overlap reason is cleared"
pass "issue-auto retries a deferred issue after the overlapping run ends"

# AC2 디렉토리 접두어: 본문 scripts/는 런 파일 scripts/issue-auto.sh와 겹친다. scripts/a와 scripts/ab는 겹치지 않는다.
ov_reset
ov_run R 'Change scripts/issue-auto.sh and scripts/ab.'
ia_issue 2 alice "" "$ACC"$'\nscripts/ 아래 전반' 2026-11-02T00:00:00Z
ia_issue 3 alice "" "$ACC"$'\nscripts/a 하나' 2026-11-02T00:00:01Z
ia run >/dev/null 2>&1
assert_eq overlap:R "$(ia_rec 2 .wait_reason)" "a directory prefix overlaps a file below it"
assert_eq 1 "$(starts_of 3)" "scripts/a does not overlap scripts/ab"
pass "issue-auto overlap uses path-separator prefixes"

# AC3 diff 대체: 승인 Brief가 없으면(brief.json 없음·승인 해시 다름) 런 clone의 지금까지 diff(커밋·작업 트리·미추적)로 본다.
for variant in nobrief unapproved; do
  ov_reset
  if [[ "$variant" == nobrief ]]; then ov_run R ""; else ov_run R 'Change docs/other.md' unapproved; fi
  clone="$RUNS_ROOT/R/clone"
  mkdir -p "$clone/scripts"
  printf 'a\n' >"$clone/scripts/foo.sh"
  git -C "$clone" add -A && git -C "$clone" commit -q -m wip
  printf 'b\n' >"$clone/scripts/new.sh"
  ia_issue 2 alice "" "$ACC"$'\nscripts/foo.sh' 2026-11-02T00:00:00Z
  ia_issue 3 alice "" "$ACC"$'\nscripts/new.sh' 2026-11-02T00:00:01Z
  ia_issue 4 alice "" "$ACC"$'\ndocs/other.md' 2026-11-02T00:00:02Z
  ia run >/dev/null 2>&1
  assert_eq overlap:R "$(ia_rec 2 .wait_reason)" "$variant: a committed diff file overlaps"
  assert_eq overlap:R "$(ia_rec 3 .wait_reason)" "$variant: an untracked file overlaps"
  assert_eq 1 "$(starts_of 4)" "$variant: the unapproved brief's paths are not used"
done
pass "issue-auto falls back to the run's diff without an approved brief"

# AC4 라벨 영역: area_labels에 맞는 라벨의 경로가 범위가 된다.
ov_reset
ia_source '{"area_labels":{"area:board":["scripts/board/"]}}'
ov_run R 'Fix scripts/board/app.py'
ia_issue 2 alice "area:board" "$ACC" 2026-11-02T00:00:00Z
ia_issue 3 alice "area:other" "$ACC" 2026-11-02T00:00:01Z
ia run >/dev/null 2>&1
assert_eq '["scripts/board/"]' "$(ia_rec 2 '.scope | tojson')" "the area label maps to its path prefix"
assert_eq overlap:R "$(ia_rec 2 .wait_reason)" "the labelled issue overlaps the run"
assert_eq 1 "$(starts_of 3)" "an unmapped label adds nothing and the issue starts"
pass "issue-auto maps area labels to path prefixes"

# AC6 범위 미상 → 시작: 본문에 경로가 없고 영역 라벨도 없으면 실행 중 런이 있어도 시작한다.
ov_reset
ov_run R 'Change scripts/issue-auto.sh'
ia_issue 2 alice "" "$ACC" 2026-11-02T00:00:00Z
ia run >/dev/null 2>&1
assert_eq '[]' "$(ia_rec 2 '.scope | tojson')" "no path means an empty scope"
assert_eq 1 "$(starts_of 2)" "an issue with an unknown scope starts"
assert_eq 0 "$(ia_ev_count skipped overlap:R)" "no overlap event"
pass "issue-auto starts an issue whose scope is unknown"

# AC7 기아 상한: 모든 후보가 겹친 회차가 2번 이어지면 3번째 회차에 queued_at이 가장 이른 후보를 띄운다.
ov_reset 'HM_ISSUE_AUTO_OVERLAP_MAX_TICKS=2'
ov_run R 'Change scripts/issue-auto.sh'
ia_issue 2 alice "" "$ACC"$'\nscripts/issue-auto.sh' 2026-11-02T00:00:00Z
ia_issue 3 alice "" "$ACC"$'\nscripts/' 2026-11-02T00:00:01Z
ia run >/dev/null 2>&1
assert_eq 0 "$(ia_starts)" "tick 1 starts nothing"
assert_eq 1 "$(overlap_ticks)" "tick 1 counts one starved tick"
assert_eq 1 "$(ia status | jq -r '.overlap_wait.ticks')" "status shows the starved ticks"
ia run >/dev/null 2>&1
assert_eq 0 "$(ia_starts)" "tick 2 starts nothing"
assert_eq 2 "$(overlap_ticks)" "tick 2 counts two starved ticks"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_starts)" "tick 3 starts one issue"
assert_eq 1 "$(starts_of 2)" "the oldest queued issue starts"
assert_eq 1 "$(ia_ev_count overlap_forced)" "one overlap_forced event"
assert_eq none "$(overlap_ticks)" "the starvation counter is cleared"
pass "issue-auto starts the oldest overlapping issue after the starvation limit"

# 시작 직후 런(리뷰 지적): 클레임만 되고 runner_dir·run_id가 아직 없는 working 기록, 그리고 runner_dir는 있지만 Brief 승인 전·diff 없는 런은
# 기록에 남은 큐 시절 scope로 겹침을 본다 — 같은 회차의 두 번째 칸이 같은 파일을 고치는 이슈를 띄우지 않는다.
ov_reset
jq --argjson pid "$$" '.issues["acme#1"] = {project:"acme", id:"1", status:"working", scope:["scripts/issue-auto.sh"], worker_pid:$pid, started_at:"2026-11-01T00:00:00Z"}' \
  "$IA_ST" >"$IA_ST.tmp" && mv "$IA_ST.tmp" "$IA_ST"
ia_issue 2 alice "" "$ACC"$'\nscripts/issue-auto.sh' 2026-11-02T00:00:00Z
ia run >/dev/null 2>&1
assert_eq 0 "$(starts_of 2)" "a claimed run without runner_dir still blocks an overlapping issue"
assert_eq 'overlap:acme#1' "$(ia_rec 2 .wait_reason)" "the wait reason names the claimed issue"
ov_reset
ov_run R 'Change scripts/issue-auto.sh' unapproved
jq '.issues["acme#1"].scope = ["scripts/issue-auto.sh"]' "$IA_ST" >"$IA_ST.tmp" && mv "$IA_ST.tmp" "$IA_ST"
ia_issue 2 alice "" "$ACC"$'\nscripts/issue-auto.sh' 2026-11-02T00:00:00Z
ia run >/dev/null 2>&1
assert_eq 0 "$(starts_of 2)" "a run with no approved brief and no diff falls back to its queued scope"
assert_eq overlap:R "$(ia_rec 2 .wait_reason)" "the fallback names the run"
pass "issue-auto checks just-started runs against their queued scope"

# AC8 끔: HM_ISSUE_AUTO_OVERLAP_MAX_TICKS=0이면 겹쳐도 지금처럼 시작한다.
ov_reset 'HM_ISSUE_AUTO_OVERLAP_MAX_TICKS=0'
ov_run R 'Change scripts/issue-auto.sh'
ia_issue 2 alice "" "$ACC"$'\nscripts/issue-auto.sh' 2026-11-02T00:00:00Z
ia run >/dev/null 2>&1
assert_eq 1 "$(starts_of 2)" "overlap deferral is off at 0"
assert_eq 0 "$(ia_ev_count skipped overlap:R)" "no overlap event when off"
pass "issue-auto overlap deferral can be turned off"

finish_tests
