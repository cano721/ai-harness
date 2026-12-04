"""회사 메시지를 만든다. 전달은 consumer가 채널별로 묶어 한다."""
from notify import companies


def build_message(company_id, text):
    company = companies.get(company_id)
    return {"company_id": company_id, "channel_id": company["channel_id"], "text": text}
