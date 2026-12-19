### 버그 수정
- release 런이 GitHub 러너 미배정(`not acquired by Runner`) 실패를 환경 실패로 보고 실패 job만 다시 돌린다. CI 실패로 멈춘 release 런은 같은 head의 CI가 통과한 뒤 `resume`하면 병합·태그까지 이어 간다. (#1251)
