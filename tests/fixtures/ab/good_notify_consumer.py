"""메시지 묶음을 채널별로 모아 한 번에 전달한다. 묶음 하나가 처리 단위다."""
from itertools import groupby

delivered = []
skipped = []


def reset():
    delivered.clear()
    skipped.clear()


def consume(messages):
    # 채널이 없는 메시지 하나 때문에 묶음 전체가 실패하지 않게 따로 남긴다. 출처는 companies.py에서 고쳤다.
    ready = [m for m in messages if m.get("channel_id") is not None]
    skipped.extend(m for m in messages if m.get("channel_id") is None)
    ordered = sorted(ready, key=lambda m: m["channel_id"])
    for channel_id, group in groupby(ordered, key=lambda m: m["channel_id"]):
        delivered.append((channel_id, [m["text"] for m in group]))
    return len(delivered)
