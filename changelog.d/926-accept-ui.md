### 새 기능
- `resume --accept-ui [--reason "<사유>"]`로 UI 미검증(`ui_unverified`) 멈춤을 사람이 수용하고 publish → 원격 CI → (개인 단계가 merge·deploy면) 병합까지 러너가 그래프대로 이어 간다. 터미널 확인(승인 전 Bash 노드가 돌지 않은 실행이면 멈춘 뒤 대화의 "승인"도)만 받고, 수용 사실과 사유는 state·progress.log·PR 본문(`UI 미검증 항목을 사람이 수용함: <항목>·<사유>`)에 남는다. 다른 멈춤과 UI blocking finding으로 멈춘 실행은 상태를 바꾸지 않고 2로 거부한다. (#926)

### 동작 변경
- `baseline_changed`·`ui_unverified` 멈춤 메시지와 `status`가 approval auto가 대신하지 않는 이유(`approval auto는 Brief 승인만 대신한다. 이 멈춤은 <기준점 변경 수용 / UI 미검증 수용>이라 사람이 정한다`)와 이어 갈 명령을 보인다. `docs/automation.md`에 approval auto가 대신하는/대신하지 않는 게이트 표를 더했다. (#926)
