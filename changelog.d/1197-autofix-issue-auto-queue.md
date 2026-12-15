### 동작 변경

- **자동 수정 무인 실행이 이슈 감시 큐로 옮겨집니다** — 자동 수정(`HM_AUTOFIX_AUTO=1`)이 따로 headless `claude`를 띄우던 실행 기반(전용 lock·하루 상한·실행당 예산·전용 주기)이 사라지고, 모니터링 후보가 이슈 감시 큐에 `<project>#monitor:<signature>` 기록으로 들어가 프로젝트 러너(bug-fix 그래프)로 돕니다. 같은 실행 기반을 쓰므로 같은 시그니처의 PR 중복 감지·결정 대기·이어 가기·슬롯 관리가 이슈와 같습니다. 권한 경계(guard)는 같고 `scripts/autofix-guard.sh`로 옮겼습니다. 러너가 없는 저장소의 headless 실행은 더 이상 띄우지 않습니다(`needs_runner`). (#1197)
  요약: 자동 수정이 이슈 감시와 같은 큐·슬롯에서 돌고, 실행 주기·하루 상한·예산은 이슈 감시 설정을 따릅니다. `HM_AUTOFIX_DAILY_MAX`·`HM_AUTOFIX_BUDGET_USD`는 더 쓰이지 않고, `HM_AUTOFIX_INTERVAL_MINUTES`로 둔 전용 주기는 판정(verify)만 합니다.

### 업데이트 후 해야 할 일

- **진행 중이던 자동 수정 시그니처를 옮깁니다** — `autofix-auto.sh migrate`로 미리 보고 `autofix-auto.sh migrate --apply`로 옮깁니다. (#1197)
  요약: 승인 대기·PR 대기·병합 뒤 관찰 중인 시그니처를 이슈 감시 기록으로 옮깁니다. 기본은 미리보기이고 `--apply`만 상태 파일을 `state.json.bak-<UTC>`로 백업한 뒤 씁니다.
