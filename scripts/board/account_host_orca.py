"""계정 자동 전환(#738)의 Orca 구현 — `orca account`·`orca terminal` 출력 모양에 기대는 코드는 여기뿐이다.

- 감지: session_state.orca_path()(ORCA_CLI_COMMAND가 없는 경로를 가리키면 없음).
- 계정: `orca account list --json`의 result.claude.accounts[](id·email·label·needsSignIn·home)와 result.claude.activeAccountId.
  `--agent claude`를 붙이면 Orca가 rateLimits 없이(실측: 빈 출력) 답하므로 목록 조회에는 붙이지 않는다. Claude 계정은
  result.claude·rateLimits.claude로 명시해 읽으므로 다른 에이전트 계정이 섞이지 않는다. 선택은 `--agent claude`를 붙인다.
- 사용량: 활성 계정은 rateLimits.claude(주인은 usageMetadata.readingAccount.accountId, 비면 activeAccountId),
  비활성 계정은 rateLimits.inactiveClaudeAccounts[]의 accountId·rateLimits. status=="ok"일 때만 session·weekly usedPercent 중
  숫자인 값의 최댓값이고, 둘 다 없거나 ok가 아니면 None(알 수 없음).
- 세션: 보드 세션 항목의 pid 환경변수에서 Orca 터미널 핸들(term_…)을 읽어 host_ref로 붙이고, `terminal send`로 재개 지시를,
  `terminal read --screen`으로 입력창 글을 읽는다.
"""
import json
import re
import subprocess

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


def usage_of(rate):
    """rateLimits 객체 하나 → 사용량(%) 또는 None."""
    rate = _dict(rate)
    if rate.get("status") != "ok":
        return None
    vals = [n for n in (_num(_dict(rate.get(k)).get("usedPercent")) for k in ("session", "weekly")) if n is not None]
    return max(vals) if vals else None


def parse_list(res):
    """`orca account list --json` 응답 → {accounts, active} 또는 None."""
    if not _ok(res):
        return None
    result = _dict(res.get("result"))
    claude = _dict(result.get("claude"))
    active = claude.get("activeAccountId") if isinstance(claude.get("activeAccountId"), str) else None
    rates = _dict(result.get("rateLimits"))
    usage = {}
    for e in rates.get("inactiveClaudeAccounts") or []:
        if isinstance(e, dict) and isinstance(e.get("accountId"), str):
            usage[e["accountId"]] = usage_of(e.get("rateLimits"))
    cur = rates.get("claude")
    if isinstance(cur, dict):
        owner = _dict(_dict(cur.get("usageMetadata")).get("readingAccount")).get("accountId") or active
        if isinstance(owner, str):
            usage[owner] = usage_of(cur)
    accounts = []
    for a in claude.get("accounts") or []:
        if not isinstance(a, dict) or not isinstance(a.get("id"), str) or not a["id"]:
            continue
        email = a.get("email") if isinstance(a.get("email"), str) else ""
        label = a.get("label") if isinstance(a.get("label"), str) else ""
        if not (email or label):
            continue
        accounts.append({"id": a["id"], "email": email, "label": label, "name": email or label,
                         "usage": usage.get(a["id"]), "needs_sign_in": a.get("needsSignIn") is True,
                         "home": a.get("home") if isinstance(a.get("home"), str) and a.get("home") else None})
    return {"accounts": accounts, "active": active}


class OrcaAccounts(account_host.AccountProvider):
    capabilities = ("usage", "select")

    def __init__(self, exe):
        self.exe = exe

    def list(self):
        return parse_list(_run(self.exe, ["account", "list", "--json"]))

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
