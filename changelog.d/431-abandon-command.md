### 새 기능

- **더 이어 가지 않는 실행을 `abandon`으로 끝낼 수 있습니다** — `workflow-driver.sh abandon [--run <id>] --reason "<사유>"`가 에이전트를 부르지 않고 실행을 `abandoned`로 표시하고 사유와 시각을 이력에 남깁니다. 실행 폴더와 이력은 그대로 남고, `status`·`ps`·보드는 그 실행을 끝난 것으로 보이며 `resume`·`approve`·`revise`는 거부합니다. 실행 중인 러너는 먼저 `stop`으로 멈춰야 하고, worktree를 이미 지운 실행도 `--run <id>`로 가리킬 수 있습니다. (#431)
