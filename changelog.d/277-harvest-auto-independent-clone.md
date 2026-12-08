### 버그 수정
- 무인 harvest·sync(`HM_HARVEST_AUTO`·`HM_SYNC_AUTO`)가 git worktree 대신 독립 로컬 clone에서 돈다. 저장소가 macOS 보호 폴더(~/Desktop 등) 아래에 있어도 launchd로 띄운 에이전트의 git이 `not a git repository`로 실패하지 않는다. (#277)
