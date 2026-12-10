#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — revise 복귀·HM_TEST_JOBS 전달(feature)
# 실행: bash tests/run.sh workflow-feature-revise
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

# 멈춘 deliver에서 revise하면 그래프의 deliver → brief 엣지로 Brief를 다시 만든다. 이전 승인은 무효다.
new_driver_repo revise_stopped
FAKE_SCENARIO=noop
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "30:incomplete:deliver" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "deliver stopped without a change"
rm -f "$DRIVER_TMP/claude/projects/p/noop.jsonl"
driver revise --feedback "CSV 내보내기가 빠졌다"
assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "revise at a stopped deliver rebuilds the brief and waits again"
assert_contains "$(brief_history)" "deliver --brief_revised--> brief" "revise follows the deliver -> brief edge"
assert_contains "$(<"$FAKE_LOG.revise")" "CSV 내보내기가 빠졌다" "the new brief gets the feedback"
assert_eq "null" "$(run_state .approval)" "the earlier approval no longer holds"

# 실행 중인 deliver에서 revise하면 러너를 죽이지 않고 요청 파일만 남긴다. 러너는 세션이 끝난 뒤 review 대신 brief로 간다.
new_driver_repo revise_midway
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "0" "$(<"$FAKE_LOG.midway.rc")" "revise during a running deliver ends with 0"
assert_contains "$(<"$FAKE_LOG.midway.out")" "brief" "revise says the run returns to the brief after the session"
assert_file "$FAKE_LOG.midway.requested"
assert_contains "$(brief_history)" "deliver --brief_revised--> brief" "the runner returns to the brief after the deliver session"
assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "the new brief waits for its own approval"
assert_eq "discover;brief;deliver;brief" "$(cut -d' ' -f1 "$FAKE_LOG" | paste -sd ';' -)" "no review runs between the revised deliver and the new brief"
assert_not_file "$(run_dir)/revise-request.json"
assert_contains "$(<"$FAKE_LOG.revise")" "CSV 내보내기가 빠졌다" "the new brief gets the feedback written during deliver"
assert_contains "$(<"$FAKE_LOG.revise")" "Changes already made in this run" "the new brief sees what deliver already changed"
assert_contains "$(<"$FAKE_LOG.revise")" "feature.txt" "the changes deliver made stay"
say_in_claude "승인"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run continues after the new brief is approved"

# brief_revised 엣지가 없는 노드에서는 revise를 받지 않는다.
new_driver_repo revise_refused
FAKE_SCENARIO=bad_review
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "30:review" "$DRIVER_RC:$(run_state .node)" "review stopped on a broken output"
driver revise --feedback "x"
assert_eq "2" "$DRIVER_RC" "revise is refused at a node without a brief_revised edge"
assert_contains "$DRIVER_OUT" "approval, deliver" "the refusal names the nodes that take revise"
pass "revise returns from deliver to the brief without killing the runner"

# 러너는 모든 검사에 HM_TEST_JOBS를 넘긴다: 설정이 없으면 max(1, min(ncpu/2, 6))(#585), ~/.ai-harness/config의 값이 있으면 그 값,
# 1 이상의 정수가 아니면 기본값을 쓰고 안내를 남긴다. Brief는 병렬 옵션에 이 값을 넘기라는 안내를, deliver는 전체 회귀를 직접
# 돌리지 말라는 안내를 받는다. (#513)
unset HM_TEST_JOBS
JOBS_FILE="$DRIVER_TMP/check-jobs"
JOBS_CHECK="printf %s \"\$HM_TEST_JOBS\" >'$JOBS_FILE'"
JOBS_CPU="$DRIVER_TMP/jobs-cpu"
mkdir -p "$JOBS_CPU"
fake_ncpu() { printf '#!/usr/bin/env bash\nprintf "%s\\n"\n' "$1" >"$JOBS_CPU/getconf"; chmod +x "$JOBS_CPU/getconf"; }
fake_ncpu 16
FAKE_CHECK="$JOBS_CHECK" PATH="$JOBS_CPU:$PATH" start_and_approve check_jobs_default
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run whose check records HM_TEST_JOBS reaches done"
assert_eq "6" "$(<"$JOBS_FILE")" "16 CPUs give checks the capped default HM_TEST_JOBS=6"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "\$HM_TEST_JOBS" "the brief node is told to pass HM_TEST_JOBS to the test runner's parallelism option"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "Run only the tests for the areas you changed" "deliver runs only the changed areas"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "the driver runs the full regression (final_checks) once after the review finds nothing blocking, or leaves it to the remote CI" "deliver is told who runs the full regression"
new_driver_repo check_jobs_config
printf 'HM_TEST_JOBS=3\n' >"$DRIVER_TMP/data/config"
FAKE_CHECK="$JOBS_CHECK" driver start --runtime codex --request "add feature"
say_in_claude "승인"
FAKE_CHECK="$JOBS_CHECK" driver resume
assert_eq "0:3" "$DRIVER_RC:$(<"$JOBS_FILE")" "HM_TEST_JOBS in ~/.ai-harness/config sets the value checks receive"
new_driver_repo check_jobs_invalid
printf 'HM_TEST_JOBS=lots\n' >"$DRIVER_TMP/data/config"
FAKE_CHECK="$JOBS_CHECK" driver start --runtime codex --request "add feature"
say_in_claude "승인"
fake_ncpu 12
FAKE_CHECK="$JOBS_CHECK" PATH="$JOBS_CPU:$PATH" driver resume
assert_eq "0" "$DRIVER_RC" "an invalid HM_TEST_JOBS does not stop the run"
assert_eq "6" "$(<"$JOBS_FILE")" "an invalid HM_TEST_JOBS falls back to the default (12 CPUs give 6)"
assert_contains "$(<"$(run_dir)/progress.log")" "HM_TEST_JOBS in $DRIVER_TMP/data/config is not a positive integer" "an invalid HM_TEST_JOBS is reported once in the log"
# C7·C8(#1041): 러너 환경의 HM_TEST_JOBS(이슈 감시 worker가 칸마다 나눠 넘긴다)가 config보다 먼저다.
# 환경 값이 1 이상 정수가 아니면 로그 한 줄을 남기고 config, config도 없으면 기본값으로 돌아간다.
jobs_env_case() { # $1=이름 $2=환경 값 $3=config 줄(빈 값=config 없음) $4=기대 값 $5=설명
  new_driver_repo "$1"
  printf '%s' "${3:+$3$'\n'}" >"$DRIVER_TMP/data/config"
  FAKE_CHECK="$JOBS_CHECK" driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  fake_ncpu 12
  HM_TEST_JOBS="$2" FAKE_CHECK="$JOBS_CHECK" PATH="$JOBS_CPU:$PATH" driver resume
  assert_eq "0:$4" "$DRIVER_RC:$(<"$JOBS_FILE")" "$5"
}
jobs_env_case check_jobs_env 3 'HM_TEST_JOBS=5' 3 "HM_TEST_JOBS in the runner env wins over the config"
jobs_env_case check_jobs_env_zero_pad 03 'HM_TEST_JOBS=5' 3 "a zero-padded env HM_TEST_JOBS is read as an integer"
jobs_env_case check_jobs_env_bad x 'HM_TEST_JOBS=5' 5 "an invalid env HM_TEST_JOBS falls back to the config"
assert_contains "$(<"$(run_dir)/progress.log")" "HM_TEST_JOBS (env) is not a positive integer" "an invalid env HM_TEST_JOBS is reported in the log"
jobs_env_case check_jobs_env_zero 0 'HM_TEST_JOBS=5' 5 "env HM_TEST_JOBS=0 falls back to the config"
jobs_env_case check_jobs_env_noconf x '' 6 "an invalid env HM_TEST_JOBS without a config falls back to the default (12 CPUs give 6)"
: >"$DRIVER_TMP/data/config"
pass "the runner passes HM_TEST_JOBS to every check"

# revise가 요청 파일을 쓰는 사이 러너가 deliver를 지났으면 그 요청은 아무도 읽지 않는다. revise는 mv 뒤 상태를 다시 읽어
# 요청을 지우고 "already past deliver"와 exit 2로 알린다. 경합은 revise 호출에만 건 가짜 mv가 만든다: 요청 파일을 옮긴 직후
# state.json의 노드를 review로 바꾼다(러너는 deliver 세션을 기다리는 중이라 상태를 동시에 쓰지 않는다). (#505)
REAL_MV="$(command -v mv)"
new_driver_repo revise_past
mkdir -p "$FAKE_LOG.bin"
cat >"$FAKE_LOG.bin/mv" <<EOF
#!/usr/bin/env bash
'$REAL_MV' "\$@" || exit \$?
for last; do :; done
if [[ "\$(basename "\$last")" == revise-request.json ]]; then
  state="\$(dirname "\$last")/state.json"
  jq '.node = "review"' "\$state" >"\$state.fake" && '$REAL_MV' "\$state.fake" "\$state"
fi
EOF
chmod +x "$FAKE_LOG.bin/mv"
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "2" "$(<"$FAKE_LOG.midway.rc")" "revise ends with 2 when the runner left deliver while the request was written"
assert_contains "$(<"$FAKE_LOG.midway.out")" "already past deliver" "revise says the run is already past deliver"
assert_not_file "$FAKE_LOG.midway.requested"
assert_not_file "$(run_dir)/revise-request.json"
[[ "$(<"$FAKE_LOG.midway.out")$(<"$(run_dir)/progress.log")" != *"returns to the brief"* ]] || fail "a request that was not applied must not be reported as accepted"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run goes on to done without the late request"
assert_contains "$(brief_history)" "deliver --next--> review" "deliver is followed by review"
[[ "$(brief_history)" != *brief_revised* ]] || fail "a late revise request must not return the run to the brief ($(brief_history))"
pass "revise refuses a request the runner can no longer read"

# 세션 뒤 요청 확인과 review 전이 사이의 틈을 지나 도착한 요청은 review가 조용히 버리지 않는다: 요청 파일이 남아 있으면 review에
# 들어서며 `finish incomplete`(exit 30)로 멈추고 리뷰 세션·publish를 돌리지 않는다. progress.log에 반영되지 않았다는 경고를
# 피드백과 함께 남기고 요청 파일은 지운다. 다시 resume하면 review를 이어 간다. (#505, #966)
new_driver_repo late_request
FAKE_SCENARIO=bad_review
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "30:review" "$DRIVER_RC:$(run_state .node)" "review stopped on a broken output"
LATE_REVIEWS="$(grep -c '^review' "$FAKE_LOG" || true)"
jq -n '{feedback: "늦게 도착한 피드백", at: "2999-01-01T00:00:00Z"}' >"$(run_dir)/revise-request.json"
driver resume
assert_eq "30:incomplete:review" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "a leftover revise request stops the run at review entry"
assert_eq "$LATE_REVIEWS" "$(grep -c '^review' "$FAKE_LOG" || true)" "no review session runs while the late request is pending"
assert_not_file "$(run_dir)/revise-request.json"
assert_contains "$(<"$(run_dir)/progress.log")" "was not applied" "review warns that the late revise request was not applied"
assert_contains "$(<"$(run_dir)/progress.log")" "늦게 도착한 피드백" "the warning carries the feedback that was dropped"
[[ "$(brief_history)" != *brief_revised* ]] || fail "review must not return to the brief for a late request ($(brief_history))"
[[ "$(brief_history)" != *"--> publish"* ]] || fail "no publish after a late request ($(brief_history))"
driver resume
assert_eq "30:review" "$DRIVER_RC:$(run_state .node)" "the next resume carries on with the review"
pass "review stops and reports a revise request that arrived too late"

# ps가 시작 시각을 주지 못하는 환경(샌드박스)에서 kill -0이 성공하면 revise는 러너가 살아 있다고 본다. 죽었다고 보면
# 즉시 경로가 살아 있는 러너의 상태를 덮는다. 가짜 ps(lstart 조회만 빈 출력)는 revise 호출에만 건다. (#505)
REAL_PS="$(command -v ps)"
new_driver_repo revise_ps_blank
mkdir -p "$FAKE_LOG.bin"
cat >"$FAKE_LOG.bin/ps" <<EOF
#!/usr/bin/env bash
case " \$* " in *lstart*) exit 0 ;; esac
exec '$REAL_PS' "\$@"
EOF
chmod +x "$FAKE_LOG.bin/ps"
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "0" "$(<"$FAKE_LOG.midway.rc")" "revise ends with 0 when ps gives no start time for a live runner"
assert_file "$FAKE_LOG.midway.requested"
assert_contains "$(<"$FAKE_LOG.midway.out")" "brief" "revise says the run returns to the brief after the session"
assert_eq "deliver/running" "$(<"$FAKE_LOG.midway.state")" "revise leaves the live runner's state alone"
[[ "$(<"$FAKE_LOG.midway.out")" != *"runner is gone"* && "$(<"$FAKE_LOG.midway.out")" != *baseline_changed* ]] || fail "revise treated a live runner as gone: $(<"$FAKE_LOG.midway.out")"
assert_contains "$(brief_history)" "deliver --brief_revised--> brief" "the runner returns to the brief after the deliver session"
assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "the new brief waits for its own approval"
assert_eq "discover;brief;deliver;brief" "$(cut -d' ' -f1 "$FAKE_LOG" | paste -sd ';' -)" "revise did not start a second execute loop"
pass "revise treats a runner whose start time ps cannot read as alive"

# 멈춘 런에 남아 있는 요청 파일은 접수하고도 반영하지 못한 피드백이다. 즉시 경로의 revise가 새 피드백에 합치고 지워야
# 다음 deliver 진입에서 옛 피드백으로 Brief에 한 번 더 돌아가지 않는다. (#505)
new_driver_repo stale_request
FAKE_SCENARIO=noop
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "30:incomplete:deliver" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "deliver stopped without a change"
rm -f "$DRIVER_TMP/claude/projects/p/noop.jsonl"
jq -n '{feedback: "옛 피드백: 로그아웃 버튼", at: "2999-01-01T00:00:00Z"}' >"$(run_dir)/revise-request.json"
driver revise --feedback "새 피드백: CSV 내보내기"
assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "revise at a stopped deliver rebuilds the brief"
assert_not_file "$(run_dir)/revise-request.json"
assert_contains "$(<"$FAKE_LOG.revise")" "옛 피드백: 로그아웃 버튼" "the new brief gets the feedback left in the request file"
assert_contains "$(<"$FAKE_LOG.revise")" "새 피드백: CSV 내보내기" "the new brief gets the new feedback"
cp "$FAKE_LOG.revise" "$FAKE_LOG.revise.before"
FAKE_SCENARIO=ok
say_in_claude "승인"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the run finishes after the merged brief is approved"
assert_eq "1" "$(run_state '[.history[] | select(.outcome == "brief_revised")] | length')" "the old feedback does not return the run to the brief again"
assert_contains "$(brief_history)" "deliver --next--> review" "the next deliver goes on to review"
cmp -s "$FAKE_LOG.revise" "$FAKE_LOG.revise.before" || fail "the brief was revised again after resume"
pass "revise at a stopped run takes in a leftover revise request"

# 노드 테스트 규칙의 겹친 문장(영역 테스트만·전체 회귀 금지)은 한 번만 정의하고, Brief의 검증 명령 분할 설명은 bug-fix·feature가
# 같은 상수를 쓴다. 합친 뒤에도 노드마다 받는 지시 항목은 그대로다 — deliver는 금지 문장을 한 번만 받고, fix는 포그라운드
# 문장이 없고, repair는 final_checks 문장이 없다. 금지 사항·검사 형식·거부 조건이 빠지지 않는다. (#962)
PR_DRIVER="$ROOT/templates/workflow-driver/workflow-driver.sh"
pr_count() { grep -oF "$1" "$2" | wc -l | tr -d ' '; } # phrase file → 나온 횟수
PR_AREA="Run only the tests for the areas you changed"
PR_NOFULL="Do not run the full regression suite yourself"
PR_FG="in the foreground and wait for them to finish"
PR_BG="Never start tests or other long-running commands in the background"
PR_CHECKS="the driver itself runs these checks"
PR_FINAL="the driver runs the full regression (final_checks) once after the review finds nothing blocking, or leaves it to the remote CI"
PR_SPLIT="Split the verification commands in two. checks: fast, targeted commands for the changed area (its tests, lint, a type check); they run before every review round and after every repair. final_checks: the project's broad commands that it asks to run once before a pull request (a full regression suite, a full build); the driver runs them once, after a review finds nothing blocking. When the run pushes to a repository with remote CI, the remote CI is the final gate and the driver leaves final_checks to it instead of running them locally; list them anyway, because they still run locally where there is no remote CI. Do not repeat a command in both. When the project draws no such line or the broad check is fast, put everything in checks and leave final_checks empty. All commands run from the repository root with bash -c."
assert_eq "1" "$(pr_count 'Split the verification commands in two' "$PR_DRIVER")" "the check split paragraph is defined once in the driver"
assert_eq "1" "$(pr_count "$PR_NOFULL" "$PR_DRIVER")" "the full-regression prohibition is defined once in the driver"
assert_eq "1" "$(pr_count "$PR_AREA" "$PR_DRIVER")" "the changed-area test sentence is defined once in the driver"
assert_eq "0" "$(pr_count 'do not run the full suite yourself' "$PR_DRIVER")" "the old duplicate prohibition is gone"
start_and_approve prompt_rules_feature --check "grep -q fixed feature.txt"
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a feature run with one repair reaches done"
PR_BRIEF="$(<"$FAKE_LOG.brief.prompt")"
for phrase in "$PR_SPLIT" "The driver rejects a brief or release plan with any other item before approval" "exports it as \$HM_TEST_JOBS to every check" \
  "compares against the merge base: git diff --quiet origin/<base>...HEAD -- <files> (three dots)"; do
  assert_contains "$PR_BRIEF" "$phrase" "the feature brief prompt keeps: ${phrase:0:60}"
done
for phrase in "$PR_AREA" "$PR_NOFULL" "$PR_FG" "$PR_BG" "$PR_CHECKS" "$PR_FINAL" "the remote CI is the final gate"; do
  assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "$phrase" "the deliver prompt keeps: $phrase"
done
assert_eq "1:1" "$(pr_count "$PR_NOFULL" "$FAKE_LOG.deliver.prompt"):$(pr_count 'the tests for the areas' "$FAKE_LOG.deliver.prompt")" "the deliver prompt says each overlapping test sentence once"
for phrase in "$PR_CHECKS" "$PR_NOFULL" "$PR_AREA" "tests/run.sh <area>" "$PR_FG" "$PR_BG"; do
  assert_contains "$(<"$FAKE_LOG.repair.prompt")" "$phrase" "the repair prompt keeps: $phrase"
done
[[ "$(<"$FAKE_LOG.repair.prompt")" != *"(final_checks) once"* ]] || fail "the repair prompt does not gain the final_checks sentence"
new_driver_repo prompt_rules_bugfix
with_policy pr-only auto
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a bug-fix run reaches done"
PR_BRIEF="$(<"$FAKE_LOG.brief.prompt")"
for phrase in "the regression check goes in checks. $PR_SPLIT" "The driver rejects a brief or release plan with any other item before approval" "exports it as \$HM_TEST_JOBS to every check" \
  "compares against the merge base: git diff --quiet origin/<base>...HEAD -- <files> (three dots)" "The driver rejects a brief whose impact is empty"; do
  assert_contains "$PR_BRIEF" "$phrase" "the bug-fix brief prompt keeps: ${phrase:0:60}"
done
for phrase in "$PR_AREA" "$PR_NOFULL" "$PR_FINAL" "the remote CI is the final gate" "$PR_CHECKS"; do
  assert_contains "$(<"$FAKE_LOG.fix.prompt")" "$phrase" "the fix prompt keeps: $phrase"
done
[[ "$(<"$FAKE_LOG.fix.prompt")" != *"$PR_FG"* ]] || fail "the fix prompt does not gain the foreground sentence"
pass "node test rules and the check split are defined once and every node keeps its instructions"

# #966: deliver 세션이 끝난 뒤 러너가 요청 파일을 확인하고(take_revise_request) go deliver ""로 review에 들어서기까지 사이에
# 다른 셸이 revise를 부르면, CLI는 state가 아직 deliver/running이라 접수하지만 러너는 그 요청을 읽지 못한 채 review→publish→done 했다
# (CLI는 0과 "returns to the brief"를 냈다). 경합은 `$FAKE_LOG.bin/git` 래퍼가 만든다: deliver.out이 생긴 뒤의 git 호출을 세어
# N번째 직전에 revise CLI를 한 번 부르고 rc·출력을 남긴다(고정 sleep 없음, tla/replay/late-revise.sh와 같은 방식).
# 지점은 REPLAY_FIRE_AT=0으로 센 deliver 뒤 git 호출 순서에 근거한다: 1·2 rev-parse HEAD, 3~5 fp_now(diff HEAD·ls-files·hash-object),
# 6~ 이미 review 진입 뒤(이때 revise는 "already past deliver"로 거절됨). 1은 요청 확인 전이라 접수되는 대조군이다.
# git 호출은 모두 마감 표식($RUN/revise-closed)을 쓰기 전이다. 표식을 쓴 뒤 go까지는 git을 부르지 않으므로 그 구간은 jq 래퍼로 친다.
# ① git 2 = 세션 전 요청 확인 뒤·fp_now 앞, hash = fp_now 지문 파이프라인 끝의 `git hash-object --stdin`(표식 전 가장 늦은 git 호출):
#    반드시 접수되어 Brief로 돌아가야 한다. 지문 파이프라인(diff·ls-files·hash-object)은 git을 동시에 띄우므로 순번으로 세면 카운터가
#    증가분을 잃어 발사 지점이 review 뒤로 밀린다 — 그 지점은 순번 대신 명령으로 고른다.
# ② jq = 표식이 생긴 뒤 첫 jq 호출(go의 state_set, 상태가 아직 deliver/running): 표식을 본 CLI가 요청을 회수해 rc=2와 "not applied"를 내고
#    러너는 Brief로 돌아가지 않는다.
late_revise_race_case() { # name fire_at(git 순번 또는 hash) [git|jq] → LR_RC, LR_OUT
  new_driver_repo "$1"
  mkdir -p "$FAKE_LOG.bin"
  if [[ "${3:-git}" == jq ]]; then
    cat >"$FAKE_LOG.bin/jq" <<'EOF'
#!/usr/bin/env bash
self_dir="$(cd "$(dirname "$0")" && pwd)"
clean_path=""
IFS=: read -r -a path_dirs <<<"$PATH"
for d in "${path_dirs[@]}"; do
  [[ "$(cd "$d" 2>/dev/null && pwd)" == "$self_dir" ]] || clean_path="$clean_path:$d"
done
PATH="${clean_path#:}"
real_jq="$(command -v jq)"
if [[ ! -e "$LR_MARK.fired" ]]; then
  closed="$(find "$LR_RUNS" -path "*/$LR_REPO_BASE-*/*" -name revise-closed 2>/dev/null | head -n 1)"
  if [[ -n "$closed" ]]; then
    touch "$LR_MARK.fired"
    rc=0
    bash "$FAKE_DRIVER" revise --feedback "CSV 내보내기가 빠졌다" --repo "$LR_REPO" >"$LR_MARK.out" 2>&1 || rc=$?
    echo "$rc" >"$LR_MARK.rc"
  fi
fi
exec "$real_jq" "$@"
EOF
    chmod +x "$FAKE_LOG.bin/jq"
  fi
  cat >"$FAKE_LOG.bin/git" <<'EOF'
#!/usr/bin/env bash
self_dir="$(cd "$(dirname "$0")" && pwd)"
clean_path=""
IFS=: read -r -a path_dirs <<<"$PATH"
for d in "${path_dirs[@]}"; do
  [[ "$(cd "$d" 2>/dev/null && pwd)" == "$self_dir" ]] || clean_path="$clean_path:$d"
done
PATH="${clean_path#:}"
real_git="$(command -v git)"
state="$(find "$LR_RUNS" -path "*/$LR_REPO_BASE-*/*" -name state.json 2>/dev/null | head -n 1)"
if [[ -n "$state" && -s "${state%/state.json}/deliver.out" && ! -e "$LR_MARK.fired" ]]; then
  if [[ "$LR_FIRE_AT" == hash ]]; then
    [[ "$*" == "hash-object --stdin" ]] && n=hash || n=""
  else
    n=$(( $(cat "$LR_MARK.count" 2>/dev/null || echo 0) + 1 ))
    echo "$n" >"$LR_MARK.count"
  fi
  if [[ "$n" == "$LR_FIRE_AT" ]]; then
    touch "$LR_MARK.fired"
    rc=0
    bash "$FAKE_DRIVER" revise --feedback "CSV 내보내기가 빠졌다" --repo "$LR_REPO" >"$LR_MARK.out" 2>&1 || rc=$?
    echo "$rc" >"$LR_MARK.rc"
  fi
fi
exec "$real_git" "$@"
EOF
  chmod +x "$FAKE_LOG.bin/git"
  LR_REPO_BASE="$(basename "$DRIVER_REPO")"
  export LR_RUNS="$DRIVER_TMP/runs" LR_REPO_BASE LR_REPO="$DRIVER_REPO" LR_FIRE_AT="$2" LR_MARK="$TEST_TMP/lr-$1"
  rm -f "$LR_MARK".*
  driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  PATH="$FAKE_LOG.bin:$PATH" driver resume
  assert_file "$LR_MARK.fired"
  LR_RC="$(<"$LR_MARK.rc")"
  LR_OUT="$(<"$LR_MARK.out")"
  assert_not_file "$(run_dir)/revise-request.json"
}
late_revise_accepted() { # 접수: Brief로 돌아가 새 승인을 기다리고 publish는 돌지 않는다
  assert_contains "$LR_OUT" "returns to the brief" "revise tells that the run returns to the brief"
  assert_contains "$(brief_history)" "deliver --brief_revised--> brief" "an accepted revise returns the run to the brief"
  assert_eq "10:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "the new brief waits for its own approval"
  [[ "$(brief_history)" != *"--> publish"* ]] || fail "publish must not run for an accepted revise ($(brief_history))"
}
late_revise_race_case late_race_before_marker 2
assert_eq "0" "$LR_RC" "revise before the runner closes deliver is accepted (rc=0)"
late_revise_accepted
late_revise_race_case late_race_last_git hash
assert_eq "0" "$LR_RC" "revise at the last git call before the marker is accepted (rc=0)"
late_revise_accepted
late_revise_race_case late_race_after_marker 0 jq
assert_eq "2" "$LR_RC" "revise after the runner closed deliver is refused (rc=2)"
assert_contains "$LR_OUT" "not applied" "a refused revise says the request was not applied"
[[ "$LR_OUT" != *"returns to the brief"* ]] || fail "a refused revise must not be reported as accepted"
assert_not_file "$(run_dir)/revise-request.taken"
[[ "$(brief_history)" != *brief_revised* ]] || fail "a refused revise must not return the run to the brief ($(brief_history))"
assert_contains "$(brief_history)" "deliver --next--> review" "the runner goes on to review without the withdrawn request"
pass "a revise racing the end of deliver is either applied or refused, never accepted and dropped"

finish_tests
