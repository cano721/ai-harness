#!/usr/bin/env bash
# 회귀 테스트 — autofix의 러너 쪽 경계(#710·#1197): 무인 실행은 이슈 감시 큐가 러너(bug-fix 그래프)로 하고, autofix-auto.sh는 실행을 띄우지 않는다.
# 여기서는 러너가 쓰는 PR 도구(open-pr.sh --ready), 러너 post_merge monitor의 track, 큐 run 기록, 문서·정리 상태를 본다.
# 큐 쪽 시나리오는 issue-auto-monitor 영역이, 실제 러너의 권한 경계는 workflow-autofix-guard 영역이 본다.
# 실행: bash tests/run.sh autofix-runner
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-autofix.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-autofix.sh"

AF_LIST_RUNNER="$(af_fetch list --root "$AF_REPO")"

# open-pr.sh --ready: draft가 아닌 PR을 연다(러너 merge 노드가 병합할 수 있는 PR). 기본은 지금처럼 draft다.
AR_PR_REPO="$TEST_TMP/ready-pr-repo"
make_repo "$AR_PR_REPO" "https://github.com/acme/svc.git"
git -C "$AR_PR_REPO" checkout -q -b fix/ready
printf 'body\n' >"$TEST_TMP/ready-body.md"
assert_eq "github|false" "$(cd "$AR_PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --ready --title t --body-file "$TEST_TMP/ready-body.md" --base develop | jq -r '"\(.provider)|\(.draft)"')" "GitHub ready PR request"
assert_eq "github|true" "$(cd "$AR_PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --title t --body-file "$TEST_TMP/ready-body.md" --base develop | jq -r '"\(.provider)|\(.draft)"')" "PRs stay draft without --ready"
AR_GH_BIN="$TEST_TMP/ready-gh-bin"
mkdir -p "$AR_GH_BIN"
cat >"$AR_GH_BIN/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$TEST_TMP/gh-create-args"
echo https://github.com/acme/svc/pull/9
EOF
chmod +x "$AR_GH_BIN/gh"
assert_eq "https://github.com/acme/svc/pull/9" "$(cd "$AR_PR_REPO" && PATH="$AR_GH_BIN:$PATH" "$ROOT/scripts/open-pr.sh" --ready --title t --body-file "$TEST_TMP/ready-body.md" --base develop)" "the ready PR URL is printed"
if grep -qx -- '--draft' "$TEST_TMP/gh-create-args"; then fail "a ready GitHub PR is not created as a draft"; fi
assert_contains "$(<"$TEST_TMP/gh-create-args")" $'--base\ndevelop' "the ready PR targets the base"
git -C "$AR_PR_REPO" remote set-url origin git@bitbucket.org:acme/svc.git
assert_eq "bitbucket|false" "$(cd "$AR_PR_REPO" && HM_OPEN_PR_DRY_RUN=1 "$ROOT/scripts/open-pr.sh" --ready --title t --body-file "$TEST_TMP/ready-body.md" --base develop | jq -r '"\(.provider)|\(.draft)"')" "Bitbucket ready PR request"
pass "open-pr.sh --ready opens a pull request that is not a draft"

# A5: 단계 deploy에서 러너가 track했으면(HM_WORKFLOW_RUN_ID가 큐 run 기록의 run_id와 같으면) 같은 시도를 다시 세지 않는다. 수동 track은 지금처럼 센다.
af_auto queue candidates --project af-svc --root "$AF_REPO" >/dev/null
af_auto queue mark --project af-svc --signature sentry:101 --state queued
af_auto queue mark --project af-svc --signature sentry:101 --state working
af_auto queue run --project af-svc --signature sentry:101 --run-id r-fix-1 --runner-dir "$TEST_TMP/runs/r-fix-1" --clone "$TEST_TMP/clone-1"
assert_eq "r-fix-1|$TEST_TMP/runs/r-fix-1/state.json|$TEST_TMP/clone-1" "$(jq -r '.signatures["sentry:101"].runner | "\(.run_id)|\(.state)|\(.repo)"' "$AF_DATA/autofix/p-af-svc/state.json")" "the queue records the runner run on the signature"
AR_CAND="$(printf '%s\n' "$AF_LIST_RUNNER" | head -n 1)"
HM_WORKFLOW_RUN_ID=r-fix-1 af_auto track --project af-svc --candidate "$AR_CAND" --pr https://github.com/acme/svc/pull/77
assert_eq "pr_open|1|null|r-fix-1" "$(af_sig '"\(.status)|\(.attempts)|\(.manual)|\(.runner_run_id)"')" "a runner-tracked fix counts one attempt and is not manual"
AR_TRACKED="$(jq -c 'select(.event == "tracked")' "$AF_DATA/autofix/runs.jsonl" | tail -n 1)"
assert_eq "runner|r-fix-1" "$(jq -r '"\(.by)|\(.runner_run)"' <<<"$AR_TRACKED")" "the tracked record names the runner run"
af_auto track --project af-svc --candidate "$AR_CAND" --pr https://github.com/acme/svc/pull/78
assert_eq "2|true" "$(af_sig '"\(.attempts)|\(.manual)"')" "a manual track still counts and marks manual"
pass "A5: a runner-tracked signature is not counted twice"

# #729 AC5: 러너 경로는 결과 표식이 없다. 큐 상태 기록(pr-open 등)이 러너 state 옆 승인된 brief.json의 followups를 시그니처 상태에 옮긴다.
# 최대 10개, 필드 300자, 비밀값은 가린다. 배열이 아니면 무시한다.
mkdir -p "$TEST_TMP/runs/r-fix-1"
AR_LONG="$(printf '%0400d' 0 | tr 0 x)"
jq -n --arg l "$AR_LONG" '{followups: ([{title:"채널 생성 경로 고치기", location:"notify/companies.py:12", reason:"외부 등록 경로 token=abcd1234secretvalue"},
  {title:$l, location:"l", reason:"r"}] + [range(0; 12) | {title:"t\(.)", location:"l", reason:"r"}])}' >"$TEST_TMP/runs/r-fix-1/brief.json"
af_auto queue mark --project af-svc --signature sentry:101 --state pr-open
assert_eq "10|채널 생성 경로 고치기|notify/companies.py:12|300" "$(af_sig '"\(.followups | length)|\(.followups[0].title)|\(.followups[0].location)|\(.followups[1].title | length)"')" "the approved brief's followups are stored, capped and cut"
case "$(af_sig '.followups[0].reason')" in *abcd1234secretvalue*) fail "a secret in a followup is redacted" ;; esac
printf '{"followups":{"title":"not a list"}}\n' >"$TEST_TMP/runs/r-fix-1/brief.json"
af_state '.signatures["sentry:101"] |= del(.followups)'
af_auto queue mark --project af-svc --signature sentry:101 --state pr-open
assert_eq "false" "$(jq '.signatures["sentry:101"] | has("followups")' "$AF_DATA/autofix/p-af-svc/state.json")" "followups that are not a list are ignored"
pass "#729 AC5: the runner path stores the approved brief's followups"

# A10: 문서는 러너 경로의 병합 규칙을 적는다. 기능 PR은 CHANGELOG 조각만 더한다.
if grep -q '병합은 언제나 사람' "$ROOT/skills/autofix/SKILL.md"; then fail "SKILL.md no longer says merging is always a person"; fi
assert_contains "$(<"$ROOT/skills/autofix/SKILL.md")" "HM_DELIVERY_LEVEL" "SKILL.md explains the personal delivery level"
assert_contains "$(<"$ROOT/skills/autofix/SKILL.md")" "awaiting_approval" "SKILL.md explains the approval wait"
assert_contains "$(cat "$ROOT"/changelog.d/710-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#710)" "changelog entry for #710"
pass "A10: autofix docs describe the runner path"

# #729 AC9: autofix 수정 절차와 fix-bug Brief 규칙이 영향·데이터 출처·후속 항목·자체 점검을 적는다.
AF729_SKILL="$(<"$ROOT/skills/autofix/SKILL.md")"
# headless 결과 표식·PR 본문 절(followups= 경로, ## 데이터 출처 등)은 headless 경로와 함께 없어졌다(#1197) — 러너 Brief 규칙이 같은 일을 한다.
for w in "data_origin" "impact" "followups" "**자체 점검**" "저장소 밖: <근거>"; do
  assert_contains "$AF729_SKILL" "$w" "skills/autofix/SKILL.md names $w"
done
AF729_FIX="$(<"$ROOT/templates/fix-bug/SKILL.md")"
for w in "impact" "data_origin" "followups" "fix_origin" "저장소 밖: <evidence>" "Review treats a defensive fix alone"; do
  assert_contains "$AF729_FIX" "$w" "templates/fix-bug/SKILL.md names $w"
done
assert_contains "$(cat "$ROOT"/changelog.d/729-*.md "$ROOT/CHANGELOG.md" "$ROOT/changelog/archive.md" 2>/dev/null)" "(#729)" "changelog entry for #729"
pass "#729 AC9: the autofix procedure and the fix-bug brief describe impact, data origin, and followups"

# AC-cleanup(#1197): autofix-auto.sh는 실행을 띄우지 않는다 — headless·러너 실행, 전용 run lock, 하루 상한, 결과 표식 처리가 없다.
for AR_FN in run_runner agent_command sweep_once started_today lock_busy command_run sync_runners supersede_prev_runner remove_runner_clone followups prune_logs; do
  if grep -q "^$AR_FN()" "$ROOT/scripts/autofix-auto.sh"; then fail "autofix-auto.sh still defines $AR_FN"; fi
done
for AR_W in 'RUN_LOCK=' 'HM_AUTOFIX_DAILY_MAX' 'HM_AUTOFIX_BUDGET_USD' 'AI_HARNESS_AUTOFIX_RESULT' '--permission-mode'; do
  if grep -qF -- "$AR_W" "$ROOT/scripts/autofix-auto.sh"; then fail "autofix-auto.sh no longer carries $AR_W"; fi
done
AR_RC=0; af_auto run af-svc "$AF_REPO" /dev/null >/dev/null 2>&1 || AR_RC=$?
assert_eq "2" "$AR_RC" "the run command is gone"
# shellcheck disable=SC2016  # 스크립트 원문의 literal 변수 참조를 검사
assert_contains "$(<"$ROOT/scripts/issue-auto.sh")" 'source "$DIR/autofix-guard.sh"' "the issue-auto queue takes the guard from autofix-guard.sh"
pass "AC-cleanup: autofix-auto.sh launches no runs of its own"

# 세션 시작의 예전 autofix notify 호출은 깨지지 않게 남기되 아무것도 내지 않는다 — 대기 알림은 이슈 감시 notify가 맡는다.
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'autofix-auto.sh" notify' "#1037 AC5: SessionStart keeps the autofix notify call"
AN_EMPTY="$TEST_TMP/autofix-notify-empty"; mkdir -p "$AN_EMPTY"
assert_eq "" "$(HARNESS_METRICS_DIR="$AN_EMPTY" "$ROOT/scripts/autofix-auto.sh" notify)" "#1037: notify prints nothing"
assert_not_file "$AN_EMPTY/autofix"
pass "#1037 AC5: SessionStart calls autofix notify, which is now quiet"

finish_tests
