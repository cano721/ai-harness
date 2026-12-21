### 새 기능

- **기획 저장소 manifest `product.node_skills`에 스킬 이름 뒤 인자를 붙일 수 있습니다** — 다른 스킬의 한 모드로 들어가는 단계(예: 스토리 카드 → 이슈는 `issue story-sync`)를 가리킬 방법이 없어, 없는 스킬 이름이 노드 프롬프트에 들어갔습니다. (#1294)
  요약: `{"story": "issue story-sync"}`처럼 쓰면 러너가 "issue 스킬을 인자 story-sync로 쓰라"고 지시합니다. 한 단어 값은 전과 같습니다.
