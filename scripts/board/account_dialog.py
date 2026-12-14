"""'다른 계정 세션' 확인 창 끄기(#1046, 표준 라이브러리만).

계정 자동 전환 뒤 다른 계정이 시작한 세션에 말을 걸면 Claude Code가 `This session belongs to another account` 창을 띄운다.
settings.json의 `env.CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG = "1"`이면 창 없이 같은 세션을 지금 계정으로 이어 간다(공식 문서에 없는
설정이라 업데이트로 바뀔 수 있다). 끄면 대화 기록이 다른 계정(조직이 다르면 그 조직 관리자)에게 넘어가므로 사람이 확인한 뒤에만 켠다 —
이 모듈은 쓰기만 하고 묻지 않는다. 켜는 곳은 `account_switch.py dialog on`(setup 8-6이 물은 뒤)과 보드 POST(confirmed:true)뿐이다.

- 대상: Claude 설정(HARNESS_CLAUDE_SETTINGS, 없으면 ~/.claude/settings.json)과 감지된 호스트의 계정 목록(provider.list())의
  계정 폴더마다 `<home>/settings.json`. 실제 파일(realpath)이 같으면 한 번만 다루고 쓰기도 실제 파일에 한다(심볼릭 링크 보존).
  계정 폴더가 없으면 그 폴더는 대상이 아니다. 호스트가 없으면 Claude 설정 하나만, 호스트는 있는데 목록을 못 읽으면 쓰지 않는다.
- on은 키 하나만 넣고, off는 값이 정확히 "1"인 키만 지운다(그 뒤 env가 비면 env도 지움). 다른 키·키 순서·들여쓰기(공백 수·탭·한 줄)·
  비ASCII·마지막 줄바꿈·권한은 그대로 둔다. 없는 파일은 on만 권한 600으로 만든다.
- 쓰기 전에 대상을 모두 읽어 검사한다. 하나라도 JSON이 깨졌거나 최상위·env가 객체가 아니면 아무것도 쓰지 않는다.
  쓰기는 같은 폴더 임시 파일 → os.replace.
"""
import json
import os
import re
import tempfile

KEY = "CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG"
ON = "1"
_UNSET = object()


class DialogError(Exception):
    """대상을 읽지 못해 쓰지 않았다. message는 사람이 읽을 문장(경로 포함)."""


def claude_settings_path():
    return os.environ.get("HARNESS_CLAUDE_SETTINGS") or os.path.expanduser("~/.claude/settings.json")


def targets(host=_UNSET, listing=_UNSET):
    """[(보일 경로, 실제 경로)] — 실제 경로가 같으면 처음 것만. 호스트는 있는데 계정 목록을 못 읽으면 None."""
    return home_targets(claude_settings_path(), "settings.json", host, listing)


def home_targets(first, name, host=_UNSET, listing=_UNSET):
    """first와 계정 폴더마다 <home>/<name>의 [(보일 경로, 실제 경로)]. 폴더가 없는 계정은 뺀다. 목록을 못 읽으면 None."""
    if host is _UNSET:
        import account_host
        host = account_host.detect()
    paths = [first]
    if host and getattr(host, "provider", None):
        if listing is _UNSET:
            listing = host.provider.list()
        if listing is None:
            return None
        for a in listing.get("accounts") or []:
            home = a.get("home")
            if isinstance(home, str) and home and os.path.isdir(home):
                paths.append(os.path.join(home, name))
    return dedupe(paths)


def dedupe(paths):
    out, seen = [], set()
    for p in paths:
        real = os.path.realpath(p)
        if real not in seen:
            seen.add(real)
            out.append((p, real))
    return out


def _style(text):
    """원본 형식 → json.dumps 인자. 한 줄이면 indent 없이 구분자만 따른다."""
    body = text.strip()
    ensure_ascii = body.isascii() and "\\u" in body
    if "\n" not in body:
        item = ", " if re.search(r",\s", body) else ","
        colon = ": " if re.search(r'":\s', body) else ":"
        return {"indent": None, "separators": (item, colon), "ensure_ascii": ensure_ascii}
    m = re.search(r"\n([ \t]+)\S", body)
    indent = m.group(1) if m else "  "
    indent = len(indent) if set(indent) == {" "} else indent
    return {"indent": indent, "separators": (",", ": "), "ensure_ascii": ensure_ascii}


def read_object(shown, real):
    """{path, real, exists, data, text, sig, error}. 최상위가 객체가 아니면 error. sig는 읽은 시점의 (mtime_ns, size)."""
    f = {"path": shown, "real": real, "exists": False, "data": None, "text": None, "sig": None, "error": None}
    try:
        with open(real, "rb") as fh:
            st = os.fstat(fh.fileno())
            raw = fh.read()
    except FileNotFoundError:
        return f
    except OSError as e:
        f["error"] = f"{shown}을(를) 읽지 못했습니다: {e.strerror or e}"
        return f
    f["exists"], f["sig"] = True, (st.st_mtime_ns, st.st_size)
    try:
        f["text"] = raw.decode("utf-8")
        data = json.loads(f["text"])
    except (UnicodeDecodeError, ValueError):
        f["error"] = f"{shown}의 JSON 형식이 올바르지 않습니다."
        return f
    if not isinstance(data, dict):
        f["error"] = f"{shown}의 최상위가 객체가 아닙니다."
    else:
        f["data"] = data
    return f


def _read(shown, real):
    """read_object에 env가 객체인지 검사를 더한다."""
    f = read_object(shown, real)
    if f["data"] is not None and "env" in f["data"] and not isinstance(f["data"]["env"], dict):
        f["data"], f["error"] = None, f"{shown}의 env가 객체가 아닙니다."
    return f


def _is_on(f):
    env = (f["data"] or {}).get("env")
    return isinstance(env, dict) and env.get(KEY) == ON


def _write(f, data, before_replace=None):
    """형식을 지켜 임시 파일 → os.replace로 쓴다. before_replace()가 False면 바꾸지 않고 False를 돌려준다."""
    real = f["real"]
    if f["exists"]:
        style = _style(f["text"])
        tail = "\n" if f["text"].endswith("\n") else ""
        mode = os.stat(real).st_mode & 0o7777
    else:
        style = {"indent": 2, "separators": (",", ": "), "ensure_ascii": False}
        tail, mode = "\n", 0o600
    text = json.dumps(data, **style) + tail
    d = os.path.dirname(real)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=d)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        if before_replace is not None and not before_replace():
            os.unlink(tmp)
            return False
        os.replace(tmp, real)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    return True


def collect(host=_UNSET, listing=_UNSET):
    """{state: on|partial|off, files:[{path, on, error?}], error} — 읽기만 한다. error는 목록 실패·깨진 파일 사유(없으면 None).
    on은 모든 대상이 켜졌을 때만이다. 읽지 못한 대상은 꺼진 것으로 센다."""
    ts = targets(host, listing)
    if ts is None:
        ts = targets(None)
        err = "계정 목록을 읽지 못해 계정 폴더의 settings.json을 확인하지 못했습니다."
    else:
        err = None
    files = [_read(p, r) for p, r in ts]
    out = []
    for f in files:
        row = {"path": f["path"], "on": _is_on(f)}
        if f["error"]:
            row["error"] = f["error"]
            err = err or f["error"]
        out.append(row)
    n = sum(1 for r in out if r["on"])
    state = "on" if n == len(out) and err is None else ("off" if n == 0 else "partial")
    return {"state": state, "files": out, "error": err, "_files": files}


def is_on(host=_UNSET, listing=_UNSET):
    """감시를 띄우지 않아도 되는지 — 모든 대상이 켜진 on일 때만 True. 읽기 실패는 False."""
    try:
        return collect(host, listing)["state"] == "on"
    except Exception:
        return False


def apply(on, host=_UNSET, listing=_UNSET):
    """on=True면 키를 넣고 False면 뺀다. 바꾼 파일 경로 목록을 돌려준다. 대상을 다 읽지 못하면 DialogError(아무것도 쓰지 않음)."""
    ts = targets(host, listing)
    if ts is None:
        raise DialogError("계정 목록을 읽지 못해 아무 settings.json도 바꾸지 않았습니다.")
    files = [_read(p, r) for p, r in ts]
    bad = [f["error"] for f in files if f["error"]]
    if bad:
        raise DialogError(" ".join(bad) + " 아무 settings.json도 바꾸지 않았습니다.")
    changed = []
    for f in files:
        if on:
            if _is_on(f):
                continue
            data = f["data"] if f["exists"] else {}
            env = data.get("env")
            if not isinstance(env, dict):
                env = data["env"] = {}
            env[KEY] = ON
        else:
            if not f["exists"] or not _is_on(f):
                continue
            data = f["data"]
            del data["env"][KEY]
            if not data["env"]:
                del data["env"]
        _write(f, data)
        changed.append(f["path"])
    return changed


def public(view):
    """collect 결과에서 내부 필드를 뺀 JSON용 사본."""
    return {k: v for k, v in view.items() if not k.startswith("_")}


def orgs(accounts):
    """계정 목록의 조직 판정 — 모두 비어 있지 않고 같으면 same, 서로 다른 값이 둘 이상이면 mixed, 그 밖에는 unknown."""
    vals = [a.get("org") if isinstance(a.get("org"), str) and a.get("org") else None for a in accounts or []]
    distinct = {v for v in vals if v}
    if len(distinct) >= 2:
        return "mixed"
    if vals and all(vals):
        return "same"
    return "unknown"


def view(host, listing=_UNSET):
    """보드 GET /settings/account-switch의 dialog: {state, files, orgs, error}. 읽기만 한다."""
    if listing is _UNSET:
        listing = host.provider.list() if getattr(host, "provider", None) else None
    out = public(collect(host, listing))
    out["orgs"] = orgs((listing or {}).get("accounts"))
    return out
