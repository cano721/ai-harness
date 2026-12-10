### 버그 수정

- 정기 회차의 자동 harvest·autofix sweep을 따로 띄워, sweep이 오래 걸려도 같은 회차의 이슈 감시 큐 실행이 기다리지 않습니다. harvest sweep은 세션 기록 전체를 batch마다 다시 훑지 않고 한 번만 읽습니다. (#1050)
