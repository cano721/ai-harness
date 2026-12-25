#!/usr/bin/env bash
# 이슈 감시 큐의 자동 병합 관문(scripts/issue-auto.sh, #717): 조치 단계 merge + HM_ISSUE_AUTO_MERGE=1이면 clone을 지우기 전에
# auto-merge.sh enqueue --scope issue를 부르고(가짜 HM_AUTO_MERGE_CMD), 결과로 pr-open(merge-queued)·needs-review를 고른다.
# 이어서 auto-merge 기록을 보고 verifying → 병합 뒤 검증(target_ci: 가짜 gh run list, deploy 단계면 첫 부모 manifest smoke_cmd)으로
# done·failed를 붙인다. 공용 준비는 tests/lib-issue-auto.sh. 실제 GitHub·러너·LLM은 부르지 않는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-issue-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-issue-auto.sh"

# 가짜 auto-merge: 받은 인자와 그때 --objects clone의 HEAD를 남기고 am-reply 한 줄을 낸다.
# am-real이 있으면(#1061 통합) enqueue는 실제 형식의 대기열 파일·auto_merge_queued 기록을 남기고,
# sweep은 실제 scripts/auto-merge.sh sweep을 가짜 호스트(ia-pr-host: pr-ci 값의 CI, 병합은 merged.log)로 돌린다.
cat >"$IA_STUB/auto-merge" <<EOF
#!/usr/bin/env bash
AM_SCRIPT="$ROOT/scripts/auto-merge.sh"
EOF
cat >>"$IA_STUB/auto-merge" <<'EOF'
printf '%s\n' "$*" >>"$IA_STUB/am.log"
if [[ "$1" == sweep ]]; then
  [[ -f "$IA_STUB/am-real" ]] || exit 0
  HM_ISSUE_AUTO_MERGE=1 HM_OPEN_PR_CMD="$IA_STUB/ia-pr-host" exec "$AM_SCRIPT" "$@"
fi
prev=""; declare -a kv=()
for a in "$@"; do [[ "$prev" != --objects ]] || git -C "$a" rev-parse HEAD >>"$IA_STUB/am-head.log" 2>/dev/null; [[ "$prev" != --* ]] || kv+=("${prev#--}=$a"); prev="$a"; done
reply="$(cat "$IA_STUB/am-reply" 2>/dev/null || echo auto_merge_queued)"
if [[ -f "$IA_STUB/am-real" && "$reply" == auto_merge_queued ]]; then
  val() { local e=""; for e in "${kv[@]}"; do [[ "${e%%=*}" != "$1" ]] || { printf '%s' "${e#*=}"; return; }; done; }
  pr="$(val pr)"; data="${HARNESS_METRICS_DIR:?}"
  mkdir -p "$data/auto-merge/pending" "$data/harvest-auto"
  printf '%s\n' "$(val head)" >"$IA_STUB/pr-head"
  jq -cn --arg p "$(val project)" --arg pr "$pr" --arg h "$(val head)" --arg r "$(val repo)" --arg b "$(val base)" --arg s "$(val since)" \
    '{project:$p,scope:"issue",pr:$pr,head:$h,method:"default",repo:$r,base:$b,since:$s[0:19],at:(now | todate),
      result:"improved",review:"",acceptance:"",url:"",diff_key:""}' \
    >"$data/auto-merge/pending/$(printf '%s' "$pr" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16).json"
  jq -cn --arg pr "$pr" '{at:(now | todate),event:"auto_merge_queued",project:"acme",scope:"issue",artifact:$pr}' >>"$data/harvest-auto/runs.jsonl"
fi
echo "$reply"
EOF
# 가짜 PR 호스트(open-pr.sh 대역): 열린 PR, head는 enqueue한 커밋, CI는 pr-ci(기본 success). 병합은 merged.log에 남기고 이후 merged.
cat >"$IA_STUB/ia-pr-host" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --status)
    if [[ -s "$IA_STUB/merged.log" ]]; then jq -cn '{state:"merged", merge_commit:"abcdef1234567890abcdef1234567890abcdef12"}'; exit 0; fi
    jq -cn --arg h "$(cat "$IA_STUB/pr-head")" --arg ci "$(cat "$IA_STUB/pr-ci" 2>/dev/null || echo success)" \
      '{state:"open",head:$h,base:"develop",created:"2099-01-01T00:00:00",activity:0,mergeable:"mergeable",ci:$ci,draft:true}' ;;
  --merge) printf '%s|%s\n' "$2" "$4" >>"$IA_STUB/merged.log" ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$IA_STUB/ia-pr-host"
# 가짜 smoke: 받은 HM_MERGE_COMMIT·작업 디렉토리를 남기고 smoke-fail 횟수만큼 실패한다.
cat >"$IA_STUB/smoke.sh" <<'EOF'
#!/usr/bin/env bash
n="$(cat "$IA_STUB/smoke-count" 2>/dev/null || echo 0)"; n=$((n + 1)); printf '%s\n' "$n" >"$IA_STUB/smoke-count"
printf '%s %s %s\n' "$HM_MERGE_COMMIT" "$HM_BASE_BRANCH" "$PWD" >>"$IA_STUB/smoke.log"
(( n > $(cat "$IA_STUB/smoke-fail" 2>/dev/null || echo 0) )) || { echo "smoke broke on run $n"; exit 1; }
EOF
chmod +x "$IA_STUB/auto-merge" "$IA_STUB/smoke.sh"
IA_PR="https://github.com/acme/svc/pull/7"
ia_gate_conf() { ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" "$@"; }
ia_am_record() { # $1=event [$2=reason] [$3=merge_commit] — auto-merge runs 기록(issue scope)
  mkdir -p "$IA_DATA/harvest-auto"
  jq -cn --arg e "$1" --arg r "${2:-}" --arg mc "${3:-}" --arg pr "$IA_PR" \
    '{at:"2026-12-01T00:00:00Z", event:$e, project:"acme", scope:"issue", artifact:$pr}
      + (if $r == "" then {} else {reason:$r} end) + (if $mc == "" then {} else {merge_commit:$mc} end)' >>"$IA_DATA/harvest-auto/runs.jsonl"
}
ia_queued() { # $1=번호 — 관문 통과(merge-queued)까지
  ia_reset; ia_gate_conf "${@:2}"
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  [[ "$(ia_rec "$1" .status)" == merge-queued ]] || fail "issue $1 should be merge-queued (got $(ia_rec "$1" .status))"
}
IA_MAP_OK='[{"criterion":"동작한다","covered_by":"AM-I1"},{"criterion":"문서","covered_by":"docs"}]'
IA_MODE_OK="{\"exit\":0,\"status\":\"done\",\"pr\":\"$IA_PR\",\"acceptance\":[\"동작한다\",\"문서\"],\"map\":$IA_MAP_OK}"

# IA-2. 관문 켜짐 + auto_merge_queued → enqueue --scope issue 인자, 라벨 pr-open, 기록 merge-queued, finished.merge_gate=queued, clone은 merge-queued 동안 남김(#1151).
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
rm -f "$IA_STUB/am-head.log"
ia_issue 121 alice "" "$ACC"
ia run >/dev/null 2>&1
am="$(cat "$IA_STUB/am.log")"
for want in "enqueue " "--scope issue" "--base origin/develop" "--pr $IA_PR" "--repo $IA_REPO" "--objects $HM_AUTO_WORKTREE_DIR/issue-" "--result improved" "--project acme"; do
  assert_contains "$am" "$want" "enqueue gets $want"
done
[[ "$am" =~ --since\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z ]] || fail "enqueue gets --since in UTC: $am"
assert_eq "$(sed -n 's/.*--head \([0-9a-f]*\).*/\1/p' <<<"$am")" "$(cat "$IA_STUB/am-head.log")" "--head is the clone HEAD"
acc="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' <<<"$am")"
assert_eq 'done|true,true' "$(jq -r '"\(.status)|\([.criteria[].met] | map(tostring) | join(","))"' <<<"$acc")" "--acceptance carries met criteria from the runner state and brief"
assert_eq '["harness:pr-open"]' "$(ia_labels 121)" "queued PR keeps pr-open"
objects="$(sed -n 's/.*--objects \([^ ]*\).*/\1/p' <<<"$am")"
# merge-queued 동안은 clone을 남긴다 — sweep이 내용 충돌을 내면 같은 clone에서 러너 sync-base를 돌린다(#1151).
assert_eq "merge-queued|$objects" "$(ia_rec 121 '| "\(.status)|\(.clone)"')" "record merge-queued keeps the clone"
[[ -d "$objects" ]] || fail "the clone is kept while merge-queued"
fin="$(grep '"event":"finished"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)"
assert_eq queued "$(jq -r .merge_gate <<<"$fin")" "finished records merge_gate queued"
if grep -q merge_gate_pending "$IA_DATA/issue-auto/runs.jsonl"; then fail "gate on: no merge_gate_pending"; fi
assert_eq 0 "$(grep -c . "$IA_STUB/comments.log" || true)" "no comment when queued"
# 다음 회차: 대기열 파일이 있으면 기다린다(재큐·상태 덮기 없음).
mkdir -p "$IA_DATA/auto-merge/pending"
touch "$IA_DATA/auto-merge/pending/$(printf '%s' "$IA_PR" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16).json"
ia run >/dev/null 2>&1
assert_eq "merge-queued|1" "$(ia_rec 121 .status)|$(ia_starts)" "merge-queued waits for the sweep and is not requeued"
assert_contains "$(ia status)" '"merging"' "status shows merging records"
pass "issue-auto merge action enqueues the PR when the gate is on"

# IA-1(꺼짐)은 A14 그대로: HM_ISSUE_AUTO_MERGE 없이는 스텁을 부르지 않는다.
ia_reset
ia_gate_conf
ia_mode "$IA_MODE_OK"
ia_issue 122 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "" "$(cat "$IA_STUB/am.log" 2>/dev/null)" "gate off: auto-merge is not called"
assert_eq 2 "$(grep -c '"merge_gate_pending":true' "$IA_DATA/issue-auto/runs.jsonl")" "gate off keeps merge_gate_pending"
assert_eq '["harness:needs-review"]' "$(ia_labels 122)" "gate off: needs-review"
pass "issue-auto merge gate stays off without HM_ISSUE_AUTO_MERGE"

# IA-3. auto_merge_skipped → needs-review + 사유 코멘트, merge_gate=skipped·merge_gate_reason.
# IA-4. Brief에서 범위 밖인 기준은 --acceptance에서 met:false.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "{\"exit\":0,\"status\":\"done\",\"pr\":\"$IA_PR\",\"acceptance\":[\"동작한다\",\"문서\"],\"map\":[{\"criterion\":\"동작한다\",\"covered_by\":\"AM-I1\"},{\"criterion\":\"문서\",\"covered_by\":\"\",\"out_of_scope_reason\":\"다음 이슈\"}]}"
echo 'auto_merge_skipped too_many_files:12' >"$IA_STUB/am-reply"
ia_issue 123 alice "" "$ACC"
ia run >/dev/null 2>&1
acc="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' "$IA_STUB/am.log")"
assert_eq 'true,false' "$(jq -r '[.criteria[].met] | map(tostring) | join(",")' <<<"$acc")" "out-of-scope criterion is met:false"
assert_eq '["harness:needs-review"]' "$(ia_labels 123)" "skipped gate: needs-review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "자동 병합 조건 미충족: too_many_files:12" "skip reason comment"
fin="$(grep '"event":"finished"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)"
assert_eq "skipped|too_many_files:12" "$(jq -r '"\(.merge_gate)|\(.merge_gate_reason)"' <<<"$fin")" "finished records the skip"
assert_eq needs-review "$(ia_rec 123 .status)" "record needs-review"
pass "issue-auto merge gate skip falls back to human review"

# IA-5. merge 단계: auto_merged 기록 + CI success → 다음 tick에 done, target_ci 통과 코멘트, post_merge_verified.
ia_queued 124 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merged "" "abcdef1234567890abcdef1234567890abcdef12"
echo '[{"status":"completed","conclusion":"success"},{"status":"completed","conclusion":"skipped"}]' >"$IA_STUB/ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]' "$(ia_labels 124)" "verified merge is done"
assert_eq "done|abcdef1234567890abcdef1234567890abcdef12" "$(ia_rec 124 '| "\(.status)|\(.merge_commit)"')" "record done with the merge commit"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "target_ci: 통과" "comment shows target_ci passed"
assert_contains "$(cat "$IA_STUB/gh.log")" "run list --commit abcdef1234567890abcdef1234567890abcdef12" "target_ci reads gh run list"
assert_contains "$(cat "$IA_DATA/issue-auto/runs.jsonl")" '"event":"post_merge_verified"' "post_merge_verified logged"
if [[ -s "$IA_STUB/smoke.log" ]]; then fail "merge level does not run smoke"; fi
pass "issue-auto verifies target_ci after an auto merge"

# IA-6. deploy 단계: 병합 커밋 첫 부모 manifest의 smoke_cmd를 병합 커밋 임시 clone에서 돌린다.
# 첫 부모는 smoke_cmd가 있는 manifest, 병합 커밋 자신은 smoke_cmd를 지운다 — 첫 부모 것을 써야 한다.
IA_VER="$TEST_TMP/ia-ver"
git clone -q "$IA_ORIGIN" "$IA_VER" 2>/dev/null
git -C "$IA_VER" checkout -q develop
git -C "$IA_VER" config user.email t@example.com; git -C "$IA_VER" config user.name t
# shellcheck disable=SC2016  # smoke_cmd는 저장소 manifest의 셸 문자열 그대로다
jq -n '{project_id:"acme", merge_policy:{base:"develop", smoke_cmd:"\"$IA_STUB/smoke.sh\""}}' >"$IA_VER/.ai-harness/harness.json"
git -C "$IA_VER" commit -qam "policy"
jq -n '{project_id:"acme"}' >"$IA_VER/.ai-harness/harness.json"
echo feature >"$IA_VER/feature.txt"; git -C "$IA_VER" add -A; git -C "$IA_VER" commit -qm "merge"
IA_MC="$(git -C "$IA_VER" rev-parse HEAD)"
git -C "$IA_VER" push -q origin HEAD:refs/heads/develop 2>/dev/null
git -C "$IA_REPO" fetch -q origin
ia_deploy() { # $1=번호 $2=CI runs json $3=smoke 실패 횟수 [추가 설정...]
  ia_queued "$1" 'HM_ISSUE_AUTO_MERGE=1' 'HM_DELIVERY_LEVEL=deploy' 'HM_SMOKE_RETRY_SECONDS=0' "${@:4}"
  ia_am_record auto_merged "" "$IA_MC"
  printf '%s\n' "$2" >"$IA_STUB/ci-runs.json"
  printf '%s\n' "$3" >"$IA_STUB/smoke-fail"
  ia run >/dev/null 2>&1
}
IA_CI_OK='[{"status":"completed","conclusion":"success"}]'
ia_deploy 125 "$IA_CI_OK" 0
assert_eq '["harness:done"]' "$(ia_labels 125)" "deploy level: smoke passes → done"
read -r smc sbase sdir <<<"$(cat "$IA_STUB/smoke.log")"
assert_eq "$IA_MC|develop" "$smc|$sbase" "smoke gets HM_MERGE_COMMIT and HM_BASE_BRANCH"
# PWD는 TMPDIR의 겹 슬래시를 접으므로 디렉토리 이름으로 맞춘다.
case "$sdir" in */"${HM_AUTO_WORKTREE_DIR##*/}"/issue-verify-*) ;; *) fail "smoke runs in a temporary merge-commit clone: $sdir" ;; esac
[[ ! -d "$sdir" ]] || fail "the verify clone is removed"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "smoke: 통과" "comment shows smoke passed"
ia_deploy 126 "$IA_CI_OK" 1
assert_eq '["harness:done"]|2' "$(ia_labels 126)|$(cat "$IA_STUB/smoke-count")" "smoke retries once and passes"
ia_deploy 127 "$IA_CI_OK" 2
assert_eq '["harness:failed"]|2' "$(ia_labels 127)|$(cat "$IA_STUB/smoke-count")" "smoke failing twice is failed"
full="$(cat "$IA_STUB/comments-full.log")"
for want in "실패 단계: smoke" "smoke_failed" "smoke broke on run 2" "git revert $IA_MC"; do assert_contains "$full" "$want" "smoke failure comment has $want"; done
assert_contains "$(cat "$IA_DATA/issue-auto/runs.jsonl")" '"event":"post_merge_failed"' "post_merge_failed logged"
ia_deploy 128 '[{"status":"completed","conclusion":"failure"}]' 0 'HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=0'
assert_eq '["harness:failed"]' "$(ia_labels 128)" "target_ci failure is failed"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "실패 단계: target_ci" "target_ci failure comment"
if [[ -s "$IA_STUB/smoke.log" ]]; then fail "smoke does not run after target_ci failed"; fi
ia_deploy 129 '[{"status":"in_progress","conclusion":""}]' 0
assert_eq "verifying|[\"harness:pr-open\"]" "$(ia_rec 129 .status)|$(ia_labels 129)" "target_ci in progress keeps verifying"
ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1' 'HM_DELIVERY_LEVEL=deploy' 'HM_ISSUE_VERIFY_WAIT_MINUTES=0'
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]' "$(ia_labels 129)" "target_ci past the wait is failed"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "target_ci_timeout" "timeout reason comment"
pass "issue-auto post-merge verification follows the delivery level"

# IA-7. auto_merge_skipped human_activity → needs-review + 코멘트. merged_elsewhere → 검증 경로(merge commit은 gh에서).
ia_queued 130 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merge_skipped human_activity
ia run >/dev/null 2>&1
assert_eq '["harness:needs-review"]|needs-review' "$(ia_labels 130)|$(ia_rec 130 .status)" "host skip goes to human review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "자동 병합 조건 미충족: human_activity" "host skip reason comment"
ia_queued 131 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merge_skipped merged_elsewhere
echo "1234567890abcdef1234567890abcdef12345678" >"$IA_STUB/pr-merge-commit"
echo "$IA_CI_OK" >"$IA_STUB/ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]|1234567890abcdef1234567890abcdef12345678' "$(ia_labels 131)|$(ia_rec 131 .merge_commit)" "merged elsewhere is verified with the PR merge commit"
ia_queued 132 'HM_ISSUE_AUTO_MERGE=1'
ia run >/dev/null 2>&1
assert_eq '["harness:needs-review"]' "$(ia_labels 132)" "no record and no pending file is gate_lost"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "gate_lost" "gate_lost comment"
pass "issue-auto follows the auto-merge sweep result"

# IA-8. 사람 리뷰 경로(needs-review → MERGED)는 검증 없이 done(회귀).
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_skipped too_many_files:12' >"$IA_STUB/am-reply"
ia_issue 133 alice "" "$ACC"
ia run >/dev/null 2>&1
printf '{"%s":"MERGED"}\n' "$IA_PR" >"$IA_STUB/prs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]|done' "$(ia_labels 133)|$(ia_rec 133 .status)" "human-merged PR is done"
if grep -q 'run list --commit' "$IA_STUB/gh.log"; then fail "human review path does not verify"; fi
pass "issue-auto human review path stays done on merge"

# IA-9(#828). 수용 기준 대조 규칙은 그대로다: 기준마다 공백 정규화로 같은 criterion 행이 있고 covered_by가 비어 있지 않을 때만 met:true, done이 아니면 모두 false.
# 기준을 문장마다 쪼갠 Brief는 행이 맞지 않아 false다(러너가 승인 전에 거부하므로 정상 경로에는 오지 않는다). 규칙 자체를 고정한다.
IA_ACC_S1="목록 화면에 검색 입력란이 보인다. 입력하면 결과가 바로 줄어든다."
IA_ACC_S2="검색어가 없으면 전체 목록을 보여 준다. 결과가 없으면 안내 문구를 보인다."
IA_ACC_ARR="$(jq -cn --arg a "$IA_ACC_S1" --arg b "$IA_ACC_S2" '[$a, $b]')"
ia_acc_met() { # $1=번호 $2=runner status $3=map(JSON) → --acceptance의 met 목록(쉼표)
  ia_reset
  ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
  ia_mode "$(jq -cn --arg pr "$IA_PR" --arg st "$2" --argjson acc "$IA_ACC_ARR" --argjson m "$3" '{exit:0, status:$st, pr:$pr, acceptance:$acc, map:$m}')"
  echo 'auto_merge_skipped too_many_files:12' >"$IA_STUB/am-reply"
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  jq -r '[.criteria[].met] | map(tostring) | join(",")' <<<"$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' "$IA_STUB/am.log")"
}
IA_MAP_VERBATIM="$(jq -cn --arg a "$IA_ACC_S1" --arg b "$IA_ACC_S2" '[{criterion:$a, covered_by:"AM-I1"}, {criterion:($b | gsub(" "; "  ")), covered_by:"AM-I2"}]')"
IA_MAP_SPLIT='[{"criterion":"목록 화면에 검색 입력란이 보인다.","covered_by":"AM-I1"},{"criterion":"입력하면 결과가 바로 줄어든다.","covered_by":"AM-I1"},{"criterion":"검색어가 없으면 전체 목록을 보여 준다.","covered_by":"AM-I2"},{"criterion":"결과가 없으면 안내 문구를 보인다.","covered_by":"AM-I2"}]'
IA_MAP_EMPTY_COVER="$(jq -cn --arg a "$IA_ACC_S1" --arg b "$IA_ACC_S2" '[{criterion:$a, covered_by:"AM-I1"}, {criterion:$b, covered_by:""}]')"
assert_eq "true,true" "$(ia_acc_met 140 "done" "$IA_MAP_VERBATIM")" "verbatim rows (whitespace aside) with covered_by make every criterion met"
assert_eq "false,false" "$(ia_acc_met 141 "done" "$IA_MAP_SPLIT")" "rows split per sentence match no criterion, so both are unmet"
assert_eq "true,false" "$(ia_acc_met 142 "done" "$IA_MAP_EMPTY_COVER")" "a matching row with an empty covered_by is unmet"
assert_eq "false,false" "$(ia_acc_met 143 failed "$IA_MAP_VERBATIM")" "when the run is not done every criterion is unmet"
pass "issue-auto acceptance matching: whitespace-normalized exact criterion plus covered_by, done only (#828)"

# IA-10(#838). 자동 병합 뒤 검증(verifying → done)이 끝나면 라벨만 done으로 바꾸지 않고 이슈도 닫는다. 검증 실패(failed)에서는 닫지 않는다.
ia_queued 150 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merged "" "abcdef1234567890abcdef1234567890abcdef12"
echo '[{"status":"completed","conclusion":"success"}]' >"$IA_STUB/ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:done"]' "$(ia_labels 150)" "verified merge is done (close case)"
assert_eq 1 "$(grep -c '^issue close 150 ' "$IA_STUB/gh.log" || true)" "the verified merge closes the issue"
assert_eq CLOSED "$(jq -r '.[] | select(.number == 150) | .state' "$IA_STUB/issues.json")" "the issue is CLOSED after verification"
ia_queued 151 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merged "" "abcdef1234567890abcdef1234567890abcdef12"
echo '[{"status":"completed","conclusion":"failure"}]' >"$IA_STUB/ci-runs.json"
ia run >/dev/null 2>&1
assert_eq '["harness:failed"]' "$(ia_labels 151)" "failed verification is failed"
assert_eq 0 "$(grep -c '^issue close ' "$IA_STUB/gh.log" || true)" "a failed verification does not close the issue"
pass "issue-auto closes the issue after a verified auto merge only"

# IA-9(#869). 독립 리뷰 탈락이면 needs-review 코멘트에 auto-merge 기록의 지적 요약을 붙인다. 공개 코멘트라 로컬 절대경로는 가린다.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_skipped independent_review_failed' >"$IA_STUB/am-reply"
mkdir -p "$IA_DATA/harvest-auto"
jq -cn --arg pr "$IA_PR" --arg rf "$IA_DATA/auto-merge/reviews/x.md" --arg wt "$HM_AUTO_WORKTREE_DIR/issue-acme-1-2" \
  '{at:"2026-12-01T00:00:00Z", event:"auto_merge_skipped", project:"acme", scope:"issue", artifact:$pr, reason:"independent_review_failed",
    review_file:$rf, review_summary:"테스트 약화\n- \($wt)/tests/a.sh: 단언을 지웠다\n- /home/someone/x/src/b.js 수정이 요청과 무관하다\n- ~/notes/x.md"}' \
  >>"$IA_DATA/harvest-auto/runs.jsonl"
ia_issue 141 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq '["harness:needs-review"]' "$(ia_labels 141)" "review fail: needs-review"
full="$(cat "$IA_STUB/comments-full.log")"
assert_contains "$full" "자동 병합 조건 미충족: independent_review_failed" "review fail reason comment"
assert_contains "$full" "독립 리뷰 지적" "the comment carries the review findings heading"
assert_contains "$full" "테스트 약화" "the comment carries the verdict reason"
assert_contains "$full" "- tests/a.sh: 단언을 지웠다" "the clone path is cut to a repo-relative path"
assert_contains "$full" "- <로컬 경로> 수정이" "other local paths are masked"
case "$full" in *someone*|*"$IA_DATA"*|*"$HM_AUTO_WORKTREE_DIR"*|*"~/notes"*) fail "the public comment must not carry local paths: $full" ;; esac
# 리뷰 본문은 비신뢰 입력이다: 멘션·이슈 참조를 무력화하고, 백틱을 바꿔 코드 펜스 안에 넣고, 일반 절대경로·토큰·사용자 이름을 가린다.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_skipped independent_review_failed' >"$IA_STUB/am-reply"
mkdir -p "$IA_DATA/harvest-auto"
# shellcheck disable=SC2016  # 백틱을 문자 그대로 쓴다
IA_SUM='무시 @alice 확인 #12 참조
토큰 ghp_ABCdef1234567890 github_pat_11AAbb_cc sk-proj-abc_DEF-1 AKIAABCDEFGHIJKLMNOP Bearer eyJhbGci.x xoxb-1-2-abc
경로 /opt/acme/run/x.sh C:\Users\iauser869\a.txt file:///etc/hosts.conf 와 tests/a.sh 유지 https://example.com/a/b 링크
`rm -rf /` ![img](https://example.com/i.png) 작성자 iauser869 봤다'
jq -cn --arg pr "$IA_PR" --arg s "$IA_SUM" \
  '{at:"2026-12-01T00:00:00Z", event:"auto_merge_skipped", project:"acme", scope:"issue", artifact:$pr, reason:"independent_review_failed", review_summary:$s}' \
  >>"$IA_DATA/harvest-auto/runs.jsonl"
ia_issue 143 alice "" "$ACC"
USER=iauser869 ia run >/dev/null 2>&1
full="$(cat "$IA_STUB/comments-full.log")"
assert_contains "$full" '```text' "the findings are fenced"
ZW="$(printf '\342\200\213')"
assert_contains "$full" "@${ZW}alice" "mentions are broken with a zero-width space"
assert_contains "$full" "#${ZW}12" "issue references are broken with a zero-width space"
assert_contains "$full" "tests/a.sh 유지" "repo-relative paths stay"
assert_contains "$full" "'rm -rf /'" "backticks become quotes"
for bad in '@alice' '#12' ghp_ github_pat_ sk-proj AKIAABCD eyJhbGci xoxb- /opt/acme C:\\ 'file://' iauser869; do
  case "$full" in *"$bad"*) fail "the comment must not carry $bad: $full" ;; esac
done
assert_contains "$full" "<비밀 가림>" "tokens are masked"
assert_eq 6 "$(tr -cd '`' <<<"$full" | wc -c | tr -d ' ')" "the only backticks are the fence"
# 리뷰가 아닌 사유(too_many_files)는 지적 요약을 붙이지 않는다.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_skipped too_many_files:12' >"$IA_STUB/am-reply"
ia_issue 142 alice "" "$ACC"
ia run >/dev/null 2>&1
case "$(cat "$IA_STUB/comments-full.log")" in *"독립 리뷰 지적"*) fail "no review findings for a size skip" ;; esac
pass "issue-auto needs-review comment carries the independent review findings"

# IA-11(#1058). 독립 리뷰가 일시 오류라 auto-merge가 PR을 review_pending으로 대기열에 남기면(auto_merge_review_pending <사유>)
# 사람에게 넘기지 않고 queued로 다룬다: 기록 merge-queued, 라벨 pr-open, 관문 코멘트 없음. pending이 있는 동안 다음 회차도 기다린다.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_review_pending independent_review_error:usage_limit' >"$IA_STUB/am-reply"
ia_issue 160 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq '["harness:pr-open"]' "$(ia_labels 160)" "a review-pending PR keeps pr-open"
assert_eq "merge-queued" "$(ia_rec 160 .status)" "a review-pending PR is recorded merge-queued"
assert_eq 0 "$(cat "$IA_STUB/comments-full.log" 2>/dev/null | grep -c . || true)" "no gate comment while the review is pending"
fin="$(grep '"event":"finished"' "$IA_DATA/issue-auto/runs.jsonl" | tail -n 1)"
assert_eq queued "$(jq -r .merge_gate <<<"$fin")" "finished records merge_gate queued for a pending review"
ia_am_record auto_merge_review_pending independent_review_error:usage_limit
mkdir -p "$IA_DATA/auto-merge/pending"
touch "$IA_DATA/auto-merge/pending/$(printf '%s' "$IA_PR" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16).json"
ia run >/dev/null 2>&1
assert_eq '["harness:pr-open"]|merge-queued' "$(ia_labels 160)|$(ia_rec 160 .status)" "the next round keeps waiting while the pending file exists"
assert_eq 0 "$(cat "$IA_STUB/comments-full.log" 2>/dev/null | grep -c . || true)" "still no gate comment on the next round"
pass "issue-auto treats auto_merge_review_pending as queued"

# IA-12(#1058). 재시도를 포기했다는 기록(auto_merge_skipped independent_review_error:<원인>)이 오면 그때 needs-review와 사유 코멘트로 넘긴다.
ia_queued 161 'HM_ISSUE_AUTO_MERGE=1'
ia_am_record auto_merge_skipped independent_review_error:error
ia run >/dev/null 2>&1
assert_eq '["harness:needs-review"]|needs-review' "$(ia_labels 161)|$(ia_rec 161 .status)" "a given-up review retry goes to human review"
assert_contains "$(cat "$IA_STUB/comments-full.log")" "자동 병합 조건 미충족: independent_review_error:error" "the give-up reason is commented"
pass "issue-auto hands a PR to a person only when the review retry is given up"

# IA-M(#1061) 관문 통과 직후 그 PR만 바로 sweep한다: 가짜 auto-merge가 실제 대기열 형식을 쓰고 sweep은 실제 auto-merge.sh로 넘긴다.
ia_real_reset() { rm -f "$IA_STUB"/{am-real,merged.log,pr-head,pr-ci}; }
ia_am_sweeps() { cat "$IA_STUB/am.log" 2>/dev/null | grep -c '^sweep' || true; }
ia_am_pfile() { printf '%s/auto-merge/pending/%s.json' "$IA_DATA" "$(printf '%s' "$IA_PR" | { shasum 2>/dev/null || sha1sum; } | cut -c1-16)"; }

# IA-M1. 관문 통과 + CI 통과 → 같은 ia run 안에서 enqueue 다음 sweep --pr 1회, 병합되고 레코드는 병합 뒤 검증 단계다.
ia_reset; ia_real_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
touch "$IA_STUB/am-real"
ia_issue 170 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq "enqueue|sweep --pr $IA_PR" "$(cut -d' ' -f1 "$IA_STUB/am.log" | sed -n 1p)|$(sed -n 2p "$IA_STUB/am.log")" "IA-M1 sweep --pr follows the enqueue"
assert_eq 1 "$(ia_am_sweeps)" "IA-M1 one immediate sweep"
assert_eq 1 "$(grep -c . "$IA_STUB/merged.log" 2>/dev/null || true)" "IA-M1 merged inside the worker"
assert_contains "$(cat "$IA_DATA/harvest-auto/runs.jsonl")" '"event":"auto_merged"' "IA-M1 auto_merged is recorded"
st="$(ia_rec 170 .status)"
[[ "$st" == verifying || "$st" == "done" ]] || fail "IA-M1 record moves to post-merge verification without a tick (got $st)"
assert_eq abcdef1234567890abcdef1234567890abcdef12 "$(ia_rec 170 .merge_commit)" "IA-M1 merge commit is kept"
assert_contains "$(cat "$IA_DATA/issue-auto/runs.jsonl")" '"event":"auto_merged"' "IA-M1 the worker logs auto_merged"
# IA-M4. 같은 PR에 정기 회차(ia run·정기 sweep)를 다시 돌려도 병합은 1회다.
ia run >/dev/null 2>&1
HARNESS_METRICS_DIR="$IA_DATA" HM_ISSUE_AUTO_MERGE=1 HM_OPEN_PR_CMD="$IA_STUB/ia-pr-host" "$ROOT/scripts/auto-merge.sh" sweep
assert_eq 1 "$(grep -c . "$IA_STUB/merged.log")" "IA-M4 a later round does not merge again"
pass "IA-M1 a gate pass with green CI merges inside the worker; IA-M4 later rounds merge once"

# IA-M2. CI 진행 중 → sweep은 불리지만 결론이 없다: merge-queued 그대로, pending 남음, 코멘트 없음.
ia_reset; ia_real_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
touch "$IA_STUB/am-real"; echo pending >"$IA_STUB/pr-ci"
ia_issue 171 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_eq 1 "$(ia_am_sweeps)" "IA-M2 the immediate sweep runs"
assert_eq "" "$(cat "$IA_STUB/merged.log" 2>/dev/null)" "IA-M2 pending CI does not merge"
assert_eq '["harness:pr-open"]|merge-queued' "$(ia_labels 171)|$(ia_rec 171 .status)" "IA-M2 the PR stays queued"
assert_file "$(ia_am_pfile)"
assert_eq 0 "$(grep -c . "$IA_STUB/comments.log" || true)" "IA-M2 no comment while CI runs"
# 이어서 CI가 통과하면 정기 sweep → 다음 회차가 병합을 이어받는다(1회).
rm -f "$IA_STUB/pr-ci"
HARNESS_METRICS_DIR="$IA_DATA" HM_ISSUE_AUTO_MERGE=1 HM_OPEN_PR_CMD="$IA_STUB/ia-pr-host" "$ROOT/scripts/auto-merge.sh" sweep
ia run >/dev/null 2>&1
assert_eq 1 "$(grep -c . "$IA_STUB/merged.log")" "IA-M2 the periodic sweep merges once"
st="$(ia_rec 171 .status)"
[[ "$st" == verifying || "$st" == "done" ]] || fail "IA-M2 the next tick verifies the merge (got $st)"
pass "IA-M2 a gate pass with running CI stays queued for the periodic sweep"

# IA-M3. review_pending·skipped·관문 꺼짐이면 바로 sweep하지 않는다.
for IA_REPLY in 'auto_merge_review_pending independent_review_error:usage_limit' 'auto_merge_skipped too_many_files:12' off; do
  ia_reset; ia_real_reset
  if [[ "$IA_REPLY" == off ]]; then ia_gate_conf; else ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'; echo "$IA_REPLY" >"$IA_STUB/am-reply"; fi
  ia_mode "$IA_MODE_OK"
  ia_issue 172 alice "" "$ACC"
  ia run >/dev/null 2>&1
  assert_eq 0 "$(ia_am_sweeps)" "IA-M3 no immediate sweep for $IA_REPLY"
done
pass "IA-M3 only auto_merge_queued triggers the immediate sweep"

# IA-W(#1183) 독립 리뷰가 사용량 한도로 대기 중이면 status의 merging 항목에 review_wait {reason, since, resets_at}를 내보인다.
# 값은 그 PR의 auto-merge 대기열 파일에서 읽고 resets_at은 모르면 null이다. 한도 대기가 아니면 필드를 내지 않고, 빈·깨진 대기열 파일이 있어도 status는 실패하지 않는다.
ia_queued 190 'HM_ISSUE_AUTO_MERGE=1'
ia_wait_entry() { # jq 객체 식 — 대기열 파일을 새로 쓴다
  mkdir -p "$IA_DATA/auto-merge"/pending
  jq -cn --arg pr "$IA_PR" "{project:\"acme\",scope:\"issue\",pr:\$pr,head:\"abc\",at:\"2026-12-01T00:00:00Z\"} + ($1)" >"$(ia_am_pfile)"
}
ia_wait_field() { ia status | jq -c --arg k "acme#190" '.merging[] | select(.key == $k) | if has("review_wait") then .review_wait else "none" end'; }
ia_wait_entry '{review_pending:true,review_retries:0,review_error:"usage_limit",review_at:"2026-12-01T00:00:00Z",review_limit_since:"2026-12-01T00:00:00Z",review_reset_at:"2026-12-02T03:00:00Z"}'
assert_eq '{"reason":"usage_limit","resets_at":"2026-12-02T03:00:00Z","since":"2026-12-01T00:00:00Z"}' "$(ia_wait_field | jq -cS .)" "a usage-limit wait shows its reason, first limit time and reset time in status"
assert_eq "merge-queued" "$(ia_rec 190 .status)" "reading the wait keeps the record merge-queued"
ia_wait_entry '{review_pending:true,review_retries:0,review_error:"usage_limit",review_at:"2026-12-01T00:00:00Z",review_limit_since:"2026-12-01T00:00:00Z"}'
assert_eq '{"reason":"usage_limit","resets_at":null,"since":"2026-12-01T00:00:00Z"}' "$(ia_wait_field | jq -cS .)" "an unknown reset time is null"
ia_wait_entry '{review_pending:true,review_retries:1,review_error:"error",review_at:"2026-12-01T00:00:00Z"}'
assert_eq '"none"' "$(ia_wait_field)" "a wait for another error cause shows no review_wait"
ia_wait_entry '{diff_key:"k"}'
assert_eq '"none"' "$(ia_wait_field)" "a plainly queued PR shows no review_wait"
: >"$(ia_am_pfile)"
rc=0; st="$(ia status 2>/dev/null)" || rc=$?
assert_eq "0|none" "$rc|$(jq -c --arg k "acme#190" '.merging[] | select(.key == $k) | if has("review_wait") then .review_wait else "none" end' <<<"$st" | tr -d '"')" "an empty queue file does not fail status"
printf '{broken' >"$(ia_am_pfile)"
rc=0; st="$(ia status 2>/dev/null)" || rc=$?
assert_eq "0|none" "$rc|$(jq -c --arg k "acme#190" '.merging[] | select(.key == $k) | if has("review_wait") then .review_wait else "none" end' <<<"$st" | tr -d '"')" "a broken queue file does not fail status"
assert_eq "merge-queued" "$(ia_rec 190 .status)" "the record stays merge-queued with an unreadable queue file"
pass "IA-W status shows the usage-limit wait of a merge-queued PR"

# PM-6·7(#1337). 병합 후 분류는 이슈 원문 맨 앞의 표시만 본다. Brief가 무엇을 적어도 바뀌지 않는다. 넘긴 값은 실제 auto-merge.sh check로도 본다.
ia_pm_run() { # $1=번호 $2=acceptance(JSON) $3=map(JSON) [$4=runner status] → PM_ACC(--acceptance 값)
  ia_reset
  ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
  ia_mode "$(jq -cn --arg pr "$IA_PR" --arg st "${4:-done}" --argjson acc "$2" --argjson m "$3" '{exit:0, status:$st, pr:$pr, acceptance:$acc, map:$m}')"
  ia_issue "$1" alice "" "$ACC"
  ia run >/dev/null 2>&1
  PM_ACC="$(sed -n 's/.*--acceptance \({.*}\).*/\1/p' "$IA_STUB/am.log")"
}
ia_pm_flags() { jq -r '[.criteria[] | "\(.met):\(.post_merge)"] | join(",")' <<<"$PM_ACC"; }
ia_pm_check() { # 실제 check_issue. base와 head가 같으므로 수용 기준을 지나면 empty_diff다
  "$ROOT/scripts/auto-merge.sh" check --scope issue --repo "$IA_REPO" --base HEAD --head "$(git -C "$IA_REPO" rev-parse HEAD)" --acceptance "$PM_ACC" || true
}
PM_CRIT='["동작한다","(병합 후) 1주 뒤 오류율을 확인한다","  (Post-Merge)   대시보드를 본다"]'
ia_pm_run 210 "$PM_CRIT" '[{"criterion":"동작한다","covered_by":"AM-I1"},{"criterion":"(병합 후) 1주 뒤 오류율을 확인한다","covered_by":"","out_of_scope_reason":"병합 뒤"},{"criterion":"(Post-Merge) 대시보드를 본다","covered_by":"X"}]'
assert_eq "true:false,false:true,false:true" "$(ia_pm_flags)" "PM-6 both markers make a post-merge criterion, even with covered_by"
assert_eq "empty_diff" "$(ia_pm_check)" "PM-6 the real check passes the acceptance conditions"
ia_pm_run 211 "$PM_CRIT" '[]' failed
assert_eq "false:false,false:true,false:true" "$(ia_pm_flags)" "PM-6 the run status does not change the classification"
assert_eq "acceptance_run_failed" "$(ia_pm_check)" "PM-6 an unfinished run is still refused"
ia_pm_run 212 '["동작한다","1주 뒤 확인한다","오류율 (병합 후) 확인","(병합 후 1주) 확인","병합 후 확인","post-merge 확인"]' \
  '[{"criterion":"동작한다","covered_by":"AM-I1"},{"criterion":"1주 뒤 확인한다","covered_by":"","out_of_scope_reason":"(병합 후) 병합 후 확인"},{"criterion":"(병합 후) 1주 뒤 확인한다","covered_by":"(병합 후)"}]'
assert_eq "true:false,false:false,false:false,false:false,false:false,false:false" "$(ia_pm_flags)" "PM-7 the brief and near-miss spellings cannot mark a criterion"
assert_eq "acceptance_unmet:5" "$(ia_pm_check)" "PM-7 unmarked criteria still block"
pass "issue-auto reads the post-merge marker from the issue text only (#1337)"

# PM-8(#1337). 병합 뒤 검증 코멘트(통과·실패)에 병합 후 확인 항목을 목록으로 남긴다. clone·실행 폴더가 없어도 기록에서 읽는다.
PM_MAP='[{"criterion":"동작한다","covered_by":"AM-I1"}]'
PM_MC="abcdef1234567890abcdef1234567890abcdef12"
ia_pm_verify() { # $1=번호 $2=acceptance $3=CI 결론 → PM_FULL(검증 코멘트)
  ia_pm_run "$1" "$2" "$PM_MAP"
  assert_eq merge-queued "$(ia_rec "$1" .status)" "PM-8 issue $1 is merge-queued"
  rm -rf "$IA_STUB/runs"
  ia_conf 'HM_ISSUE_ACTION_REPOS=acme=merge' "HM_AUTO_MERGE_CMD=\"$IA_STUB/auto-merge\"" 'HM_ISSUE_AUTO_MERGE=1' 'HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=0'
  ia_am_record auto_merged "" "$PM_MC"
  printf '[{"status":"completed","conclusion":"%s"}]\n' "$3" >"$IA_STUB/ci-runs.json"
  ia run >/dev/null 2>&1
  PM_FULL="$(cat "$IA_STUB/comments-full.log")"
}
PM_WANT=$'- (병합 후) 1주 뒤 오류율을 확인한다\n- (Post-Merge) 대시보드를 본다'
ia_pm_verify 213 "$PM_CRIT" success
assert_contains "$PM_FULL" "병합 뒤 검증 통과" "PM-8 the pass comment"
assert_contains "$PM_FULL" "### 병합 후 확인 항목" "PM-8 the pass comment has the post-merge section"
assert_contains "$PM_FULL" "아직 확인하지 않았습니다" "PM-8 the section says the items are unchecked"
assert_contains "$PM_FULL" "$PM_WANT" "PM-8 the pass comment lists the marked criteria"
[[ "$PM_FULL" != *"- 동작한다"* ]] || fail "PM-8 a met criterion is not in the post-merge list"
assert_eq '["harness:done"]|1' "$(ia_labels 213)|$(grep -c '^issue close 213 ' "$IA_STUB/gh.log" || true)" "PM-8 the issue is still closed after verification"
ia_pm_verify 214 "$PM_CRIT" failure
assert_contains "$PM_FULL" "병합 뒤 검증 실패" "PM-8 the failure comment"
assert_contains "$PM_FULL" "### 병합 후 확인 항목" "PM-8 the failure comment has the post-merge section"
assert_contains "$PM_FULL" "$PM_WANT" "PM-8 the failure comment lists the marked criteria"
ia_pm_verify 215 '["동작한다"]' success
assert_contains "$PM_FULL" "병합 뒤 검증 통과" "PM-8 the pass comment without post-merge criteria"
[[ "$PM_FULL" != *"병합 후 확인 항목"* ]] || fail "PM-8 no section without post-merge criteria"
# 같은 이슈를 다시 관문에 넣으면 이전 런의 목록을 덮어쓴다.
ia_pm_run 216 "$PM_CRIT" "$PM_MAP"
assert_eq 2 "$(ia_rec 216 '.post_merge_criteria | length')" "PM-8 the record keeps the marked criteria"
ia_mode "$(jq -cn --arg pr "$IA_PR" --argjson m "$PM_MAP" '{exit:0, status:"done", pr:$pr, acceptance:["동작한다"], map:$m}')"
state_tmp="$(jq '.issues["acme#216"].status = "queued"' "$IA_DATA/issue-auto/state.json")"
printf '%s\n' "$state_tmp" >"$IA_DATA/issue-auto/state.json"
ia run >/dev/null 2>&1
assert_eq "2|0" "$(ia_starts)|$(ia_rec 216 '.post_merge_criteria | length')" "PM-8 the next gate call overwrites the list"
# 모두 병합 후라 관문이 거부하면 사람이 볼 안내가 있다.
ia_reset
ia_gate_conf 'HM_ISSUE_AUTO_MERGE=1'
ia_mode "$IA_MODE_OK"
echo 'auto_merge_skipped acceptance_all_post_merge' >"$IA_STUB/am-reply"
ia_issue 217 alice "" "$ACC"
ia run >/dev/null 2>&1
assert_contains "$(cat "$IA_STUB/comments-full.log")" "원인 분류: other — 사람이 볼 것: 모든 수용 기준에 병합 후 표시가 있어" "the refusal explains that every criterion is post-merge"
pass "issue-auto lists post-merge criteria in the verification comment (#1337)"

# PM-10(#1337). 두 스크립트의 표시 규칙은 같은 한 줄이다.
PM_DEF_Q="$(grep 'def post_merge:' "$ROOT/scripts/issue-auto.sh" || true)"
PM_DEF_D="$(grep 'def post_merge:' "$ROOT/templates/workflow-driver/workflow-driver.sh" || true)"
assert_eq 1 "$(grep -c 'def post_merge:' <<<"$PM_DEF_Q" || true)" "PM-10 issue-auto.sh defines post_merge once"
assert_eq "$PM_DEF_Q" "$PM_DEF_D" "PM-10 both scripts share the same post_merge rule"
pass "issue-auto and the driver share one post-merge rule (#1337)"

# 동기화 경쟁(#1335): 병합 쪽 기록(#501)을 sync 도중 다른 쪽이 done으로 끝낸다. $1=기록 JSON
ia_race_merge() {
  ia_reset
  ia_race_front
  ia_issue 501 alice harness:done "$ACC"
  ia_race_record 501 "$1"
}
IA_RACE_QUEUED="$(jq -cn --arg pr "$IA_RACE_PR" '{status:"merge-queued", pr:$pr}')"
IA_RACE_VERIFYING="$(jq -cn --arg pr "$IA_RACE_PR" --arg mc "$IA_RACE_MC" --argjson e "$(date +%s)" \
  '{status:"verifying", pr:$pr, merge_commit:$mc, merged_epoch:$e, post_merge:{}}')"

# B1(#1335) 목록에서는 merge-queued였지만 이미 done인 기록을 auto_merged 기록으로 verifying에 되돌리지 않는다.
ia_race_merge "$IA_RACE_QUEUED"
ia_am_record auto_merged "" "$IA_RACE_MC"
ia_race_hook "$IA_RACE_FRONT" 501 "$(ia_race_done)"
ia sync >/dev/null 2>&1
ia_race_unchanged 501 "done" '["harness:done"]' "B1 merge-queued to done during sync"
assert_eq 0 "$(ia_ev_count auto_merged)" "B1 auto_merged is not logged again"
pass "issue-auto sync does not move a finished record back to verifying"

# (#1335) 같은 경쟁에서 관문 탈락 판정(gate_to_review)도 done을 needs-review로 덮지 않는다.
ia_race_merge "$IA_RACE_QUEUED"
ia_am_record auto_merge_skipped human_activity
ia_race_hook "$IA_RACE_FRONT" 501 "$(ia_race_done)"
ia sync >/dev/null 2>&1
ia_race_unchanged 501 "done" '["harness:done"]' "gate verdict after done"
pass "issue-auto sync does not send a finished record to review on a stale gate verdict"

# C1(#1335) 목록에서는 verifying이었지만 이미 done인 기록은 다시 검증 완료 처리(코멘트·닫기·이벤트)하지 않는다.
ia_race_merge "$IA_RACE_VERIFYING"
ia_race_hook "$IA_RACE_FRONT" 501 "$(ia_race_done)"
ia sync >/dev/null 2>&1
ia_race_unchanged 501 "done" '["harness:done"]' "C1 verifying to done during sync"
pass "issue-auto sync does not verify a record that finished after the list was read"

# (#1335) 병합 커밋 CI를 묻는 동안 done이 되면, 통과 판정도 실패 판정도 그 기록에 쓰지 않는다.
for IA_RACE_CI in success failure; do
  ia_reset
  ia_gate_conf 'HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX=0'
  ia_issue 501 alice harness:done "$ACC"
  ia_race_record 501 "$IA_RACE_VERIFYING"
  printf '[{"status":"completed","conclusion":"%s"}]\n' "$IA_RACE_CI" >"$IA_STUB/ci-runs.json"
  ia_race_hook 'run list --commit *' 501 "$(ia_race_done)"
  ia sync >/dev/null 2>&1
  ia_race_unchanged 501 "done" '["harness:done"]' "done during the CI query ($IA_RACE_CI verdict)"
done
pass "issue-auto sync keeps a record that finished while target CI was read"

finish_tests
