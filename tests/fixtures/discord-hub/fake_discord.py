"""테스트용 가짜 Discord: Gateway(WebSocket) + REST + 에이전트 webhook 수신기. 표준 라이브러리만 쓴다.

    fake_discord.py --dir <폴더> --gateway-port G --http-port H [--heartbeat-ms 200]

<폴더> 안의 파일:
  rules.json     응답 규칙(요청마다 다시 읽는다). {"METHOD /경로": 응답 | [응답, ...]}.
                 응답은 {status, body, headers, delay}. 목록이면 차례로 쓰고 마지막 것이 남는다.
                 규칙이 없으면 기본 응답(아래 default_reply).
  http.jsonl     받은 REST·webhook 요청: {method, path, auth, body}
  gateway.jsonl  Gateway 연결·프레임: {conn, event, ...}

제어(기록하지 않음): POST /_ctl/dispatch {t, d} · /_ctl/send <payload> · /_ctl/fragment <payload> ·
/_ctl/close {code} · /_ctl/drop · /_ctl/ack {on}
"""
import argparse
import base64
import hashlib
import json
import os
import socket
import struct
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
LOCK = threading.Lock()
# Gateway 스레드(heartbeat ACK)와 제어 요청 스레드가 같은 소켓에 쓴다. 조각 메시지 사이에 다른 데이터 프레임이 끼지 않게 송신을 묶는다.
SEND_LOCK = threading.RLock()
STATE = {"conn": 0, "sock": None, "seq": 0, "ack": True, "used": {}, "ids": 9000}
ARGS = None


def record(name, entry):
    with LOCK:
        with open(os.path.join(ARGS.dir, name), "a", encoding="utf-8") as f:
            f.write(json.dumps(entry, ensure_ascii=False) + "\n")


def frame(opcode, payload, fin=True):
    head = bytes([(0x80 if fin else 0) | opcode])
    size = len(payload)
    if size < 126:
        head += bytes([size])
    elif size < 65536:
        head += bytes([126]) + struct.pack(">H", size)
    else:
        head += bytes([127]) + struct.pack(">Q", size)
    return head + payload


def send_json(sock, payload):
    with SEND_LOCK:
        sock.sendall(frame(1, json.dumps(payload).encode("utf-8")))


def dispatch(sock, kind, data):
    STATE["seq"] += 1
    send_json(sock, {"op": 0, "t": kind, "s": STATE["seq"], "d": data})


def read_exact(sock, count):
    out = b""
    while len(out) < count:
        data = sock.recv(count - len(out))
        if not data:
            raise ConnectionError("closed")
        out += data
    return out


def serve_gateway(sock):
    with LOCK:
        STATE["conn"] += 1
        conn = STATE["conn"]
    try:
        head = b""
        while b"\r\n\r\n" not in head:
            data = sock.recv(4096)
            if not data:
                return
            head += data
        lines = head.decode("latin-1").split("\r\n")
        key = next(ln.split(":", 1)[1].strip() for ln in lines if ln.lower().startswith("sec-websocket-key:"))
        accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
        sock.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      "Sec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
        record("gateway.jsonl", {"conn": conn, "event": "open", "target": lines[0].split(" ")[1]})
        STATE["sock"] = sock
        send_json(sock, {"op": 10, "d": {"heartbeat_interval": ARGS.heartbeat_ms}})
        while True:
            first, second = read_exact(sock, 2)
            size = second & 0x7F
            if size == 126:
                size = struct.unpack(">H", read_exact(sock, 2))[0]
            elif size == 127:
                size = struct.unpack(">Q", read_exact(sock, 8))[0]
            masked = bool(second & 0x80)
            mask = read_exact(sock, 4) if masked else b"\0\0\0\0"
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(read_exact(sock, size)))
            opcode = first & 0x0F
            if opcode == 8:
                code = struct.unpack(">H", payload[:2])[0] if len(payload) >= 2 else 0
                record("gateway.jsonl", {"conn": conn, "event": "close", "code": code, "masked": masked})
                return
            if opcode != 1:
                record("gateway.jsonl", {"conn": conn, "event": "control", "opcode": opcode, "masked": masked,
                                         "text": payload.decode("utf-8", "replace")})
                continue
            event = json.loads(payload.decode("utf-8"))
            record("gateway.jsonl", {"conn": conn, "event": "frame", "op": event.get("op"), "d": event.get("d"), "masked": masked})
            if event.get("op") == 1 and STATE["ack"]:
                send_json(sock, {"op": 11})
            elif event.get("op") == 2:
                dispatch(sock, "READY", {"session_id": "sess-%d" % conn,
                                         "resume_gateway_url": "ws://127.0.0.1:%d/resume" % ARGS.gateway_port})
            elif event.get("op") == 6:
                dispatch(sock, "RESUMED", {})
    except (ConnectionError, OSError, StopIteration, ValueError):
        record("gateway.jsonl", {"conn": conn, "event": "lost"})
    finally:
        if STATE["sock"] is sock:
            STATE["sock"] = None
        try:
            sock.close()
        except OSError:
            pass


def gateway_loop():
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", ARGS.gateway_port))
    server.listen(8)
    while True:
        sock, _ = server.accept()
        threading.Thread(target=serve_gateway, args=(sock,), daemon=True).start()


def default_reply(method, path):
    bare = path.split("?")[0]
    if method == "GET" and bare == "/users/@me":
        return {"body": {"id": "1", "username": "hubbot"}}
    if method == "POST" and bare.endswith("/threads"):
        return {"body": {"id": bare.split("/")[4]}}
    if method == "PUT":
        return {"status": 204}
    if method in ("POST", "PATCH") and (bare.endswith("/messages") or "/messages/" in bare or bare.startswith("/webhooks/")):
        with LOCK:
            STATE["ids"] += 1
            return {"body": {"id": str(STATE["ids"])}}
    if method == "POST" and bare.startswith("/hook/"):
        return {"body": {}}
    return {"status": 404, "body": {"message": "Unknown"}}


def pick_reply(method, path):
    try:
        with open(os.path.join(ARGS.dir, "rules.json"), encoding="utf-8") as f:
            rules = json.load(f)
    except (OSError, ValueError):
        rules = {}
    for key in ("%s %s" % (method, path), "%s %s" % (method, path.split("?")[0])):
        if key in rules:
            rule = rules[key]
            if isinstance(rule, list):
                with LOCK:
                    index = STATE["used"].get(key, 0)
                    STATE["used"][key] = index + 1
                rule = rule[min(index, len(rule) - 1)]
            return rule
    return default_reply(method, path)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *args):
        pass

    def reply(self, status, body=None, headers=None):
        raw = b"" if body is None else json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        for name, value in (headers or {}).items():
            self.send_header(name, str(value))
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def control(self, path, body):
        sock = STATE["sock"]
        if path == "/_ctl/ack":
            STATE["ack"] = bool(body.get("on"))
            return self.reply(200, {})
        if sock is None:
            return self.reply(409, {"error": "no gateway connection"})
        if path == "/_ctl/dispatch":
            dispatch(sock, body["t"], body["d"])
        elif path == "/_ctl/send":
            send_json(sock, body)
        elif path == "/_ctl/fragment":
            STATE["seq"] += 1
            raw = json.dumps(dict(body, op=0, s=STATE["seq"])).encode("utf-8")
            half = len(raw) // 2
            with SEND_LOCK:
                sock.sendall(frame(1, raw[:half], fin=False))
                sock.sendall(frame(9, b"ping-mid"))
                time.sleep(0.05)
                sock.sendall(frame(0, raw[half:]))
        elif path == "/_ctl/close":
            sock.sendall(frame(8, struct.pack(">H", int(body["code"]))))
            sock.close()
        elif path == "/_ctl/drop":
            sock.close()
        else:
            return self.reply(404, {})
        return self.reply(200, {})

    def handle_any(self):
        size = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(size).decode("utf-8") if size else ""
        try:
            body = json.loads(raw) if raw else None
        except ValueError:
            body = raw
        if self.path.startswith("/_ctl/"):
            return self.control(self.path, body or {})
        record("http.jsonl", {"method": self.command, "path": self.path, "auth": self.headers.get("Authorization"), "body": body})
        rule = pick_reply(self.command, self.path)
        if rule.get("delay"):
            time.sleep(rule["delay"])
        self.reply(rule.get("status", 200), rule.get("body"), rule.get("headers"))

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


def main():
    global ARGS
    p = argparse.ArgumentParser()
    p.add_argument("--dir", required=True)
    p.add_argument("--gateway-port", type=int, required=True)
    p.add_argument("--http-port", type=int, required=True)
    p.add_argument("--heartbeat-ms", type=int, default=200)
    ARGS = p.parse_args()
    threading.Thread(target=gateway_loop, daemon=True).start()
    ThreadingHTTPServer(("127.0.0.1", ARGS.http_port), Handler).serve_forever()


if __name__ == "__main__":
    main()
