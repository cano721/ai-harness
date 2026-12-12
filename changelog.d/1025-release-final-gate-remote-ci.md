### 동작 변경

- release 런도 push하고 저장소에 원격 CI가 있으면 prepare가 `final_checks`를 로컬에서 돌리지 않고 원격 CI를 최종 관문으로 삼습니다. 병합 커밋이 통과한 릴리스 PR CI와 같은 부모(같은 트리)면 `post_merge_verify`가 main CI를 기다리지 않습니다. (#1025)
