### 새 기능

- 그래프 러너: `.ai-harness/harness.json`의 `merge_policy.base_rules`(`[{"from": "<셸 glob>", "base": "<브랜치>" | "same"}]`, 위에서부터 첫 일치)로 작업 브랜치를 딴 출처 브랜치별 PR 대상을 정합니다. 예: `release/*` → `same`(그 release 브랜치), `hotfix/*` → `main`. 규칙이 있으면 `start --base` → 맞는 규칙 → `merge_policy.base` → 폴백 순이고, 출처가 규칙에 없으면 `merge_policy.base`로 갑니다. state `.policy.base`에 출처(`fork_source`)와 일치한 규칙(`rule`)을 남기고, 형태 검사를 못 통과한 규칙은 쓰지 않고 `notice:`로 알립니다. `/harness-init`은 origin에 `release/*`·`hotfix/*` 브랜치가 있으면 기본 규칙을 제안합니다(사용자 확인 뒤에만 씀). (#1022)

### 동작 변경

- 그래프 러너: 작업 브랜치를 딴 기준(fork)을 추측하기 전에 git reflog의 생성 기록(`branch: Created from <브랜치>`)을 먼저 봅니다. 그래서 `develop`과 같은 커밋인 `release/1.2`에서 갓 딴 브랜치도 동점으로 버려지지 않고 `release/1.2`를 런 기준으로 잡습니다. 생성 기록이 `HEAD`·커밋 해시·origin에 없는 브랜치를 가리키면 예전처럼 추측합니다. (#1022)
