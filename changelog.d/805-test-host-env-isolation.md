### 버그 수정

- **무인 러너·개인 설정이 export된 셸에서도 `tests/run.sh`가 사람 실행과 같은 결과를 낸다** — 러너가 넘긴 무인 표시나 `~/.ai-harness/config`의 개인 설정(`HM_APPROVAL`·`HM_DELIVERY_LEVEL_REPOS`·`HM_AUTOFIX_REPOS` 등)이 테스트에 새어 무관한 영역이 실패했다. 테스트 하네스가 시작할 때 `HM_TEST_*`를 뺀 `HM_*`·`AI_HARNESS_*`를 모두 비운다. (#805)
