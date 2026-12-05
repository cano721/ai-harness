### 버그 수정

- 무인 러너(issue-auto·자동 harvest·sync·autofix) 안에서 돌린 `tests/run.sh`가 러너의 `HM_HARVEST_RUNNING`·`HM_INTERNAL_SESSION`을 물려받아 automation·autofix·workflow-merge 등 영역이 늘 실패하던 문제를 고쳤다. 테스트 하네스가 시작할 때 이 변수를 비운다. (#805)
