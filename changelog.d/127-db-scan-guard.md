### 버그 수정

- **DB 스캔 가드가 서브쿼리·JOIN·컬럼 우변으로 빠져나가던 조회를 막고, 긴 heredoc에서 시간 초과로 꺼지지 않는다** — `HM_DB_SCAN_GUARD=1`일 때 `in (select … from information_schema.triggers)` 같은 서브쿼리와 JOIN으로 끌어온 메타 테이블도 SELECT 범위마다 스키마 조건을 요구하고, JOIN이면 테이블마다 별칭을 붙인 조건(`c.table_schema = 'app' and t.table_schema = 'app'`)이 있어야 통과합니다. `table_schema = table_schema`처럼 우변이 리터럴·`database()`·바인드 자리표시가 아닌 조건은 인정하지 않습니다. 약 50KB heredoc도 짧은 시간 안에 판정하고, 64KB를 넘는 명령은 검사하지 않고 통과합니다. config에서 켠 가드는 env `=0`으로 끌 수 없다는 점을 문서에 적었습니다. (#127)
