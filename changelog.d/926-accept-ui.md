### 새 기능

- 그래프 러너: UI 미검증(`ui_unverified`)으로 `user_decision`에 멈춘 feature·bug-fix·review(전달 대상) 실행을 사람이 터미널에서 `resume --accept-ui [--reason "<사유>"]`로 수용하면, 수동 커밋·push·PR 없이 publish → 원격 CI → (개인 단계가 merge·deploy면) 병합까지 그래프대로 이어 갑니다. 수용한 항목과 사유는 state·`progress.log`·PR 본문("UI 미검증 항목을 사람이 수용함: …")에 남습니다. 터미널 확인만 받고 대화의 "승인"은 읽지 않으며, 다른 멈춤이나 UI blocking finding으로 멈춘 실행은 상태를 바꾸지 않고 거부합니다(exit 2). (#926)
- 그래프 러너: 기준점 변경(`baseline_changed`)·UI 미검증으로 멈출 때 결과와 `status`에 "approval auto는 Brief 승인만 대신한다. 이 멈춤은 <기준점 변경 수용 / UI 미검증 수용>이라 사람이 정한다"와 이어 갈 명령을 냅니다. `docs/automation.md`에 approval auto가 대신하는 게이트와 대신하지 않는 게이트 표를 추가했습니다. (#926)

### 동작 변경

- 그래프 러너: 수용할 수 있는 UI 미검증 멈춤의 안내가 "verify and publish by hand"에서 `resume --accept-ui` 안내로 바뀝니다. `--reason`은 stop·abandon·decline 외에 `resume --accept-ui`에서도 받습니다. (#926)
