#!/usr/bin/env python3
"""폴더별 Claude 계정 고정(#913)의 규칙 설정·캐시·보드 표시(표준 라이브러리만).

- 설정: $HARNESS_METRICS_DIR(기본 ~/.ai-harness)/account-pin.json(600, 원자적 쓰기)
  {"enabled": bool, "rules": [{"path": <절대·실경로>, "account": <이메일, 없으면 라벨>}]}. 파일이 없으면 규칙 없음·꺼짐이다.
  계정은 호스트의 ID가 아니라 이메일·라벨로 저장하고 account_switch.find_account로 다시 찾는다 — 계정을 다시 등록해
  ID·폴더가 바뀌어도 캐시만 다시 쓰면 맞는다.
- 캐시: 같은 폴더의 account-pin/homes.tsv(600) `규칙 폴더<TAB>계정 폴더` 줄. shim(scripts/account-pin.sh가 쓰는 /bin/sh 스크립트)이
  실행마다 외부 CLI 없이 읽는다. 켜져 있고, 계정을 찾았고, 다시 로그인할 필요가 없고, 계정 폴더가 있는 규칙만 넣는다. 꺼져 있으면 지운다.
  다시 쓰는 때: 보드 저장, 보드 GET(내용이 바뀐 경우만), 자동 전환 실행기(account_switch._run_locked), `account_pin.py resolve`.
- 규칙 판정(match)은 shim과 같다: 후보 경로(지금 폴더, git 저장소면 원본 저장소 기준 경로)가 규칙 폴더와 같거나 그 아래면 걸리고,
  가장 긴 규칙 폴더가 이긴다. 자동 전환의 재개 제외(account_switch.resume)도 이 판정을 쓴다.
- 설치·제거(shim·셸 rc 블록)는 scripts/account-pin.sh가 한다. 보드의 켜기·끄기가 그 스크립트를 부른다.

CLI: account_pin.py resolve | enable | disable — 캐시를 다시 쓰고(enable·disable은 enabled도 바꿈) 규칙 상태 JSON을 낸다.
테스트 이음매: HM_ACCOUNT_PIN_SHELL(보드 경고용 `type claude`를 확인할 셸, 기본 $SHELL).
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
    rules = [{"path": r["path"], "account": r["account"]} for r in raw.get("rules") or []
             if isinstance(r, dict) and isinstance(r.get("path"), str) and isinstance(r.get("account"), str)]
    return {"enabled": raw.get("enabled") is True, "rules": rules}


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
        if real in seen:
            return None, {"field": "path", "index": i, "message": f"같은 폴더를 두 번 고정할 수 없습니다: {real} (규칙 {seen[real] + 1})"}
        if not isinstance(acct, str) or not acct.strip() or len(acct) > 200 or _bad(acct):
            return None, {"field": "account", "index": i, "message": "계정을 고르십시오."}
        seen[real] = i
        out.append({"path": real, "account": acct.strip()})
    return {"enabled": raw.get("enabled", False), "rules": out}, None


def save(cfg, d=None):
    account_switch._write_json(config_path(d), cfg)


# ---- 규칙 풀기·캐시 ----
def resolve(cfg, accounts):
    """규칙마다 {path, account, status: ok|missing|needs_sign_in|unknown, home}. accounts가 None이면(목록을 읽지 못함) unknown."""
    rows = []
    for r in cfg.get("rules") or []:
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


def write_cache(cfg, rows, d=None):
    """켜져 있으면 풀린 규칙만 캐시에 쓰고(내용이 같으면 쓰지 않음), 꺼져 있으면 지운다. 바꿨으면 True."""
    path = cache_path(d)
    if not cfg.get("enabled"):
        try:
            os.unlink(path)
            return True
        except OSError:
            return False
    body = "".join(f"{r['path']}\t{r['home']}\n" for r in sorted(rows, key=lambda r: r["path"])
                   if r["status"] == "ok" and not _bad(r["path"]) and not _bad(r["home"]))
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


def refresh_cache(accounts, d=None):
    """이미 읽은 계정 목록으로 캐시를 다시 쓴다(자동 전환 실행기용). 설정 파일이 없으면 아무것도 하지 않는다."""
    if not os.path.exists(config_path(d)):
        return []
    cfg = load(d)
    rows = resolve(cfg, accounts)
    if accounts is not None:
        write_cache(cfg, rows, d)
    return rows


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
    for r in rows:
        p = r["path"]
        if any(c == p or c.startswith(p + "/") for c in cands) and (best is None or len(p) > len(best["path"])):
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


def view(d=None, host=_UNSET):
    """GET /settings/account-pin: 지원 여부·켜짐·설치 여부·규칙별 상태·고를 계정·셸 경고. 캐시가 바뀌었으면 다시 쓴다."""
    if host is _UNSET:
        host = account_host.detect()
    cfg = load(d)
    supported = bool(host and host.provider and host.can("usage"))
    listing = _listing(host) if supported else None
    accounts = listing["accounts"] if listing else None
    rows = resolve(cfg, accounts)
    if accounts is not None:
        write_cache(cfg, rows, d)
    return {"ok": True, "supported": supported, "host": host.name if host else None,
            "enabled": cfg["enabled"], "installed": shim_installed(d),
            "rules": [{k: r[k] for k in ("path", "account", "status")} for r in rows],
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
            write_cache(cfg, resolve(cfg, listing["accounts"]), d)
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
    rows = resolve(cfg, listing["accounts"] if listing else None)
    if listing or not cfg["enabled"]:
        write_cache(cfg, rows if listing else [], d)
    print(json.dumps([{k: r[k] for k in ("path", "account", "status")} for r in rows], ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
