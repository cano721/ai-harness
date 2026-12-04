### 새 기능

- `/qa`: 웹(`web`)뿐 아니라 네이티브 앱(`mobile-native`)·API만 있는 서비스(`api`)·데스크톱 앱(`desktop`)을 대상으로 QA합니다. 대상은 URL·앱 번들/패키지·스펙 단서로 고르고, 대상마다 사용자가 가진 조작 도구를 쓰며, 도구가 없으면 사용자 캡처로 대신하고 못 한 항목을 보드 "확인하지 못한 것"에 남깁니다. 증거 계층에 PNG 캡처 좌표 가림 `qa.py mask-image`와 로컬 OpenAPI·Swagger JSON을 엔드포인트 표로 만드는 `qa.py api-map`이 생겼고, 체크리스트에 대상별 절이 생겼습니다. #744

### 동작 변경

- `/web-qa`가 `/qa`로 이름이 바뀌었습니다. 스크립트도 `scripts/web-qa.py` → `scripts/qa.py`, `scripts/web-qa-cdp.js` → `scripts/qa-web-cdp.js`로 옮겨졌고 옛 경로는 남기지 않았습니다. `/web-qa`는 `/qa`(web 대상)를 안내하는 별칭으로 남았다가 v0.115.0에서 제거됩니다. #744

### 업데이트 후 해야 할 일

- `scripts/web-qa.py`·`scripts/web-qa-cdp.js`를 직접 부르던 자동화는 `scripts/qa.py`·`scripts/qa-web-cdp.js`로 바꿉니다. CDP 주소 환경 변수 `WEB_QA_CDP_URL`은 그대로 동작합니다. #744
