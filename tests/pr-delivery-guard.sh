#!/usr/bin/env bash
# 회귀 테스트 — PR delivery guard(#701): 개인 단계 merge·deploy 저장소에서 러너 밖 gh pr create를 막고 /review로 잇게 한다
# 실행: bash tests/run.sh pr-delivery-guard
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PD="$TEST_TMP/pr-delivery"
PD_DATA="$TEST_TMP/pr-delivery-data"
mkdir -p "$PD" "$PD_DATA"
: >"$PD_DATA/config"
REVIEW_GRAPH_TEMPLATE="$ROOT/templates/review/references/review-graph.json"
with_runner() { # dir [graph-filter] → 하네스 러너와 review 그래프(기본: publish 노드 있음)를 둔다
  mkdir -p "$1/.ai-harness/workflows"
  : >"$1/.ai-harness/workflows/workflow-driver.sh"
  jq "${2:-.}" "$REVIEW_GRAPH_TEMPLATE" >"$1/.ai-harness/workflows/review-graph.json"
}
# 키 출처 세 가지: project_id(acme-app) · origin 끝 이름(widget) · git common dir 이름(pd-common, 링크된 worktree pd-wt에서 부른다).
make_repo "$PD/by-id" "https://github.com/acme/app-origin.git"
with_runner "$PD/by-id"
printf '{"project_id":"acme-app","git_policy":"pr-only"}\n' >"$PD/by-id/.ai-harness/harness.json"
make_repo "$PD/by-origin" "https://github.com/acme/widget.git"
with_runner "$PD/by-origin"
make_repo "$PD/pd-common"
with_runner "$PD/pd-common"
git -C "$PD/pd-common" add -A && git -C "$PD/pd-common" commit -qm runner
git -C "$PD/pd-common" worktree add -q -b feat/x "$PD/pd-wt"
make_repo "$PD/no-runner"
make_repo "$PD/old-graph"
with_runner "$PD/old-graph" 'del(.nodes.publish)'

PD_HOOK="$(jq -c '.hooks.PreToolUse[] | select(.matcher == "Bash" and (.hooks[0].command | contains("pr-delivery-guard")))' "$ROOT/hooks/hooks.json")"
[[ -n "$PD_HOOK" ]] || fail "hooks.json registers no PreToolUse(Bash) PR delivery guard"
PD_CMD="$(jq -r '.hooks[0].command' <<<"$PD_HOOK")"
# 이 영역은 러너 deliver 세션 안에서도 돈다. 그 세션의 무인 표시·개인 단계는 비우고, 케이스마다 PD_ENV로 준다.
run_pd_guard() { # command [cwd] → PD_RC, PD_OUT(stdout+stderr)
  PD_RC=0
  PD_OUT="$(jq -cn --arg c "$1" --arg d "${2-$PD/by-id}" '{tool_name:"Bash", cwd:$d, tool_input:{command:$c}}' \
    | env AI_HARNESS_HEADLESS= HM_INTERNAL_SESSION= HM_DELIVERY_LEVEL= HM_DELIVERY_LEVEL_REPOS= HM_PR_DELIVERY_GUARD= \
      ${PD_ENV[@]+"${PD_ENV[@]}"} CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_METRICS_DIR="$PD_DATA" /bin/sh -c "$PD_CMD" 2>&1)" || PD_RC=$?
}
PD_ENV=()

# G9: 플러그인 hook으로 stale reset 가드 다음에 등록되고 짧은 시간 안에 끝난다.
assert_eq "3" "$(jq -r '.hooks[0].timeout' <<<"$PD_HOOK")" "PR delivery guard stays inside a short budget"
assert_contains "$PD_CMD" "$LITERAL_PLUGIN_ROOT" "PR delivery guard runs from the quoted plugin root"
assert_contains "$PD_CMD" "scripts/pr-delivery-guard.sh" "Bash PreToolUse hook runs the PR delivery guard"
assert_eq "7" "$(jq '.hooks.PreToolUse | length' "$ROOT/hooks/hooks.json")" "PreToolUse has seven hooks with the PR delivery and QA close guards"
assert_eq "pr-delivery-guard" "$(jq -r '.hooks.PreToolUse | map(.hooks[0].command) | (index(map(select(contains("stale-reset-guard")))[0]) + 1) as $i | .[$i] | capture("scripts/(?<n>[a-z-]+)\\.sh").n' "$ROOT/hooks/hooks.json")" "the PR delivery guard follows the stale reset guard"
pass "PR delivery guard is registered as a plugin PreToolUse(Bash) hook"

# G1: 단계 merge에서 gh pr create는 exit 2로 막히고, 첫 줄 접두어·단계·/review·pr로 바꾸기·끄기 키를 안내한다.
PD_ENV=(HM_DELIVERY_LEVEL=merge)
run_pd_guard "gh pr create --base develop"
assert_eq "2" "$PD_RC" "level merge blocks gh pr create"
assert_eq "[PR delivery guard] " "${PD_OUT:0:20}" "the message starts with the guard prefix"
for want in "단계가 merge" "/review" "리뷰·PR·원격 CI·병합·병합 뒤 검증" "단계를 pr로" "HM_PR_DELIVERY_GUARD=0"; do
  assert_contains "$PD_OUT" "$want" "the message says: $want"
done
pass "level merge blocks a direct gh pr create and points at /review"

# G2: 단계 deploy, 명령 체인·변수 대입 접두·경로로 부른 gh도 막는다.
PD_ENV=(HM_DELIVERY_LEVEL=deploy)
for c in "git push && FOO=1 gh pr create -t x" "git push -u origin HEAD; /usr/local/bin/gh pr create --fill" "gh -R acme/app pr create" $'git commit -qm x\ngh pr --repo acme/app create'; do
  run_pd_guard "$c"
  assert_eq "2" "$PD_RC" "level deploy blocks: $c"
done
pass "chains, assignment prefixes, gh paths, and options before create are blocked"

# G3: 저장소별 값(project_id·origin 이름·common dir 이름)이 전체 값보다 앞서고, 같은 키는 마지막 값을 쓴다.
for pair in "acme-app:$PD/by-id" "widget:$PD/by-origin" "pd-common:$PD/pd-wt"; do
  key="${pair%%:*}" dir="${pair#*:}"
  PD_ENV=(HM_DELIVERY_LEVEL=pr "HM_DELIVERY_LEVEL_REPOS=other=pr,$key=merge")
  run_pd_guard "gh pr create" "$dir"
  assert_eq "2" "$PD_RC" "HM_DELIVERY_LEVEL_REPOS $key=merge blocks in $(basename "$dir")"
  PD_ENV=(HM_DELIVERY_LEVEL=pr "HM_DELIVERY_LEVEL_REPOS=not-$key=merge")
  run_pd_guard "gh pr create" "$dir"
  assert_eq "0:" "$PD_RC:$PD_OUT" "another key's level does not apply to $(basename "$dir")"
done
PD_ENV=(HM_DELIVERY_LEVEL=merge "HM_DELIVERY_LEVEL_REPOS=acme-app=pr")
run_pd_guard "gh pr create"
assert_eq "0:" "$PD_RC:$PD_OUT" "the repository level pr wins over the global merge"
PD_ENV=("HM_DELIVERY_LEVEL_REPOS=acme-app=pr acme-app=deploy")
run_pd_guard "gh pr create"
assert_eq "2" "$PD_RC" "the last value of the same key wins"
pass "the level follows the runner: repository value by project key first, then the global value"

# G4: 단계 pr·미설정·잘못된 값은 통과한다.
for level in pr "" bogus; do
  PD_ENV=("HM_DELIVERY_LEVEL=$level")
  run_pd_guard "gh pr create --base develop"
  assert_eq "0:" "$PD_RC:$PD_OUT" "level '${level}' lets gh pr create through"
done
pass "level pr, unset, or invalid lets gh pr create through"

# G5: 다른 gh·git 명령, 인자 안의 문자열은 통과한다.
PD_ENV=(HM_DELIVERY_LEVEL=merge)
for c in "gh pr view 12" "gh pr list" 'echo "gh pr create"' "git status" "gh issue create -t pr" "grep -r 'gh pr create' docs"; do
  run_pd_guard "$c"
  assert_eq "0:" "$PD_RC:$PD_OUT" "passes: $c"
done
pass "other commands pass at once"

# G6: 러너·무인 세션은 막지 않는다.
for flag in AI_HARNESS_HEADLESS=1 HM_INTERNAL_SESSION=1; do
  PD_ENV=(HM_DELIVERY_LEVEL=merge "$flag")
  run_pd_guard "gh pr create"
  assert_eq "0:" "$PD_RC:$PD_OUT" "$flag skips the guard"
done
pass "headless and internal sessions are not guarded"

# G7: HM_PR_DELIVERY_GUARD=0(환경변수·config 파일)이면 끈다.
PD_ENV=(HM_DELIVERY_LEVEL=merge HM_PR_DELIVERY_GUARD=0)
run_pd_guard "gh pr create"
assert_eq "0:" "$PD_RC:$PD_OUT" "HM_PR_DELIVERY_GUARD=0 turns the guard off"
PD_ENV=()
printf 'HM_DELIVERY_LEVEL=merge\nHM_PR_DELIVERY_GUARD=0\n' >"$PD_DATA/config"
run_pd_guard "gh pr create"
assert_eq "0:" "$PD_RC:$PD_OUT" "the switch is read from the user config"
printf 'HM_DELIVERY_LEVEL=merge\n' >"$PD_DATA/config"
run_pd_guard "gh pr create"
assert_eq "2" "$PD_RC" "the level is read from the user config too"
: >"$PD_DATA/config"
pass "HM_PR_DELIVERY_GUARD=0 turns the guard off from the environment or the config"

# G8: jq 없음·깨진 입력·git 저장소 아님·러너나 publish 노드 없는 저장소는 통과한다(fail-open).
PD_ENV=(HM_DELIVERY_LEVEL=merge)
NOJQ_BIN="$TEST_TMP/nojq-bin"
mkdir -p "$NOJQ_BIN"
for tool in bash sh cat git dirname; do ln -sf "$(command -v "$tool")" "$NOJQ_BIN/$tool"; done
PD_RC=0
PD_OUT="$(printf '{"tool_input":{"command":"gh pr create"},"cwd":"%s"}' "$PD/by-id" \
  | env PATH="$NOJQ_BIN" AI_HARNESS_HEADLESS= HM_INTERNAL_SESSION= HM_DELIVERY_LEVEL=merge CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_METRICS_DIR="$PD_DATA" \
    "$NOJQ_BIN/bash" "$ROOT/scripts/pr-delivery-guard.sh" 2>&1)" || PD_RC=$?
assert_eq "0:" "$PD_RC:$PD_OUT" "no jq passes"
PD_RC=0
PD_OUT="$(printf 'not json gh pr create' | env AI_HARNESS_HEADLESS= HM_INTERNAL_SESSION= HM_DELIVERY_LEVEL=merge CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_METRICS_DIR="$PD_DATA" \
  /bin/sh -c "$PD_CMD" 2>&1)" || PD_RC=$?
assert_eq "0:" "$PD_RC:$PD_OUT" "broken input passes"
for dir in "$TEST_TMP" "$PD/no-runner" "$PD/old-graph"; do
  run_pd_guard "gh pr create" "$dir"
  assert_eq "0:" "$PD_RC:$PD_OUT" "passes in $(basename "$dir")"
done
PD_RC=0
PD_OUT="$(jq -cn --arg d "$PD/by-id" '{tool_input:{command:"gh pr create", cwd:$d}}' \
  | (cd "$TEST_TMP" && env AI_HARNESS_HEADLESS= HM_INTERNAL_SESSION= HM_DELIVERY_LEVEL=merge CLAUDE_PLUGIN_ROOT="$ROOT" HARNESS_METRICS_DIR="$PD_DATA" /bin/sh -c "$PD_CMD") 2>&1)" || PD_RC=$?
assert_eq "2" "$PD_RC" "tool_input.cwd names the repository too"
pass "missing jq, broken input, no repository, and repositories without the runner path pass"

# --- #1017: 릴리스 동기화 PR 예외와 따옴표·heredoc 인자 안 문자열 ---
# release_policy가 있는 저장소(main/develop), 이름이 다른 저장소, 빈 객체(기본값 적용) 저장소. 정책 없는 저장소는 by-id.
make_repo "$PD/rel"
with_runner "$PD/rel"
printf '{"project_id":"rel-app","release_policy":{"base":"main","source":"develop"}}\n' >"$PD/rel/.ai-harness/harness.json"
make_repo "$PD/rel-names"
with_runner "$PD/rel-names"
printf '{"project_id":"rel-names","release_policy":{"base":"trunk","source":"dev"}}\n' >"$PD/rel-names/.ai-harness/harness.json"
make_repo "$PD/rel-empty"
with_runner "$PD/rel-empty"
printf '{"project_id":"rel-empty","release_policy":{}}\n' >"$PD/rel-empty/.ai-harness/harness.json"

pd_expect() { # 기대rc 명령 저장소 → 0이면 출력 없음까지 본다
  run_pd_guard "$2" "$3"
  if [[ "$1" == 0 ]]; then
    assert_eq "0:" "$PD_RC:$PD_OUT" "passes: ${2:0:80}"
  else
    assert_eq "$1" "$PD_RC" "blocks: ${2:0:80}"
  fi
}
# 큰 본문: 줄 하나가 20바이트(gh pr create --fill + 줄바꿈)
PD_LINE50="gh pr create --fill"$'\n'
PD_CHUNK=""
for _ in $(seq 1 50); do PD_CHUNK+="$PD_LINE50"; done
PD_BODY50=""
for _ in $(seq 1 50); do PD_BODY50+="$PD_CHUNK"; done
PD_BODY70=""
for _ in $(seq 1 70); do PD_BODY70+="$PD_CHUNK"; done

# A1: release_policy의 source ← base 쌍(--base develop --head main)은 merge·deploy에서도 통과한다.
# shellcheck disable=SC2016
PD_A1=(
  'gh pr create --base develop --head main --title x --body y'
  'gh pr create --base=develop --head=main'
  'gh pr create -B develop -H main'
  'gh pr create --head main --base develop'
  'gh pr create --base "develop" --head '\''main'\'' --fill'
  $'gh pr create \\\n  --base develop \\\n  --head main \\\n  --title x'
  'gh pr create --base develop --head main && gh pr merge 1 --merge'
  'gh -R acme/app pr create --base develop --head main'
  'gh pr create --base main --base develop --head main'
  'gh pr create --base develop --head develop --head main'
)
for level in merge deploy; do
  PD_ENV=("HM_DELIVERY_LEVEL=$level")
  for c in "${PD_A1[@]}"; do pd_expect 0 "$c" "$PD/rel"; done
  pd_expect 0 'gh pr create --base dev --head trunk' "$PD/rel-names"
  pd_expect 0 'gh pr create --base develop --head main' "$PD/rel-empty"
done
pass "the release sync pair from release_policy passes at merge and deploy"

# A2·A3·A4: 뒤집힌 쌍, 작업 브랜치, 값 안의 쌍·변수·owner:branch, 정책 없음·이름이 다른 manifest는 계속 막는다.
# shellcheck disable=SC2016
PD_BLOCKED=(
  'gh pr create --base main --head develop'
  'gh pr create --base develop --head fix/x'
  'gh pr create --base develop'
  'gh pr create --head main'
  'gh pr create --base develop --head main && gh pr create --fill'
  'gh pr create --fill; gh pr create --base develop --head main'
  'gh pr create --base develop --head main --head fix/x'
  'gh pr create --base develop --base main --head main'
  'gh pr create --title "x --base develop --head main" --fill'
  'gh pr create --body '\''--base develop --head main'\'' --fill'
  'gh pr create --base develop --head "$B"'
  'gh pr create --base develop --head owner:main'
)
for level in merge deploy; do
  PD_ENV=("HM_DELIVERY_LEVEL=$level")
  for c in "${PD_BLOCKED[@]}"; do pd_expect 2 "$c" "$PD/rel"; done
  pd_expect 2 'gh pr create --base develop --head main' "$PD/by-id"
  pd_expect 2 'gh pr create --base develop --head main' "$PD/by-origin"
  pd_expect 2 'gh pr create --base develop --head main' "$PD/rel-names"
  pd_expect 2 'gh pr create --base dev --head main' "$PD/rel-names"
done
pass "reversed pairs, work branches, option values, and repositories without release_policy stay blocked"

# A5: heredoc 본문·여러 줄 따옴표 인자·따옴표 안 ;·$(cat <<EOF) 안 문자열은 실제 호출이 아니라 통과한다.
PD_ENV=(HM_DELIVERY_LEVEL=merge)
# shellcheck disable=SC2016
PD_A5=(
  $'cat >b.md <<EOF\ngh pr create --fill\nEOF\ngh issue create --title x --body-file b.md'
  $'cat >b.md <<\'EOF\'\ngh pr create --fill\nEOF\ngh issue create --title x --body-file b.md'
  $'cat >b.md <<-EOF\n\tgh pr create --fill\n\tEOF\ngh issue create --title x --body-file b.md'
  $'gh issue create --title x --body "intro\ngh pr create --fill\nend"'
  'gh issue create --title x --body '\''push; gh pr create --fill'\'
  'gh issue create --title x --body "push; gh pr create --fill"'
  $'gh issue create --title x --body "$(cat <<\'EOF\'\nsay "hi" it\'s (ok)\ngh pr create --fill\nEOF\n)"'
  "cat >b.md <<EOF"$'\n'"${PD_BODY50}EOF"$'\n'"gh issue create --title x --body-file b.md"
  "gh issue create --title x --body \"${PD_BODY50}\""
)
for c in "${PD_A5[@]}"; do pd_expect 0 "$c" "$PD/by-id"; done
pd_expect 0 $'cat >b.md <<EOF\ngh pr create --base develop --head main\nEOF\ngh issue create --body-file b.md' "$PD/rel"
# 같은 크기 뒤의 실제 호출은 막고, 64KB(65536바이트)를 넘는 명령은 통과한다(fail-open).
pd_expect 2 "cat >b.md <<EOF"$'\n'"${PD_BODY50}EOF"$'\n'"gh pr create --fill" "$PD/by-id"
pd_expect 2 "gh issue create --title x --body \"${PD_BODY50}\""$'\n'"gh pr create --fill" "$PD/by-id"
pd_expect 0 "cat >b.md <<EOF"$'\n'"${PD_BODY70}EOF"$'\n'"gh pr create --fill" "$PD/by-id"
pass "text inside heredoc bodies and quoted arguments is not judged, and oversized commands pass"

# A6: heredoc·주석·여러 줄 따옴표 인자·here-string·2>&1 뒤나 $(…) 안의 실제 호출은 계속 막는다.
PD_ENV=(HM_DELIVERY_LEVEL=merge)
# shellcheck disable=SC2016
PD_A6=(
  $'# don\'t do it\ngh pr create --fill'
  $'cat >b.md <<EOF\nbody\nEOF\ngh pr create --fill'
  $'cat >b.md <<-EOF\n\tbody\n\tEOF\ngh pr create --fill'
  $'gh issue create --body "a\nb" && gh pr create --fill'
  $'gh issue create --body "a\nb"\ngh pr create --fill'
  $'grep x <<< "text"\ngh pr create --fill'
  'git push 2>&1 && gh pr create --fill'
  $'git push 2>&1\ngh pr create --fill'
  'git push &>/dev/null && gh pr create --fill'
  'gh pr create --fill 2>&1 | tail -1'
  'echo $(git push && gh pr create --fill)'
  'url=$(gh pr create --fill)'
  'echo "$(gh pr create --fill)"'
  $'echo "$(cat <<\'EOF\'\nbody\nEOF\ngh pr create --fill)"'
)
for c in "${PD_A6[@]}"; do pd_expect 2 "$c" "$PD/by-id"; done
pass "real gh pr create calls after heredocs, comments, quotes, and inside substitutions stay blocked"

finish_tests
