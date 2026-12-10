### 버그 수정

- 시간 제한 래퍼(`hm_run_with_timeout`, 보드 `with_timeout`)가 시간 초과 직후 종료 신호를 받는 경합에서 유예 sleep을 고아로 남기던 문제를 고쳤습니다 (#1076)
