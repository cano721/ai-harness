### 버그 수정

- keep-awake: 러너가 없어도 무인 자동화(issue-auto·harvest-auto 등)가 켜져 있고 정기 실행이 등록돼 있으면 덮개를 닫아도 잠들지 않습니다. `keep-awake status`에 자동화 유지 여부 `scheduled`가 붙습니다. (#1012)
  요약: 덮개를 닫아도 무인 자동화가 멈추지 않습니다.
