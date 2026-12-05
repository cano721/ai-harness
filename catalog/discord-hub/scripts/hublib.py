"""Discord 허브의 공용 부품: 설정 읽기·검증, 라우팅·권한, webhook 본문, 상태 글, Discord REST.

표준 라이브러리만 쓴다 — 에이전트가 어떤 python3로든 say.py를 부를 수 있어야 한다.

비밀을 다루는 규칙:
- 봇 토큰은 env DISCORD_HUB_TOKEN → macOS 키체인(service ai-harness-discord-hub) / 그 외 OS는
  ${HARNESS_METRICS_DIR:-~/.ai-harness}/secrets.env 순으로 읽는다. 출력하지 않는다.
- 에이전트 webhook 주소는 권한 600인 설정 파일에만 있다. 그룹·기타 권한이 하나라도 있으면 읽지 않는다.
- 오류 문구에는 상태 코드와 예외 종류만 싣는다(주소·토큰 없음).

테스트 이음매(env): HM_DISCORD_HUB_API(REST base), HM_DISCORD_HUB_PLATFORM(플랫폼 판정),
HM_DISCORD_HUB_SECURITY(security 명령), HM_DISCORD_HUB_CLIP_READ·HM_DISCORD_HUB_CLIP_CLEAR(클립보드 명령).
"""
import json
import os
import re
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

DATA_ROOT = Path(os.environ.get("HARNESS_METRICS_DIR") or "~/.ai-harness").expanduser()
CONFIG_FILE = Path(os.environ.get("DISCORD_HUB_CONFIG") or DATA_ROOT / "discord-hub" / "config.json").expanduser()
STATE_DIR = CONFIG_FILE.parent  # status-message.json·hub.lock·hub.log 가 설정 파일 옆에 놓인다
SECRETS_FILE = DATA_ROOT / "secrets.env"
TOKEN_ENV = "DISCORD_HUB_TOKEN"
KEYCHAIN_SERVICE = "ai-harness-discord-hub"
KEYCHAIN_ACCOUNT = "bot-token"
DEFAULT_API = "https://discord.com/api/v10"
USER_AGENT = "DiscordBot (https://localhost, 0.1)"
SOURCE = "discord-hub"
MESSAGE_LIMIT = 2000
ALLOW_LEVELS = ("owner", "members")
ADDRESS = re.compile(r"\s*@(\S+)\s*(.*)", re.S)
COLLEAGUE_MARK = " (동료)"  # 허브가 붙인다 — 글쓴이가 표시 이름이나 글로 지울 수 없다
HOOK_NAME = "agent-hub"  # Discord는 이름에 "discord"가 든 webhook을 거부한다
THREAD_TYPES = (10, 11, 12)
RATE_LIMIT_RETRIES = 3
RATE_LIMIT_WAIT_MAX = 10.0


class ConfigError(Exception):
    pass


def allowed_webhook(url):
    return isinstance(url, str) and url.startswith(("https://", "http://127.0.0.1", "http://localhost"))


def api_base():
    """REST base. 재정의는 https나 로컬 주소만 받는다 — 봇 토큰이 평문으로 다른 곳에 가지 않게."""
    base = (os.environ.get("HM_DISCORD_HUB_API") or "").rstrip("/")
    return base if base and allowed_webhook(base) else DEFAULT_API


def is_macos():
    return (os.environ.get("HM_DISCORD_HUB_PLATFORM") or sys.platform) == "darwin"


def require_private(path):
    """설정 파일이 있고 주인만 읽을 수 있는지 본다. 그룹·기타 권한이 하나라도 있으면 읽지 않는다."""
    try:
        mode = Path(path).stat().st_mode
    except OSError:
        raise ConfigError("설정 파일 없음: %s" % path)
    if mode & (stat.S_IRWXG | stat.S_IRWXO):
        raise ConfigError("설정 파일 권한이 넓음(webhook 주소가 들어 있음): chmod 600 %s" % path)


def load_config(path=None):
    path = Path(path) if path else CONFIG_FILE
    require_private(path)
    try:
        cfg = json.loads(path.read_text(encoding="utf-8"))
    except ValueError as e:
        raise ConfigError("설정 파일 JSON 오류: %s" % e)
    return validate_config(cfg)


def save_config(cfg, path=None):
    """설정을 600으로 쓴다. 옆 임시 파일에 쓰고 바꿔치기해 중간에 끊겨도 반쪽 파일이 남지 않는다."""
    path = Path(path) if path else CONFIG_FILE
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(json.dumps(cfg, ensure_ascii=False, indent=2) + "\n")
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))


def validate_config(cfg):
    if not isinstance(cfg, dict):
        raise ConfigError("설정은 객체여야 함")
    if not str(cfg.get("owner_id") or "").isdigit():
        raise ConfigError("owner_id 는 Discord 숫자 ID 여야 함")
    ids = guild_ids(cfg)
    if not ids or not all(i.isdigit() for i in ids):
        raise ConfigError("guild_ids 는 서버 숫자 ID 목록이어야 함")
    agents = cfg.get("agents")
    if not isinstance(agents, dict) or not agents:
        raise ConfigError("agents 가 비어 있음")
    for name, ag in agents.items():
        if not name or name.startswith("@") or any(c.isspace() for c in name):
            raise ConfigError("에이전트 이름은 공백 없이, @ 없이 적음: %r" % name)
        if not isinstance(ag, dict) or not ag.get("bot") or not isinstance(ag["bot"], str):
            raise ConfigError("에이전트 %s 에 bot 이름이 없음" % name)
        allow = ag.get("allow", "owner")
        listed = isinstance(allow, list) and all(str(i).isdigit() for i in allow)
        if not listed and not (isinstance(allow, str) and allow in ALLOW_LEVELS):
            raise ConfigError("에이전트 %s 의 allow 는 owner, members 또는 사용자 ID 목록이어야 함" % name)
        if ag.get("webhook") and not allowed_webhook(ag["webhook"]):
            raise ConfigError("에이전트 %s 의 webhook 은 https 또는 로컬 주소여야 함" % name)
    if len({n.casefold() for n in agents}) != len(agents):
        raise ConfigError("에이전트 이름이 대소문자만 다르게 겹침")
    channels = cfg.get("channels")
    if not isinstance(channels, dict) or not channels:
        raise ConfigError("channels 가 비어 있음")
    for cid, ch in channels.items():
        if not str(cid).isdigit():
            raise ConfigError("channels 의 키는 채널 숫자 ID 여야 함: %r" % cid)
        if not isinstance(ch, dict):
            raise ConfigError("채널 %s 설정은 객체여야 함" % cid)
        if ch.get("agent") is not None and ch["agent"] not in agents:
            raise ConfigError("채널 %s 의 agent 가 agents 에 없음: %s" % (cid, ch["agent"]))
        if "shared" in ch and (not isinstance(ch["shared"], bool) or ch.get("agent") is None):
            raise ConfigError("채널 %s 의 shared 는 기본 agent 가 있는 채널에서 true/false 여야 함" % cid)
    status = cfg.get("status_channel_id")
    if status not in (None, "") and not str(status).isdigit():
        raise ConfigError("status_channel_id 는 채널 숫자 ID 여야 함")
    return cfg


def guild_ids(cfg):
    """이 허브가 듣는 서버 ID 목록."""
    ids = cfg.get("guild_ids")
    return [str(i) for i in ids] if isinstance(ids, list) else []


def secrets_env_token():
    """secrets.env 의 DISCORD_HUB_TOKEN (setup.sh 가 쓰는 export KEY='값' 형식만 읽는다)."""
    try:
        lines = SECRETS_FILE.read_text(encoding="utf-8").splitlines()
    except OSError:
        return ""
    for line in lines:
        m = re.fullmatch(r"export %s='(.*)'" % TOKEN_ENV, line)
        if m:
            return m.group(1).replace("'\\''", "'").strip()
    return ""


def security_command():
    return os.environ.get("HM_DISCORD_HUB_SECURITY") or "security"


def token():
    env = os.environ.get(TOKEN_ENV, "").strip()
    if env:
        return env
    if not is_macos():
        tok = secrets_env_token()
        if not tok:
            raise ConfigError("봇 토큰 없음: install.py token 으로 저장한다")
        return tok
    try:
        out = subprocess.run(
            [security_command(), "find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", KEYCHAIN_ACCOUNT, "-w"],
            capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise ConfigError("키체인 조회 실패: %s" % type(e).__name__)
    if out.returncode != 0 or not out.stdout.strip():
        raise ConfigError("봇 토큰 없음: install.py token 으로 키체인에 저장한다")
    return out.stdout.strip()


def clipboard():
    """클립보드 글. 읽지 못하면 ConfigError."""
    override = os.environ.get("HM_DISCORD_HUB_CLIP_READ")
    commands = [[override]] if override else [["pbpaste"], ["wl-paste", "-n"], ["xclip", "-o", "-selection", "clipboard"]]
    for cmd in commands:
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if out.returncode == 0:
            return out.stdout.strip()
    raise ConfigError("클립보드를 읽지 못함 (pbpaste / wl-paste / xclip)")


def clear_clipboard():
    override = os.environ.get("HM_DISCORD_HUB_CLIP_CLEAR")
    commands = [[override]] if override else [["pbcopy"], ["wl-copy", "--clear"], ["xclip", "-selection", "clipboard"]]
    for cmd in commands:
        try:
            if subprocess.run(cmd, input="", capture_output=True, text=True, timeout=10).returncode == 0:
                return True
        except (OSError, subprocess.TimeoutExpired):
            continue
    return False


def address(text):
    """글 맨 앞의 "@이름"을 뗀다: ("dana-workbot", "이거 봐줘"). 이름이 없으면 (None, 글)."""
    m = ADDRESS.match(text or "")
    if not m:
        return None, (text or "").strip()
    return m.group(1), m.group(2).strip()


def find_agent(cfg, name):
    want = name.casefold()
    return next((key for key in cfg["agents"] if key.casefold() == want), None)


def allowed(agent, author_id, owner_id):
    """이 멤버가 이 에이전트를 이름으로 부를 수 있나. 주인은 언제나 된다."""
    if str(author_id) == str(owner_id):
        return True
    allow = agent.get("allow", "owner")
    return allow == "members" or (isinstance(allow, list) and str(author_id) in [str(i) for i in allow])


def route(msg, cfg, starter=None):
    """Discord 글 하나가 이 허브의 어느 에이전트를 깨우는지 정한다. 아무도 깨우지 않으면 None.

    msg: guild_id, channel_id, parent_id, message_id, author_id, is_bot, webhook_id, text, attachments.
    starter: msg 가 든 스레드의 첫 글(같은 모양).

    "@이름"으로 시작하는 글은 그 에이전트에게 간다(다른 허브의 이름이면 여기서는 아무도 아니다).
    이름이 없으면 채널 글은 채널 기본 에이전트, 스레드 글은 첫 글이 깨운 에이전트가 받는다.
    주인 글은 언제나 듣는다. 다른 멤버 글은 그를 허용한 에이전트나 shared 채널만 듣는다.
    허용되지 않은 에이전트를 이름으로 부르면 {"denied": True}.
    """
    if str(msg.get("guild_id")) not in guild_ids(cfg):
        return None
    if msg.get("is_bot") or msg.get("webhook_id"):
        return None
    channels, agents = cfg["channels"], cfg["agents"]
    cid, parent = str(msg.get("channel_id")), str(msg.get("parent_id") or "")
    if cid in channels:
        routed = {"kind": "request", "subject": str(msg["message_id"]), "channel_id": cid}
    elif parent in channels:
        routed = {"kind": "followup", "subject": cid, "channel_id": parent}
    else:
        return None
    ch = channels[routed["channel_id"]]
    name, text = address(msg.get("text"))
    if not text and not msg.get("attachments"):
        return None
    if name is not None:
        agent_name = find_agent(cfg, name)
    elif routed["kind"] == "followup" and starter is not None:
        first = route(dict(starter, parent_id=None), cfg)
        agent_name = first["agent_name"] if first and not first.get("denied") else None
    else:
        agent_name = ch.get("agent")
    if agent_name is None:
        return None
    from_owner = str(msg.get("author_id")) == str(cfg["owner_id"])
    in_shared_channel = bool(ch.get("shared")) and ch.get("agent") == agent_name
    # 다른 멤버가 이름 없이 쓴 채널 글은 그 사람 허브의 몫이다(shared 채널만 예외).
    # 이름으로 불렀거나 이미 맡은 스레드에 쓴 글은 이 에이전트를 찾은 것이다.
    asked_for = name is not None or routed["kind"] == "followup"
    may = from_owner or in_shared_channel or (
        asked_for and allowed(agents[agent_name], msg.get("author_id"), cfg["owner_id"]))
    if not may:
        return {"denied": True} if name is not None else None
    routed.update(channel=ch, agent_name=agent_name, agent=agents[agent_name], from_owner=from_owner, text=text)
    return routed


def build_body(msg, routed, history=None):
    """에이전트 webhook 에 보낼 본문. webhook 주소는 싣지 않는다."""
    ch = routed["channel"]
    return {
        "source": SOURCE,
        "subject": routed["subject"],
        "kind": routed["kind"],
        "agent": routed["agent_name"],
        "bot": routed["agent"].get("bot") or routed["agent_name"],
        "channel": ch.get("name") or routed["channel_id"],
        "author": (msg.get("author") or "") + ("" if routed.get("from_owner") else COLLEAGUE_MARK),
        "from_owner": bool(routed.get("from_owner")),
        "text": routed["text"],
        "attachments": list(msg.get("attachments") or []),
        "link": msg.get("link") or "",
        "history": list(history or []),
    }


ALLOW_LABELS = {"owner": "주인만", "members": "누구나"}


def status_text(cfg, now):
    """상태 채널에 올릴 글: 이 컴퓨터의 에이전트, 누가 부를 수 있는지, 마지막으로 살아 있던 시각."""
    home = {}
    for ch in cfg["channels"].values():
        if ch.get("agent"):
            home.setdefault(ch["agent"], []).append("#%s" % (ch.get("name") or "?"))
    lines = ["**%s** · 주인 <@%s> · 살아 있음 확인 <t:%d:R>" % (cfg.get("host") or "허브", cfg["owner_id"], int(now))]
    for name, ag in cfg["agents"].items():
        allow = ag.get("allow", "owner")
        who = "지정한 %d명" % len(allow) if isinstance(allow, list) else ALLOW_LABELS[allow]
        where = (" · 기본 채널 " + ", ".join(home[name])) if name in home else ""
        lines.append("- `@%s` — %s%s" % (name, who, where))
    return "\n".join(lines)


def thread_name(text, limit=80):
    line = " ".join((text or "").split())
    return (line[:limit] or "요청").strip()


def chunk(text, limit=MESSAGE_LIMIT):
    """Discord 가 받는 길이로 나눈다. 줄바꿈에서 먼저 자른다."""
    text = text.strip("\n")
    out = []
    while len(text) > limit:
        cut = text.rfind("\n", 0, limit)
        if cut < limit // 2:
            cut = limit
        out.append(text[:cut])
        text = text[cut:].lstrip("\n")
    if text:
        out.append(text)
    return out


def call_webhook(url, body, timeout=20):
    """에이전트를 깨운다. 실패 사유는 상태 코드나 예외 종류뿐이다(주소가 새지 않게)."""
    if not url or not allowed_webhook(url):
        return {"ok": False, "reason": "webhook 미설정"}
    req = urllib.request.Request(
        url, data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return {"ok": 200 <= r.status < 300, "status": r.status}
    except urllib.error.HTTPError as e:
        return {"ok": False, "reason": "HTTP %s" % e.code}
    except Exception as e:
        return {"ok": False, "reason": type(e).__name__}


class DiscordError(Exception):
    """Discord REST 실패. status 0 은 연결 자체가 안 된 경우다."""

    def __init__(self, status, detail):
        super().__init__("Discord API %s: %s" % (status, detail))
        self.status = status


def retry_after(error):
    """429 응답이 말한 대기 시간(초). 상한을 둔다."""
    wait = error.headers.get("Retry-After") if error.headers else None
    if wait is None:
        try:
            wait = json.loads(error.read()).get("retry_after")
        except Exception:
            wait = None
    try:
        wait = float(wait)
    except (TypeError, ValueError):
        wait = 1.0
    return max(0.0, min(wait, RATE_LIMIT_WAIT_MAX))


def discord(method, path, payload=None, tok=None, url=None):
    """봇 토큰으로 Discord REST 를 부른다. url 을 주면 토큰 없이 그 주소(채널 webhook)를 부른다.

    429 는 Retry-After 만큼 기다려 다시 시도한다 — 반응·스레드 생성이 조용히 빠지지 않게.
    """
    headers = {"User-Agent": USER_AGENT}
    if url is None:
        url = api_base() + path
        headers["Authorization"] = "Bot " + (tok or token())
    data = None
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json"
    elif method in ("POST", "PUT", "PATCH"):
        data = b""
    for attempt in range(RATE_LIMIT_RETRIES + 1):
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                raw = r.read()
            return json.loads(raw) if raw else None
        except urllib.error.HTTPError as e:
            if e.code == 429 and attempt < RATE_LIMIT_RETRIES:
                time.sleep(retry_after(e))
                continue
            try:
                detail = json.loads(e.read()).get("message", "")
            except Exception:
                detail = ""
            raise DiscordError(e.code, detail)
        except ValueError:
            raise DiscordError(0, "JSON 아님")
        except Exception as e:
            raise DiscordError(0, type(e).__name__)


def hook_url(hook):
    return "%s/webhooks/%s/%s" % (api_base(), hook["id"], hook["token"])


def channel_hook(parent_id, tok):
    """채널에 둔 허브 webhook 주소(처음 쓸 때 만든다). 봇에 webhook 관리 권한이 없으면 None."""
    try:
        for hook in discord("GET", "/channels/%s/webhooks" % parent_id, tok=tok) or []:
            if hook.get("name") == HOOK_NAME and hook.get("token"):
                return hook_url(hook)
        return hook_url(discord("POST", "/channels/%s/webhooks" % parent_id, {"name": HOOK_NAME}, tok=tok))
    except DiscordError as e:
        if e.status in (403, 404):
            return None
        raise


def post(target_id, text, persona=None, tok=None):
    """채널이나 스레드에 글을 올린다. persona 가 있으면 채널 webhook 으로 그 이름을 달고,
    webhook 권한이 없으면 봇 계정 글 앞에 이름을 붙인다. 올린 메시지 수를 돌려준다."""
    tok = tok or token()
    parts = chunk(text)
    if not parts:
        return 0
    hook = None
    query = ""
    if persona:
        info = discord("GET", "/channels/%s" % target_id, tok=tok)
        is_thread = info.get("type") in THREAD_TYPES
        hook = channel_hook(info["parent_id"] if is_thread else target_id, tok)
        if is_thread:
            query = "?" + urllib.parse.urlencode({"thread_id": target_id})
    for i, part in enumerate(parts):
        if hook:
            discord("POST", "", {"content": part, "username": persona[:80],
                                 "allowed_mentions": {"parse": []}}, url=hook + query)
        else:
            body = ("**%s**\n%s" % (persona, part)) if persona and i == 0 else part
            discord("POST", "/channels/%s/messages" % target_id,
                    {"content": body[:MESSAGE_LIMIT], "allowed_mentions": {"parse": []}}, tok=tok)
    return len(parts)
