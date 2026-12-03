"""Connect a local Orientir server to the public relay with outbound HTTPS only."""
import argparse
import base64
import json
import re
import ssl
import sys
import threading
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, ProxyHandler, Request, build_opener

EVENT_PREFIX = "ORIENTIR_EVENT "

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

class Workstation:
    def __init__(self, config, monitor=None):
        self.config = config
        self.relay = config["relay"].rstrip("/")
        self.local = config["local"].rstrip("/")
        host = urlsplit(self.local)
        if (host.scheme != "http" or host.hostname not in {"127.0.0.1", "::1"}
                or host.username or host.path or host.query or host.fragment):
            raise ValueError("The workstation backend must use loopback HTTP")
        public = urlsplit(self.relay)
        if (public.scheme != "https" or not public.hostname or public.username
                or public.path or public.query or public.fragment):
            raise ValueError("The relay must use HTTPS")
        if not re.fullmatch(r"[\w-]{1,40}", config["name"]):
            raise ValueError("Invalid workstation name")
        if sys.platform == "win32":
            import truststore

            tls = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        else:
            tls = ssl.create_default_context()
        self.relay_client = build_opener(ProxyHandler({}), NoRedirect(), HTTPSHandler(context=tls))
        self.local_client = build_opener(ProxyHandler({}), NoRedirect())
        self.stop = threading.Event()
        self.monitor = monitor

    def event(self, kind, **fields):
        if self.monitor:
            self.monitor(dict(kind=kind, **fields))

    def remote(self, action, data, timeout=6):
        request = Request(
            f"{self.relay}/worker/{self.config['name']}/{action}",
            json.dumps(data).encode(),
            {"Authorization": f"Bearer {self.config['token']}", "Content-Type": "application/json"},
        )
        with self.relay_client.open(request, timeout=timeout) as response:
            return json.loads(response.read(3_600_000))

    def backend(self, path, body=None, timeout=2):
        request = Request(
            self.local + path,
            body,
            {"X-Orientir-Code": self.config["local_code"], "Content-Type": "application/octet-stream"},
        )
        try:
            response = self.local_client.open(request, timeout=timeout)
        except HTTPError as error:
            response = error
        with response:
            return response.status, json.loads(response.read(16_384))

    def heartbeat(self):
        previous = None
        while not self.stop.is_set():
            ready = speech = vision = False
            max_audio_bytes = None
            clients = problem = model = None
            try:
                status, health = self.backend("/health")
                ready = status == 200 and health.get("ok") is True
                speech = ready and health.get("speech") is True
                max_audio_bytes = health.get("max_audio_bytes")
                vision = ready and health.get("vision_ready") is True
                model = health.get("vision_model") if vision else None
            except (OSError, ValueError):
                pass
            try:
                payload = {"ready": ready, "speech": speech, "vision": vision}
                if type(max_audio_bytes) is int:
                    payload["max_audio_bytes"] = max_audio_bytes
                if self.monitor:
                    payload["monitor"] = True
                reply = self.remote("heartbeat", payload)
                clients = reply.get("clients")
                state = (True, ready)
            except HTTPError as error:
                state = (False, ready)
                problem = f"HTTP {error.code}"
                error.close()
            except (OSError, ValueError):
                state = (False, ready)
            if state != previous:
                print(f"relay={'online' if state[0] else 'offline'} backend={'ready' if ready else 'unavailable'}", flush=True)
                previous = state
            self.event("state", relay=state[0], backend=ready, speech=speech,
                       vision=vision, model=model, clients=clients, problem=problem)
            self.stop.wait(2)

    def run(self):
        task = threading.Thread(target=self.heartbeat, daemon=True)
        task.start()
        try:
            while not self.stop.is_set():
                try:
                    job = self.remote("poll", {}, timeout=17).get("job")
                    if not job:
                        continue
                    path = job["path"]
                    if path != "/frame" and not re.fullmatch(r"/ask\?jpeg_bytes=[0-9]{1,7}(&mode=read)?", path):
                        raise ValueError("Unsupported job path")
                    self.handle_job(job, path)
                except (OSError, ValueError, KeyError):
                    self.stop.wait(1)
        finally:
            self.stop.set()

    def handle_job(self, job, path):
        frame = path == "/frame"
        started = time.monotonic()
        status, data = 503, {"detail": "Локальная обработка прервалась."}
        jpeg_size = audio_size = 0
        outcome = "offline"
        client = job.get("client")
        if not isinstance(client, str) or not re.fullmatch(r"[a-f0-9]{16}", client):
            client = None
        self.event("started", frame=frame)
        try:
            body = base64.b64decode(job["media"], validate=True)
            jpeg_size = len(body) if frame else int(path.split("=", 1)[1].split("&", 1)[0])
            jpeg_size = min(jpeg_size, len(body))
            audio_size = len(body) - jpeg_size
            status, data = self.backend(path, body, 26)
        except (OSError, ValueError, KeyError):
            pass
        try:
            reply = self.remote("result", {"id": job["id"], "status": status, "data": data})
            outcome = "expired" if reply.get("accepted") is False else "relay"
        finally:
            if self.monitor:
                labels = {item["label"] for item in data.get("detections", [])}
                self.event("finished", frame=frame, reading=path.endswith("&mode=read"),
                           client=client, status=status, outcome=outcome,
                           elapsed_ms=round((time.monotonic() - started) * 1000),
                           jpeg_size=jpeg_size, audio_size=audio_size,
                           source=data.get("source"), labels=sorted(labels),
                           transcript=str(data.get("transcript", ""))[:600],
                           response=str(data.get("text", data.get("detail", "")))[:1600])

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--monitor", action="store_true")
    args = parser.parse_args()
    publish_lock = threading.Lock()

    def publish(event):
        with publish_lock:
            sys.stdout.write(EVENT_PREFIX + json.dumps(event, ensure_ascii=False) + "\n")
            sys.stdout.flush()

    worker = Workstation(json.loads(args.config.read_text(encoding="utf-8")),
                         monitor=publish if args.monitor else None)
    try:
        worker.run()
    except KeyboardInterrupt:
        pass

if __name__ == "__main__":
    main()
