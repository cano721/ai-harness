### 새 기능

- **러너 run 폴더 보관 규칙** — ui_review가 비교용으로 만든 코드 사본·정적 빌드가 run 폴더에 남아 공간 대부분을 차지했습니다. (#1304)
  요약: ui_review가 만든 코드 사본·정적 빌드를 노드가 끝나면 지우고, `prune-runs`가 `HM_RUN_ARTIFACT_RETENTION_DAYS`(기본 14)일 지난 run의 큰 산출물을, `HM_RUN_RETENTION_DAYS`(기본 365)일 지난 run 폴더를 지웁니다. 판정 기록(state.json·progress.log·json·log·스크린샷)은 남기고, 진행 중인 run은 건드리지 않습니다. SessionStart가 하루 한 번 분리 실행합니다.
