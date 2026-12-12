#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 기준점 변경 자동 수용 opt-in(#1010): manifest baseline.accept_repair_scope 켬/끔 × repair 범위 안/밖, HEAD 이동
# 실행: bash tests/run.sh workflow-runs-baseline-auto
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }

# 런을 repair에서 멈춰 둔다: review가 src/a.sh:3을 근거로 막고, 첫 repair 세션이 실패한다.
stopped_at_repair() { # scenario manifest-json(빈 값이면 manifest 없음)
  new_driver_repo "$1"
  mkdir -p "$DRIVER_REPO/src" "$DRIVER_REPO/other"
  printf 'a\n' >"$DRIVER_REPO/src/a.sh"
  printf 'b\n' >"$DRIVER_REPO/other/b.sh"
  if [[ -n "$2" ]]; then
    mkdir -p "$DRIVER_REPO/.ai-harness"
    printf '%s\n' "$2" >"$DRIVER_REPO/.ai-harness/harness.json"
  fi
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -q -m files
  driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  driver resume
  assert_eq "repair:incomplete" "$(run_state .node):$(run_state .status)" "$1: the run stops at repair ($DRIVER_OUT)"
  assert_contains "$(run_state '.findings | join(";")')" "evidence: src/a.sh:3" "$1: the finding cites src/a.sh:3"
}
ON='{"baseline":{"accept_repair_scope":true}}'

# B1 켬 × 범위 안: finding이 인용한 src/a.sh와 이 실행이 이미 바꾼 feature.txt만 바뀌면 resume이 기준점을 옮기고 이어 간다.
stopped_at_repair bl_auto_in "$ON"
printf 'a2\n' >"$DRIVER_REPO/src/a.sh"
printf 'v1 by hand\n' >"$DRIVER_REPO/feature.txt"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "in-scope changes are taken in and the run continues ($DRIVER_OUT)"
assert_eq "baseline.accept_repair_scope" "$(run_state '.auto_accepted[0].rule')" "state records the rule that accepted the change"
assert_eq "repair" "$(run_state '.auto_accepted[0].node')" "state records the node"
assert_contains "$(run_state '.auto_accepted[0].files | join(",")')" "src/a.sh" "state records the accepted files"
assert_eq "baseline.accept_repair_scope" "$(run_state '.baseline_accepted[-1].rule')" "the baseline acceptance carries the rule"
assert_contains "$(<"$(run_dir)/progress.log")" "auto-accepted" "progress.log records the auto acceptance"
assert_contains "$(grep auto-accepted "$(run_dir)/progress.log")" "baseline.accept_repair_scope" "progress.log names the rule"
assert_contains "$(run_state .message)" "auto-accepted: baseline.accept_repair_scope" "the final report names the rule"
pass "B1: with baseline.accept_repair_scope on, in-scope changes at repair are accepted and recorded"

# B2 켬 × 범위 밖: 범위 밖 파일이 하나라도 있으면 지금처럼 멈추고 그 파일을 사유에 적는다.
stopped_at_repair bl_auto_out "$ON"
printf 'a2\n' >"$DRIVER_REPO/src/a.sh"
printf 'b2\n' >"$DRIVER_REPO/other/b.sh"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "an out-of-scope change stops the run"
assert_contains "$(run_state .message)" "outside the repair scope" "the reason says the change is outside the repair scope"
assert_contains "$(run_state .message)" "other/b.sh" "the reason names the out-of-scope file"
assert_contains "$(<"$(run_dir)/baseline-changes.txt")" "outside the repair scope: other/b.sh" "the report names the out-of-scope file"
assert_eq "null" "$(run_state '.auto_accepted // null')" "nothing is auto-accepted"
pass "B2: with the opt-in on, an out-of-scope file stops the run and is named"

# B3·B4 끔: 키가 없으면 범위 안/밖과 관계없이 메시지·동작이 지금과 같다.
for BA_CASE in bl_auto_off_in bl_auto_off_out; do
  stopped_at_repair "$BA_CASE" ""
  printf 'a2\n' >"$DRIVER_REPO/src/a.sh"
  [[ "$BA_CASE" != bl_auto_off_out ]] || printf 'b2\n' >"$DRIVER_REPO/other/b.sh"
  driver resume
  assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "$BA_CASE: without the opt-in the run stops"
  assert_contains "$(run_state .message)" "take it into this run with resume --accept-changes" "$BA_CASE: the message is unchanged"
  case "$(run_state .message)" in *"outside the repair scope"*|*"auto-accept"*) fail "$BA_CASE: no auto-accept wording without the opt-in" ;; esac
  assert_eq "null" "$(run_state '.auto_accepted // null')" "$BA_CASE: nothing is auto-accepted"
done
pass "B3/B4: without the opt-in, changes at repair stop the run exactly as before"

# B5 켬 × HEAD 이동: 범위 안 파일이라도 커밋으로 HEAD가 움직이면 자동 수용하지 않는다.
stopped_at_repair bl_auto_head "$ON"
printf 'a2\n' >"$DRIVER_REPO/src/a.sh"
git -C "$DRIVER_REPO" add src/a.sh && git -C "$DRIVER_REPO" commit -q -m "by hand"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "a moved HEAD stops the run even with the opt-in"
assert_contains "$(run_state .message)" "auto-accept skipped" "the message says why the change was not auto-accepted"
assert_eq "null" "$(run_state '.auto_accepted // null')" "nothing is auto-accepted"
pass "B5: a moved HEAD is never auto-accepted"

finish_tests
