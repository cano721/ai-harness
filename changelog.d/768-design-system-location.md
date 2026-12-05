### 새 기능

- `harness.json`에 선택 필드 `design_system`(`rules`·`package`·`tokens`)을 추가했습니다. `rules`는 `product_repo:<경로>`로 기획 저장소 안의 디자인 규칙 문서를 가리킬 수 있습니다. design-audit·design-screen·design-system-builder가 이 위치를 먼저 읽고, 필드가 없으면 지금과 같습니다. `scripts/harness-manifest.sh design-system`으로 위치를 읽고, design-system-builder의 토큰 문서에 공용 원시값과 제품 모드별 의미 토큰을 나누는 방법을 적었습니다. (#768)
