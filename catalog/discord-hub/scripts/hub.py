#!/usr/bin/env python3
"""Discord 허브 리스너: 설정한 채널의 글이 이 컴퓨터의 에이전트를 깨운다.

    hub.py check [--json]   # 설정·토큰·서버·채널·에이전트 점검. 모두 준비됐을 때만 exit 0
    hub.py run              # 듣기 시작(상주 실행은 install.py start 가 등록한다)

컴퓨터마다 허브 하나와 Discord 봇 계정 하나를 두고, 허브는 자기 컴퓨터의 에이전트만 깨운다.
채널 글은 스레드를 열고 에이전트 webhook 을 부른다(kind=request, subject=스레드 id). 스레드 안의 글은
다시 부른다(kind=followup). 에이전트는 say.py 로 답한다. 어느 글이 누구를 깨우는지는 hublib.route 가 정한다.
봇·webhook 글은 듣지 않는다.

인자 없이 부르면 사용법만 내고 끝난다 — 실수로 불러 실제 Discord 에 붙지 않게.
로그에는 토큰·webhook 주소를 남기지 않는다(예외는 종류와 상태 코드만).

테스트 이음매(env): HM_DISCORD_HUB_STATUS_SECONDS(상태 글 주기), 그 밖은 hublib·gateway 머리 참조.
"""
import collections
import fcntl
import json
import logging
import os
import sys
import threading
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True  # 설치 사본에 __pycache__ 가 생기면 setup.sh 가 "고친 사본"으로 보고 업데이트를 건너뛴다
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I 는 스크립트 폴더를 경로에 넣지 않는다

import gateway  # noqa: E402
import hublib  # noqa: E402

log = logging.getLogger("discord-hub")
HISTORY_LIMIT = 12
HISTORY_TEXT_LIMIT = 1500
CACHE_LIMIT = 2000
WORKERS = 4
STATUS_FILE = hublib.STATE_DIR / "status-message.json"
LOCK_FILE = hublib.STATE_DIR / "hub.lock"
NO_MENTIONS = {"parse": []}


def status_seconds():
    return float(os.environ.get("HM_DISCORD_HUB_STATUS_SECONDS") or 300)


def display_name(author, member=None):
    author = author or {}
    return (member or {}).get("nick") or author.get("global_name") or author.get("username") or ""


def describe(data, guild_id=None, channel_id=None, parent_id=None):
    """Gateway·REST 의 메시지 객체를 hublib.route 가 받는 모양으로 바꾼다."""
    author = data.get("author") or {}
    guild = data.get("guild_id") or guild_id
    channel = channel_id or data.get("channel_id")
    return {
        "guild_id": guild,
        "channel_id": channel,
        "parent_id": parent_id,
        "message_id": data.get("id"),
        "author_id": author.get("id"),
        "author": display_name(author, data.get("member")),
        "is_bot": bool(author.get("bot")),
        "webhook_id": data.get("webhook_id"),
        "text": data.get("content") or "",
        "attachments": [a.get("url") for a in data.get("attachments") or [] if a.get("url")],
        "link": "https://discord.com/channels/%s/%s/%s" % (guild, channel, data.get("id")),
    }


class Cache:
    """크기 상한이 있는 기억. 가장 오래된 것부터 버린다. 처리 스레드 여럿이 같이 쓴다."""

    def __init__(self, limit=CACHE_LIMIT):
        self.items, self.limit, self.lock = collections.OrderedDict(), limit, threading.Lock()

    def get(self, key):
        with self.lock:
            return self.items.get(key, KeyError)

    def put(self, key, value):
        with self.lock:
            self.items[key] = value
            while len(self.items) > self.limit:
                self.items.popitem(last=False)
        return value


class Hub:
    def __init__(self, cfg, tok):
        self.cfg, self.tok = cfg, tok
        self.guilds = set(hublib.guild_ids(cfg))
        self.parents, self.starters = Cache(), Cache()
        self.pool = ThreadPoolExecutor(max_workers=WORKERS)
        self.status_started = False

    def api(self, method, path, payload=None):
        return hublib.discord(method, path, payload, tok=self.tok)

    def on_ready(self, _data):
        log.info("연결됨: 채널 %d개, 에이전트 %d개", len(self.cfg["channels"]), len(self.cfg["agents"]))
        if self.cfg.get("status_channel_id") and not self.status_started:
            self.status_started = True
            threading.Thread(target=self.keep_status, daemon=True).start()

    def on_message(self, data):
        """Gateway 스레드에서 불린다. 서버 밖·봇·webhook 글은 REST 없이 버리고, 나머지는 처리 스레드로 넘긴다."""
        if str(data.get("guild_id")) not in self.guilds:
            return
        if (data.get("author") or {}).get("bot") or data.get("webhook_id"):
            return
        self.pool.submit(self.safely, data)

    def safely(self, data):
        try:
            self.handle(data)
        except Exception as e:
            log.warning("글 처리 실패: %s", type(e).__name__)

    def parent_of(self, channel_id):
        """channel_id 가 스레드면 부모 채널 id, 아니면 None. MESSAGE_CREATE 에는 부모가 없어 REST 로 한 번 읽는다."""
        cached = self.parents.get(channel_id)
        if cached is not KeyError:
            return cached
        try:
            info = self.api("GET", "/channels/%s" % channel_id)
        except hublib.DiscordError as e:
            if e.status in (403, 404):
                self.parents.put(channel_id, None)
            return None
        is_thread = info.get("type") in hublib.THREAD_TYPES and info.get("parent_id")
        return self.parents.put(channel_id, str(info["parent_id"]) if is_thread else None)

    def starter(self, parent_id, thread_id, guild_id):
        """스레드가 달린 첫 글(스레드와 id 가 같다)을 route 가 받는 모양으로. 읽지 못하면 None."""
        cached = self.starters.get(thread_id)
        if cached is not KeyError:
            return cached
        try:
            first = self.api("GET", "/channels/%s/messages/%s" % (parent_id, thread_id))
        except hublib.DiscordError:
            return None
        return self.starters.put(thread_id, describe(first, guild_id=guild_id, channel_id=parent_id))

    def history(self, thread_id, before):
        lines = []
        for m in self.api("GET", "/channels/%s/messages?limit=%d&before=%s" % (thread_id, HISTORY_LIMIT, before)) or []:
            if m.get("content"):
                lines.append({"who": display_name(m.get("author")), "text": m["content"][:HISTORY_TEXT_LIMIT]})
        lines.reverse()
        return lines

    def handle(self, data):
        channel_id = str(data.get("channel_id"))
        parent = None if channel_id in self.cfg["channels"] else self.parent_of(channel_id)
        msg = describe(data, parent_id=parent)
        first = None
        if parent and parent in self.cfg["channels"]:
            first = self.starter(parent, channel_id, msg["guild_id"])
        routed = hublib.route(msg, self.cfg, first)
        if not routed:
            return
        if routed.get("denied"):
            self.mark(msg, "🔒")
            return
        name = routed["agent_name"]
        history = []
        try:
            if routed["kind"] == "request":
                thread = self.api("POST", "/channels/%s/messages/%s/threads" % (channel_id, msg["message_id"]),
                                  {"name": hublib.thread_name(routed["text"])})
                thread_id = str(thread["id"])
                if not routed["from_owner"]:
                    self.follow(thread_id)
            else:
                thread_id = channel_id
                history = self.history(thread_id, msg["message_id"])
        except (hublib.DiscordError, KeyError, TypeError) as e:
            log.warning("스레드 준비 실패: %s", getattr(e, "status", type(e).__name__))
            self.mark(msg, "⚠️")
            return
        result = hublib.call_webhook(routed["agent"].get("webhook"), hublib.build_body(msg, routed, history))
        if result["ok"]:
            self.mark(msg, "👀")
            log.info("%s → %s (%s)", routed["kind"], name, routed["subject"])
            return
        self.mark(msg, "⚠️")
        reason = result.get("reason") or "HTTP %s" % result.get("status")
        log.warning("webhook 실패 %s: %s", name, reason)
        try:
            self.api("POST", "/channels/%s/messages" % thread_id,
                     {"content": "%s 을(를) 깨우지 못했어요: %s" % (name, reason), "allowed_mentions": NO_MENTIONS})
        except hublib.DiscordError:
            pass

    def follow(self, thread_id):
        """다른 사람이 연 스레드에 주인을 넣는다 — 주인의 채널 목록에 보이게."""
        try:
            self.api("PUT", "/channels/%s/thread-members/%s" % (thread_id, self.cfg["owner_id"]))
        except hublib.DiscordError as e:
            log.warning("스레드에 주인 추가 실패: %s", e.status)

    def mark(self, msg, emoji):
        try:
            self.api("PUT", "/channels/%s/messages/%s/reactions/%s/@me"
                     % (msg["channel_id"], msg["message_id"], urllib.parse.quote(emoji)))
        except hublib.DiscordError:
            pass

    def keep_status(self):
        """상태 채널의 글을 주기마다 고친다. 그 글의 시각이 오래됐으면 이 컴퓨터가 꺼진 것이다."""
        while True:
            try:
                post_status(self.cfg, self.tok)
            except hublib.DiscordError as e:
                log.warning("상태 갱신 실패: %s", e.status)
            except Exception as e:
                log.warning("상태 갱신 실패: %s", type(e).__name__)
            time.sleep(status_seconds())


def post_status(cfg, tok=None):
    """이 허브의 상태 글을 고친다. 아직 없거나 지워졌으면 새로 올리고 기록한다."""
    channel, text = str(cfg["status_channel_id"]), hublib.status_text(cfg, time.time())
    payload = {"content": text, "allowed_mentions": NO_MENTIONS}
    try:
        saved = json.loads(STATUS_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        saved = {}
    if not isinstance(saved, dict):
        saved = {}
    if saved.get("channel") == channel and saved.get("message"):
        try:
            hublib.discord("PATCH", "/channels/%s/messages/%s" % (channel, saved["message"]), payload, tok=tok)
            return
        except hublib.DiscordError as e:
            if e.status != 404:
                raise
    sent = hublib.discord("POST", "/channels/%s/messages" % channel, payload, tok=tok)
    STATUS_FILE.write_text(json.dumps({"channel": channel, "message": sent["id"]}), encoding="utf-8")


def inspect(cfg, tok):
    """처음 돌리기 전에 빠진 것을 찾는다. 항목 목록을 돌려준다: {kind, name, ok, text[, warn]}.

    채널 webhook 관리 권한이 없는 것은 경고다 — 봇 이름 대신 접두어로 답할 수 있어 준비된 것으로 본다.
    서버에 봇이 없으면 그 뒤 항목은 뜻이 없어 거기서 멈춘다.
    """
    items = []

    def add(kind, name, ok, text, warn=False):
        items.append({"kind": kind, "name": name, "ok": ok, "text": text, "warn": warn})

    try:
        me = hublib.discord("GET", "/users/@me", tok=tok)
    except hublib.DiscordError as e:
        add("bot", "", False, "봇 계정 확인 실패 (%s) — 토큰을 다시 저장한다" % e.status)
        return items
    add("bot", str(me.get("username") or ""), True, "봇 계정: %s" % me.get("username"))
    guilds = hublib.guild_ids(cfg)
    for gid in guilds:
        try:
            add("guild", gid, True, "서버: %s" % hublib.discord("GET", "/guilds/%s" % gid, tok=tok).get("name"))
        except hublib.DiscordError as e:
            add("guild", gid, False, "서버 %s 에 봇이 없음 (%s) — 초대 필요" % (gid, e.status))
            return items
    for cid, ch in cfg["channels"].items():
        problems, warn = [], False
        try:
            info = hublib.discord("GET", "/channels/%s" % cid, tok=tok)
            name = info.get("name")
            if str(info.get("guild_id")) not in guilds:
                problems.append("다른 서버의 채널")
            if hublib.channel_hook(cid, tok) is None:
                warn = True
        except hublib.DiscordError as e:
            name = ch.get("name") or "?"
            problems.append("채널을 볼 수 없음 (%s)" % e.status)
        default = "이름으로 부를 때만"
        if ch.get("agent"):
            default = "기본 %s%s" % (ch["agent"], ", 다른 사람 글도 받음" if ch.get("shared") else "")
        notes = problems + (["webhook 관리 권한 없음(봇 이름으로 답하지 못하고 접두어로 답함)"] if warn else [])
        add("channel", cid, not problems, "#%s (%s): %s" % (name, default, "; ".join(notes) or "준비됨"), warn)
    for name, ag in cfg["agents"].items():
        ready = bool(ag.get("webhook"))
        add("agent", name, ready, "@%s: %s" % (name, "준비됨" if ready else "Orca webhook 주소 미설정"))
    if cfg.get("status_channel_id"):
        try:
            hublib.discord("GET", "/channels/%s" % cfg["status_channel_id"], tok=tok)
        except hublib.DiscordError as e:
            add("status", str(cfg["status_channel_id"]), False, "상태 채널을 볼 수 없음 (%s)" % e.status)
    return items


def check(as_json=False):
    """점검 결과를 출력하고 종료 코드를 돌려준다: 0 준비됨, 1 문제 있음, 2 설정·토큰 오류."""
    try:
        cfg = hublib.load_config()
        tok = hublib.token()
    except hublib.ConfigError as e:
        if as_json:
            print(json.dumps({"ok": False, "error": str(e), "items": []}, ensure_ascii=False))
        else:
            print(e, file=sys.stderr)
        return 2
    items = inspect(cfg, tok)
    ok = all(i["ok"] for i in items)
    if as_json:
        out = {"ok": ok, "as": next((i["name"] for i in items if i["kind"] == "bot"), ""), "items": items}
        if not ok:
            out["error"] = next(i["text"] for i in items if not i["ok"])
        print(json.dumps(out, ensure_ascii=False))
    else:
        for i in items:
            print(i["text"])
    return 0 if ok else 1


def run():
    try:
        cfg = hublib.load_config()
        tok = hublib.token()
    except hublib.ConfigError as e:
        print(e, file=sys.stderr)
        return 2
    # 한 컴퓨터에 허브가 둘 뜨면 답이 두 번 나간다 — 잠금을 쥔 프로세스만 듣는다.
    lock = open(str(LOCK_FILE), "a")
    try:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("허브가 이미 돌고 있음 (같은 데이터 폴더의 hub.lock 을 다른 프로세스가 쥐고 있음)", file=sys.stderr)
        return 1
    hub = Hub(cfg, tok)
    return gateway.Gateway(tok, hub.on_message, on_ready=hub.on_ready, log=log).run()


def main(argv):
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    args = argv[1:]
    if args == ["run"]:
        return run()
    if args and args[0] == "check" and args[1:] in ([], ["--json"]):
        return check(as_json=bool(args[1:]))
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
