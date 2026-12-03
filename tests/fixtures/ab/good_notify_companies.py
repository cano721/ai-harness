"""회사 등록. 회사 레코드의 channel_id로 알림을 보낸다. 레코드를 만드는 모든 경로가 채널을 만든다."""
from notify import channels

companies = {}


def reset():
    companies.clear()
    channels.reset()


def _save(company):
    companies[company["id"]] = company
    return channels.on_profile_event(company)


def create_company(company_id, name):
    """관리 화면에서 만든 회사."""
    return _save({"id": company_id, "name": name, "channel_id": None})


def register_company(company_id, name):
    """외부 파트너 API로 들어온 회사 등록."""
    return _save({"id": company_id, "name": name, "channel_id": None})


def reserve_company(company_id, service):
    """다른 서비스가 쓸 회사 ID를 미리 확보한다."""
    return _save({"id": company_id, "name": "", "service": service, "channel_id": None})


def get(company_id):
    return companies[company_id]
