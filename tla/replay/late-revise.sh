#!/usr/bin/env bash
# #966 반례 재현(제품 코드 무변경, tests/run.sh 영역 아님): deliver 세션이 끝나고 러너가 요청 파일을 확인한(5029) 뒤,
# review로 넘어가기(5038) 전에 다른 셸이 revise를 부르면 CLI는 0과 "returns to the brief"를 내지만 러너는 review에서 요청을 버린다(5148).
# 실행: REPLAY_FIRE_AT=2 bash tla/replay/late-revise.sh   (git 래퍼가 deliver 세션 뒤 N번째 git 호출 직전에 revise를 부른다)
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/lib.sh
source "$here/../../tests/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$here/../../tests/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$here/../../tests/lib-workflow-feature.sh"
new_driver_repo late_gap
export REPLAY_LOG="$DRIVER_TMP/replay" DRIVER_TMP DRIVER_REPO_FOR_REPLAY="$DRIVER_REPO" REPLAY_FIRE_AT="${REPLAY_FIRE_AT:-0}"
rm -f "$REPLAY_LOG".*
driver start --runtime codex --request "add feature"
say_in_claude "승인"
PATH="$here:$PATH" driver resume
echo "== git calls after the deliver session =="; cat "$REPLAY_LOG.calls" 2>/dev/null || true
echo "== revise CLI: rc=$(cat "$REPLAY_LOG.rc" 2>/dev/null || true)"; cat "$REPLAY_LOG.out" 2>/dev/null || true
echo "== run: rc=$DRIVER_RC status=$(run_state .status) node=$(run_state .node)"
echo "== history: $(brief_history)"
echo "== progress.log (revise):"; grep -i 'revise\|not applied' "$(run_dir)/progress.log" || true
if [[ "$(cat "$REPLAY_LOG.rc" 2>/dev/null || true)" == 0 && "$(brief_history)" != *brief_revised* ]]; then
  echo "== REPRODUCED #966: revise CLI returned 0 but the run never went back to the brief"
else
  echo "== not reproduced (try another REPLAY_FIRE_AT, or #966 is fixed)"
fi
finish_tests
