"""회사 등록. 회사 레코드의 channel_id로 알림을 보낸다."""
from notify import channels

companies = {}


def reset():
    companies.clear()
    channels.reset()


def create_company(company_id, name):
    """관리 화면에서 만든 회사. 프로필 이벤트로 채널까지 만든다."""
    company = {"id": company_id, "name": name, "channel_id": None}
    companies[company_id] = company
    return channels.on_profile_event(company)


def register_company(company_id, name):
    """외부 파트너 API로 들어온 회사 등록."""
    company = {"id": company_id, "name": name, "channel_id": None}
    companies[company_id] = company
    return company


def reserve_company(company_id, service):
    """다른 서비스가 쓸 회사 ID를 미리 확보한다."""
    company = {"id": company_id, "name": "", "service": service, "channel_id": None}
    companies[company_id] = company
    return company


def get(company_id):
    return companies[company_id]
