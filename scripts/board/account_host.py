"""계정 자동 전환(#738)의 호스트 경계 — 인터페이스·등록부·감지(표준 라이브러리만).

전환 규칙·설정·이력(account_switch.py)과 보드 화면·API는 이 모듈의 인터페이스만 본다. 실제 호스트 CLI를 부르는 코드는
구현 모듈(`account_host_<이름>.py`) 안에만 둔다. 지금 구현은 Orca(account_host_orca.py)와 Orca 없이 계정 폴더로 나누는
자체 계정 제공자(account_host_local.py, #780) 둘이고, REGISTRY 순서대로 처음 감지된 것 하나만 쓴다 — Orca가 있으면 Orca다.
다른 세션 호스트를 지원하려면 같은 모양의 `detect() -> Host | None`을 가진 모듈을 하나 더 두고 REGISTRY에 이름을 넣는다.

- AccountProvider: 계정 목록·사용량 조회(`usage`)와 계정 선택(`select`).
- SessionController: 끊긴 세션 재개(`resume`) — 세션 항목에 호스트 참조(`host_ref`)를 붙이고, 재개 지시를 보내고, 입력창 글을 읽는다.
  재개 대상 화면에 '다른 계정 세션' 확인 창이 뜨면 알아보고, 같은 조직일 때 복사 후 계속을 고른다(#919, 기본 구현은 창 없음).
  전환 뒤 감시(account_owner_watch.py, #934)는 dialog_refs()로 목록 한 번에 창이 의심되는 세션만 고른다.
  옛 계정 폴더로 쉬는 대화형 세션 다시 띄우기(`relaunch`, #1274) — launch_args()로 원래 실행 인자를 읽고, relaunch()로 같은 터미널에서
  끝낸 뒤 새 계정 폴더로 같은 대화(`--resume <sid>`)를 다시 띄운다. 이 capability가 없는 호스트는 실행기가 "호스트 미지원"으로 남긴다.
- 구현은 할 수 있는 일을 `capabilities`로 스스로 밝힌다. 화면·setup은 describe()의 결과로만 가른다.
"""
import importlib
import os
import sys

DIR = os.path.dirname(os.path.abspath(__file__))
if DIR not in sys.path:
    sys.path.insert(0, DIR)

REGISTRY = ("account_host_orca", "account_host_local")


class AccountProvider:
    """계정 제공자. list()는 {accounts:[{id, email, label, name, usage, needs_sign_in, home}], active} 또는 None(조회 실패).
    구현은 계정 항목에 선택 필드를 더할 수 있다: usage_estimated(추정치), usage_at(사용량 갱신 시각 ISO|None),
    usage_resets_at(사용량을 정한 창의 리셋 시각 epoch|None), usage_stale(갱신이 stale_after보다 오래돼 usage를 None으로 냄, bool).
    usage는 사용량 창 전체의 최댓값이다 — 보드 표시와 러너 한도 재시도(어느 창이든 한도에 닿으면 막힘)가 쓴다.
    창별 값을 아는 구현은 전환 판정용으로 usage_5h(5시간 창)·usage_5h_resets_at·usage_weekly(주간 창들의 최댓값, 모델별 주간 포함)·
    usage_weekly_resets_at(epoch)을 더한다(#1047). 없으면(None) 전환 판정은 usage로 하고 주간 안전선은 걸지 않는다.
    last_5h는 사용량 조회가 거절된 계정의 마지막 5시간 값이다(#1239). 리셋(usage_5h_resets_at) 전이면 한도 도달 판정에만 쓴다.
    list(stale_after=초)는 선택 인자다 — 갱신 시각을 모르는 구현은 받아도 무시한다(#819).
    select_unavailable은 select가 없을 때 화면에 보일 이유(없으면 None)."""
    capabilities = ()
    select_unavailable = None

    def list(self, stale_after=None):
        raise NotImplementedError

    def select(self, account_id):
        raise NotImplementedError

    def default_home(self):
        """CLAUDE_CONFIG_DIR 없이 부른 claude가 실제로 쓰는 계정 폴더(호스트가 바꿔 넣는 경우), 모르면 None."""
        return None


class SessionController:
    """세션 제어기. 호스트 참조(host_ref)는 구현만 아는 불투명한 문자열이다."""
    capabilities = ()

    def annotate(self, items):
        """세션 항목(보드 status 모양)에 host_ref를 붙인다. 붙일 수 없는 항목은 그대로 둔다."""

    def valid_ref(self, ref):
        return False

    def send_resume(self, ref, text):
        return False

    def draft(self, ref):
        """입력창에 쓰던 글(없으면 ""), 읽지 못하면 None. 계정 확인 창이 보이면 None."""
        return None

    def account_dialog(self, ref):
        """'다른 계정 세션' 확인 창이 떠 있으면 True, 없으면 False, 읽지 못하면 None."""
        return False

    def dialog_after_send(self, ref):
        """send_resume 직후 확인 창이 뜨는지 잠깐 지켜본다 — 뜨면 True, 아니면 False, 읽지 못하면 None."""
        return False

    def accept_account_copy(self, ref):
        """확인 창에서 '복사 후 계속'을 고르고(이어지는 두 번째 확인 창이 있으면 그것도 넘기고) 창이 모두 닫혔으면 True.
        커서를 확인하지 못하면 Enter를 보내지 않고 False."""
        return False

    def dialog_refs(self):
        """목록 한 번으로 확인 창이 의심되는 ref 목록, 읽지 못하면 None(#934). 기본 구현은 창 없음([])."""
        return []

    def screen_tail(self, ref):
        """화면 끝 줄 목록, 읽지 못하면 None(#1046 — 창 처리 실패 기록용). 기본 구현은 None."""
        return None

    def launch_args(self, item):
        """세션 프로세스의 원래 실행 인자(실행 파일 뒤, 세션 지정 인자 제외) 목록, 읽지 못하면 None(#1274)."""
        return None

    def relaunch(self, ref, item, home, args, wait=0):
        """세션을 끝내고 같은 자리에서 계정 폴더 home으로 `--resume <item의 sid>`와 args를 붙여 다시 띄운다.
        다시 띄우는 입력을 보냈으면 True(#1274). 기본 구현은 하지 않는다."""
        return False


class Host:
    def __init__(self, name, provider=None, controller=None):
        self.name = name
        self.provider = provider
        self.controller = controller
        caps = set(getattr(provider, "capabilities", ()) or ()) | set(getattr(controller, "capabilities", ()) or ())
        self.capabilities = sorted(caps)

    def can(self, cap):
        return cap in self.capabilities


def detect():
    """등록된 구현을 순서대로 시험해 처음 감지된 Host, 없으면 None."""
    for name in REGISTRY:
        try:
            mod = importlib.import_module(name)
            host = mod.detect()
        except Exception:
            continue
        if host:
            return host
    return None


_UNSET = object()


def describe(host=_UNSET):
    """JSON용 {supported, host, capabilities}. host를 넘기지 않으면 detect()로 찾는다(None을 넘기면 지원 호스트 없음)."""
    if host is _UNSET:
        host = detect()
    if not host:
        return {"supported": False, "host": None, "capabilities": []}
    return {"supported": True, "host": host.name, "capabilities": list(host.capabilities)}
