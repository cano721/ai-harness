#!/usr/bin/env bash
# 회귀 테스트 — 설치 스모크(scripts/smoke-install.sh, #717): 한 커밋을 임시 HOME에 설치해 생성물·짧은 러너 실행을 보고,
# 사용자 HOME·네트워크를 건드리지 않으며 끝나면 임시 디렉토리를 지운다. 이 저장소 merge_policy.smoke_cmd 등록.
# 고정 픽스처 저장소: tests/fixtures/smoke/repo
# 실행: bash tests/run.sh smoke-install
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# 작업 트리 내용(추적 + 미추적 새 파일)을 커밋한 임시 사본 저장소. 아직 커밋하지 않은 변경도 스모크 대상이 된다.
SM_REPO="$TEST_TMP/sm-repo"
mkdir -p "$SM_REPO"
(cd "$ROOT" && git ls-files -z -co --exclude-standard | tar --null -T - -cf -) | tar -x -C "$SM_REPO"
git -C "$SM_REPO" init -q
git -C "$SM_REPO" add -A
git -C "$SM_REPO" -c user.email=t@example.com -c user.name=t commit -q -m snapshot
# 감시용 HOME: 스모크가 HOME 대신 써 버리면 바뀐다. 가짜 gh·curl은 부르면 기록을 남긴다.
SM_HOME="$TEST_TMP/sentinel-home"
mkdir -p "$SM_HOME/.ai-harness" "$SM_HOME/.claude/plugins" "$TEST_TMP/tmp" "$TEST_TMP/sm-bin"
printf 'HM_ISSUE_AUTO=1\n' >"$SM_HOME/.ai-harness/config"
printf '{"marker":true}\n' >"$SM_HOME/.claude/plugins/installed_plugins.json"
for sm_tool in gh curl; do
  printf '#!/bin/sh\necho "%s $*" >>"%s"\nexit 0\n' "$sm_tool" "$TEST_TMP/sm-net.log" >"$TEST_TMP/sm-bin/$sm_tool"
  chmod +x "$TEST_TMP/sm-bin/$sm_tool"
done
sm_snapshot() { (cd "$SM_HOME" && find . -type f -print | LC_ALL=C sort | while IFS= read -r f; do printf '%s ' "$f"; cksum <"$f"; done); }
SM_BEFORE="$(sm_snapshot)"
sm_run() { # args... → SM_RC, SM_OUT
  SM_RC=0
  SM_OUT="$(cd "$SM_REPO" && HOME="$SM_HOME" TMPDIR="$TEST_TMP/tmp" PATH="$TEST_TMP/sm-bin:$PATH" bash "$SM_REPO/scripts/smoke-install.sh" "$@" 2>&1)" || SM_RC=$?
}

# SM-1: 성공 — 생성 단계와 review 단계가 통과하고, HOME·TMPDIR·네트워크에 흔적이 없다.
sm_run --ref HEAD
assert_eq "0" "$SM_RC" "the smoke passes on the working tree snapshot ($SM_OUT)"
assert_contains "$SM_OUT" "smoke: generate ok" "the generate step passes"
assert_contains "$SM_OUT" "smoke: review ok" "the review run passes"
assert_eq "$SM_BEFORE" "$(sm_snapshot)" "the sentinel HOME is untouched"
assert_eq "" "$(find "$TEST_TMP/tmp" -mindepth 1 -print)" "the temporary root is removed"
assert_not_file "$TEST_TMP/sm-net.log"
pass "smoke-install installs a commit in a temporary HOME and runs a short review"

# SM-2: 실패 — 생성물(러너 템플릿)에 문법 오류가 든 ref는 실패 단계 이름과 함께 0이 아닌 값으로 끝난다.
printf 'if then\n' >>"$SM_REPO/templates/workflow-driver/workflow-driver.sh"
git -C "$SM_REPO" -c user.email=t@example.com -c user.name=t commit -q -am broken
sm_run --ref HEAD --repo "$SM_REPO"
[[ "$SM_RC" != 0 ]] || fail "a broken ref fails the smoke"
assert_contains "$SM_OUT" "smoke: generate FAILED" "the failing step is named"
assert_contains "$SM_OUT" "workflow-driver.sh" "the failing file is named"
assert_eq "$SM_BEFORE" "$(sm_snapshot)" "the sentinel HOME is untouched after a failure"
assert_eq "" "$(find "$TEST_TMP/tmp" -mindepth 1 -print)" "the temporary root is removed after a failure"
assert_not_file "$TEST_TMP/sm-net.log"
sm_run --ref no-such-ref
assert_eq "2" "$SM_RC" "an unknown ref is a usage error"
pass "smoke-install names the failing step and cleans up"

# SM-3: 이 저장소의 병합 뒤 스모크로 등록돼 있다.
SM_CMD="$(jq -r '.merge_policy.smoke_cmd' "$ROOT/.ai-harness/harness.json")"
assert_eq "scripts/smoke-install.sh --fetch-missing --ref \"\$HM_MERGE_COMMIT\"" "$SM_CMD" "merge_policy.smoke_cmd runs the install smoke on the merge commit"
pass "smoke_cmd is registered"

# SM-4: 러너 post_merge_verify 경로 — 런 작업 트리(cwd)에는 호스트가 만든 병합 커밋이 아직 없다. 등록된 smoke_cmd가
# 그 커밋을 origin에서 받아 와 스모크를 통과하고, --fetch-missing이 없으면 unknown ref(2)로 끝난다(회귀 재현).
SM_ORIGIN="$TEST_TMP/sm-origin.git"
SM_BASE="$(git -C "$SM_REPO" rev-parse HEAD~1)"
git init -q --bare "$SM_ORIGIN"
git -C "$SM_REPO" push -q "$SM_ORIGIN" "$SM_BASE:refs/heads/develop"
git clone -q --branch develop "$SM_ORIGIN" "$TEST_TMP/sm-run"
git clone -q --branch develop "$SM_ORIGIN" "$TEST_TMP/sm-host"
printf 'merged\n' >>"$TEST_TMP/sm-host/tests/fixtures/smoke/repo/README.md"
git -C "$TEST_TMP/sm-host" -c user.email=t@example.com -c user.name=t commit -q -am "merge"
git -C "$TEST_TMP/sm-host" push -q origin develop
SM_MERGE="$(git -C "$TEST_TMP/sm-host" rev-parse HEAD)"
git -C "$TEST_TMP/sm-run" cat-file -e "$SM_MERGE^{commit}" 2>/dev/null && fail "the run worktree must not have the merge commit yet"
sm_driver() { # smoke_cmd → SM_RC, SM_OUT (driver와 같이 cd "$REPO" && bash -c "$cmd")
  SM_RC=0
  SM_OUT="$(cd "$TEST_TMP/sm-run" && HOME="$SM_HOME" TMPDIR="$TEST_TMP/tmp" PATH="$TEST_TMP/sm-bin:$PATH" \
    HM_MERGE_COMMIT="$SM_MERGE" HM_BASE_BRANCH=develop HM_PR_URL=https://example.com/pr/1 bash -c "$1" 2>&1 </dev/null)" || SM_RC=$?
}
sm_driver "${SM_CMD/--fetch-missing /}"
assert_eq "2" "$SM_RC" "without --fetch-missing the missing merge commit is an unknown ref ($SM_OUT)"
sm_driver "$SM_CMD"
assert_eq "0" "$SM_RC" "the registered smoke_cmd fetches the merge commit and passes ($SM_OUT)"
assert_contains "$SM_OUT" "smoke: review ok" "the review run passes on the fetched merge commit"
assert_eq "$SM_BEFORE" "$(sm_snapshot)" "the sentinel HOME is untouched"
assert_eq "" "$(find "$TEST_TMP/tmp" -mindepth 1 -print)" "the temporary root is removed"
assert_not_file "$TEST_TMP/sm-net.log"
pass "smoke_cmd fetches a merge commit missing from the run worktree"

finish_tests
