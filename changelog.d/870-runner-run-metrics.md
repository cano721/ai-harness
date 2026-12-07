### 새 기능

- **`/metrics`가 러너 런 결과를 표로 보여 줍니다** — 그래프 러너가 남긴 `state.json`(`HM_FEATURE_RUNS_DIR`, 기본 `~/.ai-harness/runs`)을 모아 새 `## 러너 런 결과` 절에 워크플로별 런 수, 종료 상태(done·user_decision·진행 중·기타) 비율, repair 횟수 중앙값, 첫 remote_ci 통과율, review 첫 라운드 blocking 비율을 냅니다. 기간은 `started_at`, `--project`는 저장소 경로의 마지막 이름으로 고르고, runs 폴더가 없거나 비어 있으면 `러너 런 없음`이라고 적습니다. 읽을 수 없는 `state.json`은 건너뜁니다. (#870)
