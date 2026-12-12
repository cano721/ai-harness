### 버그 수정
- guard 실행에서 Brief 검사 명령의 `"${HM_TEST_JOBS:-N}"`·`"$HM_TEST_JOBS"` 참조가 허용 목록 밖으로 판정돼 `HM_APPROVAL=auto` 승인이 멈추던 문제를 고쳤다. 다른 `$` 확장·명령 치환·`;`는 계속 사람 승인을 기다린다. (#1031)
