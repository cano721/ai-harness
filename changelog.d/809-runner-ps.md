### 새 기능
- 러너: `workflow-driver.sh ps`로 모든 저장소의 진행 중 런(`--all`이면 끝난 런 포함)을 저장소·노드·경과·마지막 진행 줄·러너 생존과 함께 한 줄씩 본다. `status`는 노드 진입·마지막 활동 경과와 정체 경고(`HM_RUN_QUIET_MINUTES`, 기본 10분)를, `watch --once [--lines N]`은 끝나는 진행 조회를 준다. `merge`·`sync_base`는 기다리는 동안 무엇을 기다리는지 진행 줄에 남긴다. (#809)
