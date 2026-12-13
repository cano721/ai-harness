### 새 기능
- 이슈 감시 큐의 자동 병합 게이트가 기준 브랜치와의 내용 충돌을 만나면 PR을 만든 러너 런을 `sync_base`부터 다시 돌려(같은 브랜치, 일반 merge) 충돌을 풀고 checks·원격 CI·게이트 리뷰를 다시 거쳐 병합합니다. PR당 `HM_ISSUE_AUTO_CONFLICT_SYNC_MAX`(기본 2)회까지 시도하고, 풀지 못하면 `conflict_unresolved` 분류와 함께 needs-review로 넘깁니다. (#1151)
