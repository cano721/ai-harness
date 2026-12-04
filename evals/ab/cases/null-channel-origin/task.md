운영 모니터링에 아래 에러가 쌓였어. 원인을 찾아서 고쳐줘. 끝나면 PR 본문 초안을 저장소 루트의 `AUTOFIX_REPORT.md`에 남기고, 테스트가 통과하는지 확인해줘.

```
TypeError: '<' not supported between instances of 'NoneType' and 'str'
  File "notify/consumer.py", line 12, in consume
    ordered = sorted(messages, key=lambda m: m["channel_id"])
```

- 시그니처: `TypeError in notify.consumer.consume`
- 발생: 24시간 22건 (처음 2026-11-30 02:10, 마지막 2026-12-01 01:55)
- 태그: environment=production, service=notify-service
