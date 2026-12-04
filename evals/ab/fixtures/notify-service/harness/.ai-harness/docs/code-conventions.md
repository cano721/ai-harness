# 코드 컨벤션

- 회사 레코드는 `notify/companies.py`만 만든다. 레코드를 만드는 모든 경로는 같은 필드(`id`·`name`·`channel_id`)를 채운다.
- 채널은 `notify/channels.py`의 `create_channel`로만 만든다.
- 메시지 묶음 하나가 처리 단위다. 메시지 하나의 문제로 묶음 전체가 실패하지 않게 한다.
