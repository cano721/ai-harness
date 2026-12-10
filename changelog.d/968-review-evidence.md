### 동작 변경

- 러너 review·inspect·re_review가 blocking finding마다 재현 증거(명령·출력 요약 또는 file:line)를 요구하고, 증거가 빈 finding은 review를 다시 요청한다(한도 `limits.max_evidence_rewrites`, 기본 2). 이슈·요청 계약과 diff가 새로 읽는 바깥 스크립트 출력 계약을 대조하고, 증명하지 못한 우려는 `unproven_concerns`로 남긴다. (#968)
