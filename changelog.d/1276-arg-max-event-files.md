### 버그 수정

- 이벤트 파일이 수천 개를 넘으면 `sync-auto.sh repos`가 인자 목록 초과로 빈 목록을 내 issue-auto 큐·자동 sync가 멈추던 문제를 고쳤습니다. 효과 측정·impact·stats·origin 인덱스도 파일 수와 상관없이 동작하고, `repos`는 이벤트 탐색이 실패하면 원인을 stderr에 남깁니다. #1276
