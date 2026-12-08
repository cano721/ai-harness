### 동작 변경

- 자동 병합의 독립 리뷰가 diff를 프롬프트에 넣지 않고 임시 파일로 넘겨 끝까지 나눠 읽게 한다. 2000줄을 넘는 PR도 리뷰 없이 탈락(`diff_too_large`)하지 않고, 리뷰가 diff를 다 읽지 못하면 판정 줄이 없어 지금처럼 사람에게 넘어간다. 리뷰 예산(`HM_AUTO_MERGE_REVIEW_BUDGET_USD`)은 숫자를 적었을 때만 걸고(기본 없음), 시간 제한(`HM_AUTO_MERGE_REVIEW_TIMEOUT_SEC`)을 적지 않으면 600초 + diff 100줄당 30초다 (#916)
- 기준 브랜치가 움직여 PR이 뒤처지면 사람에게 넘기지 않고 GitHub에서 브랜치를 갱신해 새 head로 다시 판정한다. 대기열에 넣을 때(`head_not_on_base`)와, 대기 중 호스트가 뒤처졌다고 하거나(`BEHIND`) 병합이 그 이유로 거절될 때 모두 그렇다. 새 head도 내용 조건과 CI를 다시 거치고, PR 변경분이 리뷰한 것과 바이트 같을 때만 독립 리뷰를 재사용한다. 충돌은 `head_not_on_base:conflict`, PR당 5회를 넘으면 `head_not_on_base:update_limit`으로 사람에게 넘기고, Bitbucket은 지금처럼 사람에게 넘긴다 (#916)
- `HM_HARVEST_AUTO_BUDGET_USD=unlimited`면 자동 harvest·sync 실행에 비용 상한을 걸지 않는다. 기본값 5는 그대로다 (#916)
