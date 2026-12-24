#!/usr/bin/env bash
# 리뷰에서 남은 항목(#1326) 영역(tests/workflow-review-notes*.sh)이 lib-driver.sh 다음에 source하는 공용 준비: 리뷰 항목 fixture와 저장 파일 위치.
# 영역 파일이 아니다. 단독 실행하지 않는다.
# shellcheck disable=SC2034  # 여기서 정한 값은 영역 파일이 쓴다
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "$3 (unexpected: $2)"; }
count_log() { grep -c -- "$1" "$FAKE_LOG" || true; }
SECTION="## 리뷰에서 남은 항목"
# 저장 파일은 시나리오마다 따로 둔다. driver()의 데이터 폴더(DRIVER_TMP/data)를 쓰고 project_id가 폴더 이름이다.
fu_dir() { printf '%s/data/followups/%s' "$DRIVER_TMP" "$(basename "$DRIVER_REPO")"; }
fu_file() { printf '%s/%s.json' "$(fu_dir)" "$(run_state .run_id)"; }
rn_repo() { # scenario git-policy [기존 파일]
  new_driver_repo "$1"
  with_policy "$2" auto
}
rn_start() { driver start --runtime codex --request "add feature"; }
export FAKE_REVIEW_EXTRA="" FAKE_REVIEW_EXTRA_2=""
NB='{"text":"empty input\nis slow","path":"feature.txt","symbol":"main","impact":"behavior"}'
NB_NONE='{"text":"rename the helper","path":"","symbol":"","impact":"none"}'
UP='{"text":"a large file may time out","path":"./src/b.sh:12","symbol":"","impact":"data"}'
