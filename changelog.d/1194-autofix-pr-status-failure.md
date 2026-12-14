### 버그 수정

- autofix 검증이 PR 상태 조회에 실패하면 이유(종료 코드·HTTP 상태, 비밀값 가림)를 `verify_error`에 남기고, 같은 이유로 이어지는 실패는 실행 기록에 다시 쌓지 않고 `status`의 `verify_fail_count`·`verify_failed_since`로 보인다 (#1194)
