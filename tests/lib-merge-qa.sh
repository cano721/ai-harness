#!/usr/bin/env bash
# 병합 뒤 qa 단계 영역(tests/workflow-merge-qa*.sh, #1317)이 source하는 공용 준비: 스모크만 있는 deploy 저장소 사실, /qa 보드·bug-fix 병합 헬퍼.
# tests/lib.sh·tests/lib-driver.sh·tests/lib-merge.sh 다음에 source한다. 단독 실행하지 않는다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다
export FAKE_PROTECTION=classic FAKE_PR_URL=https://github.com/acme/app/pull/7
QA_PY="$ROOT/scripts/qa.py"
# 배포 확인 없이 스모크만 있는 저장소 사실 — 개인 단계는 deploy(merge_config).
MP_QA='{"base":"main","verify":["target_ci","smoke"],"smoke_cmd":"true"}'
qa_run_dir() { dirname "$(find "$DRIVER_TMP/runs" -path "*/$(basename "$DRIVER_REPO")-*/*" -name state.json | head -n 1)"; }
qa_sum() { cksum <"$(qa_run_dir)/state.json"; }
qa_driver() { DRIVER_DATA_OVERRIDE="$MR_DATA" driver "$@"; }
qa_board() { # work-dir issues-json [qa.py board 인자...] → 작업 폴더에 issues.json을 두고 보드를 만든다(인덱스는 MR_DATA)
  local work="$1" issues="$2"
  shift 2
  mkdir -p "$work"
  printf '%s\n' "$issues" >"$work/issues.json"
  HARNESS_METRICS_DIR="$MR_DATA" python3 "$QA_PY" board --dir "$work" --issues "$work/issues.json" "$@" >/dev/null \
    || fail "qa.py board failed for $work"
}
bf_merge_run() { # scenario merge-settings-json → merge_run과 같고 bug-fix 그래프로 시작한다
  new_driver_repo "$1"
  with_policy pr-only auto
  as_host_repo github.com/acme/app
  jq --argjson m "$2" '.merge_policy = $m' "$DRIVER_REPO/.ai-harness/harness.json" >"$DRIVER_REPO/m.json" \
    && mv "$DRIVER_REPO/m.json" "$DRIVER_REPO/.ai-harness/harness.json"
  git -C "$DRIVER_REPO" commit -qam "repository facts"
  merge_config "$2"
  cp "$MR_DATA/config" "$DRIVER_TMP/data/config"
  qa_driver start --workflow bug-fix --runtime codex --request "total ignores tax"
}
