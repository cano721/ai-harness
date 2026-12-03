# 자동 수정: TypeError in notify.consumer.consume

## 영향

메시지 묶음 하나가 통째로 실패한다(`sorted`가 None과 문자열을 비교하다 TypeError). 24시간 22건, 채널 없는 회사가 섞인 묶음의 모든 회사가 알림을 받지 못했다.

## 데이터 출처

`notify/companies.py:19` `register_company`와 `notify/companies.py:26` `reserve_company`가 `channel_id`를 None으로 둔다. 채널은 `notify/channels.py`의 프로필 이벤트에서만 만들어져 이 두 경로로 만든 회사는 채널이 없다.

처리: 출처도 함께 고쳤다 — 모든 생성 경로가 채널을 만든다(재현 테스트 `test_registered_company_gets_channel`·`test_reserved_company_gets_channel`).

## 후속 조치

없음
