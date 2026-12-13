### 새 기능
- issue-auto 회차가 이슈가 닫혔거나 릴리스(태그·PR 병합·develop 동기화)가 끝난 멈춘 러너 런을 `abandoned`로 닫고, 같은 이슈의 오래된 런은 `superseded by <id>` 사유로 닫는다. `workflow-driver.sh abandon`의 `--reason`은 선택이 됐다(기본 `manual`). #1124
