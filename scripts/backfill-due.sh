#!/usr/bin/env bash
# 수집·정리·자동 harvest의 단일 진입점. 에이전트 hook(SessionStart, 응답마다 Stop → tick.sh)이 부른다 —
# OS 스케줄러에 기대지 않아 macOS·Linux·Windows(WSL)와 Claude Code·Codex에서 똑같이 돈다.
# 마지막 회차가 HM_AUTO_INTERVAL_MINUTES(기본 10분)보다 오래됐으면 저우선순위 worker가
# 수집 레인(backfill, HM_COLLECT_INTERVAL_MINUTES 기본 60분마다)을 별도 lock의 자식으로 띄우고 기다리지 않은 채
# 이슈 감시 큐(LLM 단계) → 자동 병합·이슈 PR 동기화 → 릴리스 정보 갱신을 돈다(#1252). 수집이 이미 도는 중이면 그 회차의 수집만 건너뛴다.
# worker lock을 놓은 뒤 이번 회차의 수집이 끝나기를 기다렸다가 sweep 레인(LLM 단계: 정리 → 자동 harvest·sync sweep → 자동 버그 수정 → 릴리스 판정)을
# 별도 lock으로 돈다 — 새로 회수된 세션이 필요한 단계라 같은 회차의 수집 뒤에 돈다. 다른 회차의 수집이 돌고 있었으면 그 회차가 sweep을 돈다.
# 느린 수집·sweep이 같은 회차·다음 회차의 이슈 감시 큐를 막지 않는다(#1050). 레인이 아직 돌고 있으면 다음 회차는 레인만 건너뛴다.
# LLM 단계는 사용자 활동과 상관없이 돈다(사용량 한도 직후엔 휴지). HM_IDLE_MINUTES를 두면 쉬는 동안만 돈다.
# 무인 실행 lock은 종류별(harvest·sync / autofix / 이슈 감시)이라, 한 종류가 돌고 있어도 다른 종류는 띄운다.
# 여러 호출이 겹쳐도 주기 판정과 lock을 공유하므로 한 번만 돈다.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$DIR/lib.sh"

# 수집 레인 lock(#1252). --collect 진입이 자기 pid로 잡는다 — 잡지 못하면 COLLECT_BUSY로 끝나 worker가 이번 회차 sweep을 건너뛴다.
COLLECT_LOCK_DIR="$HM_DATA_DIR/.backfill-collect.lock"
COLLECT_BUSY=75
# 주기 판정보다 앞에 둔다: worker가 막 쓴 회차 시각(.auto-tick-at) 때문에 바로 끝나지 않게.
if [[ "${1:-}" == "--collect" ]]; then
  hm_acquire_lock "$COLLECT_LOCK_DIR" 1 || exit "$COLLECT_BUSY"
  trap 'hm_release_lock "$COLLECT_LOCK_DIR"' EXIT
  nice -n 10 "$DIR/backfill.sh" >/dev/null 2>&1 || true
  exit 0
fi

# 주기(분, lib의 hm_auto_interval_minutes): 예전 HM_BACKFILL_INTERVAL_HOURS(시간)는 새 값이 없을 때만 읽는다 — 0이면 끈다.
INTERVAL_MINUTES="$(hm_auto_interval_minutes)"
(( INTERVAL_MINUTES > 0 )) || exit 0
COLLECT_MINUTES="$(hm_collect_interval_minutes)"
LOCK_DIR="$HM_DATA_DIR/.backfill-due.lock"
# 정기 sweep 레인(정리·harvest·sync·autofix·릴리스 판정) lock. worker lock과 따로 둬 sweep이 길어도 다음 회차가 막히지 않는다(#1050).
SWEEP_LOCK_DIR="$HM_DATA_DIR/.backfill-sweep.lock"
# 회차 시작 시각(epoch). 없으면(이전 버전) 마지막 backfill 시각으로 판정한다.
TICK_FILE="$HM_DATA_DIR/.auto-tick-at"

# $1 시각(epoch)에서 $2분이 지났으면 참. launchd가 주기와 같은 간격으로 깨워도 밀리지 않게 30초 여유를 둔다.
elapsed_min() { # $1=epoch $2=minutes
  [[ "$1" =~ ^[0-9]+$ ]] || return 0
  (( $(date +%s) - $1 >= $2 * 60 - 30 ))
}
backfill_epoch() {
  local at=""
  at="$(jq -r '.components.backfill.last_attempt_at // empty' "$HM_DATA_DIR/health.json" 2>/dev/null || true)"
  [[ -n "$at" ]] && iso_to_epoch "$at"
}

last_tick="$(sed -n '1p' "$TICK_FILE" 2>/dev/null)"
[[ -n "$last_tick" ]] || last_tick="$(backfill_epoch)"
elapsed_min "$last_tick" "$INTERVAL_MINUTES" || exit 0

# 쉬는 동안만 돌리려면 HM_IDLE_MINUTES(분)를 둔다. 기본 0 = 사용자 활동을 기다리지 않는다.
IDLE_MINUTES="${HM_IDLE_MINUTES:-0}"; [[ "$IDLE_MINUTES" =~ ^[0-9]+$ ]] || IDLE_MINUTES=0
IDLE_WAIT_HOURS="${HM_IDLE_WAIT_HOURS:-4}"; [[ "$IDLE_WAIT_HOURS" =~ ^[0-9]+$ ]] || IDLE_WAIT_HOURS=4
BACKOFF_HOURS="${HM_LLM_BACKOFF_HOURS:-5}"; [[ "$BACKOFF_HOURS" =~ ^[0-9]+$ ]] || BACKOFF_HOURS=5

recently_active() { hm_recently_active "$IDLE_MINUTES"; }
in_usage_backoff() { hm_in_usage_backoff "$BACKOFF_HOURS"; }

# LLM 단계를 돌려도 되는지: 휴지 중이 아니고, HM_IDLE_MINUTES를 뒀으면 사용자가 쉬고 있을 때까지(최대 IDLE_WAIT_HOURS) 기다린다.
# 진행 중인 무인 실행은 여기서 보지 않는다 — 각 sweep이 자기 종류의 lock으로 판단한다.
# 넘긴 이유는 SKIP_REASON에 남긴다 — worker는 출력을 버리므로 이 기록이 없으면 왜 안 돌았는지 알 수 없다.
SKIP_REASON=""
llm_steps_ready() {
  local deadline=0
  in_usage_backoff && { SKIP_REASON=usage_backoff; return 1; }
  deadline=$(( $(date +%s) + IDLE_WAIT_HOURS * 3600 ))
  while recently_active; do
    (( $(date +%s) < deadline )) || { SKIP_REASON=never_idle; return 1; }
    sleep "${HM_IDLE_POLL_SECONDS:-300}"
  done
  return 0
}

# 회차마다 LLM 단계를 돌렸는지·넘긴 이유를 한 줄 남긴다(최근 200줄).
WORKER_STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# never_idle은 대기 상한 뒤에 기록되므로 회차 시작 시각(started_at)을 함께 남긴다.
schedule_log() { # $1=llm(ran|skipped|off) [$2=reason]
  local file="$HM_DATA_DIR/logs/schedule.jsonl"
  mkdir -p "${file%/*}" 2>/dev/null || return 0
  jq -cn --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg st "$WORKER_STARTED_AT" --arg llm "$1" --arg reason "${2:-}" \
    '{at:$at,started_at:$st,llm:$llm} + (if $reason == "" then {} else {reason:$reason} end)' >>"$file" 2>/dev/null || return 0
  if (( $(wc -l <"$file") > 200 )); then
    tail -n 200 "$file" >"$file.tmp" 2>/dev/null && mv "$file.tmp" "$file"
  fi
  return 0
}

if [[ "${1:-}" == "--worker" ]]; then
  hm_acquire_lock "$LOCK_DIR" 1 || exit 0
  trap 'hm_release_lock "$LOCK_DIR"' EXIT
  date +%s >"$TICK_FILE" 2>/dev/null || true
  # 수집은 transcript 전체를 훑어 무거우므로 수집 주기가 됐을 때만 한다. 수집 레인으로 띄우고 기다리지 않는다(#1252) —
  # 수집이 얼마나 걸리든 아래 이슈 감시 큐·자동 병합·이슈 PR 동기화가 자기 주기에 돈다.
  # health.json의 수집 시각은 수집이 끝날 때 쓰이므로 수집 중인 다음 회차도 여기 들어온다 — 두 번째 수집은 수집 lock이 막는다.
  collect_pid=""
  if elapsed_min "$(backfill_epoch)" "$COLLECT_MINUTES"; then
    "$DIR/backfill-due.sh" --collect </dev/null >/dev/null 2>&1 &
    collect_pid=$!
  fi
  llm_ready=0
  if [[ "${HM_DIGEST:-0}" != "1" && "${HM_HARVEST_AUTO:-0}" != "1" && "${HM_SYNC_AUTO:-0}" != "1" && "${HM_AUTOFIX_AUTO:-0}" != "1" && "${HM_ISSUE_AUTO:-0}" != "1" && "${HM_RELEASE_AUTO:-0}" != "1" ]]; then
    schedule_log off
  elif llm_steps_ready; then
    schedule_log ran
    llm_ready=1
    # 이 회차에서 무인 실행이 로그인 만료로 실패하면 뒤 단계(자동 수정)는 띄우지 않는다(#315).
    export HM_LLM_TICK_STARTED_AT="$WORKER_STARTED_AT"
    # 이슈 감시 큐: 진행 중 런·PR 동기화 뒤 새 이슈를 판정하고, 무인 실행이 비어 있으면 큐에서 1건을 띄운다.
    # sweep보다 먼저 돌아 sweep 소요 시간에 묶이지 않는다(#1050). 자동 수정(HM_AUTOFIX_AUTO)의 실행도 이 큐가 한다(#1197).
    [[ "${HM_ISSUE_AUTO:-0}" != "1" && "${HM_AUTOFIX_AUTO:-0}" != "1" ]] || "$DIR/issue-auto.sh" run >/dev/null 2>&1 || true
  else
    schedule_log skipped "$SKIP_REASON"
  fi
  # 자동 병합 대기열은 LLM 없이 PR 호스트 상태만 보므로 유휴·한도와 상관없이 매 회차 확인한다.
  if [[ "${HM_HARVEST_AUTO_MERGE:-0}" == "1" || "${HM_SYNC_AUTO_MERGE:-0}" == "1" || "${HM_ISSUE_AUTO_MERGE:-0}" == "1" ]]; then
    "$DIR/auto-merge.sh" sweep >/dev/null 2>&1 || true
  fi
  # 이슈 감시 큐의 PR 동기화(병합된 이슈 닫기·병합 뒤 검증)도 LLM이 없어 한도 휴지 중에도 매 회차 돈다(#838). run과 같은 tick lock이다.
  [[ "${HM_ISSUE_AUTO:-0}" != "1" && "${HM_AUTOFIX_AUTO:-0}" != "1" ]] || "$DIR/issue-auto.sh" sync >/dev/null 2>&1 || true
  "$DIR/check-update.sh" refresh >/dev/null 2>&1 || true
  # sweep 레인: worker lock을 놓아 다음 회차가 이슈 감시 큐를 돌 수 있게 하고, 정기 sweep끼리는 레인 lock으로 겹치지 않게 한다.
  # 앞 회차 레인이 아직 돌고 있으면 이번 회차 sweep은 건너뛴다. 종류별 lock(harvest·sync / autofix)은 각 sweep이 따로 잡는다.
  hm_release_lock "$LOCK_DIR"
  trap - EXIT
  # digest·harvest는 새로 회수된 세션이 필요하므로 이번 회차의 수집이 끝난 뒤에 돈다. 다른 회차의 수집이 돌고 있어
  # 이번 회차가 수집하지 못했으면(COLLECT_BUSY) sweep은 그 회차가 자기 수집 뒤에 돈다.
  collect_rc=0
  if [[ -n "$collect_pid" ]]; then
    wait "$collect_pid"
    collect_rc=$?
  fi
  (( llm_ready == 1 )) || exit 0
  (( collect_rc == 0 )) || exit 0
  [[ "${HM_DIGEST:-0}" == "1" || "${HM_HARVEST_AUTO:-0}" == "1" || "${HM_SYNC_AUTO:-0}" == "1" || "${HM_AUTOFIX_AUTO:-0}" == "1" || "${HM_RELEASE_AUTO:-0}" == "1" ]] || exit 0
  hm_acquire_lock "$SWEEP_LOCK_DIR" 1 || exit 0
  trap 'hm_release_lock "$SWEEP_LOCK_DIR"' EXIT
  [[ "${HM_DIGEST:-0}" == "1" ]] && { nice -n 10 "$DIR/digest.sh" run >/dev/null 2>&1 || true; }
  "$DIR/harvest-auto.sh" sweep >/dev/null 2>&1 || true
  # 모니터링 기반 자동 수정의 병합 뒤 재발 판정(LLM 없음). 수정 실행은 위 이슈 감시 큐가 한다(#1197).
  "$DIR/autofix-auto.sh" sweep >/dev/null 2>&1 || true
  # 릴리스 판정(#1327, 판정과 기록만). 모델 호출이 길어도 worker lock을 쥐지 않는 이 레인이라 이슈 감시 큐를 막지 않는다.
  [[ "${HM_RELEASE_AUTO:-0}" != "1" ]] || "$DIR/release-auto.sh" run >/dev/null 2>&1 || true
  exit 0
fi

# 이미 도는 중이면 띄우지 않는다. 판정은 worker의 lock이 최종 보장한다.
if [[ -d "$LOCK_DIR" ]] && kill -0 "$(sed -n '1p' "$LOCK_DIR/pid" 2>/dev/null || echo x)" 2>/dev/null; then
  exit 0
fi
if [[ "${HM_BACKFILL_FOREGROUND:-0}" == "1" ]]; then
  "$DIR/backfill-due.sh" --worker
else
  nohup "$DIR/backfill-due.sh" --worker </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi
exit 0
