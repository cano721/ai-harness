### 버그 수정

- harvest-auto: 지운 무인 작업 clone·worktree 세션을 원본 프로젝트로 귀속하고, 경로도 하네스도 없는 batch는 한 번 판정해 `orphaned`로 표시해 sweep이 다시 훑지 않는다. 쌓인 고아 batch는 `harvest-auto.sh prune-orphans [--apply]`로 옮겨 정리한다 (#1053)
