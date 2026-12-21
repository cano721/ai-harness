#!/usr/bin/env bash
# 회귀 테스트 — 그래프 러너 — base 대비 새 오류 비교(base-compare)와 repair 범위 가드(#950)
# 실행: bash tests/run.sh workflow-feature-base-compare
# 가짜 검사는 tsc 없이 tsc 모양의 오류 줄을 찍는다. .git이 디렉토리면 작업 트리(head), 파일이면 base-compare가 만든 base worktree다.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-driver.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-driver.sh"
# shellcheck source=tests/lib-workflow-feature.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-workflow-feature.sh"

BC_DIR="$DRIVER_TMP/bc"
mkdir -p "$BC_DIR"
bc_cli() { # repo args... → BC_RC, BC_OUT (작업 트리에서 base-compare를 부른다)
  local repo="$1"
  shift
  BC_RC=0
  BC_OUT="$(cd "$repo" && bash "$DRIVER" base-compare "$@" 2>&1 </dev/null)" || BC_RC=$?
}
worktree_count() { git -C "$1" worktree list --porcelain | grep -c '^worktree '; }

# C1: base 쪽이 임시 경로 표기(../../<tmp>/…, 절대 경로)로 찍은 같은 오류는 새 오류가 아니다. 둘 다 exit 2여도 0이다.
# C6: 끝나면 임시 worktree가 남지 않고 작업 트리 HEAD가 그대로다.
cat >"$BC_DIR/path-only.sh" <<'EOF'
if [ -d .git ]; then p=node_modules/lib/x.d.ts; else p=../../tmp.ab12cd/node_modules/lib/x.d.ts; fi
printf "%s(1,2): error TS1005: ';' expected.\n" "$p"
printf '%s/node_modules/lib/y.d.ts(3,4): error TS1005: x\n' "$(pwd)"
exit 2
EOF
new_driver_repo bc_cli
BC_HEAD="$(git -C "$DRIVER_REPO" rev-parse HEAD)"
bc_cli "$DRIVER_REPO" --base HEAD -- "bash '$BC_DIR/path-only.sh'"
assert_eq "0" "$BC_RC" "an error that differs only by the base's temporary path is not new (out: $BC_OUT)"
assert_contains "$BC_OUT" "0 new errors" "base-compare reports zero new errors"
assert_eq "1" "$(worktree_count "$DRIVER_REPO")" "no base-compare worktree is left behind"
assert_eq "$BC_HEAD" "$(git -C "$DRIVER_REPO" rev-parse HEAD)" "base-compare does not move HEAD"
assert_eq "" "$(git -C "$DRIVER_REPO" status --porcelain)" "base-compare leaves the working tree clean"
pass "base-compare: same error with a different base path counts as no new error and cleans up its worktree"

# C1': base worktree에 심볼릭 링크로 건 node_modules를 실제 경로로 풀어 cwd 기준 상대 경로(../ 반복 + 저장소 절대 경로)로 찍어도 같은 오류다.
cat >"$BC_DIR/realpath.sh" <<'EOF'
nm="$(cd node_modules && pwd -P)"
if [ -d .git ]; then p=node_modules/lib/x.d.ts; else up="$(pwd -P | sed 's#[^/][^/]*#..#g')"; p="${up#/}$nm/lib/x.d.ts"; fi
printf "%s(1,2): error TS1005: ';' expected.\n" "$p"
exit 2
EOF
mkdir -p "$DRIVER_REPO/node_modules/lib"
: >"$DRIVER_REPO/node_modules/lib/x.d.ts"
BC_INFO="$(git -C "$DRIVER_REPO" rev-parse --absolute-git-dir)/info"; mkdir -p "$BC_INFO" && printf 'node_modules/\n' >>"$BC_INFO/exclude"
mkdir -p "$BC_DIR/run-realpath"
BC_RC=0
BC_OUT="$(cd "$DRIVER_REPO" && HM_RUN_DIR="$BC_DIR/run-realpath" bash "$DRIVER" base-compare --base HEAD -- "bash '$BC_DIR/realpath.sh'" 2>&1 </dev/null)" || BC_RC=$?
assert_eq "0" "$BC_RC" "a ../-prefixed absolute repo path in the base output is not new (out: $BC_OUT)"
assert_contains "$(cat "$BC_DIR"/run-realpath/base-compare/*.base.txt 2>/dev/null || true)" "../" "the base printed a ../-prefixed path"
assert_contains "$(cat "$BC_DIR"/run-realpath/base-compare/*.base-keys.txt 2>/dev/null || true)" "TS1005	node_modules/lib/x.d.ts	';' expected." "the ../ prefix is stripped together with the repo root"
rm -rf "$DRIVER_REPO/node_modules"
pass "base-compare: a realpath-resolved relative path to the symlinked node_modules counts as the same error"

# #1299: TMPDIR 이 심볼릭 링크(macOS /var → /private/var)면 도구가 찍는 실제 경로는 "접두어 + 논리 경로"다.
# 루트를 긴 것부터 지워야 논리 루트가 실제 경로 가운데에서 먼저 지워져 "/private" 조각이 남지 않는다.
BC_PFX="$DRIVER_TMP/pfx"
mkdir -p "$BC_PFX$DRIVER_TMP/tmplink"
ln -s "$BC_PFX$DRIVER_TMP/tmplink" "$DRIVER_TMP/tmplink"
cat >"$BC_DIR/physical.sh" <<'EOF'
printf '%s/src/a.tsx\n' "$(pwd -P)"
printf '  1:1  warning  Unexpected console statement  no-console\n'
exit 0
EOF
BC_RC=0
BC_OUT="$(cd "$DRIVER_REPO" && TMPDIR="$DRIVER_TMP/tmplink" bash "$DRIVER" base-compare --base HEAD -- "bash '$BC_DIR/physical.sh'" 2>&1 </dev/null)" || BC_RC=$?
assert_eq "0" "$BC_RC" "a base path printed through the physical temp root is not new (out: $BC_OUT)"
assert_contains "$BC_OUT" "0 new errors" "base-compare strips the physical temp root whole"
pass "base-compare strips roots longest first so a symlinked TMPDIR leaves no path fragment (#1299)"

# C2: head에만 있는 오류 한 줄은 새 오류다(exit 1, 그 줄만 출력). 줄·열만 다른 같은 오류는 새 오류가 아니다.
cat >"$BC_DIR/new-error.sh" <<'EOF'
printf "node_modules/lib/x.d.ts(1,2): error TS1005: ';' expected.\n"
if [ -d .git ]; then
  printf "src/b.ts(12,5): error TS2304: Cannot find name 'x'.\n"
  printf "src/a.ts(3,4): error TS2322: Type 'string' is not assignable to type 'number'.\n"
else
  printf "src/b.ts(10,1): error TS2304: Cannot find name 'x'.\n"
fi
exit 2
EOF
bc_cli "$DRIVER_REPO" --base HEAD -- "bash '$BC_DIR/new-error.sh'"
assert_eq "1" "$BC_RC" "a new error fails base-compare (out: $BC_OUT)"
assert_contains "$BC_OUT" "src/a.ts(3,4): error TS2322: Type 'string' is not assignable to type 'number'." "the new error line is printed"
[[ "$BC_OUT" != *"src/b.ts"* ]] || fail "an error whose line and column moved is not new: $BC_OUT"
[[ "$BC_OUT" != *"node_modules/lib/x.d.ts"* ]] || fail "an error on both sides is not printed: $BC_OUT"
assert_eq "1" "$(worktree_count "$DRIVER_REPO")" "no worktree is left after a failing comparison"
pass "base-compare: a head-only error fails and line or column moves do not"

# 진단 줄을 하나도 못 뽑았는데 head가 실패하면 head 종료 코드를 그대로 낸다(실패를 숨기지 않는다).
bc_cli "$DRIVER_REPO" --base HEAD -- "printf 'boom\\n'; exit 3"
assert_eq "3" "$BC_RC" "a failing head without diagnostics keeps its exit code (out: $BC_OUT)"
assert_contains "$BC_OUT" "boom" "the head output is shown when no diagnostic was recognized"
bc_cli "$DRIVER_REPO" --base no-such-ref -- "true"
assert_eq "2" "$BC_RC" "an unknown base ref is a usage error"
bc_cli "$DRIVER_REPO" --base HEAD
assert_eq "2" "$BC_RC" "base-compare without -- <command> is a usage error"
pass "base-compare: unparsed head failures keep their exit code and usage errors exit 2"

# 런 디렉토리(HM_RUN_DIR)가 있으면 base 출력과 정규화 키를 남긴다 — repair 범위 가드의 근거다.
mkdir -p "$BC_DIR/run"
BC_RC=0
BC_OUT="$(cd "$DRIVER_REPO" && HM_RUN_DIR="$BC_DIR/run" bash "$DRIVER" base-compare --base HEAD -- "bash '$BC_DIR/path-only.sh'" 2>&1)" || BC_RC=$?
assert_eq "0" "$BC_RC" "base-compare passes with a run directory"
BC_KEYS="$(cat "$BC_DIR"/run/base-compare/*.base-keys.txt 2>/dev/null || true)"
assert_contains "$BC_KEYS" "TS1005	node_modules/lib/x.d.ts	';' expected." "the base keys hold (code, normalized path, message)"
assert_contains "$(cat "$BC_DIR"/run/base-compare/*.base.txt 2>/dev/null || true)" "../../tmp.ab12cd/node_modules/lib/x.d.ts" "the raw base output is kept"
pass "base-compare: the base output and keys are recorded under the run directory"

# feature 런(C1): 경로 표기만 다른 같은 오류를 Brief check로 둔 런은 repair 없이 통과하고 user_decision에 닿지 않는다.
bc_run() { # scenario check → 승인까지 돌린 런
  new_driver_repo "$1"
  with_policy pr-only ""
  mkdir -p "$DRIVER_REPO/src" "$DRIVER_REPO/docs"
  printf 'broken\n' >"$DRIVER_REPO/docs/x.md"
  printf 'v1\n' >"$DRIVER_REPO/src/lib.ts"
  printf 'call(1)\n' >"$DRIVER_REPO/src/caller.ts"
  git -C "$DRIVER_REPO" add -A && git -C "$DRIVER_REPO" commit -qm base
  git -C "$DRIVER_REPO" branch bcbase
  FAKE_CHECK="$2" driver start --runtime codex --request "add feature"
  say_in_claude "승인"
  FAKE_CHECK="$2" driver resume
}
repair_checkpoint() { # → repair 뒤 체크포인트 커밋
  local c
  for c in $(run_state '(.checkpoints // [])[]'); do
    [[ "$(git -C "$DRIVER_REPO" log -1 --format=%s "$c")" == *repair-1* ]] && { printf '%s' "$c"; return 0; }
  done
}
bc_run bc_path "bash '$DRIVER' base-compare --base bcbase -- \"bash '$BC_DIR/path-only.sh'\""
assert_eq "0" "$(run_state .attempts)" "a path-only difference needs no repair ($DRIVER_OUT)"
[[ "$(run_state .status)" != user_decision ]] || fail "a path-only difference does not reach user_decision: $DRIVER_OUT"
[[ "$(brief_history)" != *user_decision* ]] || fail "the run never goes to user_decision: $(brief_history)"
assert_eq "1" "$(worktree_count "$DRIVER_REPO")" "the run leaves no base-compare worktree"
pass "feature runner: a base-compare check with only path differences passes without repair"

# C3: base-compare 기록에 base 실패로 남은 범위 밖 파일(docs/x.md)을 repair가 고치면 되돌리고 보고한다.
# 같은 repair가 고친 범위 안 파일(deliver가 만든 src/a.ts)은 그대로 남는다.
cat >"$BC_DIR/scope.sh" <<'EOF'
rc=0
if grep -q broken docs/x.md 2>/dev/null; then printf 'docs/x.md(1,1): error MD001: heading broken\n'; rc=2; fi
if [ -f src/a.ts ] && ! grep -q fixed src/a.ts; then printf "src/a.ts(3,4): error TS2322: bad type\n"; rc=2; fi
if grep -q v2 src/lib.ts && ! grep -q updated src/caller.ts; then printf 'src/caller.ts(5,1): error TS2554: Expected 2 arguments\n'; rc=2; fi
exit "$rc"
EOF
SCOPE_CHECK="bash '$DRIVER' base-compare --base bcbase -- \"bash '$BC_DIR/scope.sh'\""
FAKE_DELIVER_SH="printf 'let a = 1\\n' >src/a.ts" FAKE_REPAIR_SH="printf 'fixed\\n' >src/a.ts; printf 'clean\\n' >docs/x.md" bc_run bc_revert "$SCOPE_CHECK"
assert_eq "1" "$(run_state .attempts)" "one repair fixes the new error ($DRIVER_OUT)"
BC_CP="$(repair_checkpoint)"
[[ -n "$BC_CP" ]] || fail "a repair checkpoint commit exists: $(run_state .checkpoints)"
BC_CP_FILES="$(git -C "$DRIVER_REPO" show --name-only --format= "$BC_CP")"
assert_contains "$BC_CP_FILES" "src/a.ts" "the in-scope repair change is kept"
[[ "$BC_CP_FILES" != *docs/x.md* ]] || fail "the out-of-scope fix of a base failure is reverted: $BC_CP_FILES"
assert_eq "broken" "$(cat "$DRIVER_REPO/docs/x.md")" "docs/x.md is back to its content before the repair"
assert_contains "$(run_state '(.repair_scope_reports // []) | join("\n")')" "reverted docs/x.md" "the revert is reported as a finding"
assert_contains "$(<"$(run_dir)/progress.log")" "reverted docs/x.md" "the revert is logged"
assert_contains "$(<"$FAKE_LOG.repair.prompt")" "already fails" "the repair prompt tells it not to fix base failures outside the scope"
pass "repair scope guard: reverts an out-of-scope fix of a failure the base-compare record shows on the base"

# C4: base는 통과하고 브랜치 변경(src/lib.ts) 뒤에만 실패한 src/caller.ts를 repair가 고치면 되돌리지 않는다.
FAKE_DELIVER_SH="printf 'v2\\n' >src/lib.ts" FAKE_REPAIR_SH="printf 'call(1, 2) updated\\n' >src/caller.ts" bc_run bc_keep "$SCOPE_CHECK"
assert_eq "1" "$(run_state .attempts)" "one repair fixes the caller ($DRIVER_OUT)"
BC_CP="$(repair_checkpoint)"
assert_contains "$(git -C "$DRIVER_REPO" show --name-only --format= "$BC_CP")" "src/caller.ts" "a fix of a file that fails only after the branch change is kept"
[[ "$(run_state '(.repair_scope_reports // []) | join("\n")')" != *reverted* ]] || fail "nothing is reverted: $(run_state .repair_scope_reports)"
pass "repair scope guard: keeps a fix of a file that fails only after the branch change"

# C5: base-compare 기록이 없는 검사에서 repair가 범위 밖 파일을 고치면 변경은 두고 보고만 남긴다(base를 다시 돌리지 않는다).
FAKE_DELIVER_SH="printf 'v1\\n' >feature.txt" FAKE_REPAIR_SH="printf 'fixed\\n' >feature.txt; printf 'tidy\\n' >docs/x.md" \
  bc_run bc_noevidence "grep -q fixed feature.txt"
assert_eq "1" "$(run_state .attempts)" "one repair fixes the check ($DRIVER_OUT)"
BC_CP="$(repair_checkpoint)"
assert_contains "$(git -C "$DRIVER_REPO" show --name-only --format= "$BC_CP")" "docs/x.md" "an out-of-scope change without base evidence is kept"
assert_contains "$(run_state '(.repair_scope_reports // []) | join("\n")')" "kept docs/x.md" "the kept out-of-scope change is reported"
[[ ! -d "$(run_dir)/base-compare" ]] || fail "the guard does not run base-compare by itself"
pass "repair scope guard: keeps and reports an out-of-scope change when no base record shows a base failure"

finish_tests
