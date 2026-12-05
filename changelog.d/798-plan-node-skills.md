### 동작 변경
- 기획 그래프(`/product-plan`)의 정책 반영 단계(`policy_apply`)가 기본으로 `/policy-sync` 스킬을 씁니다(이전 `/policy-code-check`). (#798)

### 새 기능
- 기획 저장소 manifest `product.node_skills`로 `policy_apply`·`story` 단계가 쓸 스킬을 바꿀 수 있습니다. 그래프 러너가 실행할 때 반영하고, `harness-manifest.sh validate`가 형식을 검사합니다. (#798)

### 업데이트 후 해야 할 일
- 기획 저장소는 `/ai-harness:harness-init --sync`로 `product-plan-graph.json`·`/product-plan`을 갱신합니다. (#798)
