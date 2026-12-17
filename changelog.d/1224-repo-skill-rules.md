### 새 기능
- 기획 스킬과 `/qa`·`/issue`가 저장소 안 규칙 문서 `.ai-harness/docs/skill-rules/<스킬>.md`를 읽습니다. 폴더는 manifest `skill_rules.dir`로 바꾸고, 우선순위는 개인 블록 > 저장소 규칙 > 팀 블록 > 스킬 기본값입니다 (#1224)
- `/policy-lookup`이 규칙에 적힌 통합 브랜치에만 있는 정책 변경을 운영·릴리즈와 구분해 답합니다 (#1224)
- `harness-manifest.sh`에 `skill-rules`·`product` 명령이 생기고, `/setup team`이 `qa`·`issue` 규칙도 가져옵니다 (#1224)
