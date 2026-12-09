### 새 기능

- harness-init이 처음 생성할 때 Spring 설정에서 ChainedTransactionManager가 기본 트랜잭션 매니저로 등록된 함정을 감지하면 `code-conventions.md`에 "트랜잭션" 절을, reviewer 페르소나에 Critical 항목을 넣습니다. 기존 프로젝트는 `--sync` 계획의 `framework_trap` 제안으로 보여 주고, 승인 뒤에만 반영합니다(사람이 고친 절은 다시 제안하지 않습니다) (#886)
