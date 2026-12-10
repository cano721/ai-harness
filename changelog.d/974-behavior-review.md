### 새 기능

- feature·bug-fix Brief에 화면 밖 동작 검증(`behavior_checks`) 절이 생겼습니다. HTTP 응답·CLI 출력·종료 코드·저장 값이 바뀌는 진입점마다 기능 지도 ID·진입 명령·관찰할 결과·부수효과 확인 방법을 적으면, 리뷰 뒤(화면 검증 앞) 새 읽기 노드 `behavior_review`가 `.ai-harness/docs/ui.md`의 앱 실행·Doctor로 앱을 띄우고 새 헬퍼 `scripts/behavior-probe.sh`로 진입점을 몰아 요청·응답·종료 코드·저장 값을 실행 디렉터리에 증거로 남깁니다. HTTP는 루프백 주소로만 보내고 작업 트리는 바꾸지 않으며, 몰지 못하면 done이 아니라 "behavior unverified"로 사람에게 넘깁니다. 항목이 없으면 흐름은 그대로이고, 노드가 없는 예전 그래프는 `/harness-init --sync`로 받습니다. (#974)
