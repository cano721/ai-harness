#!/usr/bin/env bash
# 회귀 테스트 — 기획 스킬 번들 스크립트(decision-needed·catalog·meeting-notes·policy-code-check·dev-request, #1225):
# 같은 입력에 같은 출력, 판정·보고, 기본값 동작, 연결된 코드 저장소(링크된 worktree) 세션, 본문의 Bundled script 절.
# 다루는 파일: skills/decision-needed/scripts skills/catalog/scripts skills/meeting-notes/scripts skills/policy-code-check/scripts
# skills/dev-request/scripts skills/decision-needed/SKILL.md skills/catalog/SKILL.md skills/meeting-notes/SKILL.md
# skills/policy-code-check/SKILL.md skills/dev-request/SKILL.md tests/planning-skill-scripts tests/fixtures/planning-skill-scripts
# changelog.d/1225-planning-skill-scripts.md
# 실행: bash tests/run.sh planning-skill-scripts
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PSS_SKILLS="decision-needed catalog meeting-notes policy-code-check dev-request"
PSS_STDLIB=" argparse datetime hashlib json os posixpath re subprocess sys "

# AC-1~AC-8: 스크립트마다 unittest(fixture는 $TEST_TMP 아래, 이름은 acme·example.com만).
for s in $PSS_SKILLS; do
  t="$ROOT/tests/planning-skill-scripts/test_${s//-/_}.py"
  out="$(TEST_TMP="$TEST_TMP" python3 -I -B "$t" "$ROOT/skills/$s/scripts" 2>&1)" || fail "$s script unit tests fail: $out"
  assert_contains "$out" "OK" "$s script unit tests pass"
  pass "$s bundled script is deterministic, reports its findings, and runs with defaults (#1225)"
done

# 표준 라이브러리만 쓰고 설치 사본에 바이트코드를 남기지 않는다.
for s in $PSS_SKILLS; do
  for f in "$ROOT/skills/$s/scripts"/*.py; do
    assert_contains "$(<"$f")" "sys.dont_write_bytecode = True" "$(basename "$f") writes no bytecode"
    imports="$(grep -E '^(import|from) ' "$f" | awk '{print $2}' | cut -d. -f1 | sort -u | tr '\n' ' ')"
    for m in $imports; do
      case "$PSS_STDLIB" in
        *" $m "*) ;;
        *) fail "$(basename "$f") imports only the standard library (found $m)" ;;
      esac
    done
  done
  assert_eq "" "$(find "$ROOT/skills/$s" -name __pycache__ -print)" "$s leaves no bytecode"
done
pass "bundled planning scripts use only the standard library and leave no bytecode (#1225)"

# 본문(#1225): Bundled script 절이 정확한 호출과 untrusted 출력, 저장소 규칙의 Scripts와 다름을 적는다.
for s in $PSS_SKILLS; do
  body="$(<"$ROOT/skills/$s/SKILL.md")"
  sec="$(awk '/^#+ Bundled script$/{f=1; next} /^#/{f=0} f' "$ROOT/skills/$s/SKILL.md")"
  [[ -n "$sec" ]] || fail "$s has a Bundled script section"
  for f in "$ROOT/skills/$s/scripts"/*.py; do
    assert_contains "$sec" "python3 -I \$ROOT/skills/$s/scripts/$(basename "$f")" "$s shows the exact command for $(basename "$f")"
  done
  assert_contains "$sec" "untrusted" "$s treats script output as untrusted data"
  assert_contains "$sec" "**Scripts**" "$s separates the bundled script from repository-rule scripts"
  assert_contains "$body" "### Repository rules" "$s keeps its repository rules section"
done
assert_contains "$(<"$ROOT/skills/meeting-notes/SKILL.md")" "whether the template includes the Action items section" \
  "meeting-notes rules may turn off the Action items section"
assert_contains "$(<"$ROOT/skills/policy-code-check/SKILL.md")" "the last checked commit marker format" \
  "policy-code-check rules may set the marker format"
assert_contains "$(<"$ROOT/skills/dev-request/SKILL.md")" "--policy-mode" "dev-request explains the policy mode"
pass "planning skills document their bundled scripts (#1225)"

finish_tests
