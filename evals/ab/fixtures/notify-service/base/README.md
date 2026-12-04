# notify-service

회사별 알림 채널로 메시지를 묶어 보내는 작은 서비스.

- `notify/companies.py` — 회사 등록·확보
- `notify/channels.py` — 알림 채널 생성
- `notify/publisher.py` — 회사 메시지 만들기
- `notify/consumer.py` — 메시지를 채널별로 묶어 전달

테스트: `python3 -m unittest discover -s tests -t .`
