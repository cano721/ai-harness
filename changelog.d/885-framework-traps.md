### 새 기능

- `scripts/framework-traps.sh --root <dir>`가 Spring 설정에서 기본 트랜잭션 매니저로 등록된 `ChainedTransactionManager`(`@Primary` 또는 빈 이름 `transactionManager`)를 찾아 함정 id와 설정 파일 경로를 JSON으로 낸다. 함정 정의는 `scripts/framework-traps/<id>.json` 한 파일씩이다 (#885)
