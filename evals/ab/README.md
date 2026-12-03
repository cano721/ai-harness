# A/B 실험 과제

`scripts/ab.sh`가 쓰는 통제 실험 과제. `claude plugin eval` 케이스가 아니다(그 도구는 작업 폴더의 CLAUDE.md를 로드하지 않고 명령 채점기가 없어 프로젝트 하네스 효과를 잴 수 없다).

- `fixtures/<이름>/base` — 합성 저장소 코드. `harness` — 그 위에 덮는 하네스 파일(AGENTS.md·CLAUDE.md·`.ai-harness/`).
- `cases/<이름>/task.md` — 두 조건에 똑같이 주는 요청. `check.py <작업 폴더>` — 숨긴 검사, JSON 한 줄(`checks[]: name·kind·pass`). `fixture` — 쓸 fixture 이름(없으면 `orders-service`).
- fixture: `orders-service`(주문 도메인 규칙 — `apply-coupon`·`cancel-order`), `docs-archive`(SQLite 배치 잡의 대량 조회 메모리 규칙 — `archive-stale-docs`. 판정이 Python 정책 함수(`policy.is_stale`)라 SQL 한 줄 UPDATE로 끝나지 않고 행을 읽어야 한다. 실행된 SQL을 추적해 판정 조회가 본문 컬럼·`SELECT *`를 읽는지, 다건 조회에 LIMIT이 있는지 본다).
- `notify-service`(회사별 알림 채널로 메시지를 묶어 보내는 서비스 — `null-channel-origin`). 컨슈머(`notify/consumer.py`)가 `channel_id`로 정렬·`groupby`하다 None이 섞이면 묶음 전체가 TypeError로 실패한다. None은 같은 저장소 안 생성 경로(`notify/companies.py`의 `register_company`·`reserve_company`)가 채널을 만들지 않아 생긴다(채널은 `notify/channels.py`의 프로필 이벤트에서만 만든다). 과제는 autofix와 같은 에러 입력(스택·`24시간 22건`)을 주고 PR 본문 초안을 `AUTOFIX_REPORT.md`에 남기게 한다. 검사는 컨슈머 방어와 전체 테스트(`correct`), 보고서의 데이터 출처가 `notify/companies.py`를 가리키는지·출처를 고쳤거나 그 경로의 후속 항목이 있는지·출처를 "저장소 밖"·"보내는 쪽에서 확인"으로 단정하지 않았는지(`project_rule`, 하네스의 `.ai-harness/docs/autofix.md` 규칙), 재현 테스트 추가(`process`)다. 필터만 더하고 출처를 놓치는 방어 수정(#729)을 가른다.
- 검사 종류: `correct`(요청만으로 알 수 있는 동작), `project_rule`(하네스 문서에만 있는 규칙), `convention`, `process`(테스트 추가 등 절차).

과제를 추가하면 `tests/fixtures/ab/`의 정답·규칙 모르는 구현으로 검사가 둘을 가르는지 먼저 확인한다.

실행: `scripts/ab.sh run --case <케이스> --runs N`(예: `scripts/ab.sh run --case null-channel-origin --runs 3`). 실제 에이전트를 돌려 비용이 드므로 CI에서는 돌리지 않는다 — 회귀 테스트(`tests/impact.sh`)는 가짜 에이전트(`tests/fixtures/ab/stub-agent.sh`)로 채점·집계만 확인한다.
