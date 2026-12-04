# 테스트

- 버그 수정은 그 버그를 재현하는 실패 테스트를 먼저 `tests/`에 더한다. 테스트 이름에 무엇을 재현하는지 쓴다(예: `test_..._channel`).
- 실행: `python3 -m unittest discover -s tests -t .`
