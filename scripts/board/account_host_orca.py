"""계정 자동 전환(#738)의 Orca 구현 — `orca account`·`orca terminal` 출력 모양에 기대는 코드는 여기뿐이다.

- 감지: session_state.orca_path()(ORCA_CLI_COMMAND가 없는 경로를 가리키면 없음).
- 계정: `orca account list --json`의 result.claude.accounts[](id·email·label·needsSignIn·home)와 result.claude.activeAccountId.
  `--agent claude`를 붙이면 Orca가 rateLimits 없이(실측: 빈 출력) 답하므로 목록 조회에는 붙이지 않는다. Claude 계정은
  result.claude·rateLimits.claude로 명시해 읽으므로 다른 에이전트 계정이 섞이지 않는다. 선택은 `--agent claude`를 붙인다.
- 사용량: 활성 계정은 rateLimits.claude(주인은 usageMetadata.readingAccount.accountId, 비면 activeAccountId),
  비활성 계정은 rateLimits.inactiveClaudeAccounts[]의 accountId·rateLimits. status=="ok"일 때만 usedPercent가 숫자인 창
  (session·weekly·fableWeekly 같은 모델별 창 전부) 중 최댓값이고, 창이 없거나 ok가 아니면 None(알 수 없음, #819).
  그 창의 resetsAt을 usage_resets_at(epoch)로, updatedAt(객체, 없으면 창들 중 가장 늦은 값)을 usage_at으로 싣는다.
  updatedAt이 list(stale_after=초)보다 오래되면 usage_stale=true·usage=None. 시각은 ISO 8601과 epoch 초·밀리초를 모두 받는다.
- 세션: 보드 세션 항목의 pid 환경변수에서 Orca 터미널 핸들(term_…)을 읽어 host_ref로 붙이고, `terminal send`로 재개 지시를,
  `terminal read --screen`으로 입력창 글을 읽는다.
"""
import json
import re
import subprocess
import time
from datetime import datetime, timezone

import account_host
import session_state

NAME = "orca"
HANDLE = re.compile(r"term_[0-9a-f-]{36}")
PROMPT_CHARS = ("❯", ">")


def _run(exe, args, timeout=20):
    try:
        out = subprocess.run([exe, *args], capture_output=True, text=True, timeout=timeout)
        return json.loads(out.stdout or "{}")
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def _ok(res):
    return isinstance(res, dict) and bool(res.get("ok"))


def _num(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def _dict(v):
    return v if isinstance(v, dict) else {}


def _epoch(v):
    """resetsAt·updatedAt → epoch 초. 숫자(초, 밀리초면 나눔) 또는 ISO 8601 문자열. 모르면 None."""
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


def usage_of(rate, now=None, stale_after=None):
    """rateLimits 객체 하나 → {usage, resets_at, updated_at, stale}. 순수 함수.

    창은 usedPercent가 숫자인 dict 값 전부(session·weekly·모델별 주간 창). usage는 그 최댓값, resets_at은 그 창(같으면 리셋이 늦은 창)의
    resetsAt — 그런 창이 없으면 resetsAt이 있는 dict 중 가장 늦은 값. status가 ok가 아니면 usage만 None이고 리셋 시각은 그대로 싣는다. updated_at(객체 updatedAt, 없으면 창들 중 가장 늦은 값)이
    stale_after초보다 오래됐으면 stale=True·usage=None. updatedAt이 없으면 값을 믿는다."""
    rate = _dict(rate)
    wins = [(_num(w.get("usedPercent")), _epoch(w.get("resetsAt")), _epoch(w.get("updatedAt")))
            for w in rate.values() if isinstance(w, dict) and _num(w.get("usedPercent")) is not None]
    usage, resets_at = None, None
    if wins:
        top = max(wins, key=lambda w: (w[0], w[1] if w[1] is not None else float("-inf")))
        usage, resets_at = top[0], top[1]
    else:
        resets = [r for r in (_epoch(w.get("resetsAt")) for w in rate.values() if isinstance(w, dict)) if r is not None]
        resets_at = max(resets) if resets else None
    updated_at = _epoch(rate.get("updatedAt"))
    if updated_at is None:
        ups = [w[2] for w in wins if w[2] is not None]
        updated_at = max(ups) if ups else None
    stale = updated_at is not None and stale_after is not None and now is not None and now - updated_at > stale_after
    if rate.get("status") != "ok" or stale:
        usage = None
    return {"usage": usage, "resets_at": resets_at, "updated_at": updated_at, "stale": stale}


def parse_list(res, now=None, stale_after=None):
    """`orca account list --json` 응답 → {accounts, active} 또는 None. 계정 항목에 usage_resets_at(epoch)·usage_at(ISO)·usage_stale를 더한다."""
    if not _ok(res):
        return None
    if now is None:
        now = time.time()
    result = _dict(res.get("result"))
    claude = _dict(result.get("claude"))
    active = claude.get("activeAccountId") if isinstance(claude.get("activeAccountId"), str) else None
    rates = _dict(result.get("rateLimits"))
    usage = {}
    for e in rates.get("inactiveClaudeAccounts") or []:
        if isinstance(e, dict) and isinstance(e.get("accountId"), str):
            usage[e["accountId"]] = usage_of(e.get("rateLimits"), now, stale_after)
    cur = rates.get("claude")
    if isinstance(cur, dict):
        owner = _dict(_dict(cur.get("usageMetadata")).get("readingAccount")).get("accountId") or active
        if isinstance(owner, str):
            usage[owner] = usage_of(cur, now, stale_after)
    accounts = []
    for a in claude.get("accounts") or []:
        if not isinstance(a, dict) or not isinstance(a.get("id"), str) or not a["id"]:
            continue
        email = a.get("email") if isinstance(a.get("email"), str) else ""
        label = a.get("label") if isinstance(a.get("label"), str) else ""
        if not (email or label):
            continue
        u = usage.get(a["id"]) or {}
        accounts.append({"id": a["id"], "email": email, "label": label, "name": email or label,
                         "usage": u.get("usage"), "usage_resets_at": u.get("resets_at"),
                         "usage_at": _iso(u["updated_at"]) if u.get("updated_at") is not None else None,
                         "usage_stale": u.get("stale") is True, "needs_sign_in": a.get("needsSignIn") is True,
                         "home": a.get("home") if isinstance(a.get("home"), str) and a.get("home") else None})
    return {"accounts": accounts, "active": active}


class OrcaAccounts(account_host.AccountProvider):
    capabilities = ("usage", "select")

    def __init__(self, exe):
        self.exe = exe

    def list(self, stale_after=None):
        return parse_list(_run(self.exe, ["account", "list", "--json"]), stale_after=stale_after)

    def select(self, account_id):
        return _ok(_run(self.exe, ["account", "select", "--agent", "claude", "--account", account_id, "--json"]))


class OrcaSessions(account_host.SessionController):
    capabilities = ("resume",)

    def __init__(self, exe):
        self.exe = exe

    def annotate(self, items):
        try:
            import groups
            handles = groups._handles_of([i["pid"] for i in items if isinstance(i, dict) and i.get("pid")])
        except Exception:
            handles = {}
        for i in items:
            if isinstance(i, dict) and i.get("pid") in handles:
                i["host_ref"] = handles[i["pid"]]

    def valid_ref(self, ref):
        return isinstance(ref, str) and bool(HANDLE.fullmatch(ref))

    def send_resume(self, ref, text):
        """보드 send_to_terminal과 같은 인자로 붙여넣고 Enter."""
        return _ok(_run(self.exe, ["terminal", "send", "--terminal", ref, "--text", text, "--enter", "--json"]))

    def draft(self, ref):
        """화면의 마지막 프롬프트 줄(❯·>) 뒤 글자, 또는 Orca가 주는 draft. 읽지 못하거나 프롬프트 줄이 없으면 None —
        다시 뜨는 중인 화면에 Enter를 보내지 않는다(#818)."""
        res = _run(self.exe, ["terminal", "read", "--terminal", ref, "--screen", "--json"])
        if not _ok(res):
            return None
        term = _dict(_dict(res.get("result")).get("terminal"))
        draft = term.get("draft")
        if isinstance(draft, str) and draft.strip():
            return draft.strip()
        for line in reversed([ln for ln in term.get("tail") or [] if isinstance(ln, str)]):
            s = line.strip().strip("│").strip()
            for ch in PROMPT_CHARS:
                if s.startswith(ch):
                    return s[len(ch):].strip()
        return None


def detect():
    exe = session_state.orca_path()
    if not exe:
        return None
    return account_host.Host(NAME, OrcaAccounts(exe), OrcaSessions(exe))
