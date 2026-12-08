"""계정 자동 전환의 자체 계정 제공자(#780) — Orca 없이 계정 폴더(CLAUDE_CONFIG_DIR)로 계정을 나눈다.

account_host.REGISTRY에서 Orca 다음 순서다. Orca가 감지되면 이 구현은 쓰이지 않는다(두 제공자가 겹치지 않는다).
- 감지: 데이터 폴더 account-local/accounts.json에 계정이 하나 이상 있을 때만 Host를 낸다(등록부는 account_local.py).
- 능력: usage는 늘, select는 PATH shim(account-local.sh install)이 설치돼 있을 때만 — shim 없이 현재 계정만 바꾸면 실제 실행에
  반영되지 않는다. 터미널을 모르므로 resume은 없다.
- 계정: {id(폴더 이름), email(계정 폴더 .claude.json의 oauthAccount.emailAddress, 없으면 None), label(등록 이름),
  name(email 또는 label), usage, usage_estimated, usage_at, needs_sign_in, home(계정 폴더 절대경로)}. active는 current.json.
- 사용량: 상태 표시줄 기록기가 남긴 usage/<id>.json의 창(five_hour·seven_day)별 used_percentage 중 최댓값.
  창의 resets_at이 지났으면 그 창은 0이다. 기록 시각(at)이 ESTIMATE_AFTER보다 오래됐으면(그 계정으로 도는 세션이 없음)
  usage_estimated=true. 기록이 없으면 usage=None(알 수 없음).
"""
import os
import time
from datetime import datetime, timezone

import account_host
import account_local

NAME = "local"
ESTIMATE_AFTER = 10 * 60
WINDOWS = ("five_hour", "seven_day")


def _num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _epoch(v):
    """resets_at·at → epoch 초. 숫자(초, 밀리초면 나눔) 또는 ISO 8601 문자열. 모르면 None."""
    n = _num(v)
    if n is not None:
        return n / 1000.0 if n > 1e12 else float(n)
    if isinstance(v, str) and v.strip():
        try:
            dt = datetime.fromisoformat(v.strip().replace("Z", "+00:00"))
        except ValueError:
            return None
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.timestamp()
    return None


def _iso(ts):
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def usage_of(rec, now):
    """기록 하나 → (사용량 또는 None, 추정 여부, 기록 시각 ISO 또는 None). 순수 함수."""
    if not isinstance(rec, dict):
        return None, False, None
    vals = []
    for w in WINDOWS:
        win = rec.get(w)
        if not isinstance(win, dict):
            continue
        pct = _num(win.get("used_percentage"))
        if pct is None:
            continue
        reset = _epoch(win.get("resets_at"))
        vals.append(0 if reset is not None and reset <= now else pct)
    at = _epoch(rec.get("at"))
    if not vals:
        return None, False, _iso(at) if at is not None else None
    return max(vals), at is None or now - at > ESTIMATE_AFTER, _iso(at) if at is not None else None


def build_list(entries, current, now):
    """entries: [{id, label, home, signed_in, email, record}] → {accounts, active}. 순수 함수."""
    out = []
    for e in entries:
        usage, estimated, at = usage_of(e.get("record"), now)
        email = e.get("email") or None
        out.append({"id": e["id"], "email": email, "label": e["label"], "name": email or e["label"],
                    "usage": usage, "usage_estimated": estimated, "usage_at": at,
                    "needs_sign_in": not e.get("signed_in"), "home": e["home"]})
    return {"accounts": out, "active": current if any(a["id"] == current for a in out) else None}


class LocalAccounts(account_host.AccountProvider):
    select_unavailable = "자체 계정 제공자의 claude 실행 연결(shim)이 설치되지 않아 켤 수 없습니다."

    def __init__(self, d, shim):
        self.d = d
        self.capabilities = ("usage", "select") if shim else ("usage",)

    def list(self, stale_after=None):
        """stale_after는 받기만 한다 — 오래된 기록은 usage_estimated로 이미 표시한다(#819)."""
        entries = []
        for a in account_local.accounts(self.d):
            home = account_local.home_of(a["id"], self.d)
            signed, email = account_local.sign_in(home)
            entries.append({"id": a["id"], "label": a["label"], "home": home, "signed_in": signed, "email": email,
                            "record": account_local._read_json(account_local.usage_path(a["id"], self.d))})
        return build_list(entries, account_local.current_id(self.d), time.time())

    def select(self, account_id):
        try:
            return account_local.select(account_id, self.d)
        except OSError:
            return False

    def default_home(self):
        """CLAUDE_CONFIG_DIR 없이 부른 claude가 shim을 거쳐 쓰는 폴더 — shim과 같은 규칙. 모르면 None."""
        if "select" not in self.capabilities or os.environ.get("CLAUDE_CONFIG_DIR") or os.environ.get("ORCA_TERMINAL_HANDLE"):
            return None
        cid = account_local.current_id(self.d)
        home = account_local.home_of(cid, self.d) if cid else None
        return home if home and os.path.isdir(home) else None


def detect():
    d = account_local.data_dir()
    if not account_local.accounts(d):
        return None
    return account_host.Host(NAME, LocalAccounts(d, account_local.shim_installed(d)))
