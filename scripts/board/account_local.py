#!/usr/bin/env python3
"""Orca 없이 쓰는 자체 계정 제공자(#780)의 계정 등록부와 CLI(표준 라이브러리만).

계정은 하네스 데이터 폴더($HARNESS_METRICS_DIR, 기본 ~/.ai-harness) 아래 account-local/에 둔다.
- accounts.json: 등록한 계정 [{id(폴더 slug), label(등록 이름), share_history, created_at}] (권한 600).
- homes/<id>/: 계정마다 쓰는 Claude 설정 폴더(CLAUDE_CONFIG_DIR). 원본(기본 ~/.claude)의 설정·지침·확장
  (settings.json·CLAUDE.md·skills/·agents/·commands/·plugins/)은 심볼릭 링크로 공유하고, 대화 기록(projects/·todos/ 등)과
  자격 증명은 계정마다 따로 둔다. --share-history면 projects/·todos/도 링크한다. 이미 있는 경로는 덮지 않고 알린다.
- current.json: 새로 띄우는 claude가 쓸 계정 {id} (권한 600, 원자적 쓰기). select()는 이 파일만 바꾼다.
- usage/<id>.json: 상태 표시줄 기록기(scripts/account-local.sh record)가 남긴 rate_limits 사용량.
- bin/claude: PATH shim(scripts/account-local.sh install). 있어야 계정 선택이 실제 실행에 반영된다.

등록 때 계정 폴더 .claude.json에 'auto mode를 기본으로?' 권유 창 키를 넣는다(account_notice, #1103). 기존 파일의 다른 키는 지키고
없으면 600으로 만든다. HM_ACCOUNT_SWITCH_AUTO_NOTICE=0이면 넣지 않고, 실패해도 등록은 유지한 채 결과의 notice_error로 알린다.

로그인은 대행하지 않는다. 계정 폴더에 .credentials.json이 있거나 .claude.json에 oauthAccount가 있으면 로그인된 것으로 보고,
아니면 `CLAUDE_CONFIG_DIR=<폴더> claude` 실행 뒤 /login 하라고 안내만 한다. 해제(unregister)는 목록에서만 빼고 폴더는 지우지 않는다.

CLI: account_local.py register <이름> [--source <원본폴더>] [--share-history] | unregister <이름> | list [--json]
     | login <이름> | select <이름>
"""
import json
import os
import re
import shlex
import sys
import tempfile
import time

SHARED = ("settings.json", "CLAUDE.md", "skills", "agents", "commands", "plugins")
HISTORY = ("projects", "todos")
MAX_NAME = 64
SHIM_MARK = "ai-harness account-local claude shim"


class LocalError(Exception):
    def __init__(self, message, field=None, code=400):
        super().__init__(message)
        self.message, self.field, self.code = message, field, code


def data_dir():
    return os.environ.get("HARNESS_METRICS_DIR") or os.path.expanduser("~/.ai-harness")


def base(d=None):
    return os.path.join(d or data_dir(), "account-local")


def homes_dir(d=None):
    return os.path.join(base(d), "homes")


def home_of(acct_id, d=None):
    return os.path.join(homes_dir(d), acct_id)


def usage_path(acct_id, d=None):
    return os.path.join(base(d), "usage", acct_id + ".json")


def shim_path(d=None):
    return os.path.join(base(d), "bin", "claude")


def recorder_path(d=None):
    return os.path.join(base(d), "bin", "statusline")


def script_path():
    return os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "account-local.sh")


def _read_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def _write_json(path, data):
    """임시 파일 → rename, 권한 600."""
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".tmp-", dir=os.path.dirname(path))
    try:
        os.fchmod(fd, 0o600)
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


def slug(name):
    """등록 이름 → 폴더 이름. 소문자·숫자·. _ - 만 남기고 나머지는 -로 바꾼다."""
    s = re.sub(r"[^a-z0-9._-]+", "-", (name or "").strip().lower()).strip("-.")
    return s[:MAX_NAME]


def accounts(d=None):
    data = _read_json(os.path.join(base(d), "accounts.json"))
    items = data.get("accounts") if isinstance(data, dict) else None
    out = []
    for a in items or []:
        if isinstance(a, dict) and isinstance(a.get("id"), str) and a["id"] == slug(a["id"]) and a["id"]:
            out.append({"id": a["id"], "label": a.get("label") if isinstance(a.get("label"), str) else a["id"],
                        "share_history": a.get("share_history") is True, "created_at": a.get("created_at")})
    return out


def _save_accounts(items, d=None):
    _write_json(os.path.join(base(d), "accounts.json"), {"accounts": items})


def find(name, d=None):
    want = (name or "").strip().lower()
    for a in accounts(d):
        if want and (want == a["label"].lower() or a["id"] in (want, slug(want))):
            return a
    return None


def current_id(d=None):
    cur = _read_json(os.path.join(base(d), "current.json"))
    cid = cur.get("id") if isinstance(cur, dict) else None
    return cid if isinstance(cid, str) and cid and cid == slug(cid) else None


def shim_installed(d=None):
    try:
        with open(shim_path(d), encoding="utf-8") as f:
            return SHIM_MARK in f.read(400)
    except OSError:
        return False


def recorder_installed(d=None):
    return os.path.isfile(recorder_path(d))


def sign_in(home):
    """(로그인됨, 이메일 또는 None). Claude Code가 계정 폴더에 남기는 자격 증명·계정 표시로만 판단한다."""
    cfg = _read_json(os.path.join(home, ".claude.json"))
    oauth = cfg.get("oauthAccount") if isinstance(cfg, dict) else None
    email = oauth.get("emailAddress") if isinstance(oauth, dict) and isinstance(oauth.get("emailAddress"), str) else None
    signed = os.path.isfile(os.path.join(home, ".credentials.json")) or isinstance(oauth, dict)
    return signed, (email or None)


def login_command(home):
    return "CLAUDE_CONFIG_DIR=%s claude" % shlex.quote(home)


def _check_name(name):
    if not isinstance(name, str) or not name.strip():
        raise LocalError("계정 이름을 입력하십시오.", "name")
    name = name.strip()
    if len(name) > MAX_NAME or any(ord(c) < 32 for c in name) or "/" in name:
        raise LocalError(f"계정 이름은 {MAX_NAME}자 이하이고 / 와 제어 문자를 쓸 수 없습니다.", "name")
    if not slug(name):
        raise LocalError("계정 이름에 영문 소문자·숫자·. _ - 중 하나는 있어야 합니다.", "name")
    return name


def register(name, source=None, share_history=False, d=None):
    """계정 폴더를 만들고 공유 항목을 링크한 뒤 목록에 넣는다. {account, home, linked, skipped, notice_error}."""
    name = _check_name(name)
    acct_id = slug(name)
    items = accounts(d)
    if any(a["id"] == acct_id or a["label"].lower() == name.lower() for a in items):
        raise LocalError(f"이미 등록한 계정입니다: {name}", "name", 409)
    src = os.path.abspath(os.path.expanduser(source or "~/.claude"))
    home = home_of(acct_id, d)
    os.makedirs(home, mode=0o700, exist_ok=True)
    linked, skipped = [], []
    for item in SHARED + (HISTORY if share_history else ()):
        target, dst = os.path.join(src, item), os.path.join(home, item)
        if not os.path.exists(target):
            continue
        if os.path.lexists(dst):
            if not (os.path.islink(dst) and os.path.realpath(dst) == os.path.realpath(target)):
                skipped.append(dst)
            continue
        os.symlink(target, dst)
        linked.append(dst)
    entry = {"id": acct_id, "label": name, "share_history": bool(share_history),
             "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    _save_accounts([*({k: a[k] for k in ("id", "label", "share_history", "created_at")} for a in items), entry], d)
    if current_id(d) not in {a["id"] for a in items}:
        select(acct_id, d)  # 현재 계정이 없으면 shim·기록기·자동 전환이 모두 멈추므로 첫 등록 계정을 현재로 둔다
    return {"account": entry, "home": home, "linked": linked, "skipped": skipped, "notice_error": _fill_notice(home, d)}


def _fill_notice(home, d=None):
    """권유 창 키를 넣는다. 실패 사유(없으면 None) — 등록은 되돌리지 않는다."""
    try:
        import account_notice
        if account_notice.auto_enabled(d):
            account_notice.fill_paths([os.path.join(home, ".claude.json")])
    except Exception as e:
        return str(e) or e.__class__.__name__
    return None


def unregister(name, d=None):
    """목록에서만 뺀다. 계정 폴더(자격 증명·기록)는 되돌릴 수 없으니 지우지 않는다."""
    a = find(name, d)
    if not a:
        raise LocalError(f"등록하지 않은 계정입니다: {name}", "name", 404)
    _save_accounts([{k: x[k] for k in ("id", "label", "share_history", "created_at")} for x in accounts(d) if x["id"] != a["id"]], d)
    if current_id(d) == a["id"]:
        rest = accounts(d)
        if rest:
            select(rest[0]["id"], d)
        else:
            try:
                os.unlink(os.path.join(base(d), "current.json"))
            except OSError:
                pass
    return {"account": a, "home": home_of(a["id"], d)}


def select(acct_id, d=None):
    if not any(a["id"] == acct_id for a in accounts(d)):
        return False
    _write_json(os.path.join(base(d), "current.json"), {"id": acct_id})
    return True


def state(d=None):
    """보드 GET /settings/account-local: 설치 상태·설치 명령·등록 계정(로그인 여부·로그인 명령·폴더)."""
    rows = []
    for a in accounts(d):
        home = home_of(a["id"], d)
        signed, email = sign_in(home)
        rows.append({"id": a["id"], "label": a["label"], "email": email, "home": home, "needs_sign_in": not signed,
                     "login_command": login_command(home), "share_history": a["share_history"]})
    return {"ok": True, "installed": {"shim": shim_installed(d), "recorder": recorder_installed(d)},
            "install_command": "bash %s install" % shlex.quote(script_path()),
            "uninstall_command": "bash %s uninstall" % shlex.quote(script_path()),
            "current": current_id(d), "accounts": rows}


def _print_login(home):
    print("로그인: 터미널에서 아래를 실행한 뒤 Claude 안에서 /login 하십시오.")
    print("  " + login_command(home))


def main(argv):
    cmd, rest = (argv[0], argv[1:]) if argv else ("", [])
    try:
        if cmd == "register" and rest:
            name, source, share = None, None, False
            i = 0
            while i < len(rest):
                if rest[i] == "--source" and i + 1 < len(rest):
                    source, i = rest[i + 1], i + 2
                    continue
                if rest[i] == "--share-history":
                    share = True
                elif name is None and not rest[i].startswith("--"):
                    name = rest[i]
                else:
                    return usage()
                i += 1
            res = register(name, source, share)
            print("등록함: %s (%s)" % (res["account"]["label"], res["home"]))
            for p in res["skipped"]:
                print("건너뜀(이미 있음): %s" % p)
            if res["notice_error"]:
                print("경고: 'auto mode를 기본으로?' 권유 창 키를 넣지 못했습니다: %s" % res["notice_error"], file=sys.stderr)
            if not sign_in(res["home"])[0]:
                _print_login(res["home"])
            return 0
        if cmd == "unregister" and len(rest) == 1:
            res = unregister(rest[0])
            print("목록에서 뺌: %s. 계정 폴더는 지우지 않았습니다: %s" % (res["account"]["label"], res["home"]))
            return 0
        if cmd == "list" and rest in ([], ["--json"]):
            if rest:
                print(json.dumps(state(), ensure_ascii=False))
                return 0
            st = state()
            if not st["accounts"]:
                print("등록된 계정이 없습니다.")
            for a in st["accounts"]:
                mark = "*" if a["id"] == st["current"] else " "
                print("%s %s\t%s\t%s" % (mark, a["label"], "로그인 필요" if a["needs_sign_in"] else (a["email"] or "로그인됨"), a["home"]))
            return 0
        if cmd == "login" and len(rest) == 1:
            a = find(rest[0])
            if not a:
                raise LocalError(f"등록하지 않은 계정입니다: {rest[0]}", "name", 404)
            home = home_of(a["id"])
            signed, email = sign_in(home)
            if signed:
                print("로그인됨: %s%s" % (a["label"], f" ({email})" if email else ""))
            else:
                print("로그인 필요: %s" % a["label"])
                _print_login(home)
            return 0
        if cmd == "select" and len(rest) == 1:
            a = find(rest[0])
            if not a or not select(a["id"]):
                raise LocalError(f"등록하지 않은 계정입니다: {rest[0]}", "name", 404)
            print("현재 계정: %s" % a["label"])
            return 0
    except LocalError as e:
        print(e.message, file=sys.stderr)
        return 1
    return usage()


def usage():
    print("사용법: account_local.py register <이름> [--source <원본폴더>] [--share-history] | unregister <이름>"
          " | list [--json] | login <이름> | select <이름>", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
