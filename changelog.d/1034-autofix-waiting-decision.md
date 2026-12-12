### 버그 수정

- autofix 무인 실행이 러너의 결정 대기(`waiting_decision`)를 실패로 보고 재시도하던 문제를 고친다. 이제 승인 대기와 같이 `awaiting_approval`로 두고 clone을 남겨 `resume --decide`로 이어 갈 수 있다 (#1034)
