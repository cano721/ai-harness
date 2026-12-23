#!/usr/bin/env bash
# 회귀 테스트 — 릴리스 판정(#1327): scripts/release-auto.sh run|judge|status|configure. 모델 답의 해석은 tests/release-auto-model.sh, 과거 대조(backtest)는 tests/release-auto-backtest.sh가 본다.
# 미릴리스 구간·CI·조각은 스크립트가, 결함·완결성은 (가짜) 모델이 판정하고 결과를 runs.jsonl에만 남기는지 본다.
# 로컬 bare 원격과 tests/fixtures/release-auto의 가짜 gh·claude만 쓴다 — 실제 GitHub·모델·사용자 설정에 닿지 않는다.
# 보드 화면·API는 tests/board-release.sh가 본다.
# 실행: bash tests/run.sh release-auto
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# shellcheck source=tests/lib-release-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release-auto.sh"

# C1. 전체 스위치가 없거나 0이면 저장소 조회·gh·claude·기록 없이 끝난다.
ra_new c1
for sw in "" 0; do
  RA_ENV=(HM_RELEASE_AUTO="$sw" HM_RELEASE_AUTO_REPOS=acme=judge HM_RELEASE_AUTO_REPOS_CMD="touch $RA_DIR/looked")
  ra run
  assert_eq "0|" "$RA_RC|$RA_OUT" "run with the switch '$sw' ends quietly"
  ra judge --project acme
  assert_eq 0 "$RA_RC" "judge with the switch '$sw' ends"
  assert_contains "$RA_OUT" "꺼져" "judge says the switch is off"
done
assert_eq "0|0" "$(ghs)|$(models)" "a switched-off run calls neither gh nor claude"
assert_not_file "$RA_RUNS"
assert_not_file "$RA_DIR/looked"
ra bogus
assert_eq 2 "$RA_RC" "an unknown subcommand is a usage error"
ra judge
assert_eq 2 "$RA_RC" "judge needs --project"
pass "release-auto does nothing while the switch is off"

# C2. 고른 저장소가 없거나, 목록에 없거나, 태그 방식 릴리스가 아니면 판정하지 않는다.
ra_new c2
for repos in "" "other=judge" "acme=off"; do
  RA_ENV=(HM_RELEASE_AUTO=1 HM_RELEASE_AUTO_REPOS="$repos"); ra run
  assert_eq 0 "$RA_RC" "run ends for the list '$repos'"
done
RA_ENV=(HM_RELEASE_AUTO=1 HM_RELEASE_AUTO_REPOS=acme=judge)
jq -c '.manifest.release_policy.flow = "branch"' "$RA_DIR/repos.jsonl" >"$RA_DIR/r2" && mv "$RA_DIR/r2" "$RA_DIR/repos.jsonl"
ra run
assert_contains "$RA_OUT" "태그 방식" "a repository without tag releases says why it is skipped"
assert_eq "0|0" "$(ghs)|$(models)" "skipped repositories call neither gh nor claude"
assert_not_file "$RA_RUNS"
pass "release-auto judges only listed repositories with tag releases"

# C3. release 단계는 아직 없어 안내를 남기고 judge로 판정한다. 모르는 값은 안내 뒤 건너뛴다. 같은 키는 마지막 값이다.
ra_new c3
RA_ENV=(HM_RELEASE_AUTO=1 HM_RELEASE_AUTO_REPOS="acme=jugde"); ra run
assert_contains "$RA_OUT" "jugde" "an unknown stage is named in the notice"
assert_eq "0|0" "$RA_RC|$(models)" "an unknown stage is skipped"
RA_ENV=(HM_RELEASE_AUTO=1 HM_RELEASE_AUTO_REPOS="acme=jugde, acme=release"); ra run
assert_contains "$RA_OUT" "판정만" "the release stage says it only judges"
assert_eq "ship" "$(last .verdict)" "the release stage is treated as judge"
pass "release-auto treats release as judge and skips unknown stages"

# C4·C8. CI와 조각은 스크립트가 정하고, 정기 실행은 결과가 정해진 구간에 모델을 부르지 않는다.
ra_new c4
ci "$CI_FAIL"; ra run
assert_eq "hold|failed|ci_failed|0" "$(last '"\(.verdict)|\(.ci)|\([.reasons[].code] | join(","))"')|$(models)" "failed CI holds without a model call ($RA_OUT)"
ci "$CI_RUN"; ra run
assert_eq "hold|pending|ci_pending|0" "$(last '"\(.verdict)|\(.ci)|\([.reasons[].code] | join(","))"')|$(models)" "running CI holds without a model call"
touch "$RA_STUB/ci.fail"; ra run
assert_eq "needs_human|unknown|0" "$(last '"\(.verdict)|\(.ci)"')|$(models)" "an unreadable CI needs a human"
rm "$RA_STUB/ci.fail"; ci '[]'; ra run
assert_eq "needs_human|none|1" "$(last '"\(.verdict)|\(.ci)"')|$(models)" "a commit without CI runs needs a human even when the model finds nothing"
grep -q -- "--commit $RA_SHA" "$RA_STUB/gh.log" || fail "CI is read for the source commit only ($(cat "$RA_STUB/gh.log"))"
ra_new c4b
touch "$RA_STUB/refs.fail"; ra run
assert_eq "needs_human|refs_unavailable|0" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "unreadable PRs and issues need a human"
rm "$RA_STUB/refs.fail"; ra run
assert_eq "ship|1" "$(last .verdict)|$(models)" "the next run judges once GitHub answers"
ra_new c4c
git -C "$RA_REPO" rm -q -r changelog.d && git -C "$RA_REPO" commit -q -m "chore: drop fragments" && git -C "$RA_REPO" push -q origin develop
ra run
assert_eq "hold|no_fragments|0" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "a range without fragments holds"
git -C "$RA_DIR/origin.git" tag v1.2.0 develop
ra run
assert_eq "hold|no_changes|v1.2.0|0" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))|\(.tag)"')|$(models)" "nothing after the latest tag holds"
# 조각 없이 CHANGELOG의 Unreleased에 직접 적은 항목도 사용자에게 보이는 변화로 센다.
printf '# Changelog\n\n## Unreleased\n\n### 버그 수정\n\n- **직접 적음**\n\n## v1.1.0\n' >"$RA_REPO/CHANGELOG.md"
push_change app.txt six "fix: direct"
ra run
assert_eq "ship|1" "$(last .verdict)|$(models)" "an entry added under Unreleased counts ($RA_OUT)"
pass "release-auto lets CI state and fragments decide before the model"

# C13. main → develop 동기화 전이라 develop에 이미 나간 조각이 남아 있어도 미릴리스로 세지 않는다.
ra_new c13
ra run
assert_eq "1|1|v1.1.0|$RA_SHORT" "$(last '"\(.commits)|\(.fragments)|\(.tag)|\(.changes[0].id)"')" "only the change after the release snapshot is counted"
assert_eq "21-c.md" "$(ls "$RA_STUB/input.1/fragments")" "released fragments are not handed to the model"
# 얕은 체크아웃에서도 구간을 같게 센다.
ra_new c13-shallow
git clone -q --depth 1 -b develop "file://$RA_DIR/origin.git" "$RA_DIR/shallow"
jq -c --arg r "$RA_DIR/shallow" '.repo = $r' "$RA_DIR/repos.jsonl" >"$RA_DIR/r2" && mv "$RA_DIR/r2" "$RA_DIR/repos.jsonl"
ra run
assert_eq "1|v1.1.0|ship" "$(last '"\(.commits)|\(.tag)|\(.verdict)"')" "a shallow checkout gives the same range ($RA_OUT)"
pass "release-auto does not count fragments that already shipped"

# C5. '업데이트 후 해야 할 일'이 있으면 모델이 문제없다고 해도 사람이 본다.
ra_new c5
push_change app.txt six "feat: migrate (#22)" 22-d.md "업데이트 후 해야 할 일"
ra run
assert_eq "needs_human|update_action|1" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "a required user action needs a human"
pass "release-auto sends required user actions to a human"

# C7. 같은 커밋·CI로는 한 번만 부른다. 중간에 다른 CI 상태를 거쳐도 앞선 답을 다시 쓴다. SHA가 바뀌거나 --force면 다시 부른다.
ra_new c7
ra run; ra run
assert_eq "ship|1|1" "$(last .verdict)|$(models)|$(lines "$RA_RUNS")" "a second run neither calls the model nor adds a record"
ci "$CI_RUN"; ra run
assert_eq "hold|1" "$(last .verdict)|$(models)" "a rerun of CI holds"
rm "$RA_STUB/ci.json"; ra run
assert_eq "ship|1|3|true" "$(last .verdict)|$(models)|$(lines "$RA_RUNS")|$(last .model.reused)" "the earlier answer for the same commit and CI is reused"
ci '[]'; ra run
assert_eq "needs_human|2" "$(last .verdict)|$(models)" "another CI state asks the model again"
rm "$RA_STUB/ci.json"
ra judge --project acme --force
assert_eq "0|ship|3" "$RA_RC|$(last .verdict)|$(models)" "--force asks again"
push_change app.txt six "feat: more (#22)" 22-d.md "새 기능"
ra run
assert_eq "ship|2|4" "$(last '"\(.verdict)|\(.commits)"')|$(models)" "a new commit asks again"
# 사용량 한도 휴지 중이면 부르지도 남기지도 않는다.
push_change app.txt seven "feat: again (#23)" 23-e.md "새 기능"
mkdir -p "$RA_DATA/harvest-auto"
jq -cn '{at: (now | todate), event: "finished", reason: "usage_limit"}' >"$RA_DATA/harvest-auto/runs.jsonl"
n="$(lines "$RA_RUNS")"; ra run
assert_eq "4|$n" "$(models)|$(lines "$RA_RUNS")" "a usage pause leaves no call and no record"
pass "release-auto asks the model once per commit and CI state"

# 정기 실행은 저장소마다 간격(기본 24시간)에 한 번만 모델을 부른다. 미룬 커밋은 보류로 남고, 직접 부른 judge는 기다리지 않는다.
ra_new interval
RA_ENV+=(HM_RELEASE_AUTO_INTERVAL_HOURS=)
ra run
push_change app.txt six "feat: more (#22)" 22-d.md "새 기능"
ra run; ra run
assert_eq "hold|model_deferred|1|2" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)|$(lines "$RA_RUNS")" "a new commit within a day waits without a model call ($RA_OUT)"
assert_eq "$(git -C "$RA_REPO" rev-parse develop)" "$(last .source_sha)" "the waiting record names the new commit"
jq -c '.at = (now - 90000 | todate)' "$RA_RUNS" >"$RA_DIR/r2" && mv "$RA_DIR/r2" "$RA_RUNS"
ra run
assert_eq "ship|2" "$(last .verdict)|$(models)" "a day later the waiting commit is judged"
push_change app.txt seven "feat: again (#23)" 23-e.md "새 기능"
ra judge --project acme
assert_eq "ship|3" "$(last .verdict)|$(models)" "a judge asked by hand does not wait"
push_change app.txt eight "feat: last (#24)" 24-f.md "새 기능"
RA_ENV+=(HM_RELEASE_AUTO_INTERVAL_HOURS=0); ra run
assert_eq "ship|4" "$(last .verdict)|$(models)" "an interval of 0 lifts the limit"
pass "release-auto limits scheduled model calls per repository"

# 모델에 다 넘기지 못한 구간은 릴리스 가능이 되지 않는다. 앞선 답을 다시 쓸 때도 같다.
ra_new over
push_change app.txt six "feat: many $(seq -f '#%g' -s ' ' 100 185)" 22-d.md "새 기능"
ra run
assert_eq "needs_human|refs_over_limit|1" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "dropped references need a human ($RA_OUT)"
assert_eq "관련 PR·이슈 7건" "$(last '.excluded[] | select(.what == "over_limit") | .ref')" "the record says how many were dropped"
ci "$CI_RUN"; ra run; rm "$RA_STUB/ci.json"; ra run
assert_eq "needs_human|refs_over_limit|1" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "a reused answer keeps the reason"
# 첫 단계가 상한을 꽉 채우면 언급한 이슈를 하나도 더 읽지 않는다.
ra_new full
push_change app.txt six "feat: many $(seq -f '#%g' -s ' ' 100 178)" 22-d.md "새 기능"
jq -n '{"21": {__typename: "Issue", number: 21, title: "t", body: "b", createdAt: "2026-11-11T00:00:00Z", lastEditedAt: null, comments: {pageInfo: {hasNextPage: false}, nodes: []}, renames: {nodes: []},
  crossrefs: {nodes: [{createdAt: "2026-11-11T00:00:00Z", source: {__typename: "Issue", number: 900, repository: {nameWithOwner: "acme/svc"}}}]}}}' >"$RA_STUB/refs.json"
ra run
assert_eq "needs_human|refs_over_limit" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')" "a mention past the limit needs a human"
grep -q 'n900: ' "$RA_STUB/gh.log" && fail "a dropped mention is not read"
pass "release-auto never ships on references it did not read"

# 병합 커밋에서만 생긴 변경도 모델이 본다. 그대로 합친 병합은 세지 않는다.
ra_new merge
git -C "$RA_REPO" checkout -q -b side develop~1
echo side >"$RA_REPO/side.txt"; git -C "$RA_REPO" add -A; git -C "$RA_REPO" commit -q -m "feat: side (#25)"
git -C "$RA_REPO" checkout -q develop
git -C "$RA_REPO" merge -q --no-ff -m "Merge side" side; git -C "$RA_REPO" push -q origin develop
ra run
assert_eq "2" "$(last .commits)" "a clean merge is not a change of its own"
git -C "$RA_REPO" checkout -q -b side2 develop~1
echo side2 >"$RA_REPO/side2.txt"; git -C "$RA_REPO" add -A; git -C "$RA_REPO" commit -q -m "feat: side2 (#26)"
git -C "$RA_REPO" checkout -q develop
git -C "$RA_REPO" merge -q --no-ff --no-commit side2; echo evil >"$RA_REPO/evil.txt"; git -C "$RA_REPO" add -A
git -C "$RA_REPO" commit -q -m "Merge side2"; git -C "$RA_REPO" push -q origin develop
ra run
id="$(git -C "$RA_REPO" rev-parse develop)"; id="${id:0:12}"
assert_eq "4|true" "$(last "\"\(.commits)|\(any(.changes[]; .id == \"$id\"))\"")" "a merge with its own change is judged"
assert_contains "$(cat "$RA_STUB/input.2/diffs/$id.patch")" "evil" "the merge's own change is handed over"
assert_eq '["evil.txt"]' "$(jq -c --arg i "$id" '.[] | select(.id == $i) | .files' "$RA_STUB/input.2/commits.json")" "only the merge's own files are listed"
pass "release-auto hands over changes made only in merge commits"

# C9. 기록에 근거가 모두 있고, 사용자 저장소·원격·GitHub에 쓰지 않는다. 모델은 읽기 도구만 받고 데이터 파일을 따로 받는다.
ra_new c9
printf '%s\n' 'map(.summary = "token=abcdef1234567890 확인" | .evidence = [{kind: "file", ref: "app.txt", note: "x"}, {kind: "pr", ref: "#21", note: "y"}])' >"$RA_STUB/answer.jq"
jq -n '{"21": {__typename: "Issue", number: 21, title: "가져오기", body: "BODY-21", createdAt: "2026-11-11T00:00:00Z", lastEditedAt: null, state: "OPEN",
  comments: {pageInfo: {hasNextPage: false}, nodes: [{body: "COMMENT-21", createdAt: "2026-11-11T01:00:00Z", lastEditedAt: null}]}, renames: {nodes: []}, crossrefs: {nodes: []}}}' >"$RA_STUB/refs.json"
before="$(refs_of)"
ra run
assert_eq "$before" "$(refs_of)" "the user repository and the remote are unchanged"
assert_eq "true|acme|$RA_SHA|v1.1.0|ship|$RA_SHORT|app.txt,#21" \
  "$(last '"\(.at | test("^[0-9-]+T[0-9:]+Z$"))|\(.project)|\(.source_sha)|\(.tag)|\(.verdict)|\(.changes[0].id)|\([.changes[0].evidence[].ref] | join(","))"')" "a record carries the evidence"
assert_eq "0.25" "$(last .model.cost_usd)" "a record carries the cost"
[[ "$(cat "$RA_RUNS")" != *abcdef1234567890* ]] || fail "secrets are masked before a record is written"
grep -vE '^(run list|api graphql) ' "$RA_STUB/gh.log" && fail "only read calls reach gh"
grep -qi mutation "$RA_STUB/gh.log" && fail "no GraphQL mutation"
args="$(cat "$RA_STUB/claude.log")"
for want in "--no-session-persistence" "--permission-mode dontAsk" "--allowedTools Read Grep Glob" "--json-schema"; do assert_contains "$args" "$want" "the model call has $want"; done
assert_contains "${args#*--disallowedTools}" "Bash WebFetch WebSearch" "the model cannot run commands or use the web"
input="$(cat "$RA_STUB"/input.1/refs/*)"
assert_contains "$input" "BODY-21" "the issue body is handed over"
assert_contains "$input" "COMMENT-21" "the comments are handed over"
[[ "$input" != *OPEN* ]] || fail "the open or closed state is not handed over"
assert_contains "$(cat "$RA_STUB/input.1/diffs/$RA_SHORT.patch")" "+five" "each commit has its diff"
assert_contains "$(cat "$RA_STUB/tree.1")" "app.txt" "the model works in a checkout of the judged commit"
[[ "$(cat "$RA_STUB/cwd.1")" != "$RA_REPO"* ]] || fail "the model does not work in the user repository"
assert_eq "" "$(find "$RA_DIR/tmp" -mindepth 1 -maxdepth 1)" "temporary folders are removed"
pass "release-auto records evidence and writes nowhere else"

# C10. HM_RELEASE_AUTO만 켜도 정기 실행의 sweep에서 판정하고, 끄면 다음 회차부터 돌지 않는다.
ra_new c10
due() {
  env HOME="$RA_DIR/home" TMPDIR="$RA_DIR/tmp" PATH="$RA_FX/bin:$PATH" HARNESS_METRICS_DIR="$RA_DATA" RA_STUB_DIR="$RA_STUB" HARNESS_CLAUDE_PROJECTS_DIR="$RA_DIR/projects" \
    HARNESS_CODEX_SESSIONS_DIR="$RA_DIR/codex" HM_RELEASE_AUTO_REPOS_CMD="cat $RA_DIR/repos.jsonl" HM_RELEASE_AUTO="$1" HM_RELEASE_AUTO_REPOS=acme=judge \
    HM_BACKFILL_INTERVAL_HOURS='' HM_AUTO_INTERVAL_MINUTES=10 HM_BACKFILL_FOREGROUND=1 bash "$ROOT/scripts/backfill-due.sh" >/dev/null 2>&1 || true
}
due 1
assert_eq "1|ship" "$(models)|$(last .verdict)" "the scheduled run judges with only HM_RELEASE_AUTO on"
push_change app.txt six "feat: more (#22)" 22-d.md "새 기능"
rm -f "$RA_DATA/.auto-tick-at" "$RA_DATA/health.json"
due 0
assert_eq "1" "$(models)" "a switched-off judge does not run on the next tick"
pass "scheduled runs include the release judge"

# C11. configure는 두 키만 바꾸고 다른 줄·주석·권한을 둔다. 틀린 값은 거부하고 파일을 그대로 둔다.
ra_new c11
RA_ENV=()
printf '# keep\nHM_DIGEST=0\nHM_RELEASE_AUTO_REPOS="other=release"\nOTHER=x\n' >"$RA_DATA/config"; chmod 640 "$RA_DATA/config"
ra configure --on --repo acme=judge
assert_eq 0 "$RA_RC" "configure works ($RA_OUT)"
assert_eq "$(printf '# keep\nHM_DIGEST=0\nOTHER=x\nHM_RELEASE_AUTO="1"\nHM_RELEASE_AUTO_REPOS="other=release,acme=judge"')" "$(cat "$RA_DATA/config")" "only the two keys change"
assert_eq 640 "$(filemode "$RA_DATA/config")" "the file mode is kept"
ra status
assert_contains "$RA_OUT" "켜짐" "status shows the switch"
assert_contains "$RA_OUT" "acme=judge" "status shows the repository"
ra status --json
assert_eq "true|judge" "$(jq -r '"\(.on)|\(.repos.acme)"' <<<"$RA_OUT")" "status --json is machine readable"
before="$(cat "$RA_DATA/config")"
for bad in "acme=ship" "a b=judge" "acme" "acme=release"; do ra configure --repo "$bad"; assert_eq 2 "$RA_RC" "configure rejects '$bad'"; done
assert_eq "$before" "$(cat "$RA_DATA/config")" "a rejected value leaves the file alone"
ra configure --off --repo acme=off
assert_eq "$(printf '# keep\nHM_DIGEST=0\nOTHER=x\nHM_RELEASE_AUTO_REPOS="other=release"')" "$(cat "$RA_DATA/config")" "off removes the settings"
pass "release-auto configure changes only its own two keys"

# 조각·CHANGELOG가 파이프 버퍼(64KB)보다 커도 스크립트 판정이 같다. 앞쪽에서 찾고 끝난 grep 때문에 앞 명령이 SIGPIPE로 죽으면 '없음'으로 읽혀 ship이 됐다.
filler() { awk 'BEGIN { for (i = 0; i < 6000; i++) print "- 지난 항목 " i " 0123456789012345678901234567890123456789" }'; }
ra_new big-changelog
git -C "$RA_REPO" checkout -q --orphan plain develop
git -C "$RA_REPO" rm -q -r -f changelog.d
{ printf '# Changelog\n\n## Unreleased\n\n## v2.0.0\n\n'; filler; } >"$RA_REPO/CHANGELOG.md"
git -C "$RA_REPO" add -A; git -C "$RA_REPO" commit -q -m "chore: release v2.0.0"; git -C "$RA_REPO" tag v2.0.0
git -C "$RA_REPO" branch -q -M develop; git -C "$RA_REPO" push -q origin +develop v2.0.0
push_change app.txt six "fix: no entry"
assert_eq "" "$(git -C "$RA_REPO" log --format=%h develop -- changelog.d)" "the fixture never used changelog.d"
ra run
assert_eq "hold|no_fragments|1|0" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))|\(.commits)"')|$(models)" "a large CHANGELOG with an Unreleased section still holds without entries ($RA_OUT)"
ra_new big-fragments
push_change app.txt six "feat: migrate (#1)" 01-act.md "업데이트 후 해야 할 일"
push_change app.txt seven "feat: more (#22)" 22-d.md "새 기능"
filler >>"$RA_REPO/changelog.d/22-d.md"
push_change app.txt eight "docs: long fragment (#22)"
ra run
assert_eq "needs_human|update_action|1" "$(last '"\(.verdict)|\([.reasons[].code] | join(","))"')|$(models)" "a required user action is found in front of a large fragment ($RA_OUT)"
pass "release-auto judges large changelogs and fragments the same way"

finish_tests
