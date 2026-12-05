### 새 기능
- 저장소 `.claude-plugin/plugin.json`이 `.claude/commands`(또는 `.claude`)를 플러그인으로 내보내면 `/harness-init`이 하네스 진입점 위치를 묻습니다. manifest `entrypoints.claude: "none"`을 고르면 `.claude/commands` 진입점을 만들지 않고, sync가 그 파일을 drift로 잡지 않으며(이전 생성물은 `entrypoints_disabled`로 정리 제안), AGENTS.md에는 러너 직접 시작 명령이 실립니다 (#799)
