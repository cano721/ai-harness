#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — review 전달 단계(#701): 개인 단계 merge·deploy에서 현재 작업 브랜치 검토가 PR·원격 CI·병합·병합 뒤 검증까지 잇는다
# 실행: bash tests/run.sh workflow-review-delivery
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

# 병합 조건은 호스트 보호 규칙이다(승인 1·체크 1의 classic 보호, 가짜 gh는 처음부터 승인). 외부 호출은 없다.
export FAKE_PROTECTION=classic HM_SMOKE_RETRY_SECONDS=0 HM_MERGE_POLL_SECONDS=0 HM_MERGE_PENDING_POLL_SECONDS=0
REVIEW_GRAPH_TEMPLATE="$ROOT/templates/review/references/review-graph.json"
# scenario level [request] [on-base] [graph-filter] → main을 origin에 올리고, 작업 브랜치 feat/add-feature(on-base면 main)에 변경을 커밋한 뒤 review를 시작한다.
rvd_run() {
  local scenario="$1" level="$2" request="${3:-review my work branch}" on_base="${4:-}" graph="${5:-}"
  new_driver_repo "$scenario"
  commit_review_doc
  with_policy pr-only auto
  as_host_repo github.com/acme/app
  jq '.merge_policy = {base: "main", verify: ["target_ci"]}' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  if [[ -n "$graph" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
    jq "$graph" "$REVIEW_GRAPH_TEMPLATE" >"$DRIVER_REPO/.ai-harness/workflows/review-graph.json"
  fi
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm "repository facts"
  git -C "$DRIVER_REPO" branch -M main
  git -C "$DRIVER_REPO" push -q origin main 2>/dev/null
  git -C "$DRIVER_REPO" fetch -q origin
  [[ -n "$on_base" ]] || git -C "$DRIVER_REPO" checkout -q -b feat/add-feature
  echo change >"$DRIVER_REPO/feature.txt"
  git -C "$DRIVER_REPO" add feature.txt && git -C "$DRIVER_REPO" commit -qm "feat: change"
  [[ -z "$level" ]] || printf 'HM_DELIVERY_LEVEL=%s\n' "$level" >>"$DRIVER_TMP/data/config"
  driver start --workflow review --runtime codex --request "$request"
}
rvd_path() { run_state '[.history[] | "\(.from)>\(.to)"] | join(" ")'; }
rvd_brief() { cat "$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")/brief.md"; }

# R1: 단계 merge, 작업 브랜치의 커밋된 변경, finding 없음 → classify가 전달 엣지로 publish → remote_ci → merge → post_merge_verify → done.
rvd_run rvd_ok merge
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a delivered review is done"
assert_eq "scope>inspect inspect>classify classify>publish publish>remote_ci remote_ci>merge merge>post_merge_verify post_merge_verify>done" "$(rvd_path)" "the review goes through the delivery nodes"
assert_eq "no_blocking_findings_and_delivery" "$(run_state '.history[] | select(.from == "classify") | .outcome')" "classify takes the delivery edge"
assert_eq "true:merge:delivery-level:true" "$(run_state '"\(.review_delivery.eligible):\(.policy.git):\(.approval.source):\(.approval.brief_hash == .brief_hash)"')" "the delivery level approves the rewritten run brief"
assert_eq "false:0:main" "$(run_state '"\(.policy.commits):\(.checkpoints | length):\(.policy.merge.base)"')" "review still makes no checkpoint commits"
assert_eq "1111111111111111111111111111111111111111" "$(run_state .merge.commit)" "the runner merged the pull request"
assert_contains "$DRIVER_OUT" "PR: https://github.com/acme/app/pull/7" "done reports the pull request"
assert_contains "$DRIVER_OUT" "merged: 111111111111" "done reports the merge"
assert_contains "$DRIVER_OUT" "after merge: target_ci passed" "done reports the post-merge check"
assert_contains "$(rvd_brief)" "## 전달: 개인 단계 merge" "the run brief names the delivery level"
assert_contains "$(rvd_brief)" "review the work branch" "the run brief carries the review scope"
assert_contains "$(<"$FAKE_LOG.scope.prompt")" "target: local when the change under review is the work checked out here" "the scope node says whether the target is the local work branch"
pass "level merge delivers a reviewed work branch through PR, remote CI, merge, and post-merge checks"

# R2: blocking finding → 수리 동의(auto) → repair → verify → re_review 통과 → publish. 수리는 publish 커밋에 들어간다.
rvd_run rvd_repair merge
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "the repaired review is delivered"
assert_eq "no_blocking_findings_and_delivery:publish" "$(run_state '.history[] | select(.from == "re_review") | "\(.outcome):\(.to)"')" "re_review takes the delivery edge"
assert_eq "fixed" "$(git -C "$DRIVER_REPO" show HEAD:feature.txt)" "publish commits the reviewed repair"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "nothing is left uncommitted"
assert_contains "$(rvd_brief)" "- feature.txt: missing case" "the run brief lists the repaired finding"
assert_eq "delivery-level" "$(run_state .approval.source)" "the delivery approval follows the repair approval"
pass "a repaired review is delivered with the repair committed by publish"

# R3: 화면 시나리오가 있으면 ui_review 통과(ui_verified_and_delivery)가 publish로 간다.
rvd_run rvd_ui merge
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a review with verified screens is delivered"
assert_eq "ui_verified_and_delivery:publish" "$(run_state '.history[] | select(.from == "ui_review") | "\(.outcome):\(.to)"')" "ui_review takes the delivery edge"
pass "ui_review passes into publish when the review delivers"

# R4: 원격 CI 실패는 수리 동의(auto)를 거쳐 repair → verify → re_review → publish로 다시 간다.
rvd_run rvd_ci_fail_once merge
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a remote CI failure is repaired and delivered"
assert_eq "remote_ci>repair repair>verify verify>re_review re_review>publish" \
  "$(run_state '[.history[] | "\(.from)>\(.to)"] | .[(index("remote_ci>repair")):] | .[:4] | join(" ")')" "the failure goes through repair, verify, and re-review"
assert_eq "2" "$(run_state '[.history[] | select(.to == "publish")] | length')" "publish runs again after the repair"
assert_contains "$DRIVER_OUT" "정책 승인 (HM_APPROVAL=auto)" "the remote CI repair goes through the repair consent"
pass "a remote CI failure in a delivered review goes through the repair consent and re-review"

# R8: 검토 뒤 바뀐 파일을 커밋하면 publish가 거부한다(feature와 같은 처리기).
rvd_run rvd_tree merge
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "a commit that differs from the reviewed tree stops"
assert_contains "$(run_state '.findings | join(";")')" "the committed tree differs from the reviewed tree" "the reviewed tree check still holds"
assert_eq "null" "$(run_state '.merge // null')" "nothing is merged"
pass "publish refuses a tree that differs from the reviewed one"

# R5: 요청이 PR URL을 담거나 scope가 남의 PR로 보면 지금처럼 검토에서 끝난다.
rvd_run rvd_pr_url merge "review https://github.com/acme/app/pull/12"
assert_eq "0:done:false:null" "$DRIVER_RC:$(run_state .status):$(run_state .review_delivery.eligible):$(run_state '.publish // null')" "a review of a pull request URL is not delivered"
assert_eq "no_blocking_findings" "$(run_state '.history[] | select(.from == "classify") | .outcome')" "classify ends at done"
assert_contains "$(run_state .review_delivery.reason)" "/pull/12" "the reason names the pull request"
assert_contains "$DRIVER_OUT" "delivery level merge: not delivered" "done says why the review was not delivered"
rvd_run rvd_pr_target merge
assert_eq "0:done:false:null" "$DRIVER_RC:$(run_state .status):$(run_state .review_delivery.eligible):$(run_state '.publish // null')" "a scope that targets a pull request is not delivered"
assert_contains "$(run_state .review_delivery.reason)" "pull_request" "the reason names the scope target"
pass "a review of another pull request ends at done"

# R6: HEAD가 기준 브랜치면 지금처럼 검토에서 끝난다.
rvd_run rvd_base merge "review my change" on-base
assert_eq "0:done:false:null" "$DRIVER_RC:$(run_state .status):$(run_state .review_delivery.eligible):$(run_state '.publish // null')" "a review on the base branch is not delivered"
assert_contains "$(run_state .review_delivery.reason)" "base branch main" "the reason names the base branch"
pass "a review on the base branch ends at done"

# R7: 단계 pr·미설정이면 지금과 같다 — 병합 정책 없음, 수리는 커밋하지 않고 남긴다.
rvd_run rvd_repair_pr pr
assert_eq "0:done:1:null:null" "$DRIVER_RC:$(run_state .status):$(run_state .attempts):$(run_state .policy.merge):$(run_state '.publish // null')" "level pr keeps the review at done"
assert_contains "$DRIVER_OUT" "left uncommitted" "the repair is still left uncommitted"
[[ "$DRIVER_OUT" != *"not delivered"* ]] || fail "level pr does not report a missed delivery"
rvd_run rvd_unset ""
assert_eq "0:done:null:pr-only:false" "$DRIVER_RC:$(run_state .status):$(run_state .policy.merge):$(run_state .policy.git):$(run_state .review_delivery.eligible)" "an unset level keeps the review at done"
pass "level pr or unset keeps the review as before"

# R9: 전달 노드가 없는 옛 그래프는 단계 merge여도 지금처럼 done에서 끝난다.
rvd_run rvd_old merge "review my work branch" "" 'del(.nodes.publish, .nodes.remote_ci, .nodes.merge, .nodes.sync_base, .nodes.post_merge_verify)
  | .transitions |= map(select([.from, .to] | any(IN("publish", "remote_ci", "merge", "sync_base", "post_merge_verify")) | not))'
assert_eq "0:done:false:null" "$DRIVER_RC:$(run_state .status):$(run_state .review_delivery.eligible):$(run_state '.publish // null')" "an old review graph is not delivered"
assert_contains "$(run_state .review_delivery.reason)" "no delivery edge" "the reason says the graph has no delivery edge"
pass "an old review graph without delivery nodes ends at done"

unset FAKE_PROTECTION

# inspect·re_review도 evidence가 빈 blocking finding을 거부하고 같은 노드를 다시 요청한다(#968).
rv_ev_run() { # scenario → 커밋 안 된 변경을 검토한다
  new_driver_repo "$1"
  commit_review_doc
  echo change >"$DRIVER_REPO/feature.txt"
  driver start --workflow review --runtime codex --request "review my uncommitted change"
}
rv_ev_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
rv_ev_run rv_no_evidence_once
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an inspect asked again for evidence finishes"
assert_eq "2" "$(grep -c '^inspect ' "$FAKE_LOG")" "inspect runs again after a finding without evidence"
assert_contains "$(<"$FAKE_LOG.inspect.prompt")" "[runner] review rejected: blocking findings without evidence: feature.txt: missing case" "the inspect rewrite names the finding"
assert_file "$(rv_ev_dir)/inspect.no-evidence-1.out"
for RV_T in "file:line" "(priority, order, state names, output format)" "external script" "output contract" "unproven_concerns"; do
  assert_contains "$(<"$FAKE_LOG.inspect.prompt")" "$RV_T" "the inspect prompt has: $RV_T"
done
rv_ev_run rv_re_no_evidence_once
assert_eq "10:waiting_approval:classify" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "an evidenced inspect finding waits for the person"
assert_contains "$DRIVER_OUT" "feature.txt: missing case (evidence: feature.txt:1" "the person sees the finding with its evidence"
driver_tty_approve
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a re_review asked again for evidence finishes"
assert_eq "2" "$(grep -c '^re_review ' "$FAKE_LOG")" "re_review runs again after a finding without evidence"
assert_contains "$(<"$FAKE_LOG.re_review.prompt")" "[runner] review rejected: blocking findings without evidence: still missing" "the re_review rewrite names the finding"
assert_file "$(rv_ev_dir)/re-review-1.no-evidence-1.out"
for RV_T in "file:line" "(priority, order, state names, output format)" "external script" "output contract" "unproven_concerns"; do
  assert_contains "$(<"$FAKE_LOG.re_review.prompt")" "$RV_T" "the re_review prompt has: $RV_T"
done
pass "#968: inspect and re_review ask again for blocking findings without evidence"

# inspect·re_review도 attempts가 없으면 같은 노드를 다시 요청한다(#1325).
rv_ev_run rv_no_attempts_once
assert_eq "0:done:2" "$DRIVER_RC:$(run_state .status):$(grep -c '^inspect ' "$FAKE_LOG")" "inspect without attempts runs again and finishes"
assert_contains "$(<"$FAKE_LOG.inspect.prompt")" "[runner] review rejected: no usable attempts" "the inspect rewrite asks for attempts"
assert_file "$(rv_ev_dir)/inspect.no-attempts-1.out"
assert_eq "true" "$(jq '.required | index("attempts") != null' "$(rv_ev_dir)/inspect-schema.json")" "the inspect schema requires attempts"
rv_ev_run rv_re_no_attempts_once
driver_tty_approve
assert_eq "0:done:2" "$DRIVER_RC:$(run_state .status):$(grep -c '^re_review ' "$FAKE_LOG")" "re_review without attempts runs again and finishes"
assert_contains "$(<"$FAKE_LOG.re_review.prompt")" "[runner] review rejected: no usable attempts" "the re_review rewrite asks for attempts"
assert_file "$(rv_ev_dir)/re-review-1.no-attempts-1.out"
pass "AC-3(#1325): inspect and re_review ask again for attempts"

finish_tests
