#!/usr/bin/env bash
# StopFailure(rate_limit): 세션이 한도 오류로 끝나면 5분 주기를 기다리지 않고 계정 자동 전환 판단을 바로 한 번 띄운다(#1239).
# 자동 전환이 꺼져 있으면 아무것도 하지 않는다. 판단은 분리된 프로세스(board/account_switch.py limit)가 하고 hook은 기다리지 않는다.
# 오류 원문은 넘기거나 저장하지 않는다 — 사용량 한도 문구가 있었는지만 --evidence로 알린다(문구가 없는 429는 일시적일 수 있다).
# 아무것도 출력하지 않고, 어떤 오류든 exit 0이다.
set -uo pipefail
trap 'exit 0' ERR

input="$(cat)" || exit 0
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
jq -e '.enabled == true' "${HARNESS_METRICS_DIR:-$HOME/.ai-harness}/account-switch.json" >/dev/null 2>&1 || exit 0

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 0
args=("$DIR/board/account_switch.py" limit --home "${CLAUDE_CONFIG_DIR:-}" --at "$(date +%s)")
if jq -e '[.last_assistant_message, .error_details, .error | strings]
    | any(test("hit your .{0,60}limit|usage limit reached"; "i"))' <<<"$input" >/dev/null 2>&1; then
  args+=(--evidence)
fi

# 정기 실행과 같은 환경에서 돌도록 세션의 계정 폴더는 환경이 아니라 --home으로만 넘기고, 세션 표시 변수도 뺀다
# (옮기기가 띄우는 claude가 이 세션 안에서 뜬 것으로 보이지 않게).
clean=(env -u CLAUDE_CONFIG_DIR -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ID)
# 세션이 끝나며 프로세스 그룹에 오는 신호와 무관하게 남도록 자기 그룹에서 띄운다.
if command -v perl >/dev/null 2>&1; then
  "${clean[@]}" perl -e 'setpgrp(0, 0); exec @ARGV' python3 "${args[@]}" </dev/null >/dev/null 2>&1 &
else
  "${clean[@]}" python3 "${args[@]}" </dev/null >/dev/null 2>&1 &
fi
exit 0
