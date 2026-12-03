### 새 기능

- 이슈 감시 큐: `HM_ISSUE_AUTO=1`이면 tick마다 새 이슈를 확인해 허용 작성자나 `harness:auto` 이슈를 사람 호출 없이 처리합니다(조치 단계 triage·pr, merge는 무인 병합 관문 전까지 PR까지). 진행은 `harness:` 라벨로 표시하고, 실패는 `harness:failed`와 사유 코멘트, `harness:retry`로 다시 큐에 넣습니다. `/ai-harness:issue setup|status|runs`로 설정·조회합니다. 이슈 소스 어댑터 `candidates`는 `--by created|updated`(오름차순)를 받고, 이슈 객체에 `created`·`updated`(UTC)가 더해지며, `set_state queued`·`needs-info`는 `harness:retry`도 뗍니다. #715
