### 버그 수정

- **workflow-driver: 비었거나 깨진 `state.json`의 런을 `--run`으로 이으면 feature로 돌며 상태를 지우던 문제를 고침** — 이제 exit 2로 거부하고, 상태 쓰기는 하나의 JSON 객체일 때만 바꿈. (#1178)
  요약: `resume`·`status`·`stop`·`abandon`·`wait`가 비었거나 객체가 아닌 `state.json`을 만나면 아무것도 바꾸지 않고 exit 2로 알립니다. 러너는 상태 파일을 빈 내용으로 덮어쓰지 않습니다.
