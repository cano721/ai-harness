#!/usr/bin/env python3
"""Claude 계정 자동 전환 실행기(#738, 표준 라이브러리만).

LaunchAgent(com.ai-harness.account-switch, 5분 주기, scripts/schedule.sh install-account-switch)가 부른다. 보드 창이 닫혀 있어도
돌아야 하므로 보드에 묻지 않는다 — 보드는 설정과 표시만 하고 전환은 이 실행기만 한다.
순서: 설정 읽기 → `orca account list`로 계정·사용량 조회 → 규칙 적용 → `orca account select` → (켜져 있으면) 끊긴 세션 재개 → 이력 기록.

- 설정: $HARNESS_METRICS_DIR(기본 ~/.ai-harness)/account-switch.json. 계정은 Orca의 ID가 아니라 이메일(없으면 라벨)로 저장하고
  실행마다 목록에서 현재 ID를 다시 찾는다 — 계정을 다시 등록해 ID가 바뀌어도 설정이 유효하다.
- 상태·이력: 같은 폴더의 account-switch/state.json(마지막 전환 시각·미루기 시작 시각·전환 id·재개 기록)·history.jsonl.
  이력에는 이메일 대신 라벨, 라벨이 없으면 local part를 가린 이메일만 남긴다.
- 설정 파일이 없거나 꺼져 있거나 기본 계정이 없으면 select를 부르지 않는다. Orca가 없으면 조용히 exit 0.
- Orca CLI 모양에 기대는 코드는 `_orca_*` 함수에만 둔다. Orca가 사용량을 주지 않으면 그 계정은 '알 수 없음'이고 전환 근거로 쓰지 않는다.
- 재개는 이 실행기가 select한 전환(전환 id)에만, select 직전에 턴이 돌던(busy) 세션 — 전환으로 끊긴 세션 — 에만 보낸다.
  원래 쉬던 세션이나 전환 뒤 새로 연 세션에는 보내지 않는다. 전환 id 하나당 세션마다 많아야 한 번, select한 다음 실행부터 보낸다
  (Orca가 세션을 다시 띄우는 중에 보내면 글이 사라질 수 있다). 세션 판정은 보드와 같은 close_level.
- 테스트: HM_ACCOUNT_SWITCH_SESSIONS_FILE(보드 항목 모양의 JSON 배열)이 있으면 work.sh 대신 그 세션 목록을 쓴다.
"""
import fcntl, json, os, re, subprocess, sys, tempfile, time, uuid
from datetime import datetime, timezone

DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, DIR)
import asks  # noqa: E402
import session_state  # noqa: E402

DEFER_LIMIT = 30 * 60      # 처음 미룬 뒤 이만큼 지나면 busy 세션이 있어도 전환한다(고정 상한)
RESUME_WINDOW = 60 * 60    # 전환 뒤 이 시간 안에만 재개를 보낸다 — 한참 뒤 쉬게 된 세션은 전환과 무관하다
RESUME_TEXT = "이어서 진행해 주세요"
HISTORY_KEEP = 200
PCT_KEYS = ("switch_at", "secondary_max", "return_below")
MAX_HOLD_MINUTES = 1440
MAX_SECONDARIES = 10
HANDLE = re.compile(r"term_[0-9a-f-]{36}")
PROMPT_CHARS = ("❯", ">")


def data_dir():
    return os.environ.get("HARNESS_METRICS_DIR") or os.path.expanduser("~/.ai-harness")


def settings_path(d=None):
    return os.path.join(d or data_dir(), "account-switch.json")


def state_dir(d=None):
    return os.path.join(d or data_dir(), "account-switch")


def utc(ts=None):
    return datetime.fromtimestamp(ts if ts is not None else time.time(), timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _write_json(path, data, mode=0o600):
    """임시 파일 → rename으로 원자적으로 쓴다. 권한은 mode(기본 600)."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=os.path.dirname(path))
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


# ---- 설정 ----
def load_settings(d=None):
    data = _read_json(settings_path(d))
    return data if isinstance(data, dict) else None


def _int_in(v, lo, hi):
    if isinstance(v, bool):
        return None
    if isinstance(v, str) and re.fullmatch(r"\s*\d+\s*", v):
        v = int(v)
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    return v if isinstance(v, int) and lo <= v <= hi else None


def _blank(v):
    return v is None or (isinstance(v, str) and not v.strip())


def validate(raw):
    """화면이 보낸 설정을 검사해 (저장할 값, None) 또는 (None, {field, message})를 돌려준다. 값을 바꾸지 않고 거절만 한다."""
    if not isinstance(raw, dict):
        return None, {"field": None, "message": "설정 형식이 올바르지 않습니다."}
    out = {}
    for key in ("enabled", "defer_when_busy", "resume"):
        v = raw.get(key, False)
        if not isinstance(v, bool):
            return None, {"field": key, "message": "켜기·끄기 값이 올바르지 않습니다."}
        out[key] = v
    primary = raw.get("primary") or ""
    if not isinstance(primary, str) or len(primary) > 200:
        return None, {"field": "primary", "message": "기본 계정 값이 올바르지 않습니다."}
    out["primary"] = primary.strip()
    secs = raw.get("secondaries") or []
    if not isinstance(secs, list) or len(secs) > MAX_SECONDARIES or \
            any(not isinstance(s, str) or not s.strip() or len(s) > 200 for s in secs):
        return None, {"field": "secondaries", "message": f"보조 계정은 계정 이름 목록이어야 하고 {MAX_SECONDARIES}개까지 고를 수 있습니다."}
    secs = [s.strip() for s in secs]
    low = [s.lower() for s in secs]
    if len(set(low)) != len(low):
        return None, {"field": "secondaries", "message": "같은 보조 계정을 두 번 고를 수 없습니다."}
    if out["primary"] and out["primary"].lower() in low:
        return None, {"field": "secondaries", "message": "기본 계정을 보조 계정으로 함께 고를 수 없습니다."}
    out["secondaries"] = secs
    names = {"switch_at": "전환 임계값", "secondary_max": "보조 계정 사용 임계값", "return_below": "기본 계정 복귀 임계값"}
    for key in PCT_KEYS:
        v = raw.get(key)
        if _blank(v):
            out[key] = None
            continue
        n = _int_in(v, 0, 100)
        if n is None:
            return None, {"field": key, "message": f"{names[key]}은 0부터 100 사이의 정수여야 합니다."}
        out[key] = n
    v = raw.get("min_hold_minutes")
    if _blank(v):
        out["min_hold_minutes"] = None
    else:
        n = _int_in(v, 0, MAX_HOLD_MINUTES)
        if n is None:
            return None, {"field": "min_hold_minutes", "message": f"최소 유지 시간은 0부터 {MAX_HOLD_MINUTES} 사이의 분 단위 정수여야 합니다."}
        out["min_hold_minutes"] = n
    if out["return_below"] is not None and out["switch_at"] is not None and out["return_below"] >= out["switch_at"]:
        return None, {"field": "return_below", "message": "기본 계정 복귀 임계값은 전환 임계값보다 작아야 합니다."}
    if out["enabled"]:
        if not out["primary"]:
            return None, {"field": "primary", "message": "자동 전환을 켜려면 기본 계정을 고르십시오."}
        if not secs:
            return None, {"field": "secondaries", "message": "자동 전환을 켜려면 보조 계정을 하나 이상 고르십시오."}
        for key in (*PCT_KEYS, "min_hold_minutes"):
            if out[key] is None:
                label = names.get(key, "최소 유지 시간")
                return None, {"field": key, "message": f"자동 전환을 켜려면 {label}을 입력하십시오."}
    return out, None


def save_settings(cfg, d=None):
    _write_json(settings_path(d), cfg)


# ---- Orca adapter: `orca account`·`orca terminal` 출력 모양에 기대는 곳은 여기뿐 ----
def _orca_run(exe, args, timeout=20):
    try:
        out = subprocess.run([exe, *args], capture_output=True, text=True, timeout=timeout)
        return json.loads(out.stdout or "{}")
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def _orca_account_usage(acct):
    """계정 사용량(%) — Orca가 주는 필드가 있으면 그 값, 없으면 None(알 수 없음)."""
    for key in ("usagePercent", "usedPercent"):
        v = acct.get(key)
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            return v
    u = acct.get("usage")
    if isinstance(u, (int, float)) and not isinstance(u, bool):
        return u
    if isinstance(u, dict):
        for key in ("percent", "usedPercent", "usagePercent"):
            v = u.get(key)
            if isinstance(v, (int, float)) and not isinstance(v, bool):
                return v
    return None


def _orca_account_list(exe):
    """{accounts:[{id, email, label, name, usage, needs_sign_in, home}], active} 또는 None(조회 실패)."""
    res = _orca_run(exe, ["account", "list", "--agent", "claude", "--json"])
    if not isinstance(res, dict) or not res.get("ok"):
        return None
    result = res.get("result") or {}
    accounts = []
    for a in result.get("accounts") or []:
        if not isinstance(a, dict) or not a.get("id"):
            continue
        email = a.get("email") if isinstance(a.get("email"), str) else ""
        label = a.get("label") if isinstance(a.get("label"), str) else ""
        if not (email or label):
            continue
        accounts.append({"id": a["id"], "email": email, "label": label, "name": email or label,
                         "usage": _orca_account_usage(a), "needs_sign_in": bool(a.get("needsSignIn")),
                         "home": a.get("home") if isinstance(a.get("home"), str) else None})
    return {"accounts": accounts, "active": result.get("activeAccountId")}


def _orca_account_select(exe, account_id):
    res = _orca_run(exe, ["account", "select", "--agent", "claude", "--account", account_id, "--json"])
    return isinstance(res, dict) and bool(res.get("ok"))


def _orca_terminal_send(exe, handle, text):
    """보드 send_to_terminal과 같은 인자로 붙여넣고 Enter."""
    res = _orca_run(exe, ["terminal", "send", "--terminal", handle, "--text", text, "--enter", "--json"])
    return isinstance(res, dict) and bool(res.get("ok"))


def _orca_terminal_draft(exe, handle):
    """입력창에 쓰던 글. 화면의 마지막 프롬프트 줄(❯·>) 뒤 글자, 또는 Orca가 주는 draft. 읽지 못하면 None."""
    res = _orca_run(exe, ["terminal", "read", "--terminal", handle, "--screen", "--json"])
    if not isinstance(res, dict) or not res.get("ok"):
        return None
    term = (res.get("result") or {}).get("terminal") or {}
    draft = term.get("draft")
    if isinstance(draft, str) and draft.strip():
        return draft.strip()
    for line in reversed([ln for ln in term.get("tail") or [] if isinstance(ln, str)]):
        s = line.strip().strip("│").strip()
        for ch in PROMPT_CHARS:
            if s.startswith(ch):
                return s[len(ch):].strip()
    return ""


# ---- 계정 찾기·표시 ----
def find_account(accounts, name):
    """저장한 이메일·라벨로 계정을 찾는다(대소문자 무시)."""
    want = (name or "").strip().lower()
    if not want:
        return None
    for a in accounts:
        if want in (a["email"].lower(), a["label"].lower()):
            return a
    return None


def display(name, acct=None):
    """이력에 남길 이름: 라벨, 없으면 local part를 가린 이메일."""
    if acct and acct.get("label"):
        return acct["label"]
    name = name or ""
    if "@" in name:
        local, _, domain = name.partition("@")
        return (local[:1] + "***@" + domain) if local else "***@" + domain
    return name


# ---- 상태·이력 ----
def load_state(d=None):
    st = _read_json(os.path.join(state_dir(d), "state.json"))
    return st if isinstance(st, dict) else {}


def save_state(st, d=None):
    _write_json(os.path.join(state_dir(d), "state.json"), st)


def record(entry, d=None):
    path = os.path.join(state_dir(d), "history.jsonl")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    line = json.dumps({"at": utc(), **entry}, ensure_ascii=False)
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        lines = []
    lines = (lines + [line])[-HISTORY_KEEP:]
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=os.path.dirname(path))
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, path)


def history(n=10, d=None):
    try:
        with open(os.path.join(state_dir(d), "history.jsonl"), encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        return []
    out = []
    for line in reversed(lines):
        try:
            out.append(json.loads(line))
        except ValueError:
            continue
        if len(out) >= n:
            break
    return out


# ---- 규칙 ----
def decide(cfg, accounts, active_id, st, now):
    """(옮길 계정 또는 None, 사유). 순수 함수 — 사용량을 모르는 계정은 전환 근거로도, 옮길 곳으로도 쓰지 않는다."""
    primary = find_account(accounts, cfg.get("primary"))
    secs = [a for a in (find_account(accounts, s) for s in cfg.get("secondaries") or []) if a]
    if not primary:
        return None, "기본 계정을 찾지 못함"
    hold = (cfg.get("min_hold_minutes") or 0) * 60
    last = st.get("last_switch_at")
    if isinstance(last, (int, float)) and now - last < hold:
        return None, "최소 유지 시간 안"

    def usable(a):
        return a["usage"] is not None and not a["needs_sign_in"] and a["usage"] < cfg["secondary_max"]

    if active_id == primary["id"]:
        if primary["usage"] is None or primary["usage"] < cfg["switch_at"]:
            return None, "기본 계정 사용량이 전환 임계값 미만이거나 알 수 없음"
        for a in secs:
            if usable(a):
                return a, "기본 계정 사용량이 전환 임계값 이상"
        return None, "옮길 보조 계정이 없음"
    idx = next((i for i, a in enumerate(secs) if a["id"] == active_id), None)
    if idx is None:
        return None, "현재 계정이 기본·보조 계정이 아님"
    if primary["usage"] is not None and not primary["needs_sign_in"] and primary["usage"] < cfg["return_below"]:
        return primary, "기본 계정 사용량이 복귀 임계값 미만"
    cur = secs[idx]
    if cur["usage"] is not None and cur["usage"] >= cfg["secondary_max"]:
        for a in secs[idx + 1:] + secs[:idx]:
            if usable(a):
                return a, "보조 계정 사용량이 보조 사용 임계값 이상"
        return None, "옮길 다음 보조 계정이 없음"
    return None, "전환 조건 아님"


# ---- 세션 ----
def collect_sessions():
    """보드와 같은 출처(work.sh)의 세션 항목에 Orca 터미널과 본문 질문(ask)을 붙인다."""
    path = os.environ.get("HM_ACCOUNT_SWITCH_SESSIONS_FILE")
    if path:
        items = _read_json(path) or []
    else:
        try:
            out = subprocess.run(["bash", os.path.join(DIR, "work.sh")], capture_output=True, text=True, timeout=90)
            items = json.loads(out.stdout or "[]")
        except (OSError, subprocess.SubprocessError, ValueError):
            return []
        try:
            import groups
            handles = groups._handles_of([i["pid"] for i in items if isinstance(i, dict) and i.get("pid")])
        except Exception:
            handles = {}
        for i in items:
            if isinstance(i, dict) and i.get("pid") in handles:
                i["orca_handle"] = handles[i["pid"]]
    items = [i for i in items if isinstance(i, dict)]
    for i in items:
        if i.get("state") == "done" and i.get("live") and "ask" not in i:
            ask = asks.pending_ask(i.get("reply_tail"))
            if ask:
                i["state"], i["ask"] = "needs_human", ask
    return items


def _real(p):
    try:
        return os.path.realpath(p)
    except (OSError, TypeError):
        return None


def resume_skip_reason(item, managed_homes, other_homes, exe):
    """재개를 보내지 않을 이유, 보내도 되면 None."""
    cfg_dir = _real(item.get("config_dir")) if item.get("config_dir") else None
    if cfg_dir and (cfg_dir in other_homes or ("/claude-profiles/" in cfg_dir and cfg_dir not in managed_homes)):
        return "다른 계정으로 고정된 세션"
    level = session_state.close_level(item)
    if level == "busy":
        return "작업 중인 세션"
    if level in ("waiting", "ask"):
        return "선택 대화상자·답을 기다리는 세션"
    draft = _orca_terminal_draft(exe, item["orca_handle"])
    if draft is None:
        return "입력 줄을 읽지 못함"
    if draft:
        return "입력창에 쓰던 글이 있는 세션"
    return None


def _busy(sessions):
    return [i for i in sessions if i.get("live") and session_state.close_level(i) == "busy"]


def resume_targets(sessions):
    """select 직전에 턴이 돌던 agent 세션의 Orca 터미널 핸들 — 전환으로 끊길 세션이다."""
    return sorted({i["orca_handle"] for i in _busy(sessions)
                   if i.get("kind") == "agent" and HANDLE.fullmatch(i.get("orca_handle") or "")})


def resume(cfg, st, exe, accounts, sessions, d, now):
    sid = st.get("switch_id")
    at = st.get("last_switch_at")
    if not sid or not isinstance(at, (int, float)) or now - at > RESUME_WINDOW:
        return
    rs = st.get("resume")
    if not isinstance(rs, dict) or rs.get("switch_id") != sid or not isinstance(rs.get("targets"), list):
        return
    rs.setdefault("sent", [])
    rs.setdefault("skipped", {})
    managed = [find_account(accounts, n) for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])]]
    managed_homes = {_real(a["home"]) for a in managed if a and a.get("home")}
    other_homes = {_real(a["home"]) for a in accounts if a.get("home")} - managed_homes
    for item in sessions:
        handle = item.get("orca_handle") or ""
        if item.get("kind") != "agent" or not item.get("live") or not HANDLE.fullmatch(handle):
            continue
        if handle not in rs["targets"] or handle in rs["sent"]:
            continue
        why = resume_skip_reason(item, managed_homes, other_homes, exe)
        if why:
            if rs["skipped"].get(handle) != why:
                rs["skipped"][handle] = why
                record({"kind": "resume_skip", "switch_id": sid, "terminal": handle, "reason": why}, d)
            continue
        if _orca_terminal_send(exe, handle, RESUME_TEXT):
            rs["sent"].append(handle)
            rs["skipped"].pop(handle, None)
            record({"kind": "resume", "switch_id": sid, "terminal": handle}, d)
        elif rs["skipped"].get(handle) != "보내지 못함":
            rs["skipped"][handle] = "보내지 못함"
            record({"kind": "resume_skip", "switch_id": sid, "terminal": handle, "reason": "보내지 못함"}, d)
    st["resume"] = rs


def note_missing(cfg, accounts, st, d):
    """찾지 못한 저장 계정을 이력에 남긴다 — 같은 목록이면 실행마다 되풀이하지 않는다."""
    names = [n for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])] if n and not find_account(accounts, n)]
    shown = sorted(display(n) for n in names)
    if shown != st.get("missing", []):
        for n in shown:
            if n not in st.get("missing", []):
                record({"kind": "skip", "account": n, "reason": "계정을 찾지 못함"}, d)
        st["missing"] = shown


def run(now=None):
    d = data_dir()
    cfg = load_settings(d)
    if not cfg or cfg.get("enabled") is not True or not cfg.get("primary"):
        return 0
    cfg, err = validate(cfg)
    if err:
        return 0
    exe = session_state.orca_path()
    if not exe:
        return 0
    os.makedirs(state_dir(d), exist_ok=True)
    lock = open(os.path.join(state_dir(d), "lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    try:
        return _run_locked(cfg, exe, d, now if now is not None else time.time())
    finally:
        lock.close()


def _run_locked(cfg, exe, d, now):
    st = load_state(d)
    listing = _orca_account_list(exe)
    if listing is None:
        return 0
    accounts, active = listing["accounts"], listing["active"]
    note_missing(cfg, accounts, st, d)
    target, why = decide(cfg, accounts, active, st, now)
    switched = False
    if target:
        sessions = collect_sessions() if cfg["defer_when_busy"] or cfg["resume"] else []
        busy = _busy(sessions)
        if cfg["defer_when_busy"] and busy:
            since = st.get("defer_since")
            if not isinstance(since, (int, float)):
                st["defer_since"] = since = now
                record({"kind": "defer", "to": display(target["name"], target), "reason": f"작업 중인 세션 {len(busy)}개"}, d)
            if now - since < DEFER_LIMIT:
                save_state(st, d)
                return 0
        cur = next((a for a in accounts if a["id"] == active), None)
        if _orca_account_select(exe, target["id"]):
            st.update({"last_switch_at": now, "switch_id": uuid.uuid4().hex[:12], "defer_since": None})
            st["resume"] = {"switch_id": st["switch_id"], "targets": resume_targets(sessions), "sent": [], "skipped": {}}
            switched = True
            record({"kind": "switch", "switch_id": st["switch_id"], "from": display(cur["name"], cur) if cur else None,
                    "to": display(target["name"], target), "reason": why}, d)
        else:
            record({"kind": "skip", "to": display(target["name"], target), "reason": "orca account select 실패"}, d)
    else:
        st["defer_since"] = None
    if cfg["resume"] and st.get("switch_id") and not switched:
        resume(cfg, st, exe, accounts, collect_sessions(), d, now)
    save_state(st, d)
    return 0


# ---- 보드가 쓰는 표시 ----
def view(d=None):
    """GET /settings/account-switch: 설정·계정(사용량·현재·재로그인 필요)·찾지 못한 계정·최근 이력 10건."""
    cfg = load_settings(d)
    exe = session_state.orca_path()
    out = {"ok": True, "orca_available": bool(exe), "settings": cfg, "accounts": [], "accounts_error": None,
           "missing": [], "history": history(10, d)}
    st = load_state(d)
    out["state"] = {"last_switch_at": utc(st["last_switch_at"]) if isinstance(st.get("last_switch_at"), (int, float)) else None,
                    "defer_since": utc(st["defer_since"]) if isinstance(st.get("defer_since"), (int, float)) else None}
    if not exe:
        return out
    listing = _orca_account_list(exe)
    if listing is None:
        out["accounts_error"] = "Orca에서 계정 목록을 읽지 못했습니다."
        return out
    out["accounts"] = [{"name": a["name"], "email": a["email"], "label": a["label"], "usage": a["usage"],
                        "needs_sign_in": a["needs_sign_in"], "active": a["id"] == listing["active"]}
                       for a in listing["accounts"]]
    if cfg:
        out["missing"] = [n for n in [cfg.get("primary"), *(cfg.get("secondaries") or [])]
                          if n and not find_account(listing["accounts"], n)]
    return out


if __name__ == "__main__":
    sys.exit(run())
