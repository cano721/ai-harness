### 버그 수정

- **`stop`이 병합 뒤 deploy·smoke·release 명령과 대기까지 멈춥니다** — 이 명령들도 노드 자식 그룹으로 돌아 `stop` 뒤 고아로 남지 않습니다. check·병합 뒤 명령은 `GIT_TERMINAL_PROMPT=0`으로 돌고, 터미널 포그라운드에서 띄운 러너의 check가 `/dev/tty`를 열면 멈춘다는 제약을 문서에 적었습니다. (#507)
