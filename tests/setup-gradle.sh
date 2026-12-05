#!/usr/bin/env bash
# 회귀 테스트 — setup.sh gradle-headless status|install|remove: Gradle 전역 init script 설치·상태·제거와
# 사용자가 둔 파일(foreign)·고친 사본(modified) 보존, GRADLE_USER_HOME 존중, 대화형 판단 재료(eligible) (#787)
# 모든 블록은 임시 HOME에서 돈다 — 실제 ~/.gradle은 건드리지 않는다.
# 실행: bash tests/run.sh setup-gradle
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=tests/lib-setup.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-setup.sh"

SETUP_CATALOG="$ROOT/catalog"
gh_sha() { { shasum -a 256 2>/dev/null || sha256sum; } | awk '{print $1}'; }

# T1 설치: 빈 GRADLE_USER_HOME은 없는 것으로 보고 $HOME/.gradle/init.d에 표식 달린 init script를 만든다.
SETUP_T="$TEST_TMP/install"
SETUP_ENV=(HOME="$SETUP_T/home" GRADLE_USER_HOME=)
mkdir -p "$SETUP_T/home"
GH_FILE="$SETUP_T/home/.gradle/init.d/ai-harness-headless.gradle"
out="$(setup_cmd gradle-headless install)" || fail "gradle-headless install exits 0"
assert_eq "installed" "$(jq -r '.action' <<<"$out")" "install on absent reports installed"
assert_eq "gradle gradle-headless" "$(jq -r '"\(.tool) \(.name)"' <<<"$out")" "install result names tool and option"
assert_file "$GH_FILE"
case "$(head -n 1 "$GH_FILE")" in
  "// ai-harness:managed gradle-headless sha256="*) ;;
  *) fail "first line carries the managed marker (actual=$(head -n 1 "$GH_FILE"))" ;;
esac
assert_eq "$(tail -n +2 "$GH_FILE" | gh_sha)" "$(head -n 1 "$GH_FILE" | sed 's/.*sha256=//')" "marker sha is the body sha"
assert_contains "$(cat "$GH_FILE")" "java.awt.headless" "init script body has java.awt.headless"
assert_contains "$(cat "$GH_FILE")" "withType(Test)" "init script body has withType(Test)"
assert_contains "$(cat "$GH_FILE")" "withType(JavaExec)" "init script body has withType(JavaExec)"
pass "gradle-headless install writes a marked init script under HOME/.gradle"

# T2 상태·멱등: 설치 직후 current, 다시 설치하면 unchanged이고 바이트가 같다.
assert_eq "current" "$(setup_cmd gradle-headless status | jq -r '.status')" "status after install is current"
assert_eq "$GH_FILE" "$(setup_cmd gradle-headless status | jq -r '.path')" "status path is the init script"
cp "$GH_FILE" "$SETUP_T/before.gradle"
assert_eq "unchanged" "$(setup_cmd gradle-headless install | jq -r '.action')" "reinstall is unchanged"
cmp -s "$SETUP_T/before.gradle" "$GH_FILE" || fail "reinstall keeps file bytes"
pass "gradle-headless status is current and reinstall is idempotent"

# T3 제거: 파일만 지우고 init.d는 둔다. 다시 지우면 absent·exit 0.
assert_eq "removed" "$(setup_cmd gradle-headless remove | jq -r '.action')" "remove current reports removed"
assert_not_file "$GH_FILE"
[[ -d "$SETUP_T/home/.gradle/init.d" ]] || fail "remove keeps init.d"
assert_eq "absent" "$(setup_cmd gradle-headless status | jq -r '.status')" "status after remove is absent"
out="$(setup_cmd gradle-headless remove)" || fail "remove on absent exits 0"
assert_eq "absent" "$(jq -r '.action' <<<"$out")" "remove on absent reports absent"
pass "gradle-headless remove deletes only the managed file"

# T4 foreign 보존: 표식 없는 같은 이름 파일은 install·remove가 건드리지 않는다.
printf 'allprojects { }\n' >"$GH_FILE"
cp "$GH_FILE" "$SETUP_T/foreign.gradle"
assert_eq "foreign" "$(setup_cmd gradle-headless status | jq -r '.status')" "unmarked file is foreign"
assert_eq "skipped foreign" "$(setup_cmd gradle-headless install | jq -r '"\(.action) \(.detail)"')" "install skips foreign"
assert_eq "skipped foreign" "$(setup_cmd gradle-headless remove | jq -r '"\(.action) \(.detail)"')" "remove skips foreign"
cmp -s "$SETUP_T/foreign.gradle" "$GH_FILE" || fail "foreign file kept as is"
rm -f "$GH_FILE"
mkdir -p "$GH_FILE"
assert_eq "foreign" "$(setup_cmd gradle-headless status | jq -r '.status')" "directory in place is foreign"
rmdir "$GH_FILE"
pass "gradle-headless leaves a foreign file alone"

# T5 modified 보존: 설치 후 본문을 고친 사본은 install·remove가 건드리지 않는다.
setup_cmd gradle-headless install >/dev/null
printf '// my tweak\n' >>"$GH_FILE"
cp "$GH_FILE" "$SETUP_T/modified.gradle"
assert_eq "modified" "$(setup_cmd gradle-headless status | jq -r '.status')" "edited body is modified"
assert_eq "skipped modified" "$(setup_cmd gradle-headless install | jq -r '"\(.action) \(.detail)"')" "install skips modified"
assert_eq "skipped modified" "$(setup_cmd gradle-headless remove | jq -r '"\(.action) \(.detail)"')" "remove skips modified"
cmp -s "$SETUP_T/modified.gradle" "$GH_FILE" || fail "modified file kept as is"
pass "gradle-headless leaves a user-modified copy alone"

# T6 outdated: 표식 sha가 본문과 맞지만 원본과 다르면 outdated, install이 updated로 다시 쓴다.
old_sha="$(printf '// old\n' | gh_sha)"
printf '// ai-harness:managed gradle-headless sha256=%s\n// old\n' "$old_sha" >"$GH_FILE"
assert_eq "outdated" "$(setup_cmd gradle-headless status | jq -r '.status')" "older managed body is outdated"
assert_eq "updated" "$(setup_cmd gradle-headless install | jq -r '.action')" "install on outdated reports updated"
assert_eq "current" "$(setup_cmd gradle-headless status | jq -r '.status')" "status after update is current"
pass "gradle-headless updates an outdated managed copy"

# T7 GRADLE_USER_HOME: 값이 있으면 그 아래 init.d를 쓰고 $HOME/.gradle은 만들지 않는다.
SETUP_T="$TEST_TMP/gradle-user-home"
SETUP_ENV=(HOME="$SETUP_T/home" GRADLE_USER_HOME="$SETUP_T/gh")
mkdir -p "$SETUP_T/home"
assert_eq "installed" "$(setup_cmd gradle-headless install | jq -r '.action')" "install under GRADLE_USER_HOME"
assert_file "$SETUP_T/gh/init.d/ai-harness-headless.gradle"
[[ ! -e "$SETUP_T/home/.gradle" ]] || fail "HOME/.gradle not created when GRADLE_USER_HOME is set"
assert_eq "$SETUP_T/gh/init.d/ai-harness-headless.gradle" "$(setup_cmd gradle-headless status | jq -r '.path')" "status path follows GRADLE_USER_HOME"
pass "gradle-headless respects GRADLE_USER_HOME"

# T8 판단 재료: Linux면 eligible=false, Darwin이고 Gradle 홈이 있으면 eligible·gradle_home=true. java 값은 호스트마다 달라 보지 않는다.
SETUP_T="$TEST_TMP/eligible"
mkdir -p "$SETUP_T/home/.gradle"
SETUP_ENV=(HOME="$SETUP_T/home" GRADLE_USER_HOME= HM_SETUP_PLATFORM=Linux)
out="$(setup_cmd gradle-headless status)"
assert_eq "Linux false absent" "$(jq -r '"\(.platform) \(.eligible) \(.status)"' <<<"$out")" "Linux is not eligible"
SETUP_ENV=(HOME="$SETUP_T/home" GRADLE_USER_HOME= HM_SETUP_PLATFORM=Darwin)
out="$(setup_cmd gradle-headless status)"
assert_eq "Darwin true true" "$(jq -r '"\(.platform) \(.gradle_home) \(.eligible)"' <<<"$out")" "Darwin with Gradle home is eligible"
assert_eq "boolean" "$(jq -r '.java | type' <<<"$out")" "java is a boolean"
assert_eq "gradle-headless" "$(jq -r '.name' <<<"$out")" "status names the option"
pass "gradle-headless status reports eligibility inputs"

# T9 인자 오류: 하위 명령이 없거나 모르면 exit 2.
set +e
setup_cmd gradle-headless >/dev/null 2>&1; rc=$?
setup_cmd gradle-headless bogus >/dev/null 2>&1; rc2=$?
set -e
assert_eq "2 2" "$rc $rc2" "missing or unknown gradle-headless subcommand exits 2"
pass "gradle-headless rejects bad arguments"

finish_tests
