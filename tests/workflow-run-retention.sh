#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — run 폴더 보관 정리 prune-runs(#1304)
# HM_RUN_ARTIFACT_RETENTION_DAYS(기본 14)일 지난 run은 큰 산출물만, HM_RUN_RETENTION_DAYS(기본 365)일 지난 run은 폴더째 지운다.
# 판정 기록(state.json·progress.log·json·log·out·스크린샷)은 남기고, 진행 중인 run(살아 있는 러너·최근 갱신)은 건드리지 않는다.
# 실행: bash tests/run.sh workflow-run-retention
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"

RR_SLEEP_PID=""
assert_gone() { [[ ! -e "$1" ]] || fail "$2 (still there: $1)"; }
# root name days status [pid lstart] → <root>/repo-aaaa1111/<name>: 최근 활동이 days일 전인 run(state·로그·캡처·사본·빌드·trace)
rr_make() {
  local root="$1" name="$2" days="$3" status="$4" pid="${5:-}" lstart="${6:-}" d at stamp
  d="$root/repo-aaaa1111/$name"
  mkdir -p "$d/ui-review-1/shots" "$d/ui-review-1/base" "$d/ui-review-1/dist"
  at="$(jq -rn --argjson n "$days" '(now - $n * 86400) | floor | todate')"
  stamp="$(jq -rn --argjson n "$days" '(now - $n * 86400) | floor | strflocaltime("%Y%m%d%H%M")')"
  jq -n --arg id "$name" --arg at "$at" --arg st "$status" --arg pid "$pid" --arg ls "$lstart" \
    '{run_id:$id, workflow:"feature", repo:"/nowhere/repo", node:"ui_review", status:$st, started_at:$at, history:[{from:"review", to:"ui_review", at:$at}]}
      + (if $pid == "" then {} else {process:{pid:($pid | tonumber), lstart:$ls}} end)' >"$d/state.json"
  printf '[implement-feature] ui_review\n' >"$d/progress.log"
  echo '{}' >"$d/brief.json"
  echo '{}' >"$d/ui-review-1.out"
  echo png >"$d/ui-review-1/shots/a.png"
  echo '{"name":"app"}' >"$d/ui-review-1/base/package.json"
  echo 'x()' >"$d/ui-review-1/dist/app.js"
  echo zip >"$d/trace.zip"
  find "$d" -exec touch -t "$stamp" {} +
}
rr_snapshot() { # dir → 파일 경로·수정 시각·cksum 목록
  local f
  find "$1" | LC_ALL=C sort | while IFS= read -r f; do
    if [[ -f "$f" ]]; then
      printf '%s %s %s\n' "$f" "$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")" "$(cksum <"$f")"
    else
      printf '%s\n' "$f"
    fi
  done
}
rr_prune() { # root [env...] -- args... → RR_RC, RR_OUT
  local root="$1"
  shift
  local envs=()
  while (($#)) && [[ "$1" != -- ]]; do envs+=("$1"); shift; done
  [[ "${1:-}" != -- ]] || shift
  RR_RC=0
  RR_OUT="$(cd "$TEST_TMP" && env HM_FEATURE_RUNS_DIR="$root" ${envs[@]+"${envs[@]}"} bash "$DRIVER" prune-runs "$@" 2>&1)" || RR_RC=$?
}

# 살아 있는 러너 대역: 인자에 $TEST_TMP를 둬 영역 정리가 끈다.
bash -c 'sleep 300; :' "$TEST_TMP" >/dev/null 2>&1 </dev/null &
RR_SLEEP_PID=$!
disown "$RR_SLEEP_PID" 2>/dev/null || true
RR_SLEEP_LSTART="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$RR_SLEEP_PID")"
[[ -n "$RR_SLEEP_LSTART" ]] || fail "could not read the start time of the stand-in runner"

# C4·C6·C7: 20일 지난 done run은 큰 산출물만 지워지고 판정 기록이 남는다. 1일 된 run과 살아 있는 러너의 run은 그대로다.
RR="$TEST_TMP/runs"
rr_make "$RR" old-done 20 "done"
rr_make "$RR" recent 1 "done"
rr_make "$RR" locked 20 running "$RR_SLEEP_PID" "$RR_SLEEP_LSTART"
RR_RECENT_BEFORE="$(rr_snapshot "$RR/repo-aaaa1111/recent")"
RR_LOCKED_BEFORE="$(rr_snapshot "$RR/repo-aaaa1111/locked")"
rr_prune "$RR" -- --json
assert_eq "0" "$RR_RC" "prune-runs exits 0 ($RR_OUT)"
assert_eq "3:1:0:2:false" "$(jq -r '"\(.checked):\(.pruned_artifacts):\(.removed_runs):\(.skipped_active):\(.dry_run)"' <<<"$RR_OUT")" "the JSON summary counts the runs ($RR_OUT)"
[[ "$(jq -r '.freed_bytes' <<<"$RR_OUT")" -gt 0 ]] || fail "freed_bytes is not positive ($RR_OUT)"
RR_D="$RR/repo-aaaa1111/old-done"
assert_gone "$RR_D/ui-review-1/base" "the code copy of an old run is removed"
assert_gone "$RR_D/ui-review-1/dist" "the build of an old run is removed"
assert_gone "$RR_D/trace.zip" "a trace of an old run is removed"
for f in state.json progress.log brief.json ui-review-1.out ui-review-1/shots/a.png; do
  assert_file "$RR_D/$f"
done
assert_contains "$(tail -n 1 "$RR_D/progress.log")" "retention: removed " "progress.log records the retention cleanup"
assert_contains "$(tail -n 1 "$RR_D/progress.log")" "older than 14 days" "the record names the retention period"
pass "C4: an old run loses its bulky artifacts and keeps its records"
assert_eq "$RR_RECENT_BEFORE" "$(rr_snapshot "$RR/repo-aaaa1111/recent")" "a recently updated run is left as it was"
pass "C6: a recently updated run is left as it was"
assert_eq "$RR_LOCKED_BEFORE" "$(rr_snapshot "$RR/repo-aaaa1111/locked")" "a run whose recorded runner is alive is left as it was"
pass "C7: a run with a live runner is left as it was regardless of age"

# C5: 400일 지난 run은 폴더째 지워진다. HM_RUN_RETENTION_DAYS=0이면 폴더는 남고 산출물만 지워진다.
RR5="$TEST_TMP/runs5"
rr_make "$RR5" ancient 400 "done"
rr_prune "$RR5" -- --json
assert_eq "0:1" "$RR_RC:$(jq -r '.removed_runs' <<<"$RR_OUT")" "a run past HM_RUN_RETENTION_DAYS is removed ($RR_OUT)"
assert_gone "$RR5/repo-aaaa1111/ancient" "the whole folder of a run past the retention is removed"
rr_make "$RR5" ancient 400 "done"
rr_prune "$RR5" HM_RUN_RETENTION_DAYS=0 -- --json
assert_eq "0:0:1" "$RR_RC:$(jq -r '"\(.removed_runs):\(.pruned_artifacts)"' <<<"$RR_OUT")" "HM_RUN_RETENTION_DAYS=0 keeps the folder ($RR_OUT)"
assert_file "$RR5/repo-aaaa1111/ancient/state.json"
assert_gone "$RR5/repo-aaaa1111/ancient/trace.zip" "the artifacts are still removed when the folder is kept"
pass "C5: a run past HM_RUN_RETENTION_DAYS is removed unless the retention is off"

# C8: --dry-run은 아무것도 지우지 않고 대상만 센다. HM_RUN_ARTIFACT_RETENTION_DAYS=0이면 산출물을 지우지 않는다. 알 수 없는 인자는 2.
RR8="$TEST_TMP/runs8"
rr_make "$RR8" old-done 20 "done"
RR8_BEFORE="$(rr_snapshot "$RR8")"
rr_prune "$RR8" -- --dry-run --json
assert_eq "0:true:1" "$RR_RC:$(jq -r '"\(.dry_run):\(.pruned_artifacts)"' <<<"$RR_OUT")" "a dry run counts the run it would prune ($RR_OUT)"
assert_eq "$RR8_BEFORE" "$(rr_snapshot "$RR8")" "a dry run changes no file"
rr_prune "$RR8" -- --dry-run
assert_eq "0" "$RR_RC" "a dry run without --json exits 0"
assert_contains "$RR_OUT" "dry run" "the one-line summary says it was a dry run"
assert_eq "$RR8_BEFORE" "$(rr_snapshot "$RR8")" "a dry run without --json changes no file"
rr_prune "$RR8" HM_RUN_ARTIFACT_RETENTION_DAYS=0 -- --json
assert_eq "0:0" "$RR_RC:$(jq -r '.pruned_artifacts' <<<"$RR_OUT")" "HM_RUN_ARTIFACT_RETENTION_DAYS=0 turns artifact cleanup off ($RR_OUT)"
assert_eq "$RR8_BEFORE" "$(rr_snapshot "$RR8")" "artifact cleanup off changes no file"
rr_prune "$RR8" -- --bogus
assert_eq "2" "$RR_RC" "an unknown option is a usage error"
assert_eq "$RR8_BEFORE" "$(rr_snapshot "$RR8")" "a usage error changes no file"
pass "C8: dry run, artifact retention off, and usage errors change nothing"

kill "$RR_SLEEP_PID" 2>/dev/null || true
pkill -P "$RR_SLEEP_PID" 2>/dev/null || true
finish_tests
