### 새 기능

- 러너 노드(claude)가 사용량 한도로 끝나면 리셋 시각까지 기다렸다가 같은 노드부터 자동으로 이어 갑니다. 대기 중에는 status·ps·보드에 "사용량 한도 · HH:MM에 이어 감"이 보이고 stop으로 멈출 수 있습니다. 끄려면 `~/.ai-harness/config`에 `HM_RUNNER_LIMIT_RESUME=0`을 둡니다. `HM_RUNNER_LIMIT_ACCOUNT_RETRY=1`을 켜면 계정 자동 전환에 등록한 다른 계정 폴더로 그 노드만 먼저 다시 시도합니다. codex 노드는 대상이 아닙니다. (#781)
