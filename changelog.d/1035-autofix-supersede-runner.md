### 버그 수정
- autofix 무인 실행이 같은 에러로 새 러너 런을 띄우면 이전 런을 멈추고 `abandoned`(사유 `superseded by <새 run id>`)로 닫는다. 이전 런이 `ps`·보드에 남아 같은 에러로 PR이 두 개 생기던 문제를 고쳤다 (#1035)
