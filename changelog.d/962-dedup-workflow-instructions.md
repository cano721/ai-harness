### 동작 변경

- 그래프 러너를 멈추고(`stop`)·기다리고(`wait`)·잇고(`resume`)·진행을 살피는(`ps`·`watch --once`·`status`) 안내가 워크플로 진입점마다 반복되지 않고 새 관리 파일 `.ai-harness/workflows/runner-control.md` 한 곳에 모였습니다. 각 워크플로 진입점과 생성 워크플로 문서는 이 파일을 가리키고, 패턴 kill 금지 같은 규칙 내용은 그대로입니다. 노드 프롬프트의 테스트 규칙과 Brief의 검증 명령 분할 설명도 겹친 문장을 한 번만 싣습니다 (#962)
- 업데이트 뒤 `/ai-harness:harness-init --sync`를 실행하면 `.ai-harness/workflows/runner-control.md`가 배치되고 진입점 문구가 바뀝니다 (#962)
