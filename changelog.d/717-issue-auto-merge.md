### 새 기능

- 이슈 감시 큐의 조치 단계 `merge`가 자동 병합 관문에 연결됩니다. 사용자 설정 `HM_ISSUE_AUTO_MERGE=1`(기본 꺼짐)을 켜면 `auto-merge.sh --scope issue`가 이슈 PR을 판정합니다. 독립 읽기 전용 리뷰, 수용 기준 대조, 크기 상한(`HM_AUTO_MERGE_ISSUE_MAX_FILES`·`_LINES`), 버전·CI·훅·보안 경로 미변경을 모두 통과한 PR만 대기열에 넣고, 원격 CI·사람 활동 등 기존 호스트 조건을 본 뒤 병합합니다. 조건이 맞지 않으면 `harness:needs-review`를 붙이고, 병합 뒤 검증(target_ci·deploy·smoke) 결과에 따라 `harness:done`/`harness:failed`로 바꿉니다. 이 저장소는 병합 커밋을 임시 HOME에 설치해 확인하는 `scripts/smoke-install.sh`를 `smoke_cmd`와 릴리스 확인에 씁니다 #717
