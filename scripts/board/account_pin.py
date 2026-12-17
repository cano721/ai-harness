#!/usr/bin/env python3
"""폴더별 Claude 계정 고정(#913)의 규칙 설정·캐시·보드 표시(표준 라이브러리만).

- 설정: $HARNESS_METRICS_DIR(기본 ~/.ai-harness)/account-pin.json(600, 원자적 쓰기)
  {"enabled": bool, "rules": [{"path": <절대·실경로>, "account": <이메일, 없으면 라벨>}
                               | {"path": ..., "accounts": "switch" | [<이메일·라벨>, ...]}]}. 파일이 없으면 규칙 없음·꺼짐이다.
  계정은 호스트의 ID가 아니라 이메일·라벨로 저장하고 account_switch.find_account로 다시 찾는다 — 계정을 다시 등록해
  ID·폴더가 바뀌어도 캐시만 다시 쓰면 맞는다.
- 묶음 규칙(#1054): "switch"는 자동 전환 설정의 primary + secondaries(자동 전환을 꺼 둬도 설정값을 읽는다), 목록은 첫 계정이 primary,
  나머지가 secondaries다. 임계값은 자동 전환 설정의 switch_at·secondary_max(비었으면 GROUP_DEFAULT_PCT)다. 고르는 순서:
  활성 계정이 구성원이고 다시 로그인할 필요가 없으면 그 계정 → 사용량을 알고 switch_at 미만인 primary → 사용량을 알고 secondary_max 미만인
  첫 secondary → 없으면 다시 로그인할 필요가 없는 primary, 그다음 그런 첫 secondary(사용량을 몰라도 됨, status fallback, 경고).
  primary가 비었거나 그 폴더가 없으면 secondary만 본다. 로그인된 구성원이 없으면 needs_sign_in(찾은 구성원 중 다시 로그인할 계정이 있으면)
  또는 missing이다(#1236).
- 캐시: 같은 폴더의 account-pin/homes.tsv(600) `규칙 폴더<TAB>계정 폴더` 줄. shim(scripts/account-pin.sh가 쓰는 /bin/sh 스크립트)이
  실행마다 외부 CLI 없이 읽는다. 켜져 있고, 계정을 찾았고, 다시 로그인할 필요가 없고, 계정 폴더가 있는 규칙만 넣는다. 꺼져 있으면 지운다.
  묶음 규칙은 고른 계정 폴더로 풀어 같은 형식으로 넣는다(옛 shim도 읽는다). groups.tsv(600)는 묶음 구성원 `규칙 폴더<TAB>계정 폴더` 줄,
  fallback.tsv(600)는 사용량 기준으로 고를 계정이 없어 대체 계정으로 넣은 규칙 폴더 줄이다. blocked.tsv(600)는 쓸 수 없는(missing·needs_sign_in)
  규칙 `규칙 폴더<TAB>상태` 줄이다 — shim은 이 규칙에 걸린 폴더에서 활성 계정으로 실행하지 않고 거부한다(#1236). 계정 목록을 읽지 못한(unknown)
  때는 캐시를 다시 쓰지 않는다. 끄면 넷과 outside.json을 함께 지운다.
  다시 쓰는 때: 보드 저장, 보드 GET(내용이 바뀐 경우만), 자동 전환 실행기(account_switch._run_locked, 활성 계정을 넘긴다), `account_pin.py resolve`.
- outside.json(600): 쓸 수 없는 규칙이 있으면 write_cache가 {kind: "unusable", paths, at}로 쓰고, 모두 풀리면 지운다. 그 밖에는 {to, at}(kind 없음):
  자동 전환기가 활성 계정이 켜진 묶음 밖으로 직접 바뀐 것을 감지하면 쓰고, 묶음 안으로 돌아오면 지운다. unusable이 우선이다 — note_active는 그
  기록을 지우거나 덮지 않는다. 보드(view의 outside)와 session-start.sh가 안내에 쓴다.
- 규칙 판정(match)은 shim과 같다: 후보 경로(지금 폴더, git 저장소면 원본 저장소 기준 경로)가 규칙 폴더와 같거나 그 아래면 걸리고,
  가장 긴 규칙 폴더가 이긴다. macOS(또는 HM_ACCOUNT_PIN_CASEFOLD=1)에서는 ASCII 대소문자를 가리지 않는다(0이면 가린다).
  자동 전환의 재개 제외(account_switch.resume)도 이 판정을 쓴다.
- 설치·제거(shim·셸 rc 블록)는 scripts/account-pin.sh가 한다. 보드의 켜기·끄기가 그 스크립트를 부른다.

CLI: account_pin.py resolve | enable | disable — 캐시를 다시 쓰고(enable·disable은 enabled도 바꿈) 규칙 상태 JSON을 낸다.
러너의 한도 계정 재시도는 account_switch.py homes --pin-path <경로>로 group_homes를 거친다.
테스트 이음매: HM_ACCOUNT_PIN_SHELL(보드 경고용 `type claude`를 확인할 셸, 기본 $SHELL), HM_ACCOUNT_PIN_CASEFOLD(1·0, 경로 대소문자 접기).
"""
import json
import os
import subprocess
import sys
import tempfile

DIR = os.path.dirname(os.path.abspath(__file__))
if DIR not in sys.path:
    sys.path.insert(0, DIR)
import account_host  # noqa: E402
import platform_compat as hplatform  # noqa: E402
import account_switch  # noqa: E402

MAX_RULES = 50
MAX_GROUP = 1 + account_switch.MAX_SECONDARIES
GROUP_DEFAULT_PCT = {"switch_at": 90, "secondary_max": 90}  # 자동 전환 설정에 임계값이 없을 때
CACHED = ("ok", "fallback")  # homes.tsv에 들어가는 규칙 상태
BLOCKED = ("missing", "needs_sign_in")  # blocked.tsv에 들어가는 규칙 상태 — shim이 실행을 거부한다
_ASCII_LOWER = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")
SHIM_MARK = "ai-harness account-pin claude shim"
_UNSET = object()


def data_dir():
    return os.environ.get("HARNESS_METRICS_DIR") or os.path.expanduser("~/.ai-harness")


def config_path(d=None):
    return os.path.join(d or data_dir(), "account-pin.json")


def pin_dir(d=None):
    return os.path.join(d or data_dir(), "account-pin")


def cache_path(d=None):
    return os.path.join(pin_dir(d), "homes.tsv")


def groups_path(d=None):
    return os.path.join(pin_dir(d), "groups.tsv")


def fallback_path(d=None):
    return os.path.join(pin_dir(d), "fallback.tsv")


def blocked_path(d=None):
    return os.path.join(pin_dir(d), "blocked.tsv")


def outside_path(d=None):
    return os.path.join(pin_dir(d), "outside.json")


def shim_path(d=None):
    return os.path.join(pin_dir(d), "bin", "claude")


def script_path():
    return os.path.join(os.path.dirname(DIR), "account-pin.sh")


def shim_installed(d=None):
    try:
        with open(shim_path(d), encoding="utf-8") as f:
            return SHIM_MARK in f.read(400)
    except OSError:
        return False


# ---- 설정 ----
def load(d=None):
    raw = account_switch._read_json(config_path(d))
    if not isinstance(raw, dict):
        return {"enabled": False, "rules": []}
    rules = []
    for r in raw.get("rules") or []:
        if not isinstance(r, dict) or not isinstance(r.get("path"), str):
            continue
        if isinstance(r.get("account"), str) and "accounts" not in r:
            rules.append({"path": r["path"], "account": r["account"]})
        elif "account" not in r and _group_spec(r.get("accounts")):
            rules.append({"path": r["path"], "accounts": r["accounts"]})
    return {"enabled": raw.get("enabled") is True, "rules": rules}


def _group_spec(v):
    return v == "switch" or (isinstance(v, list) and bool(v) and all(isinstance(n, str) and n for n in v))


def is_group(r):
    return "accounts" in r


def _fold(path):
    """규칙 경로 비교용 — macOS(대소문자 구분 없는 파일 시스템) 또는 HM_ACCOUNT_PIN_CASEFOLD=1이면 ASCII만 소문자로, 0이면 그대로."""
    v = os.environ.get("HM_ACCOUNT_PIN_CASEFOLD")
    on = v == "1" if v in ("0", "1") else sys.platform == "darwin"
    return path.translate(_ASCII_LOWER) if on else path


def _bad(s):
    return any(c in s for c in "\t\n\r")


def validate(raw):
    """(저장할 값, None) 또는 (None, {field, index?, message}). 경로는 있는 절대 폴더여야 하고 실경로(pwd -P)로 바꾼다."""
    if not isinstance(raw, dict) or not isinstance(raw.get("enabled", False), bool):
        return None, {"field": None, "message": "설정 형식이 올바르지 않습니다."}
    rules = raw.get("rules") or []
    if not isinstance(rules, list) or len(rules) > MAX_RULES:
        return None, {"field": "rules", "message": f"규칙은 {MAX_RULES}개까지 둘 수 있습니다."}
    out, seen = [], {}
    for i, r in enumerate(rules):
        if not isinstance(r, dict):
            return None, {"field": "rules", "index": i, "message": "규칙 형식이 올바르지 않습니다."}
        path, acct = r.get("path"), r.get("account")
        if not isinstance(path, str) or not path.strip():
            return None, {"field": "path", "index": i, "message": "폴더 경로를 입력하십시오."}
        path = os.path.expanduser(path.strip())
        if _bad(path) or len(path) > 1024:
            return None, {"field": "path", "index": i, "message": "폴더 경로에 탭·줄바꿈을 쓸 수 없습니다."}
        if not os.path.isabs(path):
            return None, {"field": "path", "index": i, "message": "폴더 경로는 /로 시작하는 절대 경로여야 합니다."}
        if not os.path.isdir(path):
            return None, {"field": "path", "index": i, "message": f"폴더가 없습니다: {path}"}
        real = os.path.realpath(path)
        if real == "/" or _bad(real):
            return None, {"field": "path", "index": i, "message": "이 폴더에는 계정을 고정할 수 없습니다."}
        key = _fold(real)
        if key in seen:
            return None, {"field": "path", "index": i, "message": f"같은 폴더를 두 번 고정할 수 없습니다: {real} (규칙 {seen[key] + 1})"}
        seen[key] = i
        if "accounts" in r:
            if "account" in r:
                return None, {"field": "accounts", "index": i, "message": "계정 하나(account)와 계정 묶음(accounts)을 함께 둘 수 없습니다."}
            group, err = _validate_group(r["accounts"])
            if err:
                return None, {"field": "accounts", "index": i, "message": err}
            out.append({"path": real, "accounts": group})
            continue
        if not isinstance(acct, str) or not acct.strip() or len(acct) > 200 or _bad(acct):
            return None, {"field": "account", "index": i, "message": "계정을 고르십시오."}
        out.append({"path": real, "account": acct.strip()})
    return {"enabled": raw.get("enabled", False), "rules": out}, None


def _validate_group(v):
    """묶음 값 → (저장할 값, None) 또는 (None, 오류 문구). "switch" 또는 이메일·라벨 목록(빈 목록·중복 거절)."""
    if v == "switch":
        return v, None
    if not isinstance(v, list) or any(not isinstance(n, str) for n in v):
        return None, "계정 묶음은 \"switch\" 또는 계정 목록이어야 합니다."
    names = [n.strip() for n in v]
    if not names or any(not n for n in names):
        return None, "묶음에 넣을 계정을 하나 이상 고르십시오."
    if len(names) > MAX_GROUP or any(len(n) > 200 or _bad(n) for n in names):
        return None, f"묶음에는 계정을 {MAX_GROUP}개까지 넣을 수 있습니다."
    low = [n.lower() for n in names]
    if len(set(low)) != len(low):
        return None, "같은 계정을 묶음에 두 번 넣을 수 없습니다."
    return names, None


def save(cfg, d=None):
    account_switch._write_json(config_path(d), cfg)


# ---- 규칙 풀기·캐시 ----
def resolve(cfg, accounts, active=None, settings=_UNSET, d=None):
    """규칙마다 {path, account|accounts, status: ok|fallback|missing|needs_sign_in|unknown, home}. accounts가 None이면(목록을 읽지 못함) unknown.
    묶음 규칙은 members(구성원 [{name, found}])·member_homes(찾은 구성원 폴더 실경로)·member_ids·chosen(고른 계정 이름)·pick(active|primary|switch|fallback)을 더한다.
    active는 활성 계정 ID, settings는 자동 전환 설정(기본: 파일에서 읽음)."""
    rows = []
    for r in cfg.get("rules") or []:
        if is_group(r):
            if settings is _UNSET:
                settings = account_switch.load_settings(d)
            rows.append(_resolve_group(r, accounts, active, settings))
            continue
        row = {"path": r["path"], "account": r["account"], "status": "unknown", "home": None}
        if accounts is not None:
            a = account_switch.find_account(accounts, r["account"])
            home = a.get("home") if a else None
            if not a or not home or not os.path.isdir(home):
                row["status"] = "missing"
            elif a.get("needs_sign_in"):
                row["status"] = "needs_sign_in"
            else:
                row.update(status="ok", home=os.path.realpath(home))
        rows.append(row)
    return rows


def group_names(spec, settings):
    """묶음 값 → 구성원 이름 목록(첫째가 primary). "switch"는 자동 전환 설정의 primary + secondaries."""
    if spec == "switch":
        s = settings if isinstance(settings, dict) else {}
        p = s.get("primary") if isinstance(s.get("primary"), str) else ""
        return [p.strip(), *(n.strip() for n in s.get("secondaries") or [] if isinstance(n, str) and n.strip())]
    return list(spec)


def _pct(settings, key):
    v = (settings or {}).get(key) if isinstance(settings, dict) else None
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else GROUP_DEFAULT_PCT[key]


def _resolve_group(r, accounts, active, settings):
    names = group_names(r["accounts"], settings)
    row = {"path": r["path"], "accounts": r["accounts"], "status": "unknown", "home": None,
           "members": [{"name": n, "found": None} for n in names if n], "member_homes": [], "member_ids": [],
           "chosen": None, "pick": None}
    if accounts is None:
        return row
    found = []
    for m in row["members"]:
        a = account_switch.find_account(accounts, m["name"])
        ok = bool(a and a.get("home") and os.path.isdir(a["home"]))
        m["found"] = ok
        found.append(a if ok else None)
    row["member_homes"] = [os.path.realpath(a["home"]) for a in found if a]
    row["member_ids"] = [a["id"] for a in found if a]
    has_primary = bool(names and names[0])
    primary = found[0] if has_primary and found else None
    secs = [a for a in (found[1:] if has_primary else found) if a]
    signed_in = [a for a in [primary, *secs] if a and not a.get("needs_sign_in")]
    if not signed_in:
        row["status"] = "needs_sign_in" if any(a for a in found) else "missing"
        return row

    def under(a, key):
        return bool(a) and account_switch._known(a) and not a.get("needs_sign_in") and a["usage"] < _pct(settings, key)

    act = next((a for a in signed_in if a["id"] == active), None) if active else None
    if act:
        pick, why = act, "active"
    elif under(primary, "switch_at"):
        pick, why = primary, "primary"
    else:
        pick = next((a for a in secs if under(a, "secondary_max")), None)
        why = "switch" if pick else "fallback"
        pick = pick or signed_in[0]
    row.update(status="fallback" if why == "fallback" else "ok", home=os.path.realpath(pick["home"]),
               chosen=pick["name"], pick=why)
    return row


def _write_private(path, body):
    """내용이 다를 때만 600 파일로 원자적으로 쓴다. body가 None이면 지운다. 바꿨으면 True."""
    if body is None:
        try:
            os.unlink(path)
            return True
        except OSError:
            return False
    try:
        with open(path, encoding="utf-8") as f:
            if f.read() == body:
                return False
    except OSError:
        pass
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=os.path.dirname(path))
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(body)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    return True


def cached_rows(rows):
    """shim 캐시(homes.tsv)에 들어가는 규칙: 풀렸거나(ok) 묶음에서 대체 계정으로 넣은(fallback) 규칙."""
    return [r for r in rows if r["status"] in CACHED and r.get("home") and not _bad(r["path"]) and not _bad(r["home"])]


def blocked_rows(rows):
    """blocked.tsv에 들어가는 규칙: 계정 목록을 읽었는데 규칙 계정(묶음이면 구성원 전부)을 쓸 수 없는(missing·needs_sign_in) 규칙."""
    return [r for r in rows if r["status"] in BLOCKED and not _bad(r["path"])]


def _note_unusable(blocked, d=None):
    """쓸 수 없는 규칙이 있으면 outside.json을 {kind: unusable, paths, at}로 쓰고(같은 폴더 목록이면 그대로), 없으면 unusable 기록만 지운다."""
    cur = account_switch._read_json(outside_path(d))
    unusable = isinstance(cur, dict) and cur.get("kind") == "unusable"
    paths = [r["path"] for r in blocked]
    if paths:
        if not (unusable and cur.get("paths") == paths):
            account_switch._write_json(outside_path(d), {"kind": "unusable", "paths": paths, "at": account_switch.utc()})
    elif unusable:
        _write_private(outside_path(d), None)


def write_cache(cfg, rows, d=None):
    """켜져 있으면 풀린 규칙을 homes.tsv에, 묶음 구성원을 groups.tsv에, 경고 대상을 fallback.tsv에, 쓸 수 없는 규칙을 blocked.tsv에 쓰고
    (내용이 같으면 쓰지 않음) outside.json의 unusable 기록을 맞춘다. 꺼져 있으면 넷과 outside.json을 지운다. homes.tsv를 바꿨으면 True."""
    if not cfg.get("enabled"):
        changed = _write_private(cache_path(d), None)
        for p in (groups_path(d), fallback_path(d), blocked_path(d), outside_path(d)):
            _write_private(p, None)
        return changed
    blocked = sorted(blocked_rows(rows), key=lambda r: r["path"])
    _write_private(blocked_path(d), "".join(f"{r['path']}\t{r['status']}\n" for r in blocked) or None)
    _note_unusable(blocked, d)
    rows = sorted(cached_rows(rows), key=lambda r: r["path"])
    body = "".join(f"{r['path']}\t{r['home']}\n" for r in rows)
    groups = "".join(f"{r['path']}\t{h}\n" for r in rows if is_group(r) for h in r.get("member_homes") or [] if not _bad(h))
    fallback = "".join(f"{r['path']}\n" for r in rows if r["status"] == "fallback")
    _write_private(groups_path(d), groups or None)
    _write_private(fallback_path(d), fallback or None)
    return _write_private(cache_path(d), body)


def refresh_cache(accounts, d=None, active=None):
    """이미 읽은 계정 목록·활성 계정으로 캐시를 다시 쓴다(자동 전환 실행기용). 켜져 있으면 규칙 상태를, 설정 파일이 없거나 꺼져 있으면 []를 돌려준다."""
    if not os.path.exists(config_path(d)):
        return []
    cfg = load(d)
    rows = resolve(cfg, accounts, active, d=d)
    if accounts is not None:
        write_cache(cfg, rows, d)
    return rows if cfg["enabled"] else []


def note_active(rows, accounts, active, manual, d=None):
    """활성 계정이 켜진 묶음 규칙의 구성원인지 본다(#1054). 구성원이면(또는 묶음 규칙이 없으면) outside.json을 지우고,
    직접 전환(manual)으로 묶음 밖이 됐으면 outside.json({to, at})을 쓰고 표시 이름을 돌려준다. 아니면 None.
    outside.json이 쓸 수 없는 규칙 기록(kind unusable)이면 지우거나 덮지 않는다 — 그 기록은 write_cache가 맞춘다(#1236)."""
    cur = account_switch._read_json(outside_path(d))
    if isinstance(cur, dict) and cur.get("kind") == "unusable":
        return None
    groups = [r for r in rows if is_group(r) and r["status"] in CACHED]
    if not groups or not isinstance(active, str) or any(active in r.get("member_ids") or [] for r in groups):
        if os.path.exists(outside_path(d)):
            _write_private(outside_path(d), None)
        return None
    if not manual:
        return None
    acct = next((a for a in accounts if a["id"] == active), None)
    to = account_switch.display(acct["name"], acct) if acct else None
    account_switch._write_json(outside_path(d), {"to": to, "at": account_switch.utc()})
    return to or ""


def outside(d=None):
    """outside.json의 {to, at}(묶음 밖 경고) 또는 {kind: "unusable", paths, at}(쓸 수 없는 고정 계정), 없거나 깨졌으면 None."""
    v = account_switch._read_json(outside_path(d))
    if not isinstance(v, dict):
        return None
    if v.get("kind") == "unusable":
        paths = v.get("paths")
        return {"kind": "unusable", "paths": [p for p in paths if isinstance(p, str)] if isinstance(paths, list) else [], "at": v.get("at")}
    return {"to": v.get("to"), "at": v.get("at")}


def group_homes(paths, accounts, active, d=None):
    """경로(들)가 켜진 고정 규칙에 걸리면 그 규칙이 허락하는 계정 [{name, home, needs_sign_in, usage, chosen}], 규칙이 없으면 None.
    단일 규칙은 그 계정 하나(chosen: true), 묶음 규칙은 구성원(묶음 순서), 쓸 수 없는(missing·needs_sign_in) 규칙은 []다(#1236).
    판정은 shim과 같다 — homes.tsv·blocked.tsv에 들어가는 규칙 중 가장 긴 폴더. 러너의 한도 계정 재시도·issue-auto·auto-merge가
    쓴다(account_switch.homes --pin-path)."""
    cfg = load(d)
    if not cfg["enabled"]:
        return None
    rows = resolve(cfg, accounts, active, d=d)
    cands = [c for p in paths for c in candidates(p)]
    rule = match(cached_rows(rows) + blocked_rows(rows), cands)
    if not rule:
        return None
    if rule["status"] not in CACHED:
        return []
    if not is_group(rule):
        a = account_switch.find_account(accounts, rule["account"])
        return [{"name": a["name"], "home": a.get("home"), "needs_sign_in": a["needs_sign_in"], "usage": a["usage"], "chosen": True}]
    out = []
    for m in rule["members"]:
        a = account_switch.find_account(accounts, m["name"]) if m["found"] else None
        if a:
            home = os.path.realpath(a["home"])
            out.append({"name": a["name"], "home": home, "needs_sign_in": a["needs_sign_in"], "usage": a["usage"],
                        "chosen": home == rule["home"]})
    return out


def candidates(cwd):
    """규칙과 견줄 경로: cwd의 실경로와, git 저장소 안이면 원본 저장소(git-common-dir의 부모) 기준 같은 위치."""
    if not isinstance(cwd, str) or not cwd:
        return []
    out = [os.path.realpath(cwd)]
    try:
        p = subprocess.run(["git", "-C", cwd, "rev-parse", "--git-common-dir", "--show-prefix"],
                           capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return out
    lines = (p.stdout or "").split("\n")
    if p.returncode == 0 and len(lines) >= 2:
        common = lines[0] if os.path.isabs(lines[0]) else os.path.join(cwd, lines[0])
        top = os.path.realpath(os.path.join(common, ".."))
        out.append(os.path.join(top, lines[1]).rstrip("/") or "/")
    return out


def match(rows, cands):
    """후보 경로 중 하나가 규칙 폴더와 같거나 그 아래인 규칙 중 가장 긴 것, 없으면 None. 순수 함수."""
    best = None
    folded = [_fold(c) for c in cands]
    for r in rows:
        p = r["path"]
        fp = _fold(p)
        if any(c == fp or c.startswith(fp + "/") for c in folded) and (best is None or len(p) > len(best["path"])):
            best = r
    return best


# ---- 보드 ----
def shell_warning(d=None):
    """새 셸에서 claude가 pin shim이 아닌 것(셸 함수·alias·다른 shim)으로 풀리면 그 한 줄, 아니면 None. shim이 없으면 보지 않는다."""
    if not shim_installed(d):
        return None
    sh = os.environ.get("HM_ACCOUNT_PIN_SHELL") or os.environ.get("SHELL")
    if not sh:
        return None
    try:
        out = subprocess.run([sh, "-ic", "type claude"], capture_output=True, text=True, timeout=10,
                             stdin=subprocess.DEVNULL).stdout or ""
    except (OSError, subprocess.SubprocessError):
        return None
    if shim_path(d) in out:
        return None
    first = out.strip().splitlines()[0] if out.strip() else "찾지 못함"
    return first[:300]


def _listing(host):
    if not host or not host.provider or not host.can("usage"):
        return None
    try:
        return host.provider.list()
    except Exception:
        return None


def rule_view(r):
    """보드·CLI에 내는 규칙 한 줄: 단일은 {path, account, status}, 묶음은 {path, accounts, status, members, chosen}."""
    if is_group(r):
        return {"path": r["path"], "accounts": r["accounts"], "status": r["status"],
                "members": r["members"], "chosen": r["chosen"]}
    return {k: r[k] for k in ("path", "account", "status")}


def view(d=None, host=_UNSET):
    """GET /settings/account-pin: 지원 여부·켜짐·설치 여부·규칙별 상태·고를 계정·셸 경고. 캐시가 바뀌었으면 다시 쓴다."""
    if host is _UNSET:
        host = account_host.detect()
    cfg = load(d)
    supported = bool(host and host.provider and host.can("usage"))
    listing = _listing(host) if supported else None
    accounts = listing["accounts"] if listing else None
    rows = resolve(cfg, accounts, listing["active"] if listing else None, d=d)
    if accounts is not None:
        write_cache(cfg, rows, d)
    return {"ok": True, "supported": supported, "host": host.name if host else None,
            "enabled": cfg["enabled"], "installed": shim_installed(d),
            "rules": [rule_view(r) for r in rows],
            "outside": outside(d) if cfg["enabled"] else None,
            "accounts": [{"name": a["name"], "needs_sign_in": a["needs_sign_in"]} for a in accounts or []],
            "accounts_error": "계정 목록을 읽지 못했습니다." if supported and accounts is None else None,
            "shell_warning": shell_warning(d)}


def _script(action):
    try:
        out = subprocess.run([hplatform.bash(), script_path(), action], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as e:
        return None, str(e)[-600:]
    return out.returncode, ((out.stdout or "") + (out.stderr or "")).strip()[-600:]


def save_request(req, d=None, host=_UNSET):
    """POST /settings/account-pin {enabled, rules}: 검사 → 저장 → 캐시 → 켬이면 shim·rc 설치, 끔이면 (설치돼 있을 때) 제거.
    (상태 코드, 응답). 틀린 값이면 아무것도 쓰지 않는다."""
    if host is _UNSET:
        host = account_host.detect()
    if not (host and host.provider and host.can("usage")):
        return 409, {"ok": False, "message": "계정 제공자가 없어 폴더별 계정 고정을 저장하지 않았습니다."}
    cfg, err = validate({"enabled": req.get("enabled", False), "rules": req.get("rules")})
    if err:
        return 400, {"ok": False, **err}
    was = shim_installed(d)
    try:
        save(cfg, d)
        listing = _listing(host)
        if listing:
            write_cache(cfg, resolve(cfg, listing["accounts"], listing["active"], d=d), d)
        elif not cfg["enabled"]:
            write_cache(cfg, [], d)
    except OSError as e:
        return 500, {"ok": False, "message": f"설정을 저장하지 못했습니다: {e.strerror or e}"}
    res = {"ok": True, "message": "폴더별 계정 고정 규칙을 저장했습니다."}
    if cfg["enabled"] and not was:
        rc, out = _script("install")
        res["install"] = {"rc": rc, "output": out}
        if rc != 0:
            try:  # 설치가 되돌려졌으니 켜짐으로 남기지 않는다
                save({**cfg, "enabled": False}, d)
            except OSError:
                pass
            return 500, {"ok": False, "install": res["install"],
                         "message": "규칙은 저장했지만 claude 실행 연결을 설치하지 못했습니다. 아래 출력을 확인하십시오."}
        res["message"] = "폴더별 계정 고정을 켰습니다. 새 터미널부터 적용됩니다."
    elif not cfg["enabled"] and was:
        rc, out = _script("uninstall")
        res["install"] = {"rc": rc, "output": out}
        if rc != 0:
            return 500, {"ok": False, "install": res["install"], "message": "claude 실행 연결을 지우지 못했습니다. 아래 출력을 확인하십시오."}
        res["message"] = "폴더별 계정 고정을 껐습니다. 셸 설정의 PATH 줄과 shim을 지웠고 규칙 목록은 남겨 둡니다."
    return 200, res


def main(argv):
    if len(argv) != 1 or argv[0] not in ("resolve", "enable", "disable"):
        print("사용법: account_pin.py resolve|enable|disable", file=sys.stderr)
        return 2
    d = data_dir()
    cfg = load(d)
    if argv[0] != "resolve":
        cfg["enabled"] = argv[0] == "enable"
        save(cfg, d)
    elif not os.path.exists(config_path(d)):
        print("[]")
        return 0
    listing = _listing(account_host.detect())
    rows = resolve(cfg, listing["accounts"] if listing else None, listing["active"] if listing else None, d=d)
    if listing or not cfg["enabled"]:
        write_cache(cfg, rows if listing else [], d)
    print(json.dumps([rule_view(r) for r in rows], ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
