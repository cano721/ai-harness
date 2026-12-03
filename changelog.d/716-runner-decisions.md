### 새 기능

- 러너가 사람이 정할 결정 여러 건을 한 코멘트로 묻고 `resume --decide`·이슈 `/harness` 코멘트로 답을 받는다. Brief의 결정 목록(`ask`)을 실행 폴더 `decisions.json`에 모아 쓰기 노드 전에 `waiting_decision`(exit 10)으로 멈추고, 이슈에 번호 매긴 질문(5건 이상이면 하위 이슈 분할 제안)과 `harness:needs-decision`을 단다. 부분 답은 그 결정만 확정하고 의존 결정을 다음 차례로 열며, 모두 답하면 Brief를 다시 써 `## 결정 기록`을 PR 본문에 남긴다. 이슈 감시 큐는 허용 작성자의 `/harness D1 A`·`/harness all recommended` 코멘트만 받는다. 시간이 지나도 기본값으로 확정하지 않는다. 이슈 소스 어댑터 `comments`가 `author_id`를 함께 낸다 #716
