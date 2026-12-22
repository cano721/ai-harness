### 동작 변경

- **리뷰 노드가 reviewer 페르소나를 따릅니다** — 러너의 리뷰 노드(feature·bug-fix·general의 review, review 그래프의 inspect·re_review)가 대상 저장소의 `.ai-harness/agents/reviewer.md`를 Read해 그 체크 항목을 적용합니다. 파일이 없으면 지금처럼 동작합니다. 개인 설정 `HM_REVIEW_MODEL_CLAUDE`·`HM_REVIEW_EFFORT_CLAUDE`·`HM_REVIEW_MODEL_CODEX`·`HM_REVIEW_EFFORT_CODEX`로 리뷰 노드만 모델·effort를 고를 수 있고, 비우면 기본값입니다. (#1324)
