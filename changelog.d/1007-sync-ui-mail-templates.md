### 버그 수정

- 하네스 sync가 서버 메일·알림·보고서 템플릿(`templates/mail/`·`templates/notification/`·`templates/report/` 등 경로나 이름에 `mail`이 든 파일)을 ui stack 후보 근거로 보지 않는다. 메일 템플릿만 있는 백엔드 저장소에 sync할 때마다 ui 후보가 잘못 제안되던 문제를 고친다. (#1007)
