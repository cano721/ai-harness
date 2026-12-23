#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — 노드 출력의 깨진 문자(U+FFFD, #1282): 러너가 한글을 깨뜨리지 않고, 깨진 결과는 같은 노드를 한 번 다시 돌린 뒤 그래도 깨지면 user_decision으로 멈춘다
# 실행: bash tests/run.sh workflow-node-encoding
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

FFFD=$'\xef\xbf\xbd'
runs_of() { grep -c "^$1 " "$FAKE_LOG" || true; }
no_fffd() { # file 설명
  assert_file "$1"
  ! LC_ALL=C grep -aqF "$FFFD" "$1" || fail "$2: U+FFFD in $1"
}

# 1. 버퍼보다 긴 한글 result(#1282 원인). jq -R은 긴 줄을 버퍼 경계에서 잘라 글자를 깨뜨린다. 한 글자가 3바이트라 앞에 0·1·2바이트를
#    붙이면 그중 둘 이상은 경계가 글자 중간에 온다. 마지막은 글자 중간에서 나눠 내보낸 입력이다.
enc_stream() { # pad → $TEST_TMP/enc-text(기대하는 .out), $TEST_TMP/enc-stream(stream-json 한 줄)
  python3 - "$1" "$TEST_TMP/enc-text" "$TEST_TMP/enc-stream" <<'PY'
import json, sys
text = "a" * int(sys.argv[1]) + "가나다라마" * 12000
open(sys.argv[2], "wb").write((text + "\n").encode())
open(sys.argv[3], "wb").write((json.dumps({"type": "result", "subtype": "success", "result": text}, ensure_ascii=False) + "\n").encode())
PY
}
enc_same() { # 설명
  assert_eq "10" "$DRIVER_RC" "$1: the run waits for approval ($DRIVER_OUT)"
  cmp -s "$TEST_TMP/enc-text" "$(run_dir)/discover.out" || fail "$1: discover.out differs from the original ($(LC_ALL=C grep -aoF "$FFFD" "$(run_dir)/discover.out" | wc -l | tr -d ' ') U+FFFD)"
  assert_eq 1 "$(runs_of discover)" "$1: discover ran once"
}
for pad in 0 1 2; do
  enc_stream "$pad"
  new_driver_repo "enc_long$pad"
  FAKE_CLAUDE_STREAM="$TEST_TMP/enc-stream" driver start --runtime claude --request "add feature"
  enc_same "a long Korean result after $pad ASCII bytes"
done
enc_stream 0
# 텍스트 앞의 ASCII 봉투 길이 + 글자 2만 개 + 1바이트 = 글자 중간
ENC_SPLIT=$(($(LC_ALL=C sed 's/가.*//' "$TEST_TMP/enc-stream" | tr -d '\n' | wc -c) + 60001))
new_driver_repo enc_split
FAKE_CLAUDE_STREAM="$TEST_TMP/enc-stream" FAKE_CLAUDE_SPLIT_AT="$ENC_SPLIT" driver start --runtime claude --request "add feature"
enc_same "a result flushed in the middle of a character"
assert_file "$FAKE_LOG.live"
pass "a long Korean claude result keeps its bytes across buffer boundaries and tool calls are logged while the session runs (#1282)"

# 2. stream-json 사이의 JSON이 아닌 줄과 잘린 줄은 그 줄만 건너뛴다. 원본 스트림은 디스크에 남기지 않는다.
{
  printf 'plain NOISE-SECRET\n\n{"type":"assistant","message":{"content":[{"type":"text","text":"CUT-SECRET\n'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"문서.md"}}]}}' '{"type":"result","subtype":"success","result":"계약"}'
  printf 'tail NOISE-SECRET'
} >"$TEST_TMP/enc-stream"
new_driver_repo enc_noise
FAKE_CLAUDE_STREAM="$TEST_TMP/enc-stream" driver start --runtime claude --request "add feature"
assert_eq "10:계약" "$DRIVER_RC:$(<"$(run_dir)/discover.out")" "noise lines do not drop the result ($DRIVER_OUT)"
assert_contains "$(<"$(run_dir)/progress.log")" "discover · Read 문서.md" "the tool call after the noise is logged"
! grep -rq SECRET "$(run_dir)" || fail "the raw stream reached the disk: $(grep -rl SECRET "$(run_dir)")"
pass "lines that are not JSON and cut lines are skipped without losing the result (#1282)"

# 3. 첫 결과만 깨지면 같은 노드를 사유와 함께 한 번 다시 돌리고, 깨진 글자는 다음 노드로 넘어가지 않는다.
for rt in codex claude; do
  new_driver_repo "enc_once_$rt"
  FAKE_BROKEN_NODE=discover driver start --runtime "$rt" --request "add feature"
  assert_eq "10:2:1" "$DRIVER_RC:$(runs_of discover):$(runs_of brief)" "$rt: discover runs again once and the run goes on ($DRIVER_OUT)"
  ENC_PROMPT="$(<"$FAKE_LOG.discover.prompt")"
  assert_contains "$ENC_PROMPT" "[runner] output rejected" "$rt: the second prompt gives the reason"
  assert_contains "$ENC_PROMPT" "line 2 byte 11" "$rt: the second prompt gives the position"
  [[ "$ENC_PROMPT" != *"already in the working tree"* ]] || fail "$rt: a read-only node gets no note on earlier edits"
  no_fffd "$FAKE_LOG.discover.prompt" "$rt: the reason itself"
  no_fffd "$FAKE_LOG.brief.prompt" "$rt: the brief prompt"
  no_fffd "$(run_dir)/discover.out" "$rt: the accepted output"
  assert_contains "$(<"$(run_dir)/discover.out.broken-1")" "$FFFD" "$rt: the broken output is kept"
  assert_contains "$(<"$(run_dir)/progress.log")" "discover: broken characters (U+FFFD) in the output at line 2 byte 11" "$rt: progress.log gives the reason and position"
done
pass "a broken node output runs the same node again once and never reaches the next node (#1282)"

# 4. 다시 돌려도 깨져 있으면 user_decision으로 멈추고, 메시지가 파일과 위치를 알린다. resume은 같은 노드부터 다시 돈다.
new_driver_repo enc_keep
FAKE_BROKEN_NODE=discover FAKE_BROKEN_TIMES=9 driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:discover" "$DRIVER_RC:$(run_state .status):$(run_state .node)" "an output that stays broken stops for a person ($DRIVER_OUT)"
assert_eq "2:0" "$(runs_of discover):$(runs_of brief)" "discover ran twice and brief never ran"
ENC_MSG="$(run_state .message)"
assert_contains "$ENC_MSG" "$(run_dir)/discover.out.broken-2 at line 2 byte 11 (1 in total)" "the message names the file and the position"
assert_contains "$DRIVER_OUT" "discover.out.broken-2 at line 2 byte 11" "the runner prints the same message"
[[ "$ENC_MSG" != *"$FFFD"* ]] || fail "the message itself carries U+FFFD"
assert_file "$(run_dir)/discover.out.broken-1"
assert_file "$(run_dir)/discover.out.broken-2"
assert_not_file "$(run_dir)/discover.out"
driver resume
assert_eq "10:3:1" "$DRIVER_RC:$(runs_of discover):$(runs_of brief)" "resume starts from discover and reaches approval ($DRIVER_OUT)"
pass "an output that stays broken stops at user_decision with the file and position, and resume continues from that node (#1282)"

# 5. 구조화 출력은 한 줄 JSON이라 바이트 위치가 필요하다. 진짜 \ufffd 이스케이프는 깨짐이고, 역슬래시가 이스케이프된 소스 표기는 아니다.
cat >"$TEST_TMP/enc-escape.json" <<'JSON'
{"brief":"\\ufffd \uFFFD \\\ufffd \ufffd \ufffd"}
JSON
new_driver_repo enc_escape
FAKE_BROKEN_NODE=brief FAKE_BROKEN_TIMES=9 FAKE_BROKEN_SH="cp '$TEST_TMP/enc-escape.json' \"\$OUT\"" driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:2" "$DRIVER_RC:$(run_state .status):$(runs_of brief)" "a real escape counts as broken ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "brief-1.out.broken-2 at line 1 byte 19, line 1 byte 28, line 1 byte 35, … (4 in total)" "the message lists the first positions and the total"
new_driver_repo enc_literal
cat >"$TEST_TMP/enc-literal.jq" <<'JQ'
.brief += " \\ufffd"
JQ
FAKE_BROKEN_NODE=brief FAKE_BROKEN_TIMES=9 FAKE_BROKEN_SH="jq -f '$TEST_TMP/enc-literal.jq' \"\$OUT\" >\"\$OUT.tmp\" && mv \"\$OUT.tmp\" \"\$OUT\"" \
  driver start --runtime codex --request "add feature"
assert_eq "10:1" "$DRIVER_RC:$(runs_of brief)" "an escaped backslash before ufffd is not broken ($DRIVER_OUT)"
assert_contains "$(<"$(run_dir)/brief-1.out")" ' \\ufffd"' "the fixture wrote an escaped backslash"
pass "a real \\ufffd escape in structured output is broken and an escaped backslash is not (#1282)"

# 6. 쓰기 노드: 첫 시도의 변경은 남고 재실행 프롬프트가 그 사실을 알린다. HEAD·읽기 전용 검사는 두 시도를 모두 감싼다.
# shellcheck disable=SC2016
export FAKE_DELIVER_SH='if [ -f feature.txt ]; then cp feature.txt "$FAKE_LOG.kept"; else echo first >feature.txt; fi'
FAKE_BROKEN_NODE=deliver start_and_approve bc_enc_write
assert_eq "0:done:2:first" "$DRIVER_RC:$(run_state .status):$(runs_of deliver):$(cat "$FAKE_LOG.kept")" "the second attempt sees the first attempt's change ($DRIVER_OUT)"
assert_contains "$(<"$FAKE_LOG.deliver.prompt")" "already in the working tree" "a write node is told about its earlier edits"
assert_eq "first" "$(cat "$DRIVER_REPO/feature.txt")" "the change of the first attempt is kept"
FAKE_DELIVER_SH='[ -f feature.txt ] || { echo v1 >feature.txt; git add feature.txt; git commit -qm sneaky; }'
FAKE_BROKEN_NODE=deliver start_and_approve bc_enc_commit
assert_eq "invariant_violation:2" "$(run_state .status):$(runs_of deliver)" "a commit made in the first attempt is still caught ($DRIVER_OUT)"
unset FAKE_DELIVER_SH
new_driver_repo brief_writes
FAKE_BROKEN_NODE=discover driver start --runtime codex --request "add feature"
assert_eq "invariant_violation:2" "$(run_state .status):$(runs_of discover)" "a read-only node that wrote is still caught ($DRIVER_OUT)"
pass "a write node keeps its first change on the rerun and the HEAD and read-only guards cover both attempts (#1282)"

# 7. publish도 같은 검사를 거친다. 계속 깨지면 push·PR 없이 멈춘다.
new_driver_repo enc_publish
with_policy pr-only auto
as_host_repo github.com/acme/app
FAKE_BROKEN_NODE=publish FAKE_BROKEN_TIMES=9 FAKE_BROKEN_SH="sed 's/pull request text/broken $FFFD/' \"\$OUT\" >\"\$OUT.tmp\" && mv \"\$OUT.tmp\" \"\$OUT\"" \
  driver start --runtime codex --request "add feature"
assert_eq "20:user_decision:publish:2" "$DRIVER_RC:$(run_state .status):$(run_state .node):$(runs_of publish)" "a publish text that stays broken stops for a person ($DRIVER_OUT)"
assert_contains "$(run_state .message)" "publish.out.broken-2 at line " "the message names the publish output"
assert_eq "" "$(git -C "$DRIVER_TMP/remote-enc_publish.git" for-each-ref)" "nothing was pushed"
! grep -q 'pr create' "$FAKE_LOG" || fail "a pull request was opened: $(cat "$FAKE_LOG")"
pass "a broken publish text stops before the push and the pull request (#1282)"

finish_tests
