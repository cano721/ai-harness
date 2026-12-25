#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — product_repo 근거 정책 절(policy_refs)과 review 정책 대조(#1004)
# product_repo가 있는 코드 저장소의 feature·bug-fix 런: Brief의 근거 정책 절, 빈 절의 승인 전 거부, 기본 브랜치 fallback 기록,
# review의 정책 값 대조(blocking → repair), 정책 변경 제안의 PR 본문 절. product_repo가 없는 런은 그대로다.
# 실행: bash tests/run.sh workflow-policy-refs
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

pr_run_file() { printf '%s/%s' "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")" "$1"; }
# 기획 저장소: 정책 파일 한 커밋. origin_head가 비어 있지 않으면 origin/main을 기본 브랜치(origin/HEAD)로 둔다(fetch 없이 ref만).
make_product() { # dir [origin_head]
  make_repo "$1"
  mkdir -p "$1/policies"
  printf '# 한도\n\n## 일일 한도\n\n상한 10\n' >"$1/policies/limits.md"
  git -C "$1" add policies && git -C "$1" commit -qm policy
  if [[ -n "${2-yes}" ]]; then
    git -C "$1" update-ref refs/remotes/origin/main HEAD
    git -C "$1" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  fi
}
# 지금 DRIVER_REPO의 manifest에 product_repo를 더하고 커밋한다(manifest가 없으면 만든다).
link_product() { # path
  local m="$DRIVER_REPO/.ai-harness/harness.json"
  mkdir -p "$DRIVER_REPO/.ai-harness"
  [[ -f "$m" ]] || printf '{}\n' >"$m"
  jq --arg p "$1" '.product_repo = {path: $p, policy_glob: "policies/**/*.md", branch: "same-as-code"}' "$m" >"$m.tmp" && mv "$m.tmp" "$m"
  git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -qm "link product repo"
}
approve_and_resume() { say_in_claude "승인"; driver resume; }
PR_REFS='{"policy_refs":{"none_reason":"","refs":[{"file":"policies/limits.md","section":"일일 한도","branch":"","commit":""}]}}'
PR_REVIEW_RULE="Policy: compare the diff with the approved brief's ## 근거 정책 section"

# (A) product_repo가 없는 런: Brief·review 스키마, brief·review 프롬프트, brief.md, 상태 policy에 근거 정책 흔적이 없다.
start_and_approve pr_plain
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run without product_repo finishes as before"
assert_eq "$(printf '# Brief\n- add feature.txt\n\n\n---\n승인 모드: human (출처: default)')" "$(<"$(pr_run_file brief.md)")" "brief.md without product_repo is unchanged"
assert_eq "false" "$(jq '.properties | has("policy_refs")' "$(pr_run_file brief-schema.json)")" "the brief schema has no policy_refs"
assert_eq '["summary","blocking_findings","non_blocking_findings","needs_user_decision","unproven_concerns","attempts"]' "$(jq -c .required "$(pr_run_file review-schema.json)")" "the review schema keeps its base fields (no policy_proposals)"
assert_eq "false" "$(jq '.properties | has("policy_proposals")' "$(pr_run_file review-schema.json)")" "the review schema has no policy_proposals"
case "$(<"$FAKE_LOG.brief.prompt")" in *policy_refs*) fail "a brief prompt without product_repo has no policy_refs rule" ;; esac
case "$(<"$FAKE_LOG.review.prompt")" in *"근거 정책"*|*policy_proposals*) fail "a review prompt without product_repo has no policy comparison" ;; esac
assert_eq "false" "$(run_state '.policy | has("product")')" "the state policy has no product"
PLAIN_BRIEF_SCHEMA="$(jq -cS . "$(pr_run_file brief-schema.json)")"
PLAIN_REVIEW_SCHEMA="$(jq -cS . "$(pr_run_file review-schema.json)")"
pass "A: a run without product_repo has no policy section in its schemas, prompts, brief, or state"

# (B) 기획 저장소 정책(상한 10)과 다른 상한(20)을 넣은 변경: review 프롬프트에 대조 규칙과 근거 정책 절이 들어가고,
# 첫 리뷰의 blocking finding이 repair로 가며, repair 뒤 깨끗한 리뷰면 끝까지 간다.
make_product "$DRIVER_TMP/product-mismatch"
new_driver_repo policy_mismatch
link_product ../product-mismatch
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "a brief with policy_refs waits for approval ($DRIVER_OUT)"
FAKE_BRIEF_EXTRA="$PR_REFS" approve_and_resume
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a policy mismatch goes through one repair and then finishes ($DRIVER_OUT)"
assert_eq "1" "$(grep -c '^repair ' "$FAKE_LOG")" "the repair node ran once"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "policy: limit.txt sets daily_limit=20, but policies/limits.md ## 일일 한도 says 10" "the policy finding reaches repair"
PB_REVIEW="$(<"$FAKE_LOG.review.prompt")"
assert_contains "$PB_REVIEW" "$PR_REVIEW_RULE" "the review compares the diff with the policy section"
assert_contains "$PB_REVIEW" "(limits, amounts, periods, state names, display conditions)" "the review names the values to compare"
assert_contains "$PB_REVIEW" "is a blocking finding" "a policy mismatch is a blocking finding"
assert_contains "$PB_REVIEW" "## 근거 정책" "the review gets the approved brief's policy section"
assert_contains "$PB_REVIEW" "- policies/limits.md · 일일 한도 · " "the review sees the cited policy section"
assert_eq "daily_limit=10" "$(<"$DRIVER_REPO/limit.txt")" "the repair brought the value back to the policy"
assert_eq "true" "$(jq '(.required | index("policy_proposals")) != null and .properties.policy_proposals.type == "array"' "$(pr_run_file review-schema.json)")" "the review schema asks for policy_proposals"
assert_eq "$PLAIN_REVIEW_SCHEMA" "$(jq -cS '.required -= ["policy_proposals"] | del(.properties.policy_proposals)' "$(pr_run_file review-schema.json)")" "the review schema only adds policy_proposals"
assert_eq "$PLAIN_BRIEF_SCHEMA" "$(jq -cS '.required -= ["policy_refs"] | del(.properties.policy_refs)' "$(pr_run_file brief-schema.json)")" "the brief schema only adds policy_refs"
assert_eq '["branch","commit","file","section"]' "$(jq -c '.properties.policy_refs.properties.refs.items.required | sort' "$(pr_run_file brief-schema.json)")" "policy_refs.refs entries are {file, section, branch, commit}"
pass "B: a value that differs from the product policy is a blocking review finding that goes to repair"

# (C) 근거 정책 절이 없거나 빈 Brief는 approval 전에 다시 요청하고, 한도를 넘으면 incomplete로 끝난다(approval 기록 없음).
make_product "$DRIVER_TMP/product-missing"
new_driver_repo policy_missing
link_product ../product-missing
driver start --runtime codex --request "add feature"
assert_eq "incomplete" "$(run_state .status)" "a brief that never fills policy_refs ends incomplete ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "the brief was rejected (policy_refs is missing); asking for it again (1/2)" "the runner rejects the brief before approval"
assert_contains "$DRIVER_OUT" "the brief was rejected after 2 rewrites (policy_refs is missing" "the runner stops after the rewrite limit"
assert_eq "3" "$(grep -c '^brief ' "$FAKE_LOG")" "the brief node ran three times"
assert_eq "0:null" "$(run_state '[.history[] | select(.to == "approval" or .from == "approval")] | length'):$(run_state .approval)" "the approval node was never reached"
assert_contains "$(<"$FAKE_LOG.revise")" "[runner] the brief was rejected: policy_refs is missing. Fill policy_refs" "the rewrite request carries the reason as feedback"
# 빈 절(refs도 none_reason도 없음)은 거부하고, none_reason을 채운 Brief는 통과해 brief.md에 none — <이유>가 적힌다.
make_product "$DRIVER_TMP/product-none"
new_driver_repo policy_none
link_product ../product-none
FAKE_BRIEF_EXTRA='{"policy_refs":{"none_reason":" ","refs":[]}}' \
  FAKE_BRIEF_EXTRA_REWRITE='{"policy_refs":{"none_reason":"사용자에게 보이는 규칙·값을 바꾸지 않는 내부 정리","refs":[]}}' \
  driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "a rewritten brief with none_reason reaches approval ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "the brief was rejected (policy_refs has no refs and no none_reason)" "an empty policy section is rejected"
assert_contains "$(<"$(pr_run_file brief.md)")" "none — 사용자에게 보이는 규칙·값을 바꾸지 않는 내부 정리" "brief.md shows none with the reason"
# refs 항목의 file·section이 비어 있어도 거부한다.
make_product "$DRIVER_TMP/product-blank"
new_driver_repo policy_blank
link_product ../product-blank
FAKE_BRIEF_EXTRA='{"policy_refs":{"none_reason":"","refs":[{"file":"policies/limits.md","section":"","branch":"","commit":""}]}}' \
  FAKE_BRIEF_EXTRA_REWRITE="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "a rewritten brief with a full entry reaches approval ($DRIVER_OUT)"
assert_contains "$DRIVER_OUT" "the brief was rejected (a policy_refs entry has an empty file or section)" "an entry without a section is rejected"
# 기획 저장소를 이 PC에서 찾지 못하면 막지 않는다: 그 사실만 brief.md에 남기고 policy_refs 없이도 승인으로 간다.
new_driver_repo policy_absent
link_product ../no-such-product
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "a missing product repository does not stop the run ($DRIVER_OUT)"
assert_contains "$(<"$(pr_run_file brief.md)")" "$(printf '## 근거 정책\n\n기획 저장소를 찾지 못함(../no-such-product)')" "brief.md says the product repository was not found"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "is not a git repository on this machine" "the brief prompt says the policies cannot be read"
pass "C: a brief without a policy section stops before approval; none with a reason passes"

# (D) 기획 저장소에 작업 브랜치와 같은 이름 브랜치가 없으면 기본 브랜치로 떨어진 사실·커밋이 brief.md에 남는다.
make_product "$DRIVER_TMP/product-fallback"
PD_MAIN="$(git -C "$DRIVER_TMP/product-fallback" rev-parse HEAD)"
new_driver_repo policy_fallback
git -C "$DRIVER_REPO" checkout -qb feat/limit
link_product ../product-fallback
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the fallback run waits for approval ($DRIVER_OUT)"
PD_MD="$(<"$(pr_run_file brief.md)")"
assert_contains "$PD_MD" "$(printf '## 근거 정책\n\n기획 저장소: %s\n읽은 브랜치: origin/main @ %s\n같은 이름 브랜치 feat/limit 없음 → 기본 브랜치 origin/main로 떨어짐' "$(cd "$DRIVER_TMP/product-fallback" && pwd -P)" "${PD_MAIN:0:12}")" "brief.md records the default branch, its commit, and the fallback"
assert_contains "$PD_MD" "- policies/limits.md · 일일 한도 · origin/main @ ${PD_MAIN:0:12}" "each policy ref names the branch and commit the runner read"
assert_eq "default:$PD_MAIN:feat/limit" "$(run_state '.policy.product | "\(.fallback):\(.commit):\(.work_branch)"')" "the state keeps the fallback, commit, and work branch"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "fell back to its default branch" "the brief prompt states the fallback"
assert_eq "" "$(git -C "$DRIVER_TMP/product-fallback" branch --list feat/limit)" "the runner creates no branch in the product repository"
# 같은 이름 브랜치가 있으면 그 브랜치·커밋을 읽고 fallback 문구는 없다.
make_product "$DRIVER_TMP/product-same"
git -C "$DRIVER_TMP/product-same" checkout -qb feat/limit
printf '# 한도\n\n## 일일 한도\n\n상한 20\n' >"$DRIVER_TMP/product-same/policies/limits.md"
git -C "$DRIVER_TMP/product-same" commit -qam "raise limit"
PS_BRANCH="$(git -C "$DRIVER_TMP/product-same" rev-parse HEAD)"
git -C "$DRIVER_TMP/product-same" checkout -q -
new_driver_repo policy_same
git -C "$DRIVER_REPO" checkout -qb feat/limit
link_product "$DRIVER_TMP/product-same"
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
PS_MD="$(<"$(pr_run_file brief.md)")"
assert_contains "$PS_MD" "읽은 브랜치: feat/limit @ ${PS_BRANCH:0:12}" "brief.md records the same-name branch and its commit"
case "$PS_MD" in *"떨어짐"*) fail "a same-name branch has no fallback line" ;; esac
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "show feat/limit:<path>" "the brief prompt reads the same-name branch with git show"
# origin/HEAD도 없으면 기획 저장소의 현재 브랜치로 떨어지고 그 사실을 남긴다.
make_product "$DRIVER_TMP/product-nohead" ""
PN_HEAD="$(git -C "$DRIVER_TMP/product-nohead" symbolic-ref --short HEAD)"
new_driver_repo policy_nohead
git -C "$DRIVER_REPO" checkout -qb feat/limit
link_product ../product-nohead
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_contains "$(<"$(pr_run_file brief.md)")" "같은 이름 브랜치 feat/limit 없음 → 기본 브랜치(origin/HEAD)를 찾지 못해 현재 브랜치 ${PN_HEAD}로 떨어짐" "without origin/HEAD the current branch is the fallback"
# 링크된 worktree에서는 상대 경로를 메인 worktree 루트 기준으로 한 번 더 찾는다(#955).
NEW_REPO_LINKED=1 new_driver_repo policy_linked
make_product "$DRIVER_MAIN/vendor-product"
link_product vendor-product
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "true:$(cd "$DRIVER_MAIN/vendor-product" && pwd -P)" "$(run_state '.policy.product | "\(.found):\(.dir)"')" "a linked worktree finds the product repository under the main worktree"
pass "D: brief.md records the branch and commit the runner read, and the fallback to the default branch"

# (H) 작업 브랜치와 같은 이름 브랜치가 기획 저장소에 없으면 코드 저장소 기준 브랜치(RUN_BASE, 여기서는 fork로 정해진 hotfix/1.2.3)로 읽는다.
# 코드 원격: master < develop < hotfix/1.2.3 < work(커밋 하나). 기획 저장소에는 origin/hotfix/1.2.3이 있거나 없다.
ph_repo() { # scenario product-dir
  new_driver_repo "$1"
  with_policy pr-only ""
  link_product "$2"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/master
  git -C "$DRIVER_REPO" commit -q --allow-empty -m "develop work"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
  git -C "$DRIVER_REPO" commit -q --allow-empty -m "hotfix work"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/hotfix/1.2.3
  git --git-dir "$DRIVER_TMP/remote-$1.git" symbolic-ref HEAD refs/heads/master
  git -C "$DRIVER_REPO" fetch -q origin
  git -C "$DRIVER_REPO" remote set-head origin master >/dev/null
  git -C "$DRIVER_REPO" checkout -q -b work origin/hotfix/1.2.3
  git -C "$DRIVER_REPO" commit -q --allow-empty -m "fix"
}
make_product "$DRIVER_TMP/product-hotfix"
git -C "$DRIVER_TMP/product-hotfix" checkout -qb tmp-hotfix
printf '# 한도\n\n## 일일 한도\n\n상한 30\n' >"$DRIVER_TMP/product-hotfix/policies/limits.md"
git -C "$DRIVER_TMP/product-hotfix" commit -qam "hotfix limit"
PH_HOTFIX="$(git -C "$DRIVER_TMP/product-hotfix" rev-parse HEAD)"
git -C "$DRIVER_TMP/product-hotfix" update-ref refs/remotes/origin/hotfix/1.2.3 HEAD
git -C "$DRIVER_TMP/product-hotfix" checkout -q -
git -C "$DRIVER_TMP/product-hotfix" branch -qD tmp-hotfix
ph_repo policy_basebranch ../product-hotfix
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the base-branch run waits for approval ($DRIVER_OUT)"
assert_eq "hotfix/1.2.3" "$(run_state .policy.base.branch)" "the run base is the hotfix branch the work forked from"
assert_eq "base:$PH_HOTFIX" "$(run_state '.policy.product | "\(.fallback):\(.commit)"')" "the product branch of the code base is read and recorded as base"
case "$(run_state .policy.product.branch)" in hotfix/1.2.3|origin/hotfix/1.2.3) ;; *) fail "the product branch is the code base branch (actual=$(run_state .policy.product.branch))" ;; esac
PH_MD="$(<"$(pr_run_file brief.md)")"
assert_contains "$PH_MD" "기준 브랜치" "brief.md names the base branch"
assert_contains "$PH_MD" "hotfix/1.2.3로 읽음" "brief.md says the product branch was read as the base branch"
assert_eq "hotfix/1.2.3" "$(run_state '.policy.product.base_branch // ""')" "the state keeps the base branch the product branch was chosen by"
# 기획 저장소에 그 기준 브랜치도 없으면 origin 기본 브랜치로 떨어진다.
make_product "$DRIVER_TMP/product-nohotfix"
ph_repo policy_basebranch_none ../product-nohotfix
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run without a product base branch waits for approval ($DRIVER_OUT)"
assert_eq "default:origin/main" "$(run_state '.policy.product | "\(.fallback):\(.branch)"')" "without the base branch in the product repository the default branch is read"
pass "H: the product branch follows the code repository base branch when no same-named branch exists (#1009)"

# (E) review가 낸 정책 변경 제안과 근거 정책 절이 PR 본문에 들어간다. product_repo가 없는 PR 본문에는 두 절이 없다.
pe_repo() { # scenario → pr-only·auto, merge_policy.base=develop(원격 develop = 시작 커밋)
  new_driver_repo "$1"
  with_policy pr-only auto
  jq '.merge_policy = {"base":"develop"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
}
make_product "$DRIVER_TMP/product-proposal"
PE_MAIN="$(git -C "$DRIVER_TMP/product-proposal" rev-parse HEAD)"
pe_repo policy_proposal
link_product ../product-proposal
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the published run with a policy proposal is done ($DRIVER_OUT)"
PE_BODY="$(<"$FAKE_LOG.pr-body")"
assert_contains "$PE_BODY" "## 근거 정책" "the PR body has the policy section"
assert_contains "$PE_BODY" "- policies/limits.md · 일일 한도 · $(run_state .policy.product.branch) @ ${PE_MAIN:0:12}" "the PR body names the policy and the commit read"
assert_contains "$PE_BODY" "$(printf '## 정책 변경 제안\n\n- policies/limits.md:일일 한도 · 근거(limit.txt:1) · 단체 계정은 상한 20을 허용한다고 정책에 적는다')" "the review's policy proposal goes to the PR body"
assert_contains "$(<"$FAKE_LOG.publish.prompt")" "its \"근거 정책\" section, and the review's \"정책 변경 제안\"" "publish knows the runner appends the policy sections"
pe_repo pe_plain
driver start --runtime codex --request "add feature"
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the published run without product_repo is done ($DRIVER_OUT)"
case "$(<"$FAKE_LOG.pr-body")" in *"근거 정책"*|*"정책 변경 제안"*) fail "a PR body without product_repo has no policy sections" ;; esac
case "$(<"$FAKE_LOG.publish.prompt")" in *"근거 정책"*) fail "a publish prompt without product_repo is unchanged" ;; esac
pass "E: the PR body carries the policy section and the review's policy proposals"

# (G) bug-fix 런도 같은 근거 정책 절을 받는다: 스키마는 bug-fix 확장(impact 등)에 policy_refs를 더하고, brief.md에 절이 있다.
make_product "$DRIVER_TMP/product-bug"
new_driver_repo policy_bug
link_product ../product-bug
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --workflow bug-fix --runtime codex --request "total ignores tax"
assert_eq "10" "$DRIVER_RC" "a bug-fix brief with policy_refs waits for approval ($DRIVER_OUT)"
assert_eq "true" "$(jq '(.required | index("impact")) != null and (.required | index("policy_refs")) != null' "$(pr_run_file brief-schema.json)")" "the bug-fix brief schema has impact and policy_refs"
assert_contains "$(<"$(pr_run_file brief.md)")" "- policies/limits.md · 일일 한도 · " "the bug-fix brief.md has the policy section"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "policy_refs: this code repository follows the service policies" "the bug-fix brief prompt has the policy rule"
pass "G: a bug-fix run with product_repo gets the same policy section"

# (I) 기획 저장소 경로에 공백이 있어도 프롬프트의 git -C 명령이 그대로 돈다: 경로를 작은따옴표로 감싸 brief·review 프롬프트에 넣는다(#1060).
make_product "$DRIVER_TMP/product space"
PI_DIR="$(cd "$DRIVER_TMP/product space" && pwd -P)"
new_driver_repo policy_space
link_product "../product space"
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the space-path run waits for approval ($DRIVER_OUT)"
FAKE_BRIEF_EXTRA="$PR_REFS" approve_and_resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the space-path run finishes ($DRIVER_OUT)"
assert_eq "true" "$(run_state .policy.product.found)" "the product repository with a space in its path is found"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "git -C '$PI_DIR' show " "the brief prompt quotes the product directory"
assert_contains "$(<"$FAKE_LOG.review.prompt")" "git -C '$PI_DIR' show " "the review prompt quotes the product directory"
PI_FRAG="$(sed -n "s/.*\(git -C '[^']*' show \)[^ ]*:<path>.*/\1/p" "$FAKE_LOG.brief.prompt" | head -n 1)"
PI_CMD="${PI_FRAG}$(run_state .policy.product.branch):policies/limits.md"
PI_OUT="$(bash -c "$PI_CMD" 2>&1 || true)"
assert_contains "$PI_OUT" "상한 10" "the command taken from the brief prompt reads the policy (output: $PI_OUT)"
pass "I: the product directory in the prompt git commands is quoted, so a path with a space still reads the policy"

# (J) 코드 저장소의 시작 HEAD가 기준 브랜치(develop)이거나 detached면 같은 이름·기준 브랜치 단계를 건너뛰고 기획 저장소 기본 브랜치(origin/HEAD)를 읽는다(fallback=start, #1060).
# 기획 저장소: origin/main(origin/HEAD)=상한 10, 로컬 develop·origin/develop=상한 9. 코드 저장소: merge_policy.base=develop.
make_product "$DRIVER_TMP/product-start"
PJ_MAIN="$(git -C "$DRIVER_TMP/product-start" rev-parse HEAD)"
git -C "$DRIVER_TMP/product-start" checkout -qb develop
printf '# 한도\n\n## 일일 한도\n\n상한 9\n' >"$DRIVER_TMP/product-start/policies/limits.md"
git -C "$DRIVER_TMP/product-start" commit -qam "develop limit"
git -C "$DRIVER_TMP/product-start" update-ref refs/remotes/origin/develop HEAD
git -C "$DRIVER_TMP/product-start" checkout -q -
pj_repo() { # scenario → merge_policy.base=develop인 코드 저장소, 작업 브랜치 develop(원격 develop = 시작 커밋)
  new_driver_repo "$1"
  with_policy pr-only ""
  jq '.merge_policy = {"base":"develop"}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  link_product ../product-start
  git -C "$DRIVER_REPO" push -q origin HEAD:refs/heads/develop
  git -C "$DRIVER_REPO" checkout -q -B develop
}
pj_check() { # 설명 접두
  assert_eq "10" "$DRIVER_RC" "$1: the run waits for approval ($DRIVER_OUT)"
  assert_eq "start:origin/main" "$(run_state '.policy.product | "\(.fallback):\(.branch)"')" "$1: the product default branch is read as start"
  assert_eq "$PJ_MAIN" "$(run_state .policy.product.commit)" "$1: the recorded commit is the product origin/main"
  assert_contains "$(<"$(pr_run_file brief.md)")" "기본 브랜치 origin/main" "$1: brief.md says the default branch was read"
  assert_contains "$(<"$FAKE_LOG.brief.prompt")" "origin/main" "$1: the brief prompt names the branch read"
}
pj_repo policy_start_develop
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
pj_check "J1 (on the base branch)"
pj_repo policy_start_detached
git -C "$DRIVER_REPO" checkout -q --detach
FAKE_BRIEF_EXTRA="$PR_REFS" driver start --runtime codex --request "add feature"
pj_check "J2 (detached HEAD)"
assert_eq "" "$(run_state .policy.product.work_branch)" "J2: a detached start has no work branch"
pass "J: a start HEAD on the base branch or detached reads the product default branch as start"

cmp -s "$DRIVER" "$ROOT/.ai-harness/workflows/workflow-driver.sh" || fail "the generated runner copy matches the template"
pass "F: the generated runner copy is byte-identical to the template"

finish_tests
