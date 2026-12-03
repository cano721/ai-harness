### 새 기능

- **PR delivery guard** — 개인 자동화 단계가 merge·deploy인 저장소에서 에이전트가 `gh pr create`로 직접 PR을 열면 막고 `/review`로 이어 가게 안내합니다. 러너 밖에서 연 PR은 병합 없이 끝났습니다. `HM_PR_DELIVERY_GUARD=0`으로 끕니다. Codex 세션에는 적용되지 않습니다. (#701)

### 동작 변경

- **review가 작업 브랜치를 PR·병합까지 잇는다** — 개인 단계가 merge·deploy이고 현재 체크아웃한 작업 브랜치를 검토하면, 통과 뒤 feature와 같이 PR·원격 CI·병합·병합 뒤 검증까지 이어 갑니다. 남의 PR·기준 브랜치·단계 pr이면 지금처럼 검토에서 끝납니다. (#701)
  요약: 하네스를 동기화(`/harness-init --sync`)하면 review 그래프에 전달 단계가 들어옵니다.
