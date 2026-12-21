"""Public HTTPS relay for Orientir. Workstations pull jobs over outbound HTTPS."""
import argparse
import base64
import hmac
import json
import re
import secrets
import ssl
import threading
import time
import uuid
from collections import OrderedDict
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

HEARTBEAT_TTL = 8
MAX_JPEG = 512 * 1024
LEGACY_MAX_AUDIO = 8 * 16_000 * 2
MAX_AUDIO = 25 * 16_000 * 2
MAX_RESULT = 16_384
CLIENT_TTL = 30
MAX_ACTIVE_CLIENTS = 128
MAX_STATIONS = 12
GUEST_INTERVAL = {False: (0.65, 0.12), True: (2.5, 0.7)}

@dataclass
class Workstation:
    address: str = ""
    seen: float = float("-inf")
    ready: bool = False
    speech: bool = False
    vision: bool = False
    max_audio_bytes: int = LEGACY_MAX_AUDIO
    pending: dict | None = None
    assigned: bool = False
    result: tuple | None = None

    def online(self):
        return self.ready and time.monotonic() - self.seen < HEARTBEAT_TTL

class Broker:
    def __init__(self, config):
        self.stations = {}
        self.changed = threading.Condition()
        self.client_secret = secrets.token_bytes(32)
        self.clients = OrderedDict()
        self.guest_requests = OrderedDict()
        self.guest_next = {False: float("-inf"), True: float("-inf")}
        self.guest_slots = threading.BoundedSemaphore(8)

    def station_request(self, name, address, action, data):
        with self.changed:
            now = time.monotonic()
            for old_name, station in list(self.stations.items()):
                if station.pending is None and now - station.seen >= HEARTBEAT_TTL:
                    del self.stations[old_name]
            station = self.stations.get(name)
            if station is None:
                if action != "heartbeat":
                    return 200, {}
                if len(self.stations) >= MAX_STATIONS:
                    return 429, {"detail": "Достигнут предел подключений станций."}
                station = self.stations[name] = Workstation(address)
            if station.address != address:
                return 409, {"detail": "Имя станции уже используется."}
            return self.worker(station, action, data)

    def note_client(self, address):
        identifier = hmac.digest(self.client_secret, address.encode("ascii"), "sha256").hex()[:16]
        with self.changed:
            self.clients[identifier] = time.monotonic()
            self.clients.move_to_end(identifier)
            if len(self.clients) > MAX_ACTIVE_CLIENTS:
                self.clients.popitem(last=False)
        return identifier

    def health(self):
        with self.changed:
            online = [station for station in self.stations.values() if station.online()]
            if not online:
                return 503, {"detail": "Нет рабочих станций на связи. Повторите позже."}
            speech_limits = [s.max_audio_bytes for s in online if s.speech]
            return 200, {"ok": True, "speech": bool(speech_limits), "relay": True,
                         "max_audio_bytes": max(speech_limits, default=LEGACY_MAX_AUDIO)}

    def dispatch_guest(self, path, media, client):
        limited = (429, {"detail": "Сервис занят. Повторите через несколько секунд."})
        if not self.guest_slots.acquire(blocking=False):
            return limited
        try:
            question = path != "/frame"
            with self.changed:
                now = time.monotonic()
                key = (client, question)
                if now < self.guest_requests.get(key, float("-inf")) or now < self.guest_next[question]:
                    return limited
                per_client, overall = GUEST_INTERVAL[question]
                self.guest_requests[key] = now + per_client
                self.guest_requests.move_to_end(key)
                if len(self.guest_requests) > MAX_ACTIVE_CLIENTS * 2:
                    self.guest_requests.popitem(last=False)
                self.guest_next[question] = now + overall
            return self.dispatch(path, media, client)
        finally:
            self.guest_slots.release()

    def dispatch(self, path, media, client=None):
        audio_bytes = (len(media) - int(path.split("=", 1)[1].split("&", 1)[0])
                       if path.startswith("/ask?") else 0)
        job = {"id": uuid.uuid4().hex, "path": path, "media": base64.b64encode(media).decode()}
        if client:
            job["client"] = client
        tried = set()
        until = time.monotonic() + (3 if path == "/frame" else 43)
        with self.changed:
            while time.monotonic() < until:
                online = [(name, s) for name, s in self.stations.items() if s.online() and name not in tried]
                if audio_bytes > 0:
                    online = [(name, s) for name, s in online if s.speech]
                    if not tried and online and all(s.max_audio_bytes < audio_bytes for _, s in online):
                        return 413, {"detail": "Доступные станции не принимают запись такой длины."}
                    online = [(name, s) for name, s in online if s.max_audio_bytes >= audio_bytes]
                choices = sorted(((name, s) for name, s in online if s.pending is None),
                                 key=lambda item: not item[1].vision)
                if not choices:
                    if not online:
                        break
                    self.changed.wait(min(0.5, max(0, until - time.monotonic())))
                    continue
                name, station = choices[0]
                tried.add(name)
                station.pending = job
                station.assigned = False
                station.result = None
                self.changed.notify_all()
                deadline = min(until, time.monotonic() + (3 if path == "/frame" else 30))
                try:
                    while station.online() and station.result is None and time.monotonic() < deadline:
                        self.changed.wait(min(0.4, max(0, deadline - time.monotonic())))
                    if station.result is not None:
                        status, result = station.result
                        if status < 500 and status != 429:
                            return status, result
                finally:
                    station.pending = station.result = None
                    self.changed.notify_all()
            return 503, {"detail": "Рабочая станция не ответила. Попробуйте ещё раз."}

    def worker(self, station, action, data):
        with self.changed:
            if action == "heartbeat":
                now = station.seen = time.monotonic()
                station.ready = data.get("ready") is True
                station.speech = data.get("speech") is True
                station.vision = data.get("vision") is True
                limit = data.get("max_audio_bytes")
                station.max_audio_bytes = (limit if type(limit) is int
                                           and LEGACY_MAX_AUDIO <= limit <= MAX_AUDIO
                                           else LEGACY_MAX_AUDIO)
                self.changed.notify_all()
                if data.get("monitor") is True:
                    while self.clients and now - next(iter(self.clients.values())) > CLIENT_TTL:
                        self.clients.popitem(last=False)
                    return 200, {"clients": list(reversed(self.clients))}
                return 200, {}
            if action == "result":
                if station.pending and data.get("id") == station.pending["id"]:
                    status = data.get("status")
                    result = data.get("data")
                    if type(status) is not int or not 200 <= status < 600 or not isinstance(result, dict):
                        return 400, {}
                    station.result = status, result
                    self.changed.notify_all()
                    return 200, {"accepted": True}
                return 200, {"accepted": False}
            deadline = time.monotonic() + 12
            while time.monotonic() < deadline:
                if station.online() and station.pending and not station.assigned:
                    station.assigned = True
                    return 200, {"job": station.pending}
                self.changed.wait(max(0, deadline - time.monotonic()))
            return 200, {}

class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 48
    slots = threading.BoundedSemaphore(36)

    def process_request(self, request, client_address):
        if self.slots.acquire(blocking=False):
            try:
                super().process_request(request, client_address)
            except BaseException:
                self.slots.release()
                raise
        else:
            self.shutdown_request(request)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def get_request(self):
        sock, address = super().get_request()
        sock.settimeout(8)
        return sock, address

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def read_body(self, limit):
        size = int(self.headers.get("Content-Length", "0"))
        if not 0 <= size <= limit:
            raise ValueError("body size")
        data = self.rfile.read(size)
        if len(data) != size:
            raise ValueError("incomplete body")
        return data

    def send_json(self, status, data):
        body = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_request(self):
        url = urlsplit(self.path)
        broker = self.server.broker
        worker_path = re.fullmatch(r"/worker/([\w-]{1,40})/(heartbeat|poll|result)", url.path)
        try:
            if self.command == "POST" and worker_path and not url.query:
                name, action = worker_path.groups()
                data = json.loads(self.read_body(MAX_RESULT))
                if not isinstance(data, dict):
                    raise ValueError("invalid body")
                return self.send_json(*broker.station_request(name, self.client_address[0], action, data))
            if self.command == "GET" and url.path == "/health" and not url.query:
                broker.note_client(self.client_address[0])
                return self.send_json(*broker.health())
            if self.command == "POST" and url.path == "/frame" and not url.query:
                body = self.read_body(MAX_JPEG)
                return self.send_json(*broker.dispatch_guest("/frame", body, broker.note_client(self.client_address[0])))
            if self.command == "POST" and url.path == "/ask":
                query = parse_qs(url.query)
                jpeg = query.get("jpeg_bytes", [])
                mode = query.get("mode", [])
                if len(jpeg) != 1 or not re.fullmatch(r"[1-9][0-9]{0,6}", jpeg[0]):
                    raise ValueError("invalid image size")
                if int(jpeg[0]) > MAX_JPEG:
                    raise ValueError("image too large")
                if mode not in ([], ["read"]):
                    raise ValueError("invalid mode")
                path = f"/ask?jpeg_bytes={jpeg[0]}" + ("&mode=read" if mode else "")
                limit = int(jpeg[0]) + MAX_AUDIO
                if int(self.headers.get("Content-Length", "0")) > limit:
                    return self.send_json(413, {"detail": "Слишком большой запрос."})
                body = self.read_body(limit)
                return self.send_json(*broker.dispatch_guest(path, body, broker.note_client(self.client_address[0])))
            self.send_json(404, {"detail": "Нет такого адреса."})
        except (ValueError, UnicodeError):
            self.send_json(400, {"detail": "Некорректный запрос."})
        except OSError:
            pass

    do_GET = handle_request
    do_POST = handle_request

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, help="Legacy optional config (no credentials required)")
    parser.add_argument("--port", type=int, default=8447)
    parser.add_argument("--cert", required=True)
    parser.add_argument("--key", required=True)
    args = parser.parse_args()
    config = json.loads(args.config.read_text(encoding="utf-8")) if args.config else {}
    server = Server(("0.0.0.0", args.port), Handler)
    server.broker = Broker(config)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(args.cert, args.key)
    server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    print(f"Orientir HTTPS relay listening on port {args.port}", flush=True)
    server.serve_forever()

if __name__ == "__main__":
    main()
