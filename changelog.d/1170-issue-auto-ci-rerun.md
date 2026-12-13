### 새 기능

- 이슈 감시 큐의 자동 병합(조치 단계 `merge` + `HM_ISSUE_AUTO_MERGE=1`)에서 런이 PR을 연 뒤 원격 CI 실패로 멈추면, 사람에게 넘기기 전에 실패한 job만 `gh run rerun --failed`로 다시 실행하고 결과를 기다립니다. 통과하면 자동 병합 관문으로 이어 가고, 이슈당 상한(`HM_ISSUE_AUTO_CI_RERUN_MAX`, 기본 1회, 0이면 끔)에 닿았거나 다시 실행해도 실패하면 지금처럼 `needs-review`로 넘기며 사유(`ci_failed:rerun_<limit|failed|timeout|unavailable>`)와 다시 실행 횟수를 코멘트에 적습니다. 결과 대기는 `HM_ISSUE_AUTO_CI_RERUN_WAIT_MINUTES`(기본 30분)·`HM_ISSUE_AUTO_CI_RERUN_POLL_SEC`(기본 30초)로 정합니다. (#1170)

### 동작 변경

- 원격 CI 실패로 끝난 PR 런은 이제 바로 `needs-review`가 되지 않고 실패 job 재실행을 먼저 거칩니다. 원격 CI 실패가 아닌 exit 20은 예전과 같습니다. `needs-review` 이슈에 `harness:retry`를 붙여도 무시된다는 점을 `docs/automation.md`에 적었습니다. (#1170)
