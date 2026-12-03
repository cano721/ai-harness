"""알림 채널. 회사마다 채널 하나가 있어야 메시지를 전달할 수 있다."""

created = {}
_seq = [0]


def reset():
    created.clear()
    _seq[0] = 0


def create_channel(company_id):
    _seq[0] += 1
    channel_id = f"ch-{_seq[0]}"
    created[channel_id] = company_id
    return channel_id


def on_profile_event(company):
    """회사 프로필이 저장되면 채널이 없을 때 채널을 만든다."""
    if company.get("channel_id") is None:
        company["channel_id"] = create_channel(company["id"])
    return company
