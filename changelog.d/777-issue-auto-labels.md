### 새 기능

- 이슈 감시 큐: 이슈 소스 설정(`issue_source`)에 `exclude_labels`(기본 in-progress·in-review·blocked·needs-human 제외)·`priority_labels`(기본 priority:high 먼저)·`state_labels`(상태 라벨 이름 매핑)를 추가하고, 본문 `Depends on #N`·`Blocked by #N`과 Jira "is blocked by" 선행 이슈가 닫힐 때까지 기다립니다. `issue-auto.sh status`·`candidates`와 보드 '이슈 감시'가 적용 중인 값과 대기 사유를 보여 줍니다. (#777)

### 동작 변경

- 설정이 없어도 `in-progress`·`in-review`·`blocked`·`needs-human` 라벨이 붙은 이슈는 이슈 감시 큐에 들어가지 않습니다. 끄려면 `issue_source.exclude_labels`를 `[]`로 둡니다. (#777)
