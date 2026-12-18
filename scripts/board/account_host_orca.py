"""계정 자동 전환(#738)의 Orca 구현 — `orca account`·`orca terminal` 출력 모양에 기대는 코드는 여기뿐이다.

- 감지: session_state.orca_path()(ORCA_CLI_COMMAND가 없는 경로를 가리키면 없음).
- 계정: `orca account list --json`의 result.claude.accounts[](id·email·label·needsSignIn·home·organizationUuid)와
  result.claude.activeAccountId. organizationUuid는 계정 항목의 org(비어 있지 않은 문자열이 아니면 None)로 싣는다(#919).
  `--agent claude`를 붙이면 Orca가 rateLimits 없이(실측: 빈 출력) 답하므로 목록 조회에는 붙이지 않는다. Claude 계정은
  result.claude·rateLimits.claude로 명시해 읽으므로 다른 에이전트 계정이 섞이지 않는다. 선택은 `--agent claude`를 붙인다.
- 사용량: 활성 계정은 rateLimits.claude(주인은 usageMetadata.readingAccount.accountId, 비면 activeAccountId),
  비활성 계정은 rateLimits.inactiveClaudeAccounts[]의 accountId·rateLimits. status=="ok"일 때만 값을 믿고, 창이 없거나 ok가 아니면
  None(알 수 없음, #819). 창은 usedPercent가 숫자인 dict 값 전부(session·weekly·fableWeekly 같은 모델별 창)다.
  usage는 창 전체 최댓값(표시·러너 한도 재시도용 — 어느 창이든 한도에 닿으면 막힌다)이고 그 창의 resetsAt을 usage_resets_at(epoch)로 싣는다.
  전환 판정용으로 5시간 창(session) 값을 usage_5h·usage_5h_resets_at, session이 아닌 창들(weekly·모델별 주간 창)의 최댓값을
  usage_weekly·usage_weekly_resets_at으로 따로 싣는다(#1047). updatedAt(객체, 없으면 창들 중 가장 늦은 값)을 usage_at으로 싣는다.
  status가 ok가 아니면 세션 창의 마지막 값을 last_5h로 따로 싣는다 — 한도에 닿아 조회까지 거절된 계정을 전환 판정이 알아보는 근거다(#1239).
  updatedAt이 list(stale_after=초)보다 오래되면 usage_stale=true이고 사용량 값(usage·usage_5h·usage_weekly)은 None.
  시각은 ISO 8601과 epoch 초·밀리초를 모두 받는다.
- 세션: 보드 세션 항목의 pid 환경변수에서 Orca 터미널 핸들(term_…)을 읽어 host_ref로 붙이고(같은 ps 결과의 명령줄 인자에
  -p·--print가 있으면 headless=True, #1237), `terminal send`로 재개 지시를,
  `terminal read --screen`으로 입력창 글을 읽는다.
- 계정 확인 창(#919): Claude Code는 다른 계정이 만든 세션에 메시지를 보내면 `This session belongs to another account` 창을 띄우고
  기본 선택이 `Exit Claude Code`다. 화면에서 이 문구와 `and continue`로 끝나는 메뉴 줄을 함께 보면 창으로 본다.
  고를 때는 화살표 이스케이프를 `--enter` 없이 보내 커서를 옮기고, 커서가 그 줄에 온 것을 다시 읽어 확인한 뒤에만 `\r`을 보낸다.
- 두 번째 확인 창(#980): 최근 Claude Code는 복사를 고르면 `Copy this session to <계정> (<조직>)?` 창을 한 번 더 띄우고
  기본 선택이 `Go Back`이다. 마지막 그 문구 뒤에 `❯`를 뗀 내용이 정확히 `Continue`·`Go Back`인 줄이 함께 보이면 kind="copy" 창으로 보고,
  첫 창과 같은 방법으로 `Continue`를 고른다. 두 창이 모두 사라져야 성공이다. 이 창이 없는 이전 Claude Code도 그대로 동작한다.
- 창 후보(#934): `terminal list --json`의 result.terminals[]마다 handle과 preview(화면 끝 몇 줄, 실측: 줄바꿈이 든 문자열 300자 안팎)가
  있다. preview에 확인 문구가 있거나, 문구가 잘려 나가도 메뉴의 `Exit Claude Code`와 `and continue` 줄이 함께 보이면 후보다.
  두 번째 창은 preview에 `Copy this session to`와 `Go Back`이 함께 보이면 후보다.
  후보는 화면을 다시 읽어 account_dialog로 확인하므로 넓게 잡아도 키를 잘못 보내지 않는다.
- 다시 띄우기(#1274): Orca CLI에는 터미널 재기동 명령이 없어(1.4.306 실측) 입력으로 한다. 원래 인자는 `ps eww`의 첫 환경 토큰 앞에서
  basename이 `claude`인 토큰 뒤 인자이고, 세션 지정 인자(`--resume`/`-r`·`--session-id`의 값, `--continue`/`-c`·`--fork-session`)는 뺀다.
  헤드리스이거나 실행 파일을 못 찾으면 None. 순서는 `/exit`+Enter → 옛 pid가 끝나길 기다림(안 끝나면 명령을 보내지 않음 — claude 입력창에
  셸 명령이 들어가지 않게) → `CLAUDE_CONFIG_DIR=<폴더> claude <인자> --resume <sid>`+Enter. 떠 있는 셸 환경에 옛 CLAUDE_CONFIG_DIR이
  남아 있으므로 폴더를 명시하고, claude는 PATH 이름으로 불러 폴더 고정 shim이 적용되게 한다. ps가 공백이 든 인자를 나누지 못하는 한계가 있다.
"""
import json
import os
import re
import shlex
import subprocess
import time
from datetime import datetime, timezone

import account_host
import session_state

NAME = "orca"
HANDLE = re.compile(r"term_[0-9a-f-]{36}")
PROMPT_CHARS = ("❯", ">")
DIALOG_TEXT = "This session belongs to another account"
DIALOG_ACCEPT_SUFFIX = "and continue"
DIALOG_EXIT_TEXT = "Exit Claude Code"
COPY_DIALOG_TEXT = "Copy this session to"
COPY_CONTINUE = "Continue"
COPY_BACK = "Go Back"
KEY_DOWN, KEY_UP, KEY_ENTER = "\x1b[B", "\x1b[A", "\r"
SETTLE_FIRST = 0.3      # 보낸 뒤 첫 화면을 읽기 전 대기(초) — 창이 그려질 틈
SETTLE_STEP = 0.4       # 이후 다시 읽는 간격(초)
SETTLE_TOTAL = 2.0      # 보낸 뒤 확인에 쓰는 합계(초)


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
        return n / 1000.0 if n > 1e12 else n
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


def _top(wins):
    """창 목록 [(usedPercent, resetsAt, updatedAt)] → (최댓값, 그 창의 resetsAt). 값이 같으면 리셋이 늦은 창. 창이 없으면 (None, None)."""
    if not wins:
        return None, None
    top = max(wins, key=lambda w: (w[0], w[1] if w[1] is not None else float("-inf")))
    return top[0], top[1]


def usage_of(rate, now=None, stale_after=None):
    """rateLimits 객체 하나 → {usage, resets_at, session, session_resets_at, weekly, weekly_resets_at, last_session, updated_at, stale}. 순수 함수.

    창은 usedPercent가 숫자인 dict 값 전부(session·weekly·모델별 주간 창). usage는 그 최댓값, resets_at은 그 창(같으면 리셋이 늦은 창)의
    resetsAt — 그런 창이 없으면 resetsAt이 있는 dict 중 가장 늦은 값. session은 session 창 값, weekly는 session이 아닌 창들의 최댓값이고
    각 *_resets_at은 그 창의 resetsAt이다(#1047). status가 ok가 아니면 사용량 값(usage·session·weekly)만 None이고 리셋 시각은 그대로 싣는다.
    그때만 session 창의 마지막 값을 last_session으로 싣는다(#1239, ok면 None).
    updated_at(객체 updatedAt, 없으면 창들 중 가장 늦은 값)이 stale_after초보다 오래됐으면 stale=True·사용량 값 None. updatedAt이 없으면 값을 믿는다."""
    rate = _dict(rate)
    named = [(k, (_num(w.get("usedPercent")), _epoch(w.get("resetsAt")), _epoch(w.get("updatedAt"))))
             for k, w in rate.items() if isinstance(w, dict) and _num(w.get("usedPercent")) is not None]
    wins = [w for _, w in named]
    usage, resets_at = _top(wins)
    if not wins:
        resets = [r for r in (_epoch(w.get("resetsAt")) for w in rate.values() if isinstance(w, dict)) if r is not None]
        resets_at = max(resets) if resets else None
    session, session_resets_at = _top([w for k, w in named if k == "session"])
    weekly, weekly_resets_at = _top([w for k, w in named if k != "session"])
    updated_at = _epoch(rate.get("updatedAt"))
    if updated_at is None:
        ups = [w[2] for w in wins if w[2] is not None]
        updated_at = max(ups) if ups else None
    stale = updated_at is not None and stale_after is not None and now is not None and now - updated_at > stale_after
    last_session = session if rate.get("status") != "ok" else None
    if rate.get("status") != "ok" or stale:
        usage = session = weekly = None
    return {"usage": usage, "resets_at": resets_at, "session": session, "session_resets_at": session_resets_at,
            "weekly": weekly, "weekly_resets_at": weekly_resets_at, "last_session": last_session, "updated_at": updated_at, "stale": stale}


def _line(ln):
    return ln.strip().strip("│").strip()


def _menu_item(ln):
    return ln[1:].strip() if ln.startswith("❯") else ln


def _owner_dialog(lines):
    msg = max((i for i, ln in enumerate(lines) if DIALOG_TEXT in ln), default=None)
    if msg is None:
        return None
    accept = next((i for i in range(msg + 1, len(lines)) if lines[i].endswith(DIALOG_ACCEPT_SUFFIX)), None)
    if accept is None:
        return None
    return msg, accept


def _copy_dialog(lines):
    msg = max((i for i, ln in enumerate(lines) if COPY_DIALOG_TEXT in ln), default=None)
    if msg is None:
        return None
    items = [_menu_item(lines[i]) for i in range(msg + 1, len(lines))]
    if COPY_CONTINUE not in items or COPY_BACK not in items:
        return None
    return msg, msg + 1 + items.index(COPY_CONTINUE)


def account_dialog(tail):
    """화면 tail(줄 목록) → 계정 확인 창이면 {kind, cursor, accept}, 아니면 None. 순수 함수.
    kind="owner"는 첫 창(마지막 확인 문구 뒤에 `and continue`로 끝나는 줄), kind="copy"는 두 번째 창(마지막 `Copy this session to`
    뒤에 `Continue`·`Go Back` 줄)이다. 둘 다 보이면 화면에서 더 아래에 있는 창을 고른다. accept는 고를 줄, cursor는 ❯ 줄의 인덱스
    (못 찾으면 None)."""
    lines = [_line(ln) if isinstance(ln, str) else "" for ln in tail or []]
    found = [(m, kind) for m, kind in ((_owner_dialog(lines), "owner"), (_copy_dialog(lines), "copy")) if m]
    if not found:
        return None
    (msg, accept), kind = max(found, key=lambda f: f[0][0])
    cursor = next((i for i in range(msg + 1, len(lines)) if lines[i].startswith("❯")), None)
    return {"kind": kind, "cursor": cursor, "accept": accept}


def dialog_handles(res):
    """`terminal list --json` 응답 → preview에 확인 창이 보이는 터미널 핸들 목록. 순수 함수. 응답이 깨졌으면 None.
    preview는 문자열이나 문자열 목록을 받고, 없으면 후보가 아니다."""
    if not _ok(res):
        return None
    terms = _dict(res.get("result")).get("terminals")
    if not isinstance(terms, list):
        return None
    out = []
    for t in terms:
        if not isinstance(t, dict) or not isinstance(t.get("handle"), str) or not HANDLE.fullmatch(t["handle"]):
            continue
        pv = t.get("preview")
        if isinstance(pv, list):
            pv = "\n".join(x for x in pv if isinstance(x, str))
        if not isinstance(pv, str):
            continue
        if (DIALOG_TEXT in pv or (DIALOG_EXIT_TEXT in pv and DIALOG_ACCEPT_SUFFIX in pv)
                or (COPY_DIALOG_TEXT in pv and COPY_BACK in pv)):
            out.append(t["handle"])
    return out


def prompt_text(term):
    """`terminal read` 결과의 terminal 객체 → 입력창 글(빈 프롬프트면 ""), 프롬프트 줄이 없거나 확인 창이면 None."""
    tail = [ln for ln in term.get("tail") or [] if isinstance(ln, str)]
    if account_dialog(tail):
        return None
    draft = term.get("draft")
    if isinstance(draft, str) and draft.strip():
        return draft.strip()
    for line in reversed(tail):
        s = _line(line)
        for ch in PROMPT_CHARS:
            if s.startswith(ch):
                return s[len(ch):].strip()
    return None


def parse_list(res, now=None, stale_after=None):
    """`orca account list --json` 응답 → {accounts, active} 또는 None. 계정 항목에 usage_resets_at(epoch)·usage_at(ISO)·usage_stale와
    전환 판정용 usage_5h·usage_5h_resets_at·usage_weekly·usage_weekly_resets_at(#1047), status가 ok가 아닐 때의 마지막 5시간 값 last_5h(#1239)를 더한다."""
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
                         "usage_5h": u.get("session"), "usage_5h_resets_at": u.get("session_resets_at"),
                         "last_5h": u.get("last_session"),
                         "usage_weekly": u.get("weekly"), "usage_weekly_resets_at": u.get("weekly_resets_at"),
                         "usage_at": _iso(u["updated_at"]) if u.get("updated_at") is not None else None,
                         "usage_stale": u.get("stale") is True, "needs_sign_in": a.get("needsSignIn") is True,
                         "home": a.get("home") if isinstance(a.get("home"), str) and a.get("home") else None,
                         "org": a.get("organizationUuid") if isinstance(a.get("organizationUuid"), str)
                         and a.get("organizationUuid").strip() else None})
    return {"accounts": accounts, "active": active}


class OrcaAccounts(account_host.AccountProvider):
    capabilities = ("usage", "select")

    def __init__(self, exe):
        self.exe = exe

    def list(self, stale_after=None):
        return parse_list(_run(self.exe, ["account", "list", "--json"]), stale_after=stale_after)

    def select(self, account_id):
        return _ok(_run(self.exe, ["account", "select", "--agent", "claude", "--account", account_id, "--json"]))


ENV_TOKEN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
HEADLESS_ARGS = ("-p", "--print")


def ps_line(line):
    """`ps eww -o pid=,command=` 한 줄 → (pid, 핸들 또는 None, headless). pid가 없으면 None. 순수 함수.
    eww는 명령줄 뒤에 환경변수(NAME=…)를 붙이므로 헤드리스 판정은 첫 환경 토큰 앞의 인자만 본다."""
    pid, _, rest = line.strip().partition(" ")
    if not pid.isdigit():
        return None
    m = re.search(r"ORCA_TERMINAL_HANDLE=(" + HANDLE.pattern + ")", rest)
    args = []
    for tok in rest.split():
        if ENV_TOKEN.match(tok):
            break
        args.append(tok)
    return int(pid), (m.group(1) if m else None), any(a in HEADLESS_ARGS for a in args[1:])


SESSION_VALUE_ARGS = ("--resume", "-r", "--session-id")
SESSION_FLAG_ARGS = ("--continue", "-c", "--fork-session")


def launch_args(line):
    """`ps eww -o pid=,command=` 한 줄 → claude 실행 파일 뒤 원래 인자(세션 지정 인자 제외) 목록. 순수 함수.
    실행 파일(basename `claude`, node·인터프리터 뒤 스크립트 포함)을 못 찾거나 헤드리스(-p·--print)면 None.
    `--resume`·`--session-id`는 값이 없을 수 있어(대화 고르기) 다음 토큰이 `-`로 시작하지 않을 때만 값으로 본다."""
    pid, _, rest = line.strip().partition(" ")
    if not pid.isdigit():
        return None
    toks = []
    for tok in rest.split():
        if ENV_TOKEN.match(tok):
            break
        toks.append(tok)
    exe = next((n for n, t in enumerate(toks) if os.path.basename(t) == "claude"), None)
    if exe is None:
        return None
    args = toks[exe + 1:]
    if any(a in HEADLESS_ARGS for a in args):
        return None
    out, n = [], 0
    while n < len(args):
        a = args[n]
        if a in SESSION_VALUE_ARGS:
            n += 2 if n + 1 < len(args) and not args[n + 1].startswith("-") else 1
            continue
        if a in SESSION_FLAG_ARGS or any(a.startswith(f + "=") for f in SESSION_VALUE_ARGS if f.startswith("--")):
            n += 1
            continue
        out.append(a)
        n += 1
    return out


def _alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except OSError:
        return True
    return True


def _wait_gone(pid, wait):
    deadline = time.time() + max(wait, 0)
    while _alive(pid):
        if time.time() >= deadline:
            return False
        time.sleep(0.2)
    return True


def _ps_procs(pids):
    """살아 있는 프로세스 → {pid: (핸들 또는 None, headless)}. Windows에는 ps eww가 없어 빈 결과(#618)."""
    import platform_compat
    if not pids or platform_compat.is_windows():
        return {}
    out = subprocess.run(["ps", "eww", "-o", "pid=,command=", "-p", ",".join(map(str, pids))],
                         capture_output=True, text=True, timeout=5).stdout
    found = {}
    for line in out.splitlines():
        p = ps_line(line)
        if p:
            found[p[0]] = p[1:]
    return found


class OrcaSessions(account_host.SessionController):
    capabilities = ("resume", "relaunch")

    def __init__(self, exe):
        self.exe = exe

    def annotate(self, items):
        """세션 항목에 Orca 터미널 핸들(host_ref)을 붙이고, `claude -p`/`--print`로 뜬 헤드리스 프로세스에는 headless=True를
        붙인다(#1237) — 러너 노드처럼 타이핑으로 재개할 수 없는 세션이다."""
        try:
            procs = _ps_procs([i["pid"] for i in items if isinstance(i, dict) and i.get("pid")])
        except Exception:
            procs = {}
        for i in items:
            if not isinstance(i, dict) or i.get("pid") not in procs:
                continue
            handle, headless = procs[i["pid"]]
            if handle:
                i["host_ref"] = handle
            if headless:
                i["headless"] = True

    def valid_ref(self, ref):
        return isinstance(ref, str) and bool(HANDLE.fullmatch(ref))

    def send_resume(self, ref, text):
        """보드 send_to_terminal과 같은 인자로 붙여넣고 Enter."""
        return _ok(_run(self.exe, ["terminal", "send", "--terminal", ref, "--text", text, "--enter", "--json"]))

    def _screen(self, ref):
        """화면의 terminal 객체, 읽지 못하면 None."""
        res = _run(self.exe, ["terminal", "read", "--terminal", ref, "--screen", "--json"])
        if not _ok(res):
            return None
        return _dict(_dict(res.get("result")).get("terminal"))

    def _dialog(self, ref):
        """(읽었는지, account_dialog 결과)."""
        term = self._screen(ref)
        if term is None:
            return False, None
        return True, account_dialog(term.get("tail"))

    def _key(self, ref, key):
        return _ok(_run(self.exe, ["terminal", "send", "--terminal", ref, "--text", key, "--json"]))

    def draft(self, ref):
        """화면의 마지막 프롬프트 줄(❯·>) 뒤 글자, 또는 Orca가 주는 draft. 읽지 못하거나 프롬프트 줄이 없으면 None —
        다시 뜨는 중인 화면에 Enter를 보내지 않는다(#818). 계정 확인 창이 보이면 메뉴 커서를 프롬프트로 읽지 않고 None(#919)."""
        term = self._screen(ref)
        return None if term is None else prompt_text(term)

    def account_dialog(self, ref):
        read, dlg = self._dialog(ref)
        return bool(dlg) if read else None

    def dialog_after_send(self, ref):
        """재개를 보낸 뒤 확인 창이 뜨는지 합계 SETTLE_TOTAL초 안에서 몇 번 읽는다. 창이 보이면 True,
        빈 프롬프트가 보이거나 끝내 창이 없으면 False, 한 번도 읽지 못하면 None."""
        time.sleep(SETTLE_FIRST)
        waited, read_any = SETTLE_FIRST, False
        while True:
            term = self._screen(ref)
            if term is not None:
                read_any = True
                if account_dialog(term.get("tail")):
                    return True
                if prompt_text(term) == "":
                    return False
            if waited >= SETTLE_TOTAL:
                return False if read_any else None
            time.sleep(SETTLE_STEP)
            waited += SETTLE_STEP

    def _settle(self, ref, done):
        """화면을 SETTLE_TOTAL초 안에서 다시 읽어 done(account_dialog 결과)이 참이 되면 True."""
        waited = 0.0
        while True:
            read, dlg = self._dialog(ref)
            if read and done(dlg):
                return True
            if waited >= SETTLE_TOTAL:
                return False
            time.sleep(SETTLE_STEP)
            waited += SETTLE_STEP

    def _choose(self, ref, dlg):
        """dlg 창의 accept 줄로 커서를 옮기고, 그 줄에 온 것을 다시 읽어 확인한 뒤에만 Enter. 보냈으면 True."""
        if dlg["cursor"] is None:
            return False
        kind, step = dlg["kind"], dlg["accept"] - dlg["cursor"]
        for _ in range(abs(step)):
            if not self._key(ref, KEY_DOWN if step > 0 else KEY_UP):
                return False
        if not self._settle(ref, lambda d: bool(d) and d["kind"] == kind and d["cursor"] == d["accept"]):
            return False
        return self._key(ref, KEY_ENTER)

    def accept_account_copy(self, ref):
        """첫 창이면 복사를 고르고, 이어 두 번째 창이 뜨면(또는 처음부터 떠 있으면) Continue를 한 번 고른다. 두 창이 모두 사라져야 True."""
        read, dlg = self._dialog(ref)
        if not read:
            return False
        if not dlg:
            return True
        if dlg["kind"] == "owner":
            if not self._choose(ref, dlg):
                return False
            if not self._settle(ref, lambda d: d is None or d["kind"] == "copy"):
                return False
            read, dlg = self._dialog(ref)
            if not read:
                return False
            if not dlg:
                return True
            if dlg["kind"] != "copy":
                return False
        if not self._choose(ref, dlg):
            return False
        return self._settle(ref, lambda d: d is None)

    def dialog_refs(self):
        return dialog_handles(_run(self.exe, ["terminal", "list", "--json"]))

    def screen_tail(self, ref):
        term = self._screen(ref)
        tail = term.get("tail") if term is not None else None
        return [ln for ln in tail if isinstance(ln, str)] if isinstance(tail, list) else None

    def launch_args(self, item):
        import platform_compat
        pid = item.get("pid")
        if not isinstance(pid, int) or isinstance(pid, bool) or platform_compat.is_windows():
            return None
        try:
            out = subprocess.run(["ps", "eww", "-o", "pid=,command=", "-p", str(pid)],
                                 capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return None
        line = next((ln for ln in out.splitlines() if ln.strip().partition(" ")[0] == str(pid)), None)
        return launch_args(line) if line else None

    def relaunch(self, ref, item, home, args, wait=10):
        pid, sid = item.get("pid"), item.get("sid")
        if not isinstance(pid, int) or isinstance(pid, bool) or not isinstance(sid, str) or not sid or not home:
            return False
        if not self.send_resume(ref, "/exit") or not _wait_gone(pid, wait):
            return False
        cmd = " ".join(["CLAUDE_CONFIG_DIR=" + shlex.quote(home), "claude", *(shlex.quote(a) for a in args),
                        "--resume", shlex.quote(sid)])
        return self.send_resume(ref, cmd)


def detect():
    exe = session_state.orca_path()
    if not exe:
        return None
    return account_host.Host(NAME, OrcaAccounts(exe), OrcaSessions(exe))
