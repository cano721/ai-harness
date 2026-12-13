### 동작 변경
- interrogate 노드가 있는 사용자 그래프에서 `behavior_review`나 `ui_review`가 interrogate로 가는 전이(`behavior_verified_interrogate`·`ui_verified_interrogate`)가 빠졌으면, 이제 그래프 검증기(`validate-feature-graph.sh`·`validate-bug-fix-graph.sh`)가 그 그래프를 거부한다. 전이가 빠진 채로는 러너가 interrogate를 조용히 건너뛰었다. 기본 템플릿 그래프는 이미 이 전이를 갖고 있다. (#1113)
