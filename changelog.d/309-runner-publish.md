### 동작 변경

- **워크플로 러너의 publish가 커밋 squash·push·PR 생성/조회를 모델 대신 직접 실행합니다** — 모델은 PR 제목·본문·커밋 메시지만 JSON으로 냅니다. `git worktree`에서 codex로 돌려도 PR까지 가고, 인증·git 메타데이터 쓰기 실패는 `publish_failed` 사유에 원인과 함께 남습니다. (#309)
