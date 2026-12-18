#!/usr/bin/env bash
# 회귀 테스트 — /issue story-sync 번들 스크립트(#1228): 변경 지문, 사람의 수정 보호, 이미지·첨부, 본문 검사, 카드에 키 적기.
# 다루는 파일: skills/issue/scripts/story_sync.py skills/issue/SKILL.md scripts/issue-source.sh tests/issue-story-sync
# tests/fixtures/issue-story-sync docs/skills.md docs/configuration.md changelog.d/1228-story-sync-fingerprint.md
# 실행: bash tests/run.sh issue-story-sync
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SS_SCRIPT="$ROOT/skills/issue/scripts/story_sync.py"
SS_FIX="tests/fixtures/issue-story-sync"
SS_LOG="$TEST_TMP/story-sync.log"
ss_run() { # 저장소 루트에서 fixture 어댑터로 실행 → SS_OUT·SS_RC
  SS_RC=0
  SS_OUT="$(cd "$ROOT" && HM_STORY_SYNC_SOURCE="$SS_FIX/fake-source.sh" HM_STORY_SYNC_LOG="$SS_LOG" python3 -I "$SS_SCRIPT" "$@" 2>&1)" || SS_RC=$?
}

# AC-1~AC-8은 unittest가 본다(임시 파일은 $TEST_TMP 아래, 이름은 acme·example.com만).
out="$(TEST_TMP="$TEST_TMP" python3 -I -B "$ROOT/tests/issue-story-sync/test_story_sync.py" "$ROOT/skills/issue/scripts" 2>&1)" || fail "story_sync unit tests fail: $out"
assert_contains "$out" "OK" "story_sync unit tests pass"
pass "story-sync writes only confirmed changes and keeps tracker edits (#1228)"

# 배포 전 동작 검증이 그대로 부르는 fixture — 저장소 루트에서 네 명령이 계약대로 끝난다.
ss_run check-body "$SS_FIX/forbidden.md"
assert_eq 1 "$SS_RC" "check-body stops on forbidden.md"
for w in local-path file-url internal-link "4"; do assert_contains "$SS_OUT" "$w" "check-body names the rule and line: $w"; done
ss_run check-body "$SS_FIX/clean.md"
assert_eq 0 "$SS_RC" "check-body passes clean.md ($SS_OUT)"
: >"$SS_LOG"
ss_run plan --spec "$SS_FIX/new/spec.json" --format json
assert_eq "0|create|true|true" "$SS_RC|$(jq -r '"\(.state)|\(.plan_id | length > 0)|\(.body | contains("## 수용 기준"))"' <<<"$SS_OUT")" "plan previews a new issue"
ss_run apply --spec "$SS_FIX/unchanged/spec.json" --confirm unchanged --format json
assert_eq "0|unchanged|0" "$SS_RC|$(jq -r '"\(.state)|\(.sent | length)"' <<<"$SS_OUT")" "apply leaves an unchanged issue alone"
assert_contains "$(<"$SS_LOG")" "body #42" "apply reads the issue again"
assert_eq 0 "$(grep -cE '^(set_body|attach|set_record)' "$SS_LOG" || true)" "the fixtures send no write"
pass "story-sync fixtures behave as documented (#1228)"

# 표준 라이브러리만 쓰고 설치 사본에 바이트코드를 남기지 않는다.
SS_STDLIB=" argparse difflib fnmatch hashlib io ipaddress json os posixpath re shutil socket stat subprocess sys tempfile unicodedata zipfile "
assert_contains "$(<"$SS_SCRIPT")" "sys.dont_write_bytecode = True" "story_sync.py writes no bytecode"
SS_IMPORTS="$(grep -E '^(import|from) ' "$SS_SCRIPT" | awk '{print $2}' | cut -d. -f1 | sort -u | tr '\n' ' ')"
for m in $SS_IMPORTS; do
  case "$SS_STDLIB" in *" $m "*) ;; *) fail "story_sync.py imports only the standard library (found $m)" ;; esac
done
assert_eq "" "$(find "$ROOT/skills/issue" -name __pycache__ -print)" "the issue skill leaves no bytecode"
pass "story_sync.py is standard library only (#1228)"

# AC-10: 본문이 명령과 확인 규칙을 적는다.
SS_SEC="$(awk '/^## PRD 스토리 카드/{f=1; next} /^## /{f=0} f' "$ROOT/skills/issue/SKILL.md")"
for w in check-body bundle plan apply card-ref; do
  # shellcheck disable=SC2016  # 본문의 $ROOT를 문자 그대로 찾는다
  assert_contains "$SS_SEC" 'python3 -I $ROOT/skills/issue/scripts/story_sync.py '"$w" "the issue skill shows the $w command"
done
for w in "--confirm" "--overwrite-tracker-edits" "story-sync-forbid" "wiki markup" "conflict" "blocked" "first_sync" "{{image:" "사용자 확인 뒤"; do
  assert_contains "$SS_SEC" "$w" "the issue skill explains $w"
done
assert_contains "$(<"$ROOT/docs/configuration.md")" "story-sync-forbid" "the configuration guide documents the rule fence"
assert_contains "$(<"$ROOT/docs/skills.md")" "story_sync.py" "the skill guide names the script"
pass "the issue skill documents the story-sync commands (#1228)"

# 기획 저장소 판정(#1288): story-sync도 product-root로 기획 저장소를 정하고, workspace 멤버면 그 멤버 규칙을 따른다.
SS_ALL="$(<"$ROOT/skills/issue/SKILL.md")"
# shellcheck disable=SC2016  # 백틱·$ROOT를 문자 그대로 찾는다
for w in 'harness-manifest.sh product-root --root <세션 루트>' "여러 줄이면 사람에게 고르게" '`<기획 저장소>/AGENTS.md`' \
  "skill-rules --skill issue --root <기획 저장소>" "그 저장소에서 연 세션과 똑같이" "멤버 worktree" "멤버 본 체크아웃은 바꾸지 않는다"; do
  assert_contains "$SS_ALL" "$w" "story-sync finds the planning repository with product-root: $w"
done
pass "story-sync finds the planning repository with product-root (#1288)"

finish_tests
