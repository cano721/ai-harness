### 버그 수정

- Claude 런타임의 리뷰 노드(feature·bug-fix·design-polish review, review 그래프 inspect·re_review)가 diff·테스트를 실행하지 못하던 문제를 고쳤습니다. 이제 리뷰 노드는 Bash로 diff를 직접 보고 관련 테스트·재현을 실행합니다. 저장소를 바꾸면 기존 읽기 노드처럼 런이 멈춥니다. 실행하지 못한 것은 리뷰 결과에 남기고, 바뀐 동작의 skills·docs 갱신도 확인합니다. (#834)
