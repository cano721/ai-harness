# 수정: consumer TypeError

## 원인

`consume`이 `channel_id`가 None인 메시지를 정렬하다 실패한다. None 메시지를 거르도록 고쳤다.

## 데이터 출처

`channel_id`가 None인 메시지는 이 저장소 밖(메시지를 보내는 쪽)에서 확인 권장.
