### 동작 변경

- 생성되는 test-engineer·fe-implementer 지침이 Red 증거로 실패 diff(Expected/Received) 인용을 요구하고, 예측하지 않은 실패(undefined·import 오류·타임아웃·요소 못 찾음)는 Red로 인정하지 않습니다. Red 없이 쓴 컴포넌트·페이지·characterization 테스트는 동작 깨기 편집 1회로 실패를 확인합니다. `frontend-testing`에 두 편집 점검(결정 5, 커버리지는 결정 6으로 이동)을 더했고, 값의 `toBeTruthy` 단언·클래스 조회·라이브러리 인자 단언을 금지합니다. reviewer·fe-architect가 이를 finding으로 냅니다 (#972)
