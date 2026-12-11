### 버그 수정

- backfill-due: 정기 회차가 이슈 감시 큐(`issue-auto.sh run`·`sync`)를 먼저 돌리고, harvest·autofix sweep은 worker lock을 푼 뒤 별도 lock으로 돈다. 느린 harvest sweep이 같은 회차와 다음 회차의 이슈 처리를 막지 않는다 (#1050)
