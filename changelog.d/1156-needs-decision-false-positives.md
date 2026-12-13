### 버그 수정

- behavior_review 증거로 비어 있지 않은 폴더를 적으면 통과합니다(빈 폴더는 `empty directory`로 구분해 막습니다). mktemp 접미어만 붙어 남은 증거 파일(`runs-before.txt.sLDH`)은 러너가 적힌 이름으로 rename해 통과시키고, 헬퍼 기록(command·stdout·exit_code 또는 http status)이 다 있는 검사는 없는 경로 하나 때문에 사람 판단으로 멈추지 않습니다. 증거 폴더 밖·`..` 경로는 지금처럼 막습니다. (#1156)
- 러너 publish가 GitHub 일시 오류(GraphQL `Something went wrong`·5xx·rate limit·연결 끊김)를 만나면 간격을 늘려 가며 다시 시도합니다(`HM_PUBLISH_RETRIES` 기본 3, `HM_PUBLISH_RETRY_SECONDS` 기본 10초). 실패 응답 뒤 PR이 이미 생겼으면 다시 만들지 않습니다. 그래도 남으면 이슈 감시 큐가 사람 판단 대신 연결 오류 재시도(`network_retry`)로 다시 큐에 넣습니다. (#926)
- 이슈 감시 큐가 사람 판단(exit 20)으로 멈출 때 코멘트에 멈춘 이유와, 그것이 진짜 결정인지(`결정 필요`) 재시도 뒤에도 남은 기계적 확인 실패인지(`자동 확인 실패`)를 적습니다. (#1156)
