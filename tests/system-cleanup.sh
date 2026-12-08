#!/usr/bin/env bash
# 회귀 테스트 — 개발 PC 메모리·디스크 정리 스킬 system-cleanup(scripts/system-cleanup)
# 실행: bash tests/run.sh system-cleanup
# 프로세스를 끄거나 사용자 폴더를 건드리지 않는다. 워크트리 판정·squash 반영·고른 것만 지우기·설정·예약 실행 사본·긴급 정리는
# tests/system-cleanup/test_cleanup.py(표준 unittest, 임시 HOME·임시 git 저장소)가 맡고, 여기서는 CLI 와 문서 연결을 본다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SC="$ROOT/scripts/system-cleanup/cleanup.py"
SC_HOME="$TEST_TMP/system-cleanup-home"
SC_DATA="$TEST_TMP/system-cleanup-data"
mkdir -p "$SC_HOME" "$SC_DATA"

if ! out="$(python3 "$ROOT/tests/system-cleanup/test_cleanup.py" 2>&1)"; then
  printf '%s\n' "$out" >&2
  fail "system-cleanup unit tests"
fi
pass "system-cleanup worktree judgement, squash detection, chosen-only clean, config, scheduled copy, emergency"

# 명령 설명과 잘못된 clean 사용은 아무것도 지우지 않고 안내만 한다
sc() { HOME="$SC_HOME" HM_DATA_DIR="$SC_DATA" python3 "$SC" "$@"; }
assert_contains "$(sc)" "report [--days N]" "no arguments prints usage"
assert_contains "$(sc clean)" "clean --auto" "clean without a target only explains"
assert_contains "$(sc clean --ids)" "--ids" "clean --ids without ids only explains"
[[ ! -e "$SC_DATA/system-cleanup/bin/cleanup.py" ]] || fail "scheduled copy is made only by install"
pass "system-cleanup CLI guards clean targets"

# 스킬이 Claude·Codex 양쪽에 노출되고, 안내 화면·README에 실린다.
assert_file "$ROOT/skills/system-cleanup/SKILL.md"
assert_file "$ROOT/skills/system-cleanup/agents/openai.yaml"
assert_contains "$(<"$ROOT/README.md")" "| \`/system-cleanup\` |" "README lists system-cleanup"
assert_contains "$(<"$ROOT/docs/skills.md")" "| \`/system-cleanup\` |" "docs/skills.md lists system-cleanup"
assert_contains "$(<"$ROOT/scripts/board/guide.json")" "\"skills/system-cleanup\"" "board guide lists system-cleanup"
assert_contains "$(<"$ROOT/skills/system-cleanup/SKILL.md")" "scripts/system-cleanup/cleanup.py" "SKILL.md points at the plugin script"
pass "system-cleanup skill is published for both hosts and documented"

finish_tests
