### 새 기능

- 폴더 이동·규칙 문서 정리·설정 제거처럼 기능도 버그도 아닌 저장소 변경을 다루는 `general` 워크플로와 `maintainer` 페르소나를 추가했다. 옛 참조가 남으면 검사가 실패하고, 새 동작이 섞인 요청은 `feature`로 돌려보낸다. (#1019)

### 업데이트 후 해야 할 일

- 기존 프로젝트는 `/ai-harness:harness-init --sync`로 진입점과 그래프를 받고, `maintainer`·`general.md`·AGENTS.md 제안을 검토해 반영한다. (#1019)
