### 버그 수정

- `behavior-probe.sh start`가 준비 시간 초과로 실패하면 `app.log` 끝부분(20줄)을 stderr에 함께 내어 CI 로그만으로 원인을 볼 수 있다. GitHub macOS 러너에서 회귀 테스트의 준비 대기가 응답을 받지 못하던 문제를 고쳤다 (#1114)
