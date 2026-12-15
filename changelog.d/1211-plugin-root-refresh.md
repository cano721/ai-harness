### 버그 수정

- macOS 정기 실행·keep-awake·보드 런처가 설치본을 찾지 못할 때 쓰는 대체 경로가 플러그인을 업데이트한 뒤에도 옛 버전에 머물러, 옛 캐시가 지워지면 실행이 조용히 멈추던 문제를 고쳤습니다. 이제 실행할 때 찾은 최신 설치본으로 대체 경로를 다시 기록하고, 프로필 경로 대신 `~/.claude` 기준 경로를 기록합니다. #1211

### 업데이트 후 해야 할 일

- 이미 설치한 실행기에는 새 동작이 들어 있지 않습니다. 업데이트 뒤 `scripts/schedule.sh install`·`scripts/keep-awake.sh install`·`scripts/board/board.sh launcher install`을 설치했던 것만 다시 실행하세요(보드 설정 화면에서 다시 켜도 됩니다). #1211
