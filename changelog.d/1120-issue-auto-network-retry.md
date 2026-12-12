### 동작 변경

- **이슈 감시 큐가 연결 오류로 끝난 실행을 failed 대신 queued로 되돌려 30분 뒤 다시 시도한다(최대 3회, `HM_ISSUE_AUTO_NET_RETRY_MAX`·`HM_ISSUE_AUTO_NET_RETRY_MINUTES`)** — 이슈 어댑터 연결 실패·stale revert 확인용 fetch 실패·clone·이슈 fetch 실패 같은 일시 장애에도 이슈가 failed로 멈춰, 사람이 `harness:retry`를 붙이기 전까지 그대로 있었다. 상한에 닿으면 `network_retry_exhausted`로 failed가 된다. (#1120)
  요약: 잠깐 네트워크가 끊겨도 이슈가 자동으로 다시 처리된다. 재시도를 끄려면 `HM_ISSUE_AUTO_NET_RETRY_MAX=0`.
