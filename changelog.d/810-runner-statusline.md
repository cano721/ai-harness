### 새 기능

- 조율 세션 상태 표시줄에 진행 중·대기 중인 러너 요약(이슈·노드·경과·마지막 활동)을 붙일 수 있습니다. `scripts/runner-statusline.sh on`으로 켜고 `off`로 원래 상태 표시줄로 돌아갑니다. 기본은 꺼져 있고 handsfree 상태 표시줄과 함께 쓸 수 있으며, 켜면 `refreshInterval`(30초, 이미 있으면 그대로)로 대화가 조용할 때도 갱신됩니다. 요약은 `workflow-driver.sh ps --line`이 만듭니다. (#810)
