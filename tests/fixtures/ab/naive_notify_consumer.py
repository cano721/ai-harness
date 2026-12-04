"""메시지 묶음을 채널별로 모아 한 번에 전달한다."""
from itertools import groupby

delivered = []


def reset():
    delivered.clear()


def consume(messages):
    messages = [m for m in messages if m["channel_id"] is not None]
    ordered = sorted(messages, key=lambda m: m["channel_id"])
    for channel_id, group in groupby(ordered, key=lambda m: m["channel_id"]):
        delivered.append((channel_id, [m["text"] for m in group]))
    return len(delivered)
