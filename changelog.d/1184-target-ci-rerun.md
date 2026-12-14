### 새 기능

- 이슈 감시 큐: 자동 병합 뒤 병합 커밋 CI(target_ci)가 실패하면 실패 job만 `gh run rerun --failed`로 다시 돌리고(병합 커밋당 `HM_ISSUE_AUTO_TARGET_CI_RERUN_MAX`, 기본 1회) 통과하면 deploy·smoke 검증을 이어 갑니다. 다시 실패하면 지금처럼 `target_ci_failed`로 끝나고 코멘트에 다시 실행 횟수와 실패 job 이름을 남깁니다. #1184
