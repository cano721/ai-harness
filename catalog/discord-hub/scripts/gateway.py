"""Discord Gateway 클라이언트: 표준 라이브러리(socket·ssl)로 만든 RFC 6455 WebSocket 과 Gateway 세션.

외부 패키지(discord.py)를 쓰지 않으려고 직접 구현한다. 허브가 쓰는 만큼만 한다:
- WebSocket: 클라이언트 핸드셰이크, 클라이언트 프레임 마스킹, 조각(continuation) 프레임 합치기,
  ping 에 pong 으로 답하기, close 코드 읽기. 확장(압축)은 협상하지 않는다.
- Gateway: HELLO → IDENTIFY, heartbeat 와 ACK 확인, RESUME·재연결(지수 백오프), dispatch 는
  MESSAGE_CREATE 만 넘긴다.

한 스레드가 소켓을 읽고 heartbeat 를 보낸다. 받은 글의 처리는 부르는 쪽(hub.py)이 다른 스레드로 넘겨
heartbeat 를 막지 않는다.

테스트 이음매(env): HM_DISCORD_HUB_GATEWAY_URL, HM_DISCORD_HUB_BACKOFF_SECONDS, HM_DISCORD_HUB_BACKOFF_MAX_SECONDS.
ws:// 는 로컬 주소(127.0.0.1·localhost)에만 붙는다 — 토큰이 평문으로 나가지 않게.
"""
import base64
import hashlib
import json
import os
import random
import select
import socket
import ssl
import struct
import time
import urllib.parse

DEFAULT_URL = "wss://gateway.discord.gg/?v=10&encoding=json"
INTENTS = (1 << 0) | (1 << 9) | (1 << 15)  # GUILDS | GUILD_MESSAGES | MESSAGE_CONTENT = 33281
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
OP_CONT, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG = 0x0, 0x1, 0x2, 0x8, 0x9, 0xA
MAX_MESSAGE_BYTES = 16 * 1024 * 1024
IO_TIMEOUT = 30
# 다시 붙어도 같은 이유로 닫히는 close 코드: 토큰 오류, 샤드·API 버전·intents 오류
FATAL_CLOSE = {4004: "봇 토큰이 틀림", 4010: "샤드 설정 오류", 4011: "샤딩 필요", 4012: "API 버전 오류",
               4013: "intents 값 오류", 4014: "허용되지 않은 intents — Developer Portal 에서 Message Content Intent 를 켠다"}
# 세션을 이어 갈 수 없는 close 코드: 새로 IDENTIFY 한다
FRESH_CLOSE = (4007, 4009)


class WebSocketError(Exception):
    pass


class Closed(WebSocketError):
    def __init__(self, code, reason=""):
        super().__init__("closed %s" % code)
        self.code, self.reason = code, reason


class Fatal(Exception):
    """재시도해도 소용없는 종료. 사유에 토큰을 싣지 않는다."""


def gateway_url():
    return os.environ.get("HM_DISCORD_HUB_GATEWAY_URL") or DEFAULT_URL


def with_query(url):
    """resume_gateway_url 에는 쿼리가 없다 — 버전과 인코딩을 붙인다."""
    parts = urllib.parse.urlsplit(url)
    if parts.query:
        return url
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, parts.path or "/", "v=10&encoding=json", ""))


class WebSocket:
    """클라이언트 쪽 WebSocket 연결 하나."""

    def __init__(self, url, timeout=IO_TIMEOUT):
        parts = urllib.parse.urlsplit(url)
        host = parts.hostname or ""
        if parts.scheme not in ("wss", "ws"):
            raise WebSocketError("wss 주소가 아님")
        if parts.scheme == "ws" and host not in ("127.0.0.1", "localhost"):
            raise WebSocketError("ws:// 는 로컬 주소만 허용")
        port = parts.port or (443 if parts.scheme == "wss" else 80)
        raw = socket.create_connection((host, port), timeout=timeout)
        try:
            self.sock = ssl.create_default_context().wrap_socket(raw, server_hostname=host) if parts.scheme == "wss" else raw
        except Exception:
            raw.close()
            raise
        self.sock.settimeout(timeout)
        self.buffer = b""
        try:
            self.handshake(host, port, (parts.path or "/") + ("?" + parts.query if parts.query else ""))
        except Exception:
            self.sock.close()
            raise

    def handshake(self, host, port, target):
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        request = ("GET %s HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (target, host, port, key))
        self.sock.sendall(request.encode("ascii"))
        while b"\r\n\r\n" not in self.buffer:
            data = self.sock.recv(4096)
            if not data:
                raise WebSocketError("핸드셰이크 중 끊김")
            self.buffer += data
            if len(self.buffer) > 65536:
                raise WebSocketError("핸드셰이크 응답이 너무 김")
        head, self.buffer = self.buffer.split(b"\r\n\r\n", 1)
        lines = head.decode("latin-1").split("\r\n")
        status = lines[0].split(" ")
        if len(status) < 2 or status[1] != "101":
            raise WebSocketError("핸드셰이크 거부: %s" % (status[1] if len(status) > 1 else "?"))
        headers = {}
        for line in lines[1:]:
            name, _, value = line.partition(":")
            headers[name.strip().lower()] = value.strip()
        want = base64.b64encode(hashlib.sha1((key + WS_GUID).encode("ascii")).digest()).decode("ascii")
        if headers.get("sec-websocket-accept") != want:
            raise WebSocketError("핸드셰이크 응답 키 불일치")

    def read_exact(self, count):
        while len(self.buffer) < count:
            data = self.sock.recv(max(4096, count - len(self.buffer)))
            if not data:
                raise Closed(1006, "연결 끊김")
            self.buffer += data
        out, self.buffer = self.buffer[:count], self.buffer[count:]
        return out

    def readable(self, timeout):
        """timeout 초 안에 읽을 것이 생기면 True. 프레임을 읽기 시작하기 전에만 부른다."""
        if self.buffer or (hasattr(self.sock, "pending") and self.sock.pending()):
            return True
        ready, _, _ = select.select([self.sock], [], [], max(0.0, timeout))
        return bool(ready)

    def send_frame(self, opcode, payload=b""):
        """프레임 하나를 보낸다. 클라이언트 프레임은 언제나 마스킹한다(RFC 6455 5.3)."""
        head = bytes([0x80 | opcode])
        size = len(payload)
        if size < 126:
            head += bytes([0x80 | size])
        elif size < 65536:
            head += bytes([0x80 | 126]) + struct.pack(">H", size)
        else:
            head += bytes([0x80 | 127]) + struct.pack(">Q", size)
        mask = os.urandom(4)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(head + mask + masked)

    def send_text(self, text):
        self.send_frame(OP_TEXT, text.encode("utf-8"))

    def read_frame(self):
        first, second = self.read_exact(2)
        size = second & 0x7F
        if size == 126:
            size = struct.unpack(">H", self.read_exact(2))[0]
        elif size == 127:
            size = struct.unpack(">Q", self.read_exact(8))[0]
        if size > MAX_MESSAGE_BYTES:
            raise WebSocketError("프레임이 너무 큼")
        mask = self.read_exact(4) if second & 0x80 else None
        payload = self.read_exact(size)
        if mask:
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        return bool(first & 0x80), first & 0x0F, payload

    def recv(self):
        """다음 메시지(글) 하나. 조각을 합치고, ping 에 답하고, close 면 Closed 를 낸다."""
        parts, total = None, 0
        while True:
            fin, opcode, payload = self.read_frame()
            if opcode == OP_PING:
                self.send_frame(OP_PONG, payload)
                continue
            if opcode == OP_PONG:
                continue
            if opcode == OP_CLOSE:
                code = struct.unpack(">H", payload[:2])[0] if len(payload) >= 2 else 1005
                raise Closed(code, payload[2:].decode("utf-8", "replace"))
            if opcode in (OP_TEXT, OP_BINARY):
                parts, total = [payload], len(payload)
            elif opcode == OP_CONT and parts is not None:
                parts.append(payload)
                total += len(payload)
            else:
                raise WebSocketError("순서가 맞지 않는 프레임")
            if total > MAX_MESSAGE_BYTES:
                raise WebSocketError("메시지가 너무 큼")
            if fin:
                return b"".join(parts).decode("utf-8")

    def close(self, code=1000):
        """close 프레임을 보내고 닫는다. 1000·1001 이 아닌 코드로 닫아야 Discord 가 세션을 살려 둔다."""
        try:
            self.send_frame(OP_CLOSE, struct.pack(">H", code))
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass


class Reconnect(Exception):
    """이 연결을 버리고 다시 붙는다. resume 이 False 면 새로 IDENTIFY 한다."""

    def __init__(self, why, resume=True):
        super().__init__(why)
        self.resume = resume


class Gateway:
    """Gateway 세션. run() 은 재시도해도 소용없는 종료(Fatal)에서만 돌아온다."""

    def __init__(self, token, on_message, on_ready=None, log=None, url=None):
        self.token, self.on_message, self.on_ready, self.log = token, on_message, on_ready, log
        self.url = url or gateway_url()
        self.session_id = self.resume_url = self.seq = None
        self.backoff_start = float(os.environ.get("HM_DISCORD_HUB_BACKOFF_SECONDS") or 1)
        self.backoff_max = float(os.environ.get("HM_DISCORD_HUB_BACKOFF_MAX_SECONDS") or 60)
        self.backoff = self.backoff_start

    def info(self, text, *args):
        if self.log:
            self.log.info(text, *args)

    def run(self):
        """끊기면 백오프 뒤 다시 붙는다. Fatal 사유를 로그에 남기고 1 을 돌려준다."""
        while True:
            try:
                self.session()
            except Fatal as e:
                if self.log:
                    self.log.error("Gateway 종료(재시도하지 않음): %s", e)
                return 1
            except Reconnect as e:
                why, resume = str(e), e.resume
            except Closed as e:
                if e.code in FATAL_CLOSE:
                    if self.log:
                        self.log.error("Gateway 종료(재시도하지 않음): close %s — %s", e.code, FATAL_CLOSE[e.code])
                    return 1
                why, resume = "close %s" % e.code, e.code not in FRESH_CLOSE
            except (OSError, WebSocketError, ValueError) as e:
                why, resume = type(e).__name__, True
            if not resume:
                self.session_id = self.resume_url = self.seq = None
            self.info("Gateway 재연결: %s (%.1f초 뒤, %s)", why, self.backoff, "RESUME" if self.session_id else "IDENTIFY")
            time.sleep(self.backoff)
            self.backoff = min(self.backoff * 2, self.backoff_max)

    def send(self, ws, op, d):
        ws.send_text(json.dumps({"op": op, "d": d}))

    def session(self):
        """연결 하나: HELLO → IDENTIFY 또는 RESUME → heartbeat 를 지키며 dispatch 를 읽는다."""
        resuming = bool(self.session_id and self.resume_url)
        ws = WebSocket(with_query(self.resume_url) if resuming else self.url)
        code = 4000  # 이어 갈 수 있게 1000 이 아닌 코드로 닫는다
        try:
            hello = json.loads(ws.recv())
            if hello.get("op") != 10:
                raise WebSocketError("HELLO 가 아님")
            interval = hello["d"]["heartbeat_interval"] / 1000.0
            if resuming:
                self.send(ws, 6, {"token": self.token, "session_id": self.session_id, "seq": self.seq})
            else:
                self.send(ws, 2, {"token": self.token, "intents": INTENTS,
                                  "properties": {"os": "python", "browser": "ai-harness-discord-hub", "device": "ai-harness-discord-hub"}})
            acked = True
            beat_at = time.monotonic() + interval * random.random()
            while True:
                wait = beat_at - time.monotonic()
                if wait <= 0:
                    if not acked:
                        raise Reconnect("heartbeat ACK 없음")
                    self.send(ws, 1, self.seq)
                    acked, beat_at = False, time.monotonic() + interval
                    continue
                if not ws.readable(wait):
                    continue
                event = json.loads(ws.recv())
                op = event.get("op")
                if op == 0:
                    self.seq = event.get("s", self.seq)
                    self.dispatch(event.get("t"), event.get("d") or {})
                elif op == 1:
                    self.send(ws, 1, self.seq)
                elif op == 7:
                    raise Reconnect("서버가 재연결 요청(op 7)")
                elif op == 9:
                    raise Reconnect("세션 무효(op 9)", resume=bool(event.get("d")))
                elif op == 11:
                    acked = True
        except Closed:
            code = None
            raise
        finally:
            if code is None:
                try:
                    ws.sock.close()
                except Exception:
                    pass
            else:
                ws.close(code)

    def dispatch(self, kind, data):
        if kind == "READY":
            self.session_id, self.resume_url = data.get("session_id"), data.get("resume_gateway_url")
            self.backoff = self.backoff_start
            self.info("Gateway 연결됨")
            if self.on_ready:
                self.on_ready(data)
        elif kind == "RESUMED":
            self.backoff = self.backoff_start
            self.info("Gateway 세션 이어 감")
        elif kind == "MESSAGE_CREATE":
            self.on_message(data)
