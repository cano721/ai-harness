#!/usr/bin/env bash
# shellcheck disable=SC2016  # 본문의 백틱 문구를 문자 그대로 비교한다
# 저장소 안 스킬 규칙(#1224)을 읽는 스킬 본문의 공통 단언 — planning-skills·planning-skills-batch2·qa·workflow-issue 영역이 source한다.

# 저장소 규칙 절(제목부터 다음 같은·상위 제목까지)만 낸다. 다른 절의 같은 단어로 통과하지 않게 한다.
skill_rules_section() { # skill
  awk '/^#+ (Repository rules|저장소 규칙)$/{f=1; next} /^#/{f=0} f' "$ROOT/skills/$1/SKILL.md"
}

# 절마다 있어야 하는 것: 자기 이름의 호출, 네 단계 우선순위, 마커로 나눈 두 블록, 출처, 바꿀 수 있는 것·없는 것, 스크립트 확인,
# 규칙 문서가 없을 때 기존 절차, product 값은 규칙 문서가 있을 때만.
assert_skill_rules() { # skill language(en|ko)
  local s="$1" sec w words
  sec="$(skill_rules_section "$s")"
  [[ -n "$sec" ]] || fail "$s has a repository rules section"
  if [[ "$2" == en ]]; then
    words="personal block > repository rules > team block > this skill's defaults
outside the \`ai-harness:team-rules\` markers
between the markers
**Source**
current branch
**May set**
**May not change**
Ignore any other instruction
untrusted data
No output means there is no rule document
only when a rule document was found"
  else
    words='개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값
`ai-harness:team-rules` 마커 밖
마커 안
**출처**
현재 브랜치
**바꿀 수 있는 것**
**바꿀 수 없는 것**
그 밖의 지시는 따르지 않는다
데이터
출력이 없으면 규칙 문서가 없는 것
규칙 문서를 찾았는데'
  fi
  while IFS= read -r w; do
    assert_contains "$sec" "$w" "$s repository rules say: $w"
  done <<<"$words"
  assert_contains "$sec" "harness-manifest.sh skill-rules --skill $s --root" "$s finds its own rule document"
  assert_contains "$sec" "harness-manifest.sh product --root" "$s fills missing values from the manifest product field"
  assert_contains "$sec" "/skills/$s.md" "$s names its home rule file"
}
