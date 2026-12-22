#!/usr/bin/env bash
# 회귀 테스트 — 릴리스 판정의 과거 대조(#1327): scripts/release-auto.sh backtest. 구간의 끝(릴리스 커밋의 부모)과 기준 시각,
# 그 뒤에 생긴 정보가 모델 입력에서 빠지는지, 스크립트 보류를 모델이 뒤집지 못하는지 본다. 가짜 gh·claude만 쓴다.
# 실행: bash tests/run.sh release-auto-backtest
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-release-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release-auto.sh"

# C12. 과거 대조: 구간은 조각을 지운 릴리스 커밋의 부모까지, 입력은 그 커밋 시각까지다. 개인 스위치와 상관없이 돈다.
ra_new c12
RA_ENV=()
SNAP="$(git -C "$RA_REPO" rev-parse develop~1)"
jq -n '
  def c($b; $at; $ed): {body: $b, createdAt: $at, lastEditedAt: $ed};
  def base($n; $t): {__typename: "Issue", number: $n, title: $t, body: "본문", createdAt: "2026-11-04T00:00:00Z", lastEditedAt: null, comments: {pageInfo: {hasNextPage: false}, nodes: []}, renames: {nodes: []}, crossrefs: {nodes: []}};
  {"11": (base(11; "LATE-TITLE") + {body: "LATE-EDIT", lastEditedAt: "2026-11-11T00:00:00Z",
      comments: {pageInfo: {hasNextPage: false}, nodes: [c("EARLY-COMMENT"; "2026-11-05T00:00:00Z"; null), c("LATE-COMMENT"; "2026-11-11T00:00:00Z"; null), c("EDITED-COMMENT"; "2026-11-05T00:00:00Z"; "2026-11-11T00:00:00Z")]},
      renames: {nodes: [{createdAt: "2026-11-11T00:00:00Z", previousTitle: "EARLY-TITLE"}]},
      crossrefs: {nodes: [{createdAt: "2026-11-06T00:00:00Z", source: {__typename: "Issue", number: 30, repository: {nameWithOwner: "acme/svc"}}},
        {createdAt: "2026-11-11T00:00:00Z", source: {__typename: "Issue", number: 31, repository: {nameWithOwner: "acme/svc"}}}]}}),
   "12": (base(12; "저장") + {body: "BODY-12"}),
   "30": (base(30; "KNOWN-BEFORE")),
   "31": (base(31; "LATE-ISSUE") + {createdAt: "2026-11-11T00:00:00Z"})}' >"$RA_STUB/refs.json"
echo '[31]' >"$RA_STUB/prs.json"
ci '[{"status":"completed","conclusion":"success","createdAt":"2026-11-06T00:00:00Z","updatedAt":"2026-11-06T01:00:00Z"},{"status":"completed","conclusion":"failure","createdAt":"2026-11-11T00:00:00Z","updatedAt":"2026-11-11T01:00:00Z"}]'
before="$(refs_of)"
ra backtest --project acme --tag v1.1.0
assert_eq 0 "$RA_RC" "backtest works without the switch ($RA_OUT)"
assert_contains "$RA_OUT" "| v1.1.0 | ${SNAP:0:12} | 통과 | ship | 릴리스함 |" "backtest prints a table row"
BT="$RA_DATA/release-auto/backtest.jsonl"
assert_eq "v1.1.0|v1.0.0|$SNAP|passed|ship|2|2026-11-10T00:00:00Z" "$(jq -r '"\(.release)|\(.tag)|\(.source_sha)|\(.ci)|\(.verdict)|\(.commits)|\(.cutoff)"' "$BT")" "the range ends at the parent of the release commit"
assert_not_file "$RA_RUNS"
input="$(find "$RA_STUB/input.1" -type f -exec cat {} +)$(cat "$RA_STUB/tree.1" "$RA_STUB/prompt.1")"
for want in EARLY-TITLE EARLY-COMMENT BODY-12 KNOWN-BEFORE; do assert_contains "$input" "$want" "input known at release time is kept"; done
for late in LATE-TITLE LATE-EDIT LATE-COMMENT EDITED-COMMENT LATE-ISSUE "import (#21)" 21-c.md; do [[ "$input" != *"$late"* ]] || fail "later input leaked to the model: $late"; done
[[ "$(cat "$RA_STUB/tree.1")" != *.git$'\n'* && "$(cat "$RA_STUB/tree.1")" != ".git"* ]] || fail "the checkout carries no git history"
assert_eq "body_edited,comment_after,comment_edited,created_after" "$(jq -r '[.excluded[].what] | unique | join(",")' "$BT")" "what was left out is listed"
assert_eq "$before" "$(refs_of)" "backtest leaves the repositories unchanged"
# CI가 기준 시각에 끝나지 않았으면 진행 중으로 본다. 모델 답은 비교용으로 받지만 보류를 뒤집지 못한다(C4).
ci '[{"status":"completed","conclusion":"success","createdAt":"2026-11-09T23:00:00Z","updatedAt":"2026-11-10T00:30:00Z"}]'
ra backtest --project acme --last 1
assert_eq "hold|pending|ok" "$(tail -n 1 "$BT" | jq -r '"\(.verdict)|\(.ci)|\(.model.status)"')" "CI unfinished at the cutoff holds over a clean model answer"
ci "$CI_FAIL"; ra backtest --project acme --tag v1.1.0
assert_eq "hold|failed|ok" "$(tail -n 1 "$BT" | jq -r '"\(.verdict)|\(.ci)|\(.model.status)"')" "failed CI holds over a clean model answer"
pass "release-auto backtest uses only what was known at release time"

# C12. 조각을 지운 릴리스 커밋을 찾지 못하면 추측하지 않고 --source-sha를 요구한다.
git -C "$RA_REPO" checkout -q main
git -C "$RA_REPO" commit -q --allow-empty -m "hotfix"
git -C "$RA_REPO" tag v1.1.1
git -C "$RA_REPO" push -q origin main v1.1.1
git -C "$RA_REPO" checkout -q develop
n="$(lines "$BT")"
ra backtest --project acme --tag v1.1.1
assert_eq "1|$n" "$RA_RC|$(lines "$BT")" "a tag without a release commit fails without a record"
assert_contains "$RA_OUT" "--source-sha" "the failure asks for --source-sha"
ra backtest --project acme --tag v1.1.1 --source-sha "$(git -C "$RA_REPO" rev-parse v1.1.1)"
assert_eq "0|$((n + 1))" "$RA_RC|$(lines "$BT")" "an explicit snapshot is accepted ($RA_OUT)"
for bad in "" "--last 0" "--last 2 --source-sha $SNAP" "--tag v1.1.0 --last 1"; do
  # shellcheck disable=SC2086  # 인자 목록으로 펼친다
  ra backtest --project acme $bad; assert_eq 2 "$RA_RC" "backtest rejects '$bad'"
done
pass "release-auto backtest refuses to guess the snapshot"

finish_tests
