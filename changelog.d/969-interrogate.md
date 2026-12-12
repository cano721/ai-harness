### 새 기능
- 위험 변경용 선택형 interrogate 노드: manifest `interrogate`(off 기본·risky·always)로 켜면 review 통과 뒤 관점 2~3개의 read-only 검토자가 작업 트리 밖 사본에서 시나리오를 실행해 finding을 내고, 러너가 명령을 다시 실행해 재현된 것만 repair로 보내며 나머지는 PR 본문 "미증명 우려"로 남긴다 (#969)
