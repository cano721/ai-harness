### 버그 수정

- `wait-delegation.sh`: 턴이 끝나고 끝나지 않는 백그라운드 셸(dev 서버 등)만 남은 멤버 화면(`done HH:MM · N shells still running`)을 `--input-idle` 뒤 `stalled`로 알리고, 셸 개수만으로 바쁨으로 보지 않아 `--close`가 끝난 탭을 닫는다. 조율 세션 mod(harness-delegations)도 같은 판정을 쓴다. (#408)
