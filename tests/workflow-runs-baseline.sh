#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 재개 기준선(같은 기준선·미커밋·다른 커밋)
# 실행: bash tests/run.sh workflow-runs-baseline
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

new_driver_repo baseline_same
driver start --runtime codex --request "add feature"
assert_eq "10:$(git -C "$DRIVER_REPO" rev-parse HEAD)" "$DRIVER_RC:$(run_state .repo_baseline.head)" "the runner keeps the baseline where it stopped"
[[ -n "$(run_state '.repo_baseline.fingerprint // ""')" ]] || fail "the baseline keeps the working tree fingerprint"
say_in_claude "승인"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a resume from the same baseline continues as before"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a finished run resumed with nothing changed still reports done"
# 끝난 실행은 기준점이 달라도 기록된 결과(status·message·finished_at)를 덮어쓰지 않고 경고만 남긴다(#416).
BL_DONE_BEFORE="$(run_state '"\(.message)|\(.finished_at)"')"
echo later >"$DRIVER_REPO/later.txt"
driver resume
assert_eq "20" "$DRIVER_RC" "a finished run whose working tree changed does not report success"
assert_eq "done" "$(run_state .status)" "a changed finished run keeps its recorded status"
assert_eq "$BL_DONE_BEFORE" "$(run_state '"\(.message)|\(.finished_at)"')" "a changed finished run keeps its recorded message and finish time"
assert_contains "$(run_state '.baseline_warning.message // ""')" "start a new run" "the mismatch is kept as a separate warning"
assert_contains "$DRIVER_OUT" "later.txt" "the stop names the changed file"
driver status
assert_contains "$DRIVER_OUT" "baseline warning" "status shows the warning of a finished run"
driver resume --accept-changes
assert_eq "20" "$DRIVER_RC" "a finished run does not take changes in; they need a new run"
assert_contains "$DRIVER_OUT" "start a new run" "the finished run says how to check the change"
assert_eq "done" "$(run_state .status)" "--accept-changes leaves the finished run as done too"
rm "$DRIVER_REPO/later.txt"
driver resume
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "back at the baseline, the finished run reports done again"
assert_eq "null" "$(run_state '.baseline_warning // null')" "the warning is cleared once the baseline matches again"
git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -q --allow-empty -m "after done"
driver resume
assert_eq "20:done" "$DRIVER_RC:$(run_state .status)" "a commit after a finished run also stops it and keeps done"

new_driver_repo baseline_dirty
driver start --runtime codex --request "add feature"
echo hand >"$DRIVER_REPO/hand.txt"
say_in_claude "승인"
driver resume
assert_eq "20:approval" "$DRIVER_RC:$(run_state .node)" "an uncommitted change after the stop halts resume"
[[ "$(<"$FAKE_LOG")" != *deliver* ]] || fail "no agent writes when the baseline moved"
assert_contains "$DRIVER_OUT" "hand.txt" "the stop names the uncommitted file"
assert_contains "$DRIVER_OUT" "node approval" "the stop names where the run would continue"
assert_contains "$DRIVER_OUT" "checks: true" "the stop names the remaining required checks"
assert_contains "$DRIVER_OUT" "resume --accept-changes" "the stop says how to take the change in on purpose"
driver resume
assert_eq "20" "$DRIVER_RC" "a plain resume keeps stopping until the change is accepted or undone"
driver resume --accept-changes
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an explicit --accept-changes moves the baseline and continues"
assert_eq "1" "$(run_state '.baseline_accepted | length')" "the accepted change is recorded"
driver status --accept-changes
assert_eq "2" "$DRIVER_RC" "--accept-changes belongs to resume and approve only"

new_driver_repo baseline_commit
driver start --runtime codex --request "add feature"
echo other >"$DRIVER_REPO/other.txt"
git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -q -m "someone else's commit"
say_in_claude "승인"
driver resume
assert_eq "20:approval" "$DRIVER_RC:$(run_state .node)" "a different commit after the stop halts resume"
[[ "$(<"$FAKE_LOG")" != *deliver* ]] || fail "no agent writes when HEAD moved"
assert_contains "$DRIVER_OUT" "someone else's commit" "the stop lists the new commits"
driver resume --accept-changes
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "an accepted commit becomes the run's head, so the write nodes do not see HEAD as moved"
pass "resume compares the saved baseline before any agent runs (same, uncommitted, and other-commit baselines)"

# 러너는 한 프로세스 안에서 외부 실행이 없는 동안 지문을 재사용하고, 미추적 파일 해시를 한 번에 구한다(#585).
# 재사용이 쓰기 감시를 약하게 만들지 않고, 지문 값은 예전 구현(파일마다 hash-object)과 같아 저장된 기준점과 resume이 맞는다.
old_fingerprint() { # repo → 예전 구현의 지문
  {
    git -C "$1" rev-parse HEAD 2>/dev/null || true
    git -C "$1" diff HEAD --binary 2>/dev/null || true
    git -C "$1" ls-files --others --exclude-standard -z \
      | while IFS= read -r -d '' f; do printf '%s\0' "$f"; git -C "$1" hash-object -- "$f"; done
  } | git hash-object --stdin
}
# (i) deliver가 이미 있던 미추적 파일의 내용만 바꿔도 변경으로 본다.
new_driver_repo fp_deliver_edit
echo v0 >"$DRIVER_REPO/feature.txt"
start_and_approve fp_deliver_edit
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a deliver that only rewrites an untracked file counts as a change"
assert_eq "v1" "$(<"$DRIVER_REPO/feature.txt")" "deliver rewrote the untracked file"
# (ii) read-only 노드가 이미 있던 미추적 파일 내용을 바꾸면 시작 기준점 지문을 재사용한 앞 지문과 달라 멈춘다.
for fp_node in fp_discover_edits fp_review_edits; do
  new_driver_repo "$fp_node"
  echo orig >"$DRIVER_REPO/scratch.txt"
  start_and_approve "$fp_node"
  assert_eq "40" "$DRIVER_RC" "$fp_node: a read-only node that rewrites an untracked file stops the run"
  assert_contains "$DRIVER_OUT" "changed the working tree" "$fp_node: the stop names the read-only write"
done
# (iii) 노드 사이에 사람이 미추적 파일 내용만 바꾼 뒤 resume하면 기준점 대조가 막는다.
new_driver_repo fp_hand_edit
echo orig >"$DRIVER_REPO/notes.txt"
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval"
echo edited >"$DRIVER_REPO/notes.txt"
say_in_claude "승인"
driver resume
assert_eq "20:approval" "$DRIVER_RC:$(run_state .node)" "an untracked file edited between nodes halts resume"
assert_contains "$DRIVER_OUT" "notes.txt" "the stop names the edited untracked file"
# (iv) 미추적 파일 여러 개(공백·줄바꿈이 든 이름 포함)의 지문 값이 예전 구현과 같다.
new_driver_repo fp_same_value
mkdir -p "$DRIVER_REPO/dir"
echo a >"$DRIVER_REPO/a.txt"
echo b >"$DRIVER_REPO/b c.txt"
echo d >"$DRIVER_REPO/dir/d.txt"
start_and_approve fp_same_value
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run over several untracked files reaches done"
assert_eq "$(old_fingerprint "$DRIVER_REPO")" "$(run_state .repo_baseline.fingerprint)" "the saved fingerprint equals the per-file implementation"
new_driver_repo fp_newline_value
echo a >"$DRIVER_REPO/a.txt"
echo n >"$DRIVER_REPO/line"$'\n'"break.txt"
start_and_approve fp_newline_value
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "a run with a newline in an untracked name reaches done"
assert_eq "$(old_fingerprint "$DRIVER_REPO")" "$(run_state .repo_baseline.fingerprint)" "a newline name falls back to the per-file value"
echo changed >"$DRIVER_REPO/line"$'\n'"break.txt"
driver resume
assert_eq "20" "$DRIVER_RC" "rewriting the newline-named file is a change"
pass "the runner reuses the fingerprint only between outside runs and keeps its value"

# approve가 기준점 불일치로 막혀도 승인 대기는 그대로다 — 되돌린 뒤 다시 approve하거나 resume --accept-changes로 이어 간다(#416).
new_driver_repo approve_blocked
driver start --runtime codex --request "add feature"
assert_eq "10" "$DRIVER_RC" "the run waits for approval"
echo hand >"$DRIVER_REPO/hand.txt"
driver approve
assert_eq "20:waiting_approval:approval" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "an approve blocked by a changed repository keeps the run waiting for approval"
assert_contains "$DRIVER_OUT" "resume --accept-changes" "the blocked approve says how to take the change in"
[[ "$(<"$FAKE_LOG")" != *deliver* ]] || fail "no agent writes when approve is blocked"
driver approve
assert_eq "20" "$DRIVER_RC" "approving again is blocked the same way"
[[ "$DRIVER_OUT" != *"nothing to approve"* ]] || fail "a blocked approve does not turn into nothing to approve: $DRIVER_OUT"
rm "$DRIVER_REPO/hand.txt"
driver approve
assert_eq "10" "$DRIVER_RC" "with the change undone, approve reaches the terminal check again"
assert_contains "$DRIVER_OUT" "approve needs a terminal" "the undone change no longer blocks approve"
assert_eq "null" "$(run_state '.baseline_warning // null')" "the warning is cleared once approve sees the baseline again"
echo hand >"$DRIVER_REPO/hand.txt"
say_in_claude "승인"
driver resume --accept-changes
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "resume --accept-changes continues the run that approve left waiting"
assert_eq "1:null" "$(run_state '"\(.baseline_accepted | length):\(.baseline_warning // null)"')" "the accepted change is recorded and no warning remains"
# resume이 먼저 막힌 실행(status baseline_changed)에서 approve를 치면 이어 가는 방법을 안내한다.
new_driver_repo approve_after_resume
driver start --runtime codex --request "add feature"
echo hand >"$DRIVER_REPO/hand.txt"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "a resume blocked at a non-terminal node still records baseline_changed"
driver approve
assert_eq "2" "$DRIVER_RC" "approve on a run stopped by resume has nothing to approve"
assert_contains "$DRIVER_OUT" "nothing to approve" "the refusal is named"
assert_contains "$DRIVER_OUT" "resume --accept-changes" "the refusal says how to continue"
pass "a baseline mismatch keeps a finished run's result and an approval wait (#416)"


# #926: baseline_changed 멈춤과 끝난 실행의 기준점 경고는 approval auto가 대신하지 않는 이유와 이어 갈 명령을 메시지·status에 보인다.
BL_WHY="approval auto는 Brief 승인만 대신한다. 이 멈춤은 기준점 변경 수용이라 사람이 정한다"
new_driver_repo baseline_explained
driver start --runtime codex --request "add feature"
BL_ID="$(run_state .run_id)"
echo hand >"$DRIVER_REPO/hand.txt"
driver resume
assert_eq "20:baseline_changed" "$DRIVER_RC:$(run_state .status)" "a changed tree stops the run"
assert_contains "$DRIVER_OUT" "$BL_WHY" "the stop message says approval auto does not stand in for this stop"
assert_contains "$DRIVER_OUT" "resume --accept-changes" "the stop message names the command"
assert_contains "$(run_state .message)" "$BL_WHY" "the recorded message keeps the explanation"
driver status
assert_contains "$DRIVER_OUT" "$BL_WHY" "status explains the stop"
assert_contains "$DRIVER_OUT" "next: resume --run $BL_ID --accept-changes" "status names the command"
say_in_claude "승인"
driver resume --accept-changes
assert_eq "0:done" "$DRIVER_RC:$(run_state .status)" "the accepted change continues the run"
echo later >"$DRIVER_REPO/later.txt"
driver resume
assert_eq "20:done" "$DRIVER_RC:$(run_state .status)" "a finished run keeps its result"
assert_contains "$DRIVER_OUT" "$BL_WHY" "the baseline warning explains the stop"
driver status
assert_contains "$DRIVER_OUT" "baseline warning" "status shows the warning"
assert_contains "$DRIVER_OUT" "$BL_WHY" "the warning in status carries the explanation"
pass "baseline_changed stops and warnings explain that a person decides and how to continue (#926)"

# #1247: 읽기 전용 노드 위반 메시지는 노드 시작 트리 대비 바뀐 파일만 보이고, 증거 폴더에 전후 지문과 지문 입력을 남긴다.
# 증거 폴더 계약: $RUN/readonly-violation-<node>/ 안에 before.input·after.input(fingerprint가 해시하는 바이트열), before.fingerprint·after.fingerprint(그 해시).
new_driver_repo fp_review_new
start_and_approve fp_review_new
assert_eq "40" "$DRIVER_RC" "a review that adds scratch.txt after feature.txt exists stops the run"
assert_contains "$DRIVER_OUT" "read-only node 'review' changed the working tree: " "the stop keeps the read-only message prefix"
assert_contains "$DRIVER_OUT" "scratch.txt" "the stop names the file the read-only node changed"
case "$DRIVER_OUT" in *feature.txt*) fail "the stop lists feature.txt, which an earlier node wrote ($DRIVER_OUT)" ;; esac
RO_RUN="$(dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)")"
RO_DIR="$(find "$RO_RUN" -maxdepth 1 -type d -name 'readonly-violation*' | head -n 1)"
[[ -n "$RO_DIR" ]] || fail "the run folder has no readonly-violation evidence folder"
for RO_F in before.input after.input before.fingerprint after.fingerprint; do assert_file "$RO_DIR/$RO_F"; done
for RO_SIDE in before after; do
  assert_eq "$(tr -d '[:space:]' <"$RO_DIR/$RO_SIDE.fingerprint")" "$(git hash-object --stdin <"$RO_DIR/$RO_SIDE.input")" "the $RO_SIDE input hashes to the recorded fingerprint"
done
case "$(<"$RO_DIR/after.input")" in *scratch.txt*) ;; *) fail "the after input lists scratch.txt" ;; esac
case "$(<"$RO_DIR/before.input")" in *scratch.txt*) fail "the before input lists scratch.txt" ;; esac
pass "#1247: a read-only violation lists only the node's own changes and keeps fingerprint evidence"

finish_tests
