### 버그 수정
- PR delivery guard가 릴리스 뒤 동기화 PR(`release_policy`의 source ← base, 예: `gh pr create --base develop --head main`)과, heredoc·따옴표 인자 안에 `gh pr create` 문자열만 든 명령을 막던 문제를 고쳤다. 작업 브랜치의 직접 `gh pr create`는 계속 막는다. (#1017)
