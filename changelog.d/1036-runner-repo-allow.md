### 버그 수정

- 무인 실행(autofix `--auto`·issue-auto)이 만든 worktree에서 Claude 노드 세션이 저장소 `.claude/settings.json`의 `permissions.allow`를 받지 못하던 문제를 고쳤습니다. 러너가 시작 커밋의 허용 목록을 한 번 읽어 Bash를 여는 노드의 `--allowedTools`에 덧붙입니다. guard 실행은 guard 허용 목록을 그대로 두고, 저장소 항목 중 도구 전체 허용(`Bash`)과 와일드카드뿐인 지정자(`Bash(*)`)는 뺍니다. (#1036)
