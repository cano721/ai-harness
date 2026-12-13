### 버그 수정

- issue-auto: 결정 질문 없이 exit 10으로 끝난 런을 결정 대기(`waiting_decision`)로 기록하지 않고, 열린 결정 질문이 없는 needs-decision 기록은 `harness:retry`로 다시 큐에 넣습니다. (#1121)
