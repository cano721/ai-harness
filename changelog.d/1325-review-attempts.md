### 동작 변경

- **리뷰가 깨기 시도 목록을 남깁니다** — 러너의 리뷰 노드(review·inspect·re_review)가 놓치기 쉬운 결함 유형을 골라 실제로 실행하고 시도와 결과를 `attempts`에 남깁니다. 목록이 비면 러너가 다시 요청하고(한도 `limits.max_evidence_rewrites`), 결함 수정이면 원인 커밋의 diff도 대조합니다. (#1325)
