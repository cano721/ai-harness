#!/usr/bin/env bash
# 회귀 테스트 — 릴리스 판정의 모델 답 해석(#1327): 실패·틀린 형식은 사람 확인이 되고, 변경별 사유를 스크립트가 합친다.
# 가짜 claude만 쓴다. 정기 실행·기록·설정은 tests/release-auto.sh가 본다. 다루는 스크립트: scripts/release-auto.sh
# 실행: bash tests/run.sh release-auto-model
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-release-auto.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-release-auto.sh"

# C6. 모델 실패와 틀린 답은 릴리스 가능이 되지 않고 사유를 남긴다. 실패한 뒤에도 같은 상태로는 다시 부르지 않는다(C7).
for m in exit:error sleep:timeout notjson:bad_output missing:missing_commit unknown:unknown_reason noevidence:no_evidence limit:usage_limit; do
  ra_new "c6-${m%%:*}"
  echo "${m%%:*}" >"$RA_STUB/claude.mode"
  RA_ENV+=(HM_RELEASE_AUTO_TIMEOUT_SEC=2)
  ra run
  assert_eq "needs_human|failed|${m#*:}" "$(last '"\(.verdict)|\(.model.status)|\(.model.reason)"')" "model mode ${m%%:*} needs a human ($RA_OUT)"
  assert_eq "model_failed" "$(last '[.reasons[].code] | join(",")')" "model mode ${m%%:*} says the model failed"
  echo ok >"$RA_STUB/claude.mode"; ra run
  assert_eq "1|1" "$(models)|$(lines "$RA_RUNS")" "a failed call is not repeated for the same commit and CI (${m%%:*})"
done
pass "release-auto never ships on a failed or malformed model answer"

# C8. 전체 판정은 스크립트가 보류 > 사람 확인 > 가능 순으로 합친다.
verdict_for() { # answer.jq → 판정
  ra_new "c8-$((C8 += 1))"; printf '%s\n' "$1" >"$RA_STUB/answer.jq"; ra run; VERDICT="$(last '"\(.verdict)|\([.reasons[].code] | sort | join(","))"')"
}
C8=0
verdict_for 'map(.reasons = ["expands_data_deletion", "known_defect"])'
assert_eq "hold|expands_data_deletion,known_defect" "$VERDICT" "hold wins over needs_human"
verdict_for 'map(.reasons = ["incomplete_feature"])'; assert_eq "hold|incomplete_feature" "$VERDICT" "an incomplete feature holds"
for r in blocks_existing_workflow major ambiguous; do
  verdict_for "map(.reasons = [\"$r\"])"; assert_eq "needs_human|$r" "$VERDICT" "$r needs a human"
done
verdict_for 'map(.user_visible = false)'; assert_eq "hold|no_user_visible" "$VERDICT" "no user-visible change holds"
ra_new c8-behavior
push_change app.txt six "feat: change (#22)" 22-d.md "동작 변경"
ra run
assert_eq "ship" "$(last .verdict)" "a behavior-change heading alone does not stop a release"
assert_contains "$(cat "$RA_STUB/prompt.1")" "동작 변경" "the prompt says a behavior-change heading is not a reason by itself"
pass "release-auto combines reasons as hold over needs_human over ship"

# 긴 한글 답(한 줄 수십 KB)도 글자가 깨지지 않고 기록·상태에 남는다. jq -R은 긴 줄을 버퍼 경계에서 잘라 글자를 깨뜨린다.
ra_new long
cat >"$RA_STUB/answer.jq" <<'JQ'
map(.evidence = [range(60) as $i | {kind: "file", ref: "app.txt", note: ([range(280)] | map("가") | join(""))}])
JQ
ra run
echo 'broken line' >>"$RA_RUNS"
ra run
assert_eq "1|2" "$(models)|$(lines "$RA_RUNS")" "a broken line neither hides earlier records nor adds one"
ra status --json
assert_eq "60|0" "$(jq -r '[.runs[-1].changes[0].evidence[].note] | "\(length)|\(map(select(test("^가{280}$") | not)) | length)"' <<<"$RA_OUT")" "long Korean notes survive the record and the status"
[[ "$RA_OUT$(cat "$RA_RUNS")" != *$'\xef\xbf\xbd'* ]] || fail "no replacement character is written"
pass "release-auto keeps long Korean answers intact"

finish_tests
