### 버그 수정
- 이슈 감시 큐: 병합 뒤 target_ci에서 실행 머신을 배정받지 못해 cancelled된 job과, 그 때문에 실패한 집계 job만 있으면 코드 실패로 보지 않습니다. 이 경우 `HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_MAX`(기본 2)·`HM_ISSUE_AUTO_TARGET_CI_ENV_RERUN_INTERVAL_MIN`(기본 15분) 안에서 따로 다시 실행합니다. 상한 뒤에도 같으면, 병합 커밋을 포함한 뒤이은 기준 브랜치 CI가 통과했을 때 그 run id를 코멘트에 남기고 통과로 처리합니다. (#1218)
