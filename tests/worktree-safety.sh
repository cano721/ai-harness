#!/usr/bin/env bash
# 회귀 테스트 — 워크트리 삭제 판정·삭제 공통 모듈(scripts/lib/worktree_safety.py)과 두 호출자의 일치
# (scripts/board/board-server.py · scripts/system-cleanup/cleanup.py · scripts/board/template.html 문구)
# 실행: bash tests/run.sh worktree-safety
# 판정·삭제 케이스는 tests/worktree-safety/test_worktree_safety.py(표준 unittest, 임시 HOME·bare 원격·가짜 gh·orca)가 맡는다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export TEST_TMP
# 묶음마다 임시 폴더가 따로라 동시에 돌린다. 새 클래스는 여기에 적는다(빠지면 아래 개수 비교가 실패한다)
WTS="$ROOT/tests/worktree-safety/test_worktree_safety.py"
WTS_PIDS=()
WTS_GROUPS=("Judgement" "Squash Bitbucket Screen" "Removal ScheduledCopy")
for i in 0 1 2; do
  # shellcheck disable=SC2086  # 클래스 이름 여럿을 인자로 나눈다
  python3 -B "$WTS" ${WTS_GROUPS[$i]} >"$TEST_TMP/wts-$i.log" 2>&1 &
  WTS_PIDS+=("$!")
done
WTS_FAILED=0
for i in 0 1 2; do
  wait "${WTS_PIDS[$i]}" || { cat "$TEST_TMP/wts-$i.log" >&2; WTS_FAILED=1; }
done
[[ "$WTS_FAILED" == 0 ]] || fail "worktree safety unit tests"
WTS_RAN="$(cat "$TEST_TMP"/wts-?.log | awk '$1 == "Ran" { n += $2 } END { print n + 0 }')"
assert_eq "$(grep -c '^    def test_' "$WTS")" "$WTS_RAN" "every worktree safety test runs in one of the groups"
pass "board and system-cleanup share one worktree judgement, removal and scheduled copy"

finish_tests
