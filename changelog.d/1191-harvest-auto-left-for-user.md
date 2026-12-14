### 버그 수정

- **자동 harvest: 임시 clone을 건너뛰고, 사람에게 넘긴 batch가 큐를 막지 않게** — origin이 로컬 경로이거나 `.claude/jobs/` 아래인 임시 clone을 project harvest 저장소로 쓰지 않고 `temp_clone_repo` 사유로 건너뜁니다. 같은 프로젝트의 정상 저장소가 있으면 그쪽을 씁니다. 사람에게 넘긴(`left_for_user`) project batch는 `HM_HARVEST_AUTO_LEFT_RELEASE_HOURS`(기본 24)시간 뒤 큐에서 풀려 다음 세션 분석을 막지 않습니다. 이미 멈춘 큐도 업데이트 뒤 풀립니다. (#1191)
