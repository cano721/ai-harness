### 버그 수정
- 이슈 감시 런이 시간 제한(`HM_ISSUE_AUTO_TIMEOUT_MIN`)으로 멈추면 사유가 `runner_exit_30`으로 기록되고 작업 clone이 지워져 이어 갈 수 없던 문제를 고쳤습니다. 이제 사유를 `timeout`으로 남기고 다음 회차가 같은 clone에서 한 번 자동으로 이어 갑니다. 다시 멈추면 `failed`로 두되 clone을 남기고 코멘트에 resume 명령을 적으며, `harness:retry`는 남은 런을 먼저 이어 갑니다 (#1230)
