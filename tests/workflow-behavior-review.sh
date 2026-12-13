#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 화면 밖 동작 검증(behavior_checks + behavior_review, #974): 스키마·Brief 절·노드 순서·증거·unverified·수리·옛 그래프·검증기
# 실행: bash tests/run.sh workflow-behavior-review
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-release.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release.sh"

BUG_FIX_GRAPH="$ROOT/templates/fix-bug/references/bug-fix-graph.json"
# behavior_review 노드는 플러그인 scripts/behavior-probe.sh를 쓴다. 테스트는 이 저장소를 플러그인 위치로 준다.
export HM_PLUGIN_ROOT="$ROOT"
br_run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
br_path() { run_state '[.history[].to] | join(";")'; }

# A1: feature·bug-fix Brief 스키마는 behavior_checks를 요구하고 항목 필드가 고정이다. release plan·review 스키마에는 없다.
BR_FIELDS='["command", "expect", "feature_id", "id", "kind", "side_effect_check"]'
new_driver_repo br_schema_feature
driver start --runtime codex --request "add feature"
jq -e --argjson f "$BR_FIELDS" '(.required | index("behavior_checks")) and .properties.behavior_checks.items.additionalProperties == false
  and (.properties.behavior_checks.items.required | sort) == $f and (.properties.behavior_checks.items.properties | keys) == $f
  and .properties.behavior_checks.items.properties.kind.enum == ["http", "cli"]' "$(br_run_dir)/brief-schema.json" >/dev/null \
  || fail "the feature brief schema requires behavior_checks with fixed fields"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" "behavior_checks" "the brief node is asked for behavior checks"
assert_contains "$(<"$FAKE_LOG.brief.prompt")" ".ai-harness/docs/features/" "the brief node is told to name the feature map ID"
new_driver_repo br_schema_auto
with_policy pr-only auto
driver start --runtime codex --request "add feature"
jq -e '(.required | index("behavior_checks")) and .properties.decisions' "$(br_run_dir)/brief-schema.json" >/dev/null \
  || fail "the auto feature brief schema requires behavior_checks"
new_driver_repo br_schema_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
jq -e '(.required | index("behavior_checks")) and .properties.impact' "$(br_run_dir)/brief-schema.json" >/dev/null \
  || fail "the bug-fix brief schema requires behavior_checks"
rel_repo br_schema_release
driver start --runtime codex --workflow release --version 1.3.0
jq -e '(.required | index("behavior_checks")) or .properties.behavior_checks' "$(br_run_dir)/release-plan-schema.json" >/dev/null \
  && fail "the release plan schema has no behavior_checks"
jq -e '(.required | index("behavior_checks")) or .properties.behavior_checks' "$(br_run_dir)/brief-schema.json" >/dev/null \
  && fail "a release run's brief schema has no behavior_checks"
pass "A1: feature and bug-fix brief schemas require behavior_checks; the release plan has none"

# A2·A3: 항목이 있으면 brief.md에 절이 생기고 상태로 옮겨지며, review 뒤 behavior_review가 헬퍼로 증거를 남기고 publish로 간다.
start_and_approve behavior_ok
BR_RUN="$(br_run_dir)"
assert_contains "$(<"$BR_RUN/brief.md")" "## 화면 밖 동작 검증" "the brief shows the behavior checks section"
assert_contains "$(<"$BR_RUN/brief.md")" "app export --out orders.csv" "the section lists the entry command"
assert_contains "$(<"$BR_RUN/brief.md")" "F-EXPORT" "the section names the feature map ID"
assert_eq "1" "$(run_state '.behavior_checks | length')" "the approved behavior checks move into the run state"
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "a run with behavior checks reaches done only through a verified behavior_review"
assert_contains "$(br_path)" "review;behavior_review;publish" "behavior_review runs between review and publish"
assert_contains "$(<"$FAKE_LOG")" "behavior_review workspace-write schema=yes net=yes add-dir=yes" "behavior_review may run commands and reach loopback; the fingerprint keeps the repository unchanged"
for f in export/command.txt export/stdout export/stderr export/exit_code export.stored/stdout; do assert_file "$BR_RUN/behavior-review-0/$f"; done
assert_eq "0" "$(<"$BR_RUN/behavior-review-0/export/exit_code")" "the helper recorded the exit code"
assert_contains "$DRIVER_OUT" "behavior: verified" "the outcome reports the behavior verification"
assert_eq "?? feature.txt" "$(git -C "$DRIVER_REPO" status --porcelain)" "behavior_review leaves the working tree as deliver left it"
BR_PROMPT="$(<"$FAKE_LOG.behavior_review.prompt")"
assert_contains "$BR_PROMPT" "Behavior probe helper: $ROOT/scripts/behavior-probe.sh" "the prompt names the helper by its absolute path"
for item in ".ai-harness/docs/ui.md" "Doctor" "Do not edit, create, or delete any file in the repository" "loopback" "app export --out orders.csv" "$BR_RUN/behavior-review-0" "no process group of a server"; do
  assert_contains "$BR_PROMPT" "$item" "behavior_review prompt covers: $item"
done
pass "A2·A3: behavior checks are shown, approved into state, and driven with evidence before publish"

# ui.md의 앱 실행·Doctor·시드 핸들 절은 behavior_review 프롬프트에 그대로 실린다. 다른 절은 싣지 않는다.
new_driver_repo behavior_uimd
mkdir -p "$DRIVER_REPO/.ai-harness/docs"
printf '# UI\n\n## 화면\n\nscreen-list-974\n\n## 앱 실행\n\nstart-cmd-974\n\n## Doctor\n\ndoctor-cmd-974\n\n## 시드 핸들\n\nseed-cmd-974\n' >"$DRIVER_REPO/.ai-harness/docs/ui.md"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m ui-doc
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
BR_PROMPT="$(<"$FAKE_LOG.behavior_review.prompt")"
for item in start-cmd-974 doctor-cmd-974 seed-cmd-974; do assert_contains "$BR_PROMPT" "$item" "the prompt carries the ui.md section: $item"; done
[[ "$BR_PROMPT" != *screen-list-974* ]] || fail "the prompt carries only the app-run, Doctor, and seed sections of ui.md"
pass "behavior_review carries the app-run, Doctor, and seed sections of ui.md"

# A4: 화면 시나리오도 있으면 behavior_review 다음 ui_review를 거쳐 publish한다.
start_and_approve behavior_ui
assert_eq "0:done:verified:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status):$(run_state .ui_review.status)" "both verifications pass"
assert_contains "$(br_path)" "review;behavior_review;ui_review;publish" "behavior_review runs before ui_review"
pass "A4: behavior_review comes before ui_review when both are needed"

# A5: 몰지 못했거나, verified라면서 기록·증거가 빠졌거나, 헬퍼가 없으면 done이 아니라 user_decision(unverified)이다.
start_and_approve behavior_unverified
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "behavior that could not be driven is never done"
assert_contains "$DRIVER_OUT" "implementation done, behavior unverified" "the outcome separates implementation from behavior verification"
assert_contains "$(run_state '.findings | join(";")')" "behavior-review-0" "the findings name the evidence directory"
assert_eq "null" "$(run_state .publish)" "nothing is published"
start_and_approve behavior_hollow
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "verified without a record per check is not evidence"
assert_contains "$(run_state '.findings | join(";")')" "export: no record" "the finding names the check without a record"
start_and_approve behavior_fake_evidence
assert_eq "20:unverified" "$DRIVER_RC:$(run_state .behavior_review.status)" "an evidence file named but missing is not evidence"
assert_contains "$(run_state '.findings | join(";")')" "export/response.body: missing" "the finding names the missing evidence path"
assert_contains "$(run_state '.findings | join(";")')" "export: no side effect observed" "a side effect check without an observation is a gap"
BR_EMPTY_PLUGIN="$TEST_TMP/empty-plugin"
mkdir -p "$BR_EMPTY_PLUGIN"
HM_PLUGIN_ROOT="$BR_EMPTY_PLUGIN"
start_and_approve behavior_nohelper
HM_PLUGIN_ROOT="$ROOT"
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "without the helper the behavior is unverified"
assert_contains "$(run_state '.findings | join(";")')" "$BR_EMPTY_PLUGIN/scripts/behavior-probe.sh" "the finding names the helper path that was missing"
grep -q '^behavior_review ' "$FAKE_LOG" && fail "no behavior_review session starts without the helper"
pass "A5: unverified, hollow, missing evidence, or a missing helper ends at user_decision as unverified"

# A6: blocking이 있으면 repair로 가고, 다음 review 뒤 behavior_review를 다시 탄다.
start_and_approve behavior_issues_once
assert_eq "0:done:1" "$DRIVER_RC:$(run_state .status):$(run_state .attempts)" "a blocking behavior issue goes through repair and re-verification"
assert_contains "$(br_path)" "review;behavior_review;repair;review;behavior_review;publish" "after repair the change is reviewed and driven again"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "exits 1 on an empty order list" "repair receives the behavior finding"
assert_file "$(br_run_dir)/behavior-review-1/export/exit_code"
pass "A6: a blocking behavior issue is repaired and verified again"

# A7: behavior_review가 없는 옛 그래프에 behavior_checks가 있으면 publish하지 않고 사람에게 넘긴다.
new_driver_repo behavior_legacy
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
jq 'del(.nodes.behavior_review) | .transitions |= map(select(.from != "behavior_review" and .to != "behavior_review"))' \
  "$FEATURE_GRAPH" >"$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m graph
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "behavior checks on a graph without behavior_review are never done"
assert_contains "$DRIVER_OUT" "behavior unverified" "the outcome says the behavior was not verified"
assert_contains "$DRIVER_OUT" "/harness-init --sync" "the outcome says how to add the node"
assert_eq "null" "$(run_state .publish)" "nothing is published"
pass "A7: a legacy graph with behavior checks goes to a person"

# A8: behavior_checks가 비면 노드 순서가 예전과 같다.
start_and_approve ok
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run without behavior checks still reaches done"
assert_contains "$(br_path)" "review;publish" "review goes straight to publish"
[[ "$(br_path)" != *behavior_review* ]] || fail "a run without behavior checks never visits behavior_review"
assert_eq "null" "$(run_state .behavior_review)" "no behavior_review result is recorded"
[[ "$DRIVER_OUT" != *"behavior:"* ]] || fail "the outcome says nothing about behavior verification"
start_and_approve ui_ok
assert_contains "$(br_path)" "review;ui_review;publish" "a UI run keeps review -> ui_review -> publish"
pass "A8: runs without behavior checks keep their node order"

# bug-fix도 같은 출구를 탄다.
# 승인 전 reproduce가 Bash를 쓰므로 대화 승인 대신 터미널 approve로 승인한다(#894).
new_driver_repo behavior_bug
driver start --workflow bug-fix --runtime codex --request "total ignores tax"
driver_tty_approve
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "a bug fix with behavior checks goes through behavior_review"
assert_contains "$(br_path)" "review;behavior_review;publish" "the bug-fix graph routes review through behavior_review"
pass "bug-fix runs drive behavior checks too"

# A9: 검증기는 behavior_review 노드를 선택 노드로 검사한다. 원본·생성 사본은 통과하고, 출구가 빠지거나 쓸 수 있으면 거부한다.
BR_BAD="$TEST_TMP/behavior-graph.json"
for pair in "feature:$FEATURE_GRAPH" "bug-fix:$BUG_FIX_GRAPH"; do
  validator="$ROOT/scripts/validate-${pair%%:*}-graph.sh"
  graph="${pair#*:}"
  bash "$validator" "$graph" >/dev/null || fail "$(basename "$graph") with behavior_review is valid"
  jq -e '.nodes.behavior_review | del(.actor) == {"write": false, "network": true, "commands": true, "output": "behavior_review_report"}' "$graph" >/dev/null \
    || fail "$(basename "$graph") declares behavior_review as a read-only node that may run commands on loopback"
  jq 'del(.nodes.behavior_review) | .transitions |= map(select(.from != "behavior_review" and .to != "behavior_review"))' "$graph" >"$BR_BAD"
  bash "$validator" "$BR_BAD" >/dev/null || fail "$(basename "$graph") without behavior_review stays valid for unsynced projects"
  jq 'del(.transitions[] | select(.from == "behavior_review" and .when == "behavior_unverified"))' "$graph" >"$BR_BAD"
  bash "$validator" "$BR_BAD" >/dev/null 2>&1 && fail "$(basename "$graph") without the behavior_unverified exit is invalid"
  jq '.nodes.behavior_review.write = true' "$graph" >"$BR_BAD"
  bash "$validator" "$BR_BAD" >/dev/null 2>&1 && fail "$(basename "$graph") whose behavior_review can write is invalid"
  jq '.transitions += [{"from": "behavior_review", "to": "publish", "when": "behavior_unverified_but_ship"}]' "$graph" >"$BR_BAD"
  bash "$validator" "$BR_BAD" >/dev/null 2>&1 && fail "$(basename "$graph") with a second behavior_review exit to publish is invalid"
  jq '.invariants |= map(select(test("behavior_review") | not))' "$graph" >"$BR_BAD"
  bash "$validator" "$BR_BAD" >/dev/null 2>&1 && fail "$(basename "$graph") without the behavior_review invariant is invalid"
done
cmp -s "$FEATURE_GRAPH" "$ROOT/.ai-harness/workflows/feature-delivery-graph.json" || fail "the generated feature graph copy matches the template"
cmp -s "$BUG_FIX_GRAPH" "$ROOT/.ai-harness/workflows/bug-fix-graph.json" || fail "the generated bug-fix graph copy matches the template"
pass "A9: the validators check behavior_review and both graphs pass"

# #1153: verified인데 evidence 경로만 증거 폴더에 없으면(파일명 오기) 같은 노드를 한 번 더 부르고, 틀리면 가까운 실제 파일을 붙여 user_decision으로 보낸다.
# #1156: mktemp 임시 접미어가 붙어 남은 파일(runs-before.txt.sLDH)은 다시 묻지 않고 러너가 적힌 이름으로 rename해 통과시킨다.
# 앞 블록이 같은 시나리오로 남긴 저장소·런·fake 마커($FAKE_LOG.*)를 지워 새 런으로 시작한다(남은 런이 있으면 start가 그 런을 이어 쓰려 한다).
br_fresh() { rm -rf "$DRIVER_TMP/repo-$1" "$DRIVER_TMP/runs/repo-$1-"* "$DRIVER_TMP/$1.log."*; }
start_and_approve behavior_misnamed_once
assert_eq "1" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "a temporary-suffix evidence file needs no second behavior_review"
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "the renamed evidence ends verified"
assert_file "$(br_run_dir)/behavior-review-0/runs-before.txt"
assert_not_file "$(br_run_dir)/behavior-review-0/runs-before.txt.sLDH"
assert_contains "$(<"$(br_run_dir)/progress.log")" "runs-before.txt.sLDH" "the rename is logged"
BR_RETRY_PROMPT="$(<"$FAKE_LOG.behavior_review.prompt")"
for item in "behavior-probe.sh" "final name" "temporary suffix" "a non-empty directory"; do
  assert_contains "$BR_RETRY_PROMPT" "$item" "the behavior_review prompt covers: $item"
done
start_and_approve behavior_misnamed_hard_once
assert_eq "2" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "a missing evidence path calls behavior_review once more"
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "the corrected evidence record ends verified"
assert_contains "$(br_path)" "behavior_review;publish" "the retried behavior_review goes on to publish"
assert_not_file "$(br_run_dir)/behavior-review-0.evidence-feedback"
assert_contains "$(<"$FAKE_LOG.behavior_review.prompt")" "export-run.txt" "the retry prompt lists the files that exist"
br_fresh behavior_fake_evidence
start_and_approve behavior_fake_evidence
assert_eq "2" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "evidence that stays missing is retried only once"
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "evidence missing after the retry goes to a person"
assert_contains "$(run_state '.findings | join(";")')" "export/response.body: missing" "the finding names the missing path after the retry"
assert_contains "$(run_state '.findings | join(";")')" "no file with the same prefix" "the finding says no file shares the prefix"
br_fresh behavior_ok
start_and_approve behavior_ok
assert_eq "1" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "complete evidence needs no retry"
assert_not_file "$(br_run_dir)/behavior-review-0.evidence-feedback"
br_fresh behavior_misnamed_hard_once
new_driver_repo behavior_misnamed_hard_once
jq '.limits.max_behavior_evidence_retries = 0' "$FEATURE_GRAPH" >"$TEST_TMP/behavior-nolimit-graph.json"
mkdir -p "$DRIVER_REPO/.ai-harness/workflows"
cp "$TEST_TMP/behavior-nolimit-graph.json" "$DRIVER_REPO/.ai-harness/workflows/feature-delivery-graph.json"
git -C "$DRIVER_REPO" add .ai-harness && git -C "$DRIVER_REPO" commit -q -m graph
driver start --runtime codex --request "add feature"
say_in_claude "승인"
driver resume
assert_eq "1" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "a graph retry limit of 0 never retries"
assert_eq "20:user_decision" "$DRIVER_RC:$(run_state .status)" "without a retry the missing evidence goes to a person"
assert_contains "$(run_state '.findings | join(";")')" "export-output.txt: missing (no file with the same prefix)" "the finding names the missing file"
pass "#1153·#1156: temporary suffixes are renamed; other missing evidence paths are retried within the graph limit, then handed over"

# #1156: 증거로 적은 경로가 증거 폴더 안의 비어 있지 않은 폴더면 통과다. 빈 폴더는 구분된 사유로 막는다.
start_and_approve behavior_dir_evidence
assert_eq "1" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "a directory of evidence needs no retry"
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "a non-empty evidence directory is evidence"
start_and_approve behavior_empty_dir
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "an empty directory is not evidence"
assert_contains "$(run_state '.findings | join(";")')" "export: export: empty directory" "the finding says the directory is empty"
pass "#1156: a non-empty evidence directory passes; an empty one is a distinct gap"

# #1156: 헬퍼 기록(command·stdout·exit_code)이 다 있는 검사는 없는 경로 하나 때문에 사람에게 넘기지 않는다. 빠진 경로는 요약에 남긴다.
# 증거 폴더 밖·.. 경로는 기록이 있어도 지금처럼 막는다.
start_and_approve behavior_extra_missing
assert_eq "1" "$(grep -c '^behavior_review ' "$FAKE_LOG")" "a complete helper record needs no retry for one extra missing path"
assert_eq "0:done:verified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "a complete helper record is evidence"
assert_contains "$(run_state .behavior_review.summary)" "notes.txt" "the summary names the ignored missing path"
start_and_approve behavior_outside
assert_eq "20:user_decision:unverified" "$DRIVER_RC:$(run_state .status):$(run_state .behavior_review.status)" "a path outside the evidence directory still blocks"
assert_contains "$(run_state '.findings | join(";")')" "../state.json: not a path inside the evidence directory" "the finding names the outside path"
pass "#1156: a complete helper record outweighs one missing path; outside paths still block"

finish_tests
