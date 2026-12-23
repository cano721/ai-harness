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

# 세션 시작은 autofix notify를 부른다. 상태가 없으면 출력도 폴더 생성도 없다 — 승인·결정 대기 알림은 이슈 감시 notify가 맡는다.
assert_contains "$(<"$ROOT/scripts/session-start.sh")" 'autofix-auto.sh" notify' "#1037 AC5: SessionStart keeps the autofix notify call"
AN_EMPTY="$TEST_TMP/autofix-notify-empty"; mkdir -p "$AN_EMPTY"
assert_eq "" "$(HARNESS_METRICS_DIR="$AN_EMPTY" "$ROOT/scripts/autofix-auto.sh" notify)" "#1037: notify prints nothing without data"
assert_eq "" "$(ls -A "$AN_EMPTY")" "notify creates nothing without data"
pass "#1037 AC5: SessionStart calls autofix notify, which is quiet without data"

# ── #1309 리뷰어 지정 ──
RV_REPO="$TEST_TMP/reviewer-repo" RV_BIN="$TEST_TMP/reviewer-bin" RV_OUT="$TEST_TMP/reviewer-result.json"
RV_UUID='{11111111-2222-3333-4444-555555555555}'
make_repo "$RV_REPO" "https://github.com/acme/svc.git"
mkdir -p "$RV_BIN"
export RV_DIR="$TEST_TMP/reviewer-stub"
mkdir -p "$RV_DIR"
# 가짜 gh: pr create 호출마다 인자를 남기고, --reviewer가 있으면 gh-mode(reject|created|accept)대로 답한다. pr list는 gh-list.json을 답한다.
cat >"$RV_BIN/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "pr create")
    echo x >>"$RV_DIR/creates"
    printf '%s\n' "$@" >"$RV_DIR/args-$(wc -l <"$RV_DIR/creates" | tr -d ' ')"
    case " $* " in *" --reviewer "*)
      case "$(cat "$RV_DIR/gh-mode")" in
        reject) echo "could not request reviewer: 'alice' not found token=abcd1234secretvalue" >&2; exit 1 ;;
        created) echo https://github.com/acme/svc/pull/21; echo "failed to request reviewers" >&2; exit 1 ;;
        silent) echo "failed to request reviewers" >&2; exit 1 ;;
      esac ;;
    esac
    echo https://github.com/acme/svc/pull/20 ;;
  "pr list") cat "$RV_DIR/gh-list.json" 2>/dev/null || echo '[]' ;;
  "pr view") cat "$RV_DIR/gh-view.json" ;;
  "api "*) printf '%s\n' "$*" >>"$RV_DIR/api-calls"; cat "$RV_DIR/gh-reviews.json" ;;
  *) exit 9 ;;
esac
EOF
# 가짜 curl: 본문을 남기고 bb-codes의 줄을 호출 순서대로 HTTP 코드로 답한다.
cat >"$RV_BIN/curl" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo x >>"$RV_DIR/curls"; n="$(wc -l <"$RV_DIR/curls" | tr -d ' ')"
prev=""; for a in "$@"; do [[ "$prev" != --data ]] || printf '%s\n' "$a" >"$RV_DIR/body-$n"; prev="$a"; done
code="$(sed -n "${n}p" "$RV_DIR/bb-codes")"
case "$code" in
  2*) printf '%s\n%s' '{"links":{"html":{"href":"https://bitbucket.org/acme/svc/pull-requests/8"}}}' "$code" ;;
  *) printf '%s\n%s' '{"error":{"message":"reviewers: is not a workspace member"}}' "$code" ;;
esac
EOF
chmod +x "$RV_BIN/gh" "$RV_BIN/curl"
rv_reset() { rm -f "$RV_DIR"/* "$RV_OUT"; }
rv_pr() { # $1=리뷰어(빈 값이면 env 없음) → open-pr.sh --ready
  local -a e=(env -u HM_PR_REVIEWERS -u HM_PR_REVIEWERS_RESULT)
  [[ -z "$1" ]] || e+=("HM_PR_REVIEWERS=$1" "HM_PR_REVIEWERS_RESULT=${RV_RESULT:-$RV_OUT}")
  (cd "$RV_REPO" && PATH="$RV_BIN:$PATH" ATLASSIAN_USER=u BITBUCKET_API_TOKEN=t "${e[@]}" \
    "$ROOT/scripts/open-pr.sh" --ready --title t --body-file "$TEST_TMP/ready-body.md" --base develop --head fix/x)
}
# R1: GitHub 요청에 리뷰어가 들어간다. 형식이 틀린 항목(-로 시작)은 빼고 이유에 남긴다.
rv_reset; echo accept >"$RV_DIR/gh-mode"
assert_eq '["alice","acme/core"]' "$(HM_OPEN_PR_DRY_RUN=1 rv_pr alice,acme/core | jq -c .reviewers)" "R1: the GitHub dry-run shows reviewers"
assert_eq "https://github.com/acme/svc/pull/20" "$(rv_pr alice,acme/core)" "R1: the PR opens with reviewers"
assert_contains "$(<"$RV_DIR/args-1")" $'--reviewer\nalice,acme/core' "R1: gh gets --reviewer with both values"
assert_eq '{"status":"requested","requested":["alice","acme/core"],"reason":null}' "$(jq -c . "$RV_OUT")" "R1: the result says requested"
rv_reset; echo accept >"$RV_DIR/gh-mode"
rv_pr 'alice,-R,x y' >/dev/null
assert_eq 'requested|["alice"]' "$(jq -r '"\(.status)|\(.requested | tojson)"' "$RV_OUT")" "R1: malformed reviewers never reach gh"
assert_contains "$(jq -r .reason "$RV_OUT")" "-R" "R1: the reason names the dropped entry"
RV_RESULT="$TEST_TMP/no-such-dir/x.json" rv_pr alice >"$TEST_TMP/rv-url" || fail "an unwritable result file does not fail the PR"
assert_eq "https://github.com/acme/svc/pull/20" "$(<"$TEST_TMP/rv-url")" "only the URL is printed"
pass "#1309 R1: GitHub pull requests are opened with the configured reviewers"

# R4·R5: gh가 리뷰어 때문에 실패하면 이미 만든 PR을 먼저 찾고, 없을 때만 리뷰어 없이 한 번 더 만든다.
rv_reset; echo reject >"$RV_DIR/gh-mode"
assert_eq "https://github.com/acme/svc/pull/20" "$(rv_pr alice 2>/dev/null)" "R4: the PR opens without reviewers and prints one URL line"
assert_eq 2 "$(wc -l <"$RV_DIR/creates" | tr -d ' ')" "R4: one retry"
if grep -qx -- --reviewer "$RV_DIR/args-2"; then fail "R4: the retry carries no reviewer"; fi
assert_eq "failed|[]" "$(jq -r '"\(.status)|\(.requested | tojson)"' "$RV_OUT")" "R4: the result says failed"
assert_contains "$(jq -r .reason "$RV_OUT")" "not found" "R4: the reason is kept"
case "$(<"$RV_OUT")" in *abcd1234secretvalue*) fail "R4: secrets in the reason are redacted" ;; esac
for rv_m in created silent; do
  rv_reset; echo "$rv_m" >"$RV_DIR/gh-mode"
  # 다른 저장소(fork)의 같은 이름 브랜치나 다른 기준 브랜치의 PR은 방금 만든 PR이 아니다.
  printf '%s\n' '[{"url":"https://github.com/acme/svc/pull/3","isCrossRepository":true,"baseRefName":"develop"},{"url":"https://github.com/acme/svc/pull/4","isCrossRepository":false,"baseRefName":"main"},{"url":"https://github.com/acme/svc/pull/21","isCrossRepository":false,"baseRefName":"develop"}]' >"$RV_DIR/gh-list.json"
  assert_eq "https://github.com/acme/svc/pull/21" "$(rv_pr alice 2>/dev/null)" "R5 ($rv_m): the PR gh already opened is used"
  assert_eq "1|failed" "$(wc -l <"$RV_DIR/creates" | tr -d ' ')|$(jq -r .status "$RV_OUT")" "R5 ($rv_m): no second PR"
done
pass "#1309 R4·R5: a rejected GitHub reviewer never blocks or duplicates the PR"

# R3: env가 없으면 요청이 예전과 같다.
rv_reset; echo accept >"$RV_DIR/gh-mode"
assert_eq '{"provider":"github","slug":"acme/svc","base":"develop","head":"fix/x","title":"t","draft":false}' "$(HM_OPEN_PR_DRY_RUN=1 rv_pr '')" "R3: the GitHub request is unchanged"
rv_pr '' >/dev/null
if grep -qx -- --reviewer "$RV_DIR/args-1"; then fail "R3: no --reviewer without the env"; fi
git -C "$RV_REPO" remote set-url origin https://bitbucket.org/acme/svc.git
assert_eq '["description","destination","draft","provider","slug","source","title"]' "$(HM_OPEN_PR_DRY_RUN=1 rv_pr '' | jq -c keys)" "R3: the Bitbucket request is unchanged"
pass "#1309 R3: without reviewers the requests are unchanged"

# R2·R6: Bitbucket은 {로 시작하면 uuid, 아니면 account_id다. 4xx(401·429 제외)만 리뷰어 없이 다시 만든다.
RV_WANT="$(jq -cn --arg u "$RV_UUID" '[{uuid:$u},{account_id:"712020:example"}]')"
assert_eq "$RV_WANT" "$(HM_OPEN_PR_DRY_RUN=1 rv_pr "$RV_UUID,712020:example" | jq -c .reviewers)" "R2: the Bitbucket dry-run shows reviewers"
rv_reset; echo 201 >"$RV_DIR/bb-codes"
assert_eq "https://bitbucket.org/acme/svc/pull-requests/8" "$(rv_pr "$RV_UUID,712020:example")" "R2: the Bitbucket PR opens"
assert_eq "$RV_WANT|requested" "$(jq -c .reviewers "$RV_DIR/body-1")|$(jq -r .status "$RV_OUT")" "R2: the request body carries the reviewers"
rv_reset; printf '400\n201\n' >"$RV_DIR/bb-codes"
assert_eq "https://bitbucket.org/acme/svc/pull-requests/8" "$(rv_pr "$RV_UUID" 2>/dev/null)" "R6: a 400 retries without reviewers"
assert_eq "false|failed" "$(jq 'has("reviewers")' "$RV_DIR/body-2")|$(jq -r .status "$RV_OUT")" "R6: the retry has no reviewers"
assert_contains "$(jq -r .reason "$RV_OUT")" "HTTP 400" "R6: the reason has the HTTP status"
for rv_c in 500 401 429; do
  rv_reset; printf '%s\n201\n' "$rv_c" >"$RV_DIR/bb-codes"
  rv_rc=0; rv_pr "$RV_UUID" >/dev/null 2>&1 || rv_rc=$?
  assert_eq "5|1" "$rv_rc|$(wc -l <"$RV_DIR/curls" | tr -d ' ')" "R6: HTTP $rv_c is not retried"
done
pass "#1309 R2·R6: Bitbucket pull requests carry reviewers and fall back only on a rejected request"

# R9: --status의 reviews는 작성자·봇·내지 않은 리뷰를 빼고 센다. activity의 뜻은 그대로다.
# gh pr view의 login에는 [bot] 접미사가 없어 이름으로는 봇을 알 수 없다. REST 응답의 user.type으로 가린다(--paginate는 페이지마다 배열을 낸다).
rv_reset
rv_status() { PATH="$RV_BIN:$PATH" "$ROOT/scripts/open-pr.sh" --status https://github.com/acme/svc/pull/3; }
jq -n '{state:"OPEN", author:{login:"bob"}, comments:[{author:{login:"bob"}}],
  reviews:[{author:{login:"bob"},state:"COMMENTED"},{author:{login:"acme-review-app"},state:"COMMENTED"},{author:{login:"alice"},state:"APPROVED"},{author:{login:"carol"},state:"PENDING"}]}' >"$RV_DIR/gh-view.json"
RV_BOT='{"user":{"login":"acme-review-app","type":"Bot"},"state":"COMMENTED"}'
printf '[{"user":{"login":"bob","type":"User"},"state":"COMMENTED"},%s]\n[{"user":{"login":"alice","type":"User"},"state":"APPROVED"},{"user":{"login":"carol","type":"User"},"state":"PENDING"},{"user":null,"state":"COMMENTED"}]\n' "$RV_BOT" >"$RV_DIR/gh-reviews.json"
assert_eq "1|5" "$(rv_status | jq -r '"\(.reviews)|\(.activity)"')" "R9: GitHub reviews count other people only"
assert_contains "$(<"$RV_DIR/api-calls")" "repos/acme/svc/pulls/3/reviews" "R9: author types come from the REST reviews of that PR"
printf '[%s]\n' "$RV_BOT" >"$RV_DIR/gh-reviews.json"
assert_eq "0" "$(rv_status | jq -r .reviews)" "R9: a bot without the [bot] suffix is not a person's review"
# 작성자 종류를 읽지 못하면 null(모름)이고 나머지 상태는 그대로 낸다. 리뷰가 없으면 더 묻지 않고 0이다.
for rv_b in '' '{"message":"Bad gateway"}'; do
  printf '%s' "$rv_b" >"$RV_DIR/gh-reviews.json"
  assert_eq "open|null" "$(rv_status | jq -r '"\(.state)|\(.reviews)"')" "R9: unreadable review authors ('$rv_b') leave reviews unknown"
done
rm -f "$RV_DIR/gh-reviews.json"
assert_eq "open|null" "$(rv_status 2>/dev/null | jq -r '"\(.state)|\(.reviews)"')" "R9: a failed review lookup does not fail the status"
rm -f "$RV_DIR/api-calls"
jq -n '{state:"OPEN", author:{login:"bob"}, comments:[], reviews:[]}' >"$RV_DIR/gh-view.json"
assert_eq "0|no" "$(rv_status | jq -r .reviews)|$([[ -e "$RV_DIR/api-calls" ]] && echo yes || echo no)" "R9: no reviews needs no second request"
cat >"$RV_BIN/curl" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf '%s\n200' '{"state":"OPEN","comment_count":2,"author":{"uuid":"{a}"},"participants":[
 {"user":{"uuid":"{a}"},"approved":true,"state":"approved","participated_on":"2026-12-01T00:00:00Z"},
 {"user":{"uuid":"{b}"},"approved":false,"state":null,"participated_on":null},
 {"user":{"uuid":"{c}"},"approved":false,"state":null,"participated_on":"2026-12-01T00:00:00Z"},
 {"user":{"uuid":"{d}"},"approved":false,"state":"changes_requested","participated_on":null}]}'
EOF
assert_eq "2|4" "$(PATH="$RV_BIN:$PATH" ATLASSIAN_USER=u BITBUCKET_API_TOKEN=t "$ROOT/scripts/open-pr.sh" --status https://bitbucket.org/acme/svc/pull-requests/3 | jq -r '"\(.reviews)|\(.activity)"')" "R9: Bitbucket reviews count other participants who acted"
pass "#1309 R9: PR status counts reviews by other people"

# R14: 세션 시작 알림. 지연 PR을 모아 한 번 알리고, 새 지연이나 24시간 뒤에만 다시 알린다.
AN_DATA="$TEST_TMP/notify-data" AN_NOW="$(date +%s)"
an_state() { # $1=project $2=PR 번호들(공백 구분) — 모두 4일 전에 열렸고 리뷰가 없다
  mkdir -p "$AN_DATA/autofix/$1"
  jq -n --arg p "$1" --arg ns "$2" --argjson t "$((AN_NOW - 4 * 86400 - 60))" '{project:$p, signatures:([$ns | splits(" ") | "https://github.com/acme/\($p)/pull/\(.)" as $u
    | {("sentry:" + .): {status:"pr_open", pr:$u, pr_opened_at:($t | todate), review:{pr:$u, reviewed:false}, reviewers:{pr:$u, status:"none", requested:[], reason:"not_configured"}}}] | add)}' \
    >"$AN_DATA/autofix/$1/state.json"
}
an() { HARNESS_METRICS_DIR="$AN_DATA" HM_AUTOFIX_AUTO="${AN_AUTO:-1}" HM_AUTOFIX_REPOS="svc" "$ROOT/scripts/autofix-auto.sh" notify; }
an_state svc "1 2"; an_state other "9"
assert_eq "" "$(AN_AUTO=0 an)" "R14: nothing while autofix is off"
AN_MSG="$(an | jq -r .systemMessage)"
assert_contains "$AN_MSG" "2건" "R14: the message counts overdue PRs"
assert_contains "$AN_MSG" "https://github.com/acme/svc/pull/1" "R14: the message has the URL"
assert_contains "$AN_MSG" "4일" "R14: the message has the waiting days"
assert_contains "$AN_MSG" "리뷰어 미지정" "R14: the message says no reviewer was set"
case "$AN_MSG" in *acme/other*) fail "R14: repositories outside the target list are left out" ;; esac
assert_eq "" "$(an)" "R14: a second call is quiet"
an_state svc "1 2 3 4 5 6 7"
AN_MSG="$(an | jq -r .systemMessage)"
assert_eq "5" "$(grep -c 'https://' <<<"$AN_MSG")" "R14: at most five PRs are listed"
assert_contains "$AN_MSG" "외 2건" "R14: the rest is a count"
AN_MARK="$AN_DATA/autofix/review-notified.json"
jq '.at -= 86401' "$AN_MARK" >"$AN_MARK.t" && mv "$AN_MARK.t" "$AN_MARK"
[[ -n "$(an)" ]] || fail "R14: the reminder comes back after 24 hours"
assert_eq "" "$(HM_AUTOFIX_REVIEW_STALE_DAYS=0 an)" "R14: 0 days turns the reminder off"
pass "#1309 R14: session start gathers overdue fix PRs without repeating itself"

finish_tests
