#!/usr/bin/env python3
"""공용 테스트 계정 금고. 비밀번호만 SOPS + age 로 암호화해 저장소에 두고, 값을 보이지 않고 로그인한다.

    test-accounts.py init                         # 내 age 키를 만들어 키체인에 넣고 공개키를 출력
    test-accounts.py list | show <이름>           # 비밀번호를 뺀 정보 (키·sops 없이 읽는다)
    test-accounts.py set <이름> [옵션]            # 계정 등록·수정. 비밀번호는 숨김 입력이나 --clipboard
    test-accounts.py login <이름>                 # 브라우저 로그인. 결과는 JSON 한 줄
    test-accounts.py member add <별칭> <공개키> | member remove <별칭>
    test-accounts.py check                        # 도구·키·복호화·평문·수신자·허용 환경 검사

이름은 <환경>/<서비스>/<역할>. 파일은 --file → HM_TEST_ACCOUNTS_FILE(환경변수, ~/.ai-harness/config) → 상위 폴더의
.ai-harness/test-accounts/accounts.json 순서로 찾는다.

비밀을 다루는 규칙:
- 비밀번호와 개인키는 출력·명령 인자·파일에 싣지 않는다. 하위 프로세스에는 표준입력으로만 넘긴다.
- 하위 프로세스의 stdout·stderr 는 전달하지 않는다. 고정 문구와 종료 코드만 낸다.
- 개인키는 sops 가 SOPS_AGE_KEY_CMD 로 키체인에서 직접 읽는다.
- sops MAC 은 값을 이어 붙인 바이트만 본다. 키 이름을 바꾸거나 값의 경계를 옮긴 파일은 개인키 없이도 만들 수 있다.
  그래서 비밀번호를 뺀 구조 전체의 해시를 암호화된 값(seal > password)으로 두고, 복호화할 때마다 대조한다.
- login 은 파일을 한 번만 읽는다. 로그인 URL 을 꺼낸 바이트를 그대로 복호화하고 대조해야 그 URL 을 믿을 수 있다.

테스트 이음매(env): HM_TEST_ACCOUNTS_PLATFORM·_SECURITY·_SOPS·_AGE_KEYGEN·_EGO·_CLIP_READ·_CLIP_CLEAR·_WAIT_SECONDS.
종료 코드: 0 성공, 1 실패, 2 인자 오류, 3 사용자에게 넘김(login 의 handoff).
"""
import argparse
import contextlib
import getpass
import hashlib
import ipaddress
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unicodedata
import urllib.parse
import warnings
from pathlib import Path

try:
    import fcntl
except ImportError:  # Windows 에는 없다. 읽기 명령은 잠금 없이 된다
    fcntl = None

DATA_ROOT = Path(os.environ.get("HARNESS_METRICS_DIR") or "~/.ai-harness").expanduser()
DEFAULT_PATH = Path(".ai-harness/test-accounts/accounts.json")
EGO_SCRIPT = Path(os.path.abspath(__file__)).with_name("test-accounts-ego.js")
EGO_MARK = "[test-accounts] "
KEYCHAIN_SERVICE = "ai-harness-test-accounts"
KEYCHAIN_ACCOUNT = "age-key"
KEYCHAIN_NOT_FOUND = 44
SEGMENT = r"[A-Za-z0-9][A-Za-z0-9._-]*"
NAME = re.compile("%s/%s/%s" % (SEGMENT, SEGMENT, SEGMENT))
ALIAS = re.compile(SEGMENT)
BECH32 = "[02-9ac-hj-np-z]"
PUBLIC_KEY = re.compile("age1(%s{58}|pq1%s{1000,3000})" % (BECH32, BECH32))  # X25519 와 age 1.3+ 의 post-quantum 키
PRIVATE_KEY = re.compile(r"^AGE-SECRET-KEY-[A-Z0-9-]+$", re.M)
CIPHERTEXT = re.compile(r"ENC\[AES256_GCM,data:[^,]+,iv:[^,]+,tag:[^,]+,type:str\]")
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")
EMPTY_VAULT = {"allowed_environments": [], "services": {}, "accounts": {}}
PRODUCTION = ("prod", "production", "live")
SERVICE_FIELDS = ("login_url", "username_selector", "password_selector", "submit_selector", "success_url",
                  "success_selector")
OPEN_REASONS = ("already_logged_in", "login_form_not_found", "page_open_failed", "browser_busy", "browser_failed",
                "origin_mismatch")
SUBMIT_REASONS = ("origin_mismatch", "login_form_not_found", "fill_mismatch", "submit_failed", "login_rejected",
                  "browser_failed")
HANDOFF_REASONS = ("mfa_required", "captcha_required")
INSTALL = {"sops": "brew install sops", "age-keygen": "brew install age", "ego-browser": "ego lite 를 설치하고 실행"}
SEAMS = {"sops": "HM_TEST_ACCOUNTS_SOPS", "age-keygen": "HM_TEST_ACCOUNTS_AGE_KEYGEN",
         "security": "HM_TEST_ACCOUNTS_SECURITY", "ego-browser": "HM_TEST_ACCOUNTS_EGO"}


class Problem(Exception):
    """사용자에게 보일 실패. code 는 login 결과의 고정 코드."""

    def __init__(self, text, code="internal_error", status="failed"):
        super().__init__(text)
        self.code, self.status = code, status


class UsageError(Exception):
    pass


# ---- 하위 프로세스 ----

def tool(name):
    return os.environ.get(SEAMS[name]) or name


def require_tool(name, code="tool_missing"):
    if not shutil.which(tool(name)):
        raise Problem("%s 이(가) 없음. 설치한 뒤 다시 실행한다: %s" % (name, INSTALL.get(name, name)), code)


def run(command, text="", env=None, timeout=60, stderr=subprocess.DEVNULL):
    """(종료 코드, stdout). stderr 는 비밀이 섞일 수 있어 버린다. 실행하지 못하면 종료 코드가 None."""
    try:
        done = subprocess.run(command, input=text.encode(), stdout=subprocess.PIPE, stderr=stderr,
                              env=env, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None, ""
    return done.returncode, done.stdout.decode("utf-8", "replace")


# ---- 키체인과 age 키 ----

def is_macos():
    return (os.environ.get("HM_TEST_ACCOUNTS_PLATFORM") or sys.platform) == "darwin"


def require_macos():
    if not is_macos():
        raise Problem("macOS 밖의 키 보관은 지원하지 않는다. 키가 필요한 명령은 macOS 에서 실행한다", "unsupported_platform")


def find_key_command(secret):
    return [tool("security"), "find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", KEYCHAIN_ACCOUNT] + ["-w"] * secret


def read_key():
    """키체인의 개인키. 없으면 "". '항목 없음'이 아닌 오류를 '없음'으로 보면 새 키를 덧만들게 되므로 멈춘다."""
    code, out = run(find_key_command(True))
    if code == KEYCHAIN_NOT_FOUND:
        return ""
    if code != 0 or not PRIVATE_KEY.fullmatch(out.strip()):
        raise Problem("키체인을 읽지 못함. 키체인 잠금을 풀고 다시 실행한다", "key_unavailable")
    return out.strip()


def public_key(private):
    code, out = run([tool("age-keygen"), "-y"], private + "\n")
    if code != 0 or not PUBLIC_KEY.fullmatch(out.strip()):
        raise Problem("공개키를 구하지 못함: age-keygen -y 실패", "key_unavailable")
    return out.strip()


def require_key():
    """개인키 항목이 있는지만 본다(값은 읽지 않는다)."""
    require_macos()
    require_tool("sops")
    code, _ = run(find_key_command(False))
    if code == KEYCHAIN_NOT_FOUND:
        raise Problem("키체인에 내 키가 없음. 먼저 init 을 실행하고 공개키를 팀원에게 등록받는다", "key_missing")
    if code != 0:
        raise Problem("키체인을 읽지 못함. 키체인 잠금을 풀고 다시 실행한다", "key_unavailable")


# ---- sops ----

def sops(args, text="", config=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith("SOPS_")}
    env["SOPS_AGE_KEY_CMD"] = " ".join(shlex.quote(word) for word in find_key_command(True))
    return run([tool("sops")] + (["--config", str(config)] if config else []) + args, text, env)


def index(*parts):
    return "".join("[%s]" % json.dumps(part) for part in parts)


def structure_hash(doc):
    """비밀번호 값과 sops 메타데이터를 뺀 구조 전체(키 이름, 값의 경계)의 해시."""
    def bare(node):
        if isinstance(node, dict):
            return {k: None if k == "password" else bare(v) for k, v in node.items()}
        return [bare(v) for v in node] if isinstance(node, list) else node

    rest = {k: v for k, v in doc.items() if k not in ("sops", "seal")}
    return hashlib.sha256(json.dumps(bare(rest), sort_keys=True).encode()).hexdigest()


def decrypted(raw, doc):
    """raw 를 푼 내용. doc(raw 를 읽은 것)의 구조가 저장할 때와 다르면 멈춘다."""
    code, out = sops(["decrypt", "--input-type", "json", "--output-type", "json"], raw)
    if code != 0:
        raise Problem("복호화 실패. 내 키가 수신자가 아니거나 파일을 손으로 고쳤다", "decrypt_failed")
    try:
        plain = json.loads(out)
        seal = plain["seal"]["password"]
    except (ValueError, KeyError, TypeError):
        plain = seal = None
    if seal != structure_hash(doc):
        raise Problem("계정 파일의 구조가 저장할 때와 다름. 누군가 키 이름이나 값을 옮겼을 수 있다. Git 변경을 확인하고 "
                      "정상 파일로 되돌린다", "vault_invalid")
    return plain


# ---- 파일 ----

def config_value(key):
    """환경변수, 없으면 ~/.ai-harness/config 의 KEY=VALUE (scripts/lib.sh 의 hm_load_config 와 같은 형식)."""
    if os.environ.get(key):
        return os.environ[key]
    value = ""
    with contextlib.suppress(OSError, UnicodeDecodeError):
        for line in (DATA_ROOT / "config").read_text(encoding="utf-8").splitlines():
            m = re.match(r"""\s*(?:export\s+)?%s=(?:"([^"]*)"|'([^']*)'|(\S*))""" % key, line)
            if m:
                value = m.group(1) or m.group(2) or m.group(3) or ""
    return value


def locate(option, create=False):
    chosen = option or config_value("HM_TEST_ACCOUNTS_FILE")
    path = Path(chosen).expanduser() if chosen else None
    if not path:
        here = Path.cwd()
        path = next((d / DEFAULT_PATH for d in [here, *here.parents] if (d / DEFAULT_PATH).is_file()), None)
    if not path and create:
        code, top = run(["git", "rev-parse", "--show-toplevel"])
        if code != 0:
            raise Problem("git 저장소 밖이라 금고 위치를 정할 수 없음. --file 로 지정한다")
        path = Path(top.rstrip("\n")) / DEFAULT_PATH
    if not path or not (create or path.is_file()):
        raise Problem("계정 파일 없음%s. 처음이면 init → member add → set 순서로 만든다" % (": %s" % path if path else ""),
                      "vault_not_found")
    if not re.fullmatch(r"[A-Za-z0-9._-]+\.json", path.name) or path.name == "members.json":
        raise Problem("계정 파일 이름은 members.json 이 아닌 <영문·숫자>.json 이어야 함", "vault_invalid")
    return Path(os.path.realpath(path))


def parse_vault(raw):
    try:
        doc = json.loads(raw)
    except ValueError:
        raise Problem("계정 파일이 JSON 이 아님", "vault_invalid") from None
    if not isinstance(doc, dict):
        raise Problem("계정 파일 구조가 다름", "vault_invalid")
    envs, services, accounts = (doc.get(k) for k in ("allowed_environments", "services", "accounts"))
    if not (isinstance(envs, list) and all(isinstance(e, str) for e in envs)
            and all(isinstance(group, dict) and all(isinstance(v, dict) for v in group.values())
                    for group in (services, accounts))):
        raise Problem("계정 파일 구조가 다름", "vault_invalid")
    return doc


def read_vault(path):
    try:
        raw = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        raise Problem("계정 파일을 읽지 못함: %s" % path, "vault_invalid") from None
    return raw, parse_vault(raw)


def read_members(path):
    """별칭 → 공개키. 파일이 없으면 빈 목록."""
    file = path.with_name("members.json")
    if not file.exists():
        return {}
    try:
        members = json.loads(file.read_text(encoding="utf-8"))["members"]
        if all(ALIAS.fullmatch(a) and PUBLIC_KEY.fullmatch(k) for a, k in members.items()):
            return members
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        pass
    raise Problem("members.json 구조가 다름: %s" % file, "vault_invalid")


def sops_config(members, name):
    keys = ",\n".join("      " + key for _, key in sorted(members.items()))
    return ("# members.json 에서 만든 파일이다. 직접 고치지 않고 test-accounts 의 member add|remove 로 바꾼다.\n"
            "creation_rules:\n  - path_regex: '(^|/)%s$'\n    encrypted_regex: '^password$'\n    age: >-\n%s\n"
            % (name.replace(".", r"\."), keys))


@contextlib.contextmanager
def staged(path):
    """금고 파일의 사본에서 작업하고, 예외 없이 끝나면 한꺼번에 원본과 바꾼다. 사본에도 암호문만 있다."""
    if fcntl is None:
        raise Problem("이 OS 에서 금고 파일을 고치는 명령은 지원하지 않는다. macOS 에서 실행한다", "unsupported_platform")
    path.parent.mkdir(parents=True, exist_ok=True)
    names = [path.name, "members.json", ".sops.yaml"]
    lock = os.open(str(path.parent), os.O_RDONLY)
    work = None
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        work = Path(tempfile.mkdtemp(prefix=".work-", dir=str(path.parent)))
        before = {}
        for name in names:
            source = path.with_name(name)
            before[name] = source.read_bytes() if source.exists() else None
            if before[name] is not None:
                (work / name).write_bytes(before[name])
        yield work / path.name
        replace_all(path, work, before)
    finally:
        if work:
            shutil.rmtree(str(work), ignore_errors=True)
        os.close(lock)


def replace_all(path, work, before):
    done = []
    try:
        for name, old in before.items():
            if (work / name).exists() and (work / name).read_bytes() != old:
                done.append(name)
                os.replace(str(work / name), str(path.with_name(name)))
    except BaseException:
        for name in done:
            if before[name] is None:
                with contextlib.suppress(OSError):
                    path.with_name(name).unlink()
            else:
                path.with_name(name).write_bytes(before[name])
        raise


def write_members(copy, members):
    copy.with_name("members.json").write_text(
        json.dumps({"members": dict(sorted(members.items()))}, indent=2) + "\n", encoding="utf-8")
    copy.with_name(".sops.yaml").write_text(sops_config(members, copy.name), encoding="utf-8")


# ---- 규칙 ----

def is_production(env):
    return unicodedata.normalize("NFKC", env).strip().casefold() in PRODUCTION


def check_environment(doc, env):
    """금고에 운영 환경이 들어 있거나 env 가 허용 목록에 없으면 멈춘다."""
    if is_production(env) or any(is_production(e) for e in doc["allowed_environments"]):
        raise Problem("운영 환경(prod·production·live)은 이 금고에서 쓸 수 없음", "environment_not_allowed")
    if env not in doc["allowed_environments"]:
        raise Problem("허용되지 않은 환경: %s" % env, "environment_not_allowed")


def split_name(name):
    env = name.split("/")[0]
    if is_production(env):
        raise Problem("운영 환경(prod·production·live)은 이 금고에서 쓸 수 없음", "environment_not_allowed")
    if not NAME.fullmatch(name):
        raise UsageError("이름은 <환경>/<서비스>/<역할> 형식(영문·숫자·._-)이다")
    return env, "/".join(name.split("/")[:2])


def origin_of(url):
    """https(루프백만 http) URL 의 origin. 쓸 수 없는 URL 이면 ""."""
    try:
        parts = urllib.parse.urlsplit(url)
        host, port = parts.hostname or "", parts.port
    except ValueError:
        return ""
    if parts.username is not None or not re.fullmatch(r"[a-z0-9.:-]+", host) or CONTROL.search(url) or " " in url \
            or "\\" in url:
        return ""
    loopback = host == "localhost"
    with contextlib.suppress(ValueError):
        loopback = loopback or ipaddress.ip_address(host).is_loopback
    if parts.scheme != "https" and not (parts.scheme == "http" and loopback):
        return ""
    netloc = "[%s]" % host if ":" in host else host
    default = {"https": 443, "http": 80}[parts.scheme]
    return "%s://%s%s" % (parts.scheme, netloc, "" if port in (None, default) else ":%d" % port)


def check_service(service):
    fields = {k: service.get(k) for k in SERVICE_FIELDS if service.get(k)}
    if not all(isinstance(v, str) for v in fields.values()) or not all(fields.get(k) for k in SERVICE_FIELDS[:4]) \
            or not (fields.get("success_url") or fields.get("success_selector")):
        raise Problem("서비스 로그인 방법이 모자람. set 으로 로그인 URL, 아이디·비밀번호·제출 선택자, 성공 조건(URL 이나 선택자)을 "
                      "모두 등록한다", "service_not_configured")
    if not all(origin_of(fields[k]) for k in ("login_url", "success_url") if k in fields):
        raise Problem("로그인 URL 과 성공 URL 은 https 여야 함(루프백만 http)", "login_url_not_allowed")
    return fields


def plaintext_passwords(node, trail=()):
    """암호화되지 않은 password 의 위치. sops 메타데이터는 보지 않는다."""
    if isinstance(node, dict):
        for key, value in node.items():
            if not trail and key == "sops":
                continue
            if key == "password":
                if not (isinstance(value, str) and CIPHERTEXT.fullmatch(value)):
                    yield " > ".join(trail) or "최상위"
            else:
                yield from plaintext_passwords(value, trail + (str(key),))
    elif isinstance(node, list):
        for value in node:
            yield from plaintext_passwords(value, trail)


def recipients(doc):
    """파일을 풀 수 있는 age 공개키 집합. age 가 아닌 수신자가 섞였거나 SOPS 파일이 아니면 None."""
    meta = doc.get("sops")
    if not isinstance(meta, dict) or any(meta.get(k) for k in ("kms", "gcp_kms", "azure_kv", "hc_vault", "hckms", "pgp",
                                                                "key_groups")):
        return None
    try:
        return {entry["recipient"] for entry in meta["age"]}
    except (KeyError, TypeError):
        return None


def clean(text):
    return CONTROL.sub("?", str(text or ""))


# ---- 비밀번호 입력 ----

def ask_password():
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", getpass.GetPassWarning)  # 에코되는 입력으로 넘어가지 않는다
            first = getpass.getpass("비밀번호: ")
            if first != getpass.getpass("비밀번호 확인: "):
                raise Problem("두 번 넣은 비밀번호가 다름")
    except (getpass.GetPassWarning, EOFError, OSError):
        raise Problem("숨김 입력을 쓸 수 없음. 자기 터미널에서 직접 실행한다") from None
    return first


def clipboard_password():
    code, out = run([os.environ.get("HM_TEST_ACCOUNTS_CLIP_READ") or "pbpaste"], timeout=10)
    cleared, _ = run([os.environ.get("HM_TEST_ACCOUNTS_CLIP_CLEAR") or "pbcopy"], timeout=10)
    if cleared != 0:
        print("주의: 클립보드를 비우지 못함. 직접 비운다", file=sys.stderr)
    if code != 0:
        raise Problem("클립보드를 읽지 못함")
    return out.rstrip("\r\n")


# ---- 명령 ----

def cmd_init(_args):
    require_macos()
    require_tool("age-keygen")
    private = read_key()
    if private:
        print("이미 키가 있음. 내 공개키:", file=sys.stderr)
    else:
        code, out = run([tool("age-keygen")])
        made = PRIVATE_KEY.search(out)
        if code != 0 or not made:
            raise Problem("age-keygen 이 키를 만들지 못함")
        private = made.group(0)
        # security -i 는 명령을 표준입력으로 받는다. 개인키가 인자에 실리지 않는다. -U 를 빼 기존 항목을 덮지 않는다.
        run([tool("security"), "-i"], "add-generic-password -s %s -a %s -w %s\n"
            % (KEYCHAIN_SERVICE, KEYCHAIN_ACCOUNT, private))
        if read_key() != private:
            raise Problem("키체인에 저장하지 못함")
        print("새 키를 키체인에 저장함. 이 공개키를 금고를 쓰는 팀원에게 보내 member add 로 등록받는다:", file=sys.stderr)
    print(public_key(private))
    return 0


def cmd_list(args):
    _, doc = read_vault(locate(args.file))
    for name, account in sorted(doc["accounts"].items()):
        print("\t".join(clean(v) for v in (name, account.get("username"), account.get("note"))))
    return 0


def cmd_show(args):
    _, doc = read_vault(locate(args.file))
    account = doc["accounts"].get(args.name)
    if account is None:
        raise Problem("등록되지 않은 계정: %s" % clean(args.name))
    print("이름: %s\n아이디: %s\n메모: %s" % tuple(clean(v) for v in (args.name, account.get("username"),
                                                              account.get("note"))))
    service = doc["services"].get("/".join(args.name.split("/")[:2]), {})
    for field in SERVICE_FIELDS:
        if service.get(field):
            print("%s: %s" % (field, clean(service[field])))
    return 0


def wanted_service(args, current):
    """옵션을 합친 서비스 설정. 서비스 옵션이 없으면 None. 성공 조건 하나만 주면 다른 쪽은 지운다."""
    given = {k: getattr(args, k) for k in SERVICE_FIELDS if getattr(args, k) is not None}
    if not given:
        return None
    merged = {k: current[k] for k in SERVICE_FIELDS if current.get(k)}
    if "success_url" in given or "success_selector" in given:
        merged.pop("success_url", None)
        merged.pop("success_selector", None)
    return check_service(dict(merged, **given))


def planned(args, doc):
    """doc 에 args 를 적용하면 (추가할 환경인가, 지금 계정, 합친 서비스). 쓸 수 없는 요청이면 멈춘다."""
    env, service_name = split_name(args.name)
    envs = doc["allowed_environments"]
    adds_env = args.allow_env and env not in envs
    check_environment({"allowed_environments": envs + [env] * adds_env}, env)
    service = wanted_service(args, doc["services"].get(service_name, {}))
    if any(CONTROL.search(v) for v in (args.username or "", args.note or "", *(service or {}).values())):
        raise UsageError("값에 줄바꿈이나 제어 문자를 넣을 수 없다")
    return adds_env, doc["accounts"].get(args.name), service


def cmd_set(args):
    _, service_name = split_name(args.name)
    if args.password and args.clipboard:
        raise UsageError("--password 와 --clipboard 는 하나만 쓴다")
    path = locate(args.file, create=True)
    require_members(read_members(path))
    exists = path.is_file()
    # 여기의 판단은 비밀번호를 묻기 전에 거부하려는 것이다. 저장할 내용은 write_changes 가 잠근 뒤 다시 정한다.
    _, current, service = planned(args, read_vault(path)[1] if exists else EMPTY_VAULT)
    plain = {k: getattr(args, k) for k in ("username", "note") if getattr(args, k) is not None}
    if (current is None and not plain.get("username")) or plain.get("username") == "":
        raise UsageError("새 계정에는 비어 있지 않은 --username 이 필요하다")
    if current is not None and not (plain or service or args.password or args.clipboard or args.allow_env):
        raise UsageError("바꿀 값이 없다")
    needs_password = current is None or args.password or args.clipboard
    if needs_password and not args.clipboard and not sys.stdin.isatty():
        raise Problem("비밀번호는 숨김 입력으로만 받는다. 사용자가 자기 터미널에서 직접 실행하거나 --clipboard 를 쓴다")
    require_key()

    secret = {}
    if needs_password:
        password = clipboard_password() if args.clipboard else ask_password()
        if not password or CONTROL.search(password) or "\ufffd" in password:
            raise Problem("비밀번호가 비었거나 줄바꿈·제어 문자가 들어 있음. 바꾼 것 없음")
        secret = {"password": password}

    def decide(doc):
        adds_env, now, service = planned(args, doc)
        if (now is None) != (current is None):
            raise Problem("다른 실행이 같은 계정을 추가하거나 지움. 확인하고 다시 실행한다. 바꾼 것 없음")
        changes = []
        if adds_env:  # sops set 은 목록을 통째로 받지 않는다
            changes.append((("allowed_environments", len(doc["allowed_environments"])), split_name(args.name)[0]))
        if service:
            changes.append((("services", service_name), service))
        if now is None:
            changes.append((("accounts", args.name), {"note": "", **plain, **secret}))
        else:
            changes += [(("accounts", args.name, field), value) for field, value in {**secret, **plain}.items()]
        return changes

    saved = write_changes(path, exists, decide)
    print("저장함: %s" % args.name)
    if service_name not in saved["services"]:
        print("로그인 방법이 아직 없음: %s. login 을 쓰려면 set 의 서비스 옵션으로 등록한다" % service_name)
    return 0


def require_members(members):
    if not members:
        raise Problem("등록된 팀원이 없음. 먼저 init 으로 만든 공개키를 member add 로 등록한다")
    return members


def write_changes(path, existed, decide):
    """잠근 뒤 읽은 금고로 decide 가 정한 변경을 쓰고, 저장한 내용을 돌려준다."""
    with staged(path) as copy:
        config = copy.with_name(".sops.yaml")
        if copy.is_file():
            raw, doc = read_vault(copy)
            decrypted(raw, doc)  # 변조된 구조에 새 해시를 붙여 주지 않는다
        elif existed:
            raise Problem("다른 실행이 계정 파일을 지움. 확인하고 다시 실행한다")
        else:
            write_members(copy, require_members(read_members(path)))
            code, out = sops(["encrypt", "--filename-override", copy.name, "--input-type", "json",
                              "--output-type", "json"], json.dumps(EMPTY_VAULT), config)
            if code != 0:
                raise Problem("sops 가 새 계정 파일을 만들지 못함. members.json 의 공개키를 확인한다. 바꾼 것 없음")
            copy.write_text(out, encoding="utf-8")
            doc = read_vault(copy)[1]

        def write(where, value):
            code, _ = sops(["set", "--value-stdin", str(copy), index(*where)], json.dumps(value), config)
            if code != 0:
                raise Problem("sops 가 값을 쓰지 못함. 내 키가 팀원으로 등록됐는지, 파일을 손으로 고치지 않았는지 check 로 "
                              "확인한다. 바꾼 것 없음")

        for where, value in decide(doc):
            write(where, value)
        write(("seal",), {"password": structure_hash(read_vault(copy)[1])})
        saved = read_vault(copy)[1]
        if list(plaintext_passwords(saved)):
            raise Problem("결과에 암호화되지 않은 비밀번호가 있어 저장하지 않음. check 로 확인한다")
    return saved


def cmd_member_add(args):
    if not ALIAS.fullmatch(args.alias):
        raise UsageError("별칭은 영문·숫자·._- 만 쓴다")
    if not PUBLIC_KEY.fullmatch(args.public_key):
        raise UsageError("age 공개키(age1…)가 아니다. init 이 출력한 값을 그대로 넣는다")
    path = locate(args.file, create=True)
    members = read_members(path)
    if members.get(args.alias, args.public_key) != args.public_key:
        raise Problem("이미 다른 키로 등록된 별칭: %s. 키를 바꾸려면 member remove 를 먼저 한다" % args.alias)
    if any(key == args.public_key and alias != args.alias for alias, key in members.items()):
        raise Problem("다른 별칭으로 이미 등록된 공개키")
    if path.is_file():
        require_key()
    with staged(path) as copy:
        members = dict(read_members(path), **{args.alias: args.public_key})
        if copy.is_file():
            require_kept(read_vault(copy)[1], members)
        write_members(copy, members)
        if copy.is_file():
            rekey(copy, ["updatekeys", "--yes"])
    print("팀원 등록: %s" % args.alias)
    return 0


def require_kept(doc, members):
    """updatekeys 는 members 에 없는 수신자를 빼 버린다. 지금 파일을 풀 수 있는 키가 빠지면 멈춘다."""
    now = recipients(doc)
    if now is None:
        raise Problem("파일을 풀 수 있는 키를 확인할 수 없음. check 로 확인한다. 바꾼 것 없음")
    if now - set(members.values()):
        raise Problem("지금 파일을 풀 수 있는 팀원이 members.json 에 없음. members.json 을 Git 에서 되돌린 뒤 다시 실행한다. "
                      "바꾼 것 없음")


def rekey(copy, command):
    code, _ = sops([*command, str(copy)], config=copy.with_name(".sops.yaml"))
    if code != 0:
        raise Problem("sops %s 실패. 내 키로 풀 수 있는 파일인지 check 로 확인한다(자기 자신은 제거할 수 없고 다른 팀원이 "
                      "제거한다). 바꾼 것 없음" % command[0])


def cmd_member_remove(args):
    path = locate(args.file, create=True)
    members = read_members(path)
    if args.alias not in members:
        raise Problem("등록되지 않은 별칭: %s" % clean(args.alias))
    if len(members) == 1:
        raise Problem("마지막 팀원은 제거할 수 없음. 아무도 파일을 풀지 못하게 된다")
    if path.is_file():
        require_key()
    names = []
    with staged(path) as copy:
        left = {alias: key for alias, key in read_members(path).items() if alias != args.alias}
        write_members(copy, left)
        if copy.is_file():
            rekey(copy, ["updatekeys", "--yes"])
            rekey(copy, ["rotate", "--in-place"])
            names = sorted(read_vault(copy)[1]["accounts"])
    print("팀원 제거: %s" % args.alias)
    if names:
        print("이 팀원은 Git 이력의 옛 파일을 아직 풀 수 있다. 아래 계정의 비밀번호를 바꿔야 한다:")
        for name in names:
            print("- %s" % clean(name))
    return 0


def cmd_check(args):
    path = locate(args.file)
    raw, doc = read_vault(path)
    problems = []

    def attempt(step):
        try:
            return step()
        except Problem as e:
            if str(e) not in problems:
                problems.append(str(e))
            return None

    for where in plaintext_passwords(doc):
        problems.append("암호화되지 않은 비밀번호: %s" % clean(where))
    for name, account in sorted(doc["accounts"].items()):
        if "password" not in account:
            problems.append("비밀번호가 없는 계정: %s" % clean(name))
    for env in sorted({*doc["allowed_environments"], *(n.split("/")[0] for n in doc["accounts"])}):
        attempt(lambda: check_environment(doc, env))
    members = attempt(lambda: read_members(path))
    if members is not None:
        config = path.with_name(".sops.yaml")
        if recipients(doc) != set(members.values()):
            problems.append("파일을 풀 수 있는 키와 members.json 이 다름. members.json 에서 팀원이 빠졌으면 "
                            "Git 에서 되돌리고, 아니면 member add 나 member remove 로 맞춘다")
        if members and config.exists() and config.read_text("utf-8", "replace") != sops_config(members, path.name):
            problems.append(".sops.yaml 이 members.json 과 다름. member add 를 다시 실행하면 새로 만든다")
    for name in ("sops", "age-keygen"):
        attempt(lambda: require_tool(name))
    if attempt(lambda: require_macos() or True):
        private = attempt(read_key)
        if private == "":
            problems.append("키체인에 내 키가 없음. init 을 실행한다")
        if private and shutil.which(tool("age-keygen")):
            mine = attempt(lambda: public_key(private))
            if mine and mine not in (members or {}).values():
                problems.append("내 공개키가 members.json 에 없음. 다른 팀원에게 member add 를 부탁한다")
        if private and shutil.which(tool("sops")):
            attempt(lambda: decrypted(raw, doc))
    for problem in problems:
        print("실패: %s" % problem)
    if not problems:
        print("정상: 계정 %d개, 팀원 %d명" % (len(doc["accounts"]), len(members)))
    return 1 if problems else 0


# ---- 브라우저 어댑터 ----

def wait_seconds():
    try:
        return min(max(float(os.environ.get("HM_TEST_ACCOUNTS_WAIT_SECONDS") or 15), 0.1), 60)
    except ValueError:
        return 15


class EgoBrowser:
    """ego lite. 정적 스크립트에 요청 JSON 을 붙여 표준입력으로 넘긴다."""

    def __init__(self):
        require_tool("ego-browser", "browser_missing")

    def call(self, request):
        request = dict(request, space="test-account " + request["account"], wait_ms=int(wait_seconds() * 1000))
        script = "const INPUT = %s;\n%s" % (json.dumps(request), EGO_SCRIPT.read_text(encoding="utf-8"))
        # ego-browser 는 console.log 를 stderr 로 낸다. 합쳐 받되 표시가 붙은 줄만 읽고 나머지는 버린다.
        _, out = run([tool("ego-browser"), "nodejs"], script, timeout=wait_seconds() + 60, stderr=subprocess.STDOUT)
        lines = [line[len(EGO_MARK):] for line in out.splitlines() if line.startswith(EGO_MARK)]
        return lines[-1] if lines else ""

    def abandon(self, request):
        """탭을 닫고, 닫았다는 응답을 받았는지 돌려준다."""
        return answer(self, {"action": "close", "account": request["account"]}, "closed", ())[0] == "closed"


class CommandBrowser:
    """사용자가 정한 명령. 요청 JSON 을 표준입력으로 받고 결과 JSON 한 줄을 낸다."""

    def __init__(self, command):
        try:
            self.command = shlex.split(command)
        except ValueError:
            self.command = []
        if not self.command or not shutil.which(self.command[0]):
            raise Problem("HM_TEST_ACCOUNTS_BROWSER_CMD 를 실행할 수 없음", "browser_missing")

    def call(self, request):
        code, out = run(self.command, json.dumps(request) + "\n", timeout=wait_seconds() + 60)
        return (out.strip().splitlines() or [""])[-1] if code == 0 else ""

    def abandon(self, request):
        return True  # 규약에 close 가 없어 명령이 스스로 정리한다


def answer(browser, request, finished, reasons):
    """어댑터 응답에서 허용한 값만 꺼낸다. 모르는 값은 browser_failed 로 바꾼다."""
    try:
        got = json.loads(browser.call(request))
        status, reason, origin = got.get("status"), got.get("reason"), got.get("origin")
    except (ValueError, AttributeError):
        status = reason = origin = None
    if status == finished:
        return status, "", origin
    if status == "handoff":
        return status, reason if reason in HANDOFF_REASONS else "mfa_required", origin
    return "failed", reason if reason in reasons else "browser_failed", origin


def login(args):
    env, service_name = split_name(args.name)
    raw, doc = read_vault(locate(args.file))
    check_environment(doc, env)
    account = doc["accounts"].get(args.name)
    if account is None:
        raise Problem("등록되지 않은 계정", "account_not_found")
    service = check_service(doc["services"].get(service_name, {}))
    if not account.get("username") or not isinstance(account["username"], str):
        raise Problem("계정에 아이디가 없음", "vault_invalid")
    if list(plaintext_passwords(doc)):
        raise Problem("암호화되지 않은 비밀번호가 있음. check 로 확인한다", "vault_invalid")
    origin = origin_of(service["login_url"])
    command = config_value("HM_TEST_ACCOUNTS_BROWSER_CMD")
    browser = CommandBrowser(command) if command else EgoBrowser()
    require_key()

    request = dict(service, action="open", account=args.name, origin=origin)
    status, reason, seen = answer(browser, request, "ready", OPEN_REASONS)
    if isinstance(seen, str) and seen != origin:
        if status == "ready":
            browser.abandon(request)
        raise Problem("로그인 화면의 origin 이 등록한 값과 다름", "origin_mismatch")
    if status != "ready":
        raise Problem("로그인 화면을 준비하지 못함", reason, status)
    if seen != origin:
        browser.abandon(request)
        raise Problem("브라우저가 origin 을 알려 주지 않음", "browser_failed")

    try:
        password = decrypted(raw, doc)["accounts"][args.name].get("password")
        if not password:
            raise Problem("비밀번호가 없는 계정. check 로 확인한다", "decrypt_failed")
    except Problem:
        browser.abandon(request)
        raise
    status, reason, _ = answer(browser, dict(request, action="submit", username=account["username"], password=password),
                               "success", SUBMIT_REASONS)
    if reason == "browser_failed":  # 브라우저 명령이 죽었으면 비밀번호를 채운 탭이 남아 있다
        try:
            closed = browser.abandon(request)
        except Exception:
            closed = False
        if not closed:
            print("주의: 비밀번호가 채워진 탭이 남아 있을 수 있음. 브라우저에서 확인하고 닫는다", file=sys.stderr)
    if status != "success":
        raise Problem("로그인하지 못함", reason, status)


def cmd_login(args):
    result = {"status": "success", "account": args.name, "reason": ""}
    try:
        login(args)
    except Problem as e:
        result.update(status=e.status, reason=e.code)
        print(e, file=sys.stderr)
    except UsageError:
        raise
    except Exception:
        result.update(status="failed", reason="internal_error")
    print(json.dumps(result, ensure_ascii=False))
    return {"success": 0, "handoff": 3}.get(result["status"], 1)


# ---- 인자 ----

class Parser(argparse.ArgumentParser):
    def error(self, message):
        # argparse 의 문구에는 잘못 넣은 인자 값이 그대로 들어 있다. 비밀번호일 수 있어 보이지 않는다.
        self.print_usage(sys.stderr)
        print("인자 오류. 비밀번호는 인자로 받지 않는다", file=sys.stderr)
        sys.exit(2)


def build_parser():
    parser = Parser(prog="test-accounts.py", allow_abbrev=False, description="공용 테스트 계정 금고")
    commands = parser.add_subparsers(dest="command", required=True, parser_class=Parser)

    def command(group, name, handler, text):
        sub = group.add_parser(name, help=text, description=text, allow_abbrev=False)
        sub.set_defaults(handler=handler)
        if handler is not cmd_init:
            sub.add_argument("--file", help="계정 파일 경로")
        return sub

    command(commands, "init", cmd_init, "내 age 키를 만들어 키체인에 넣고 공개키를 출력한다")
    command(commands, "list", cmd_list, "계정 목록(이름, 아이디, 메모)")
    command(commands, "show", cmd_show, "계정 하나의 아이디·메모·로그인 방법").add_argument("name")
    sub = command(commands, "set", cmd_set, "계정을 등록하거나 고친다")
    sub.add_argument("name", help="<환경>/<서비스>/<역할>")
    sub.add_argument("--username", help="아이디")
    sub.add_argument("--note", help="메모")
    sub.add_argument("--password", action="store_true", help="비밀번호를 숨김 입력으로 바꾼다(값을 받지 않는다)")
    sub.add_argument("--clipboard", action="store_true", help="비밀번호를 클립보드에서 읽고 클립보드를 비운다")
    sub.add_argument("--allow-env", action="store_true", help="이 이름의 환경을 허용 목록에 추가한다")
    for field in SERVICE_FIELDS:
        sub.add_argument("--" + field.replace("_", "-"), help="서비스 로그인 방법")
    command(commands, "login", cmd_login, "브라우저에 로그인하고 결과만 출력한다").add_argument("name")
    command(commands, "check", cmd_check, "도구·키·복호화·평문·수신자·허용 환경을 검사한다")
    member = commands.add_parser("member", help="팀원 관리", allow_abbrev=False)
    actions = member.add_subparsers(dest="action", required=True, parser_class=Parser)
    sub = command(actions, "add", cmd_member_add, "팀원의 공개키를 등록한다")
    sub.add_argument("alias")
    sub.add_argument("public_key")
    command(actions, "remove", cmd_member_remove, "팀원을 빼고 데이터 키를 바꾼다").add_argument("alias")
    return parser


def main():
    for stream in (sys.stdout, sys.stderr):  # Windows 파이프의 기본 인코딩은 한국어를 내지 못할 수 있다
        stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    args = build_parser().parse_args()
    try:
        return args.handler(args)
    except UsageError as e:
        print("인자 오류: %s" % e, file=sys.stderr)
        return 2
    except Problem as e:
        print(e, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("중단함", file=sys.stderr)
        return 130
    except Exception as e:  # traceback 에 값이 섞이지 않게 종류만 남긴다
        print("예상하지 못한 오류: %s" % type(e).__name__, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
