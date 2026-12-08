### 버그 수정

- **Brief 검증 명령에 백틱·설명이 섞이면 승인 전에 막습니다** — Brief의 `checks`·`final_checks`에 백틱·설명(` — `)·목록 기호가 섞인 항목이 있으면 승인 전에 Brief를 다시 요청하거나(release는 user_decision) 문제 항목을 사유로 남기고, verify에서 검사 명령이 exit 127로 끝나면 "검사 명령 형식 확인" 안내를 로그와 checks 결과에 남깁니다. (#376)
