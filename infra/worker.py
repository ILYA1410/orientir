"""Connect a local Orientir server to the public relay with outbound HTTPS only."""
import argparse
import base64
import json
import re
import ssl
import sys
import threading
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, ProxyHandler, Request, build_opener

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

class Workstation:
    def __init__(self, config):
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
            try:
                status, health = self.backend("/health")
                ready = status == 200 and health.get("ok") is True
                speech = ready and health.get("speech") is True
                vision = ready and health.get("vision_ready") is True
            except (OSError, ValueError):
                pass
            try:
                self.remote("heartbeat", {"ready": ready, "speech": speech, "vision": vision})
                state = (True, ready)
            except (OSError, ValueError):
                state = (False, ready)
            if state != previous:
                print(f"relay={'online' if state[0] else 'offline'} backend={'ready' if ready else 'unavailable'}", flush=True)
                previous = state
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
                    try:
                        status, data = self.backend(path, base64.b64decode(job["media"], validate=True), 26)
                    except (OSError, ValueError):
                        status, data = 503, {"detail": "Локальная обработка прервалась."}
                    self.remote("result", {"id": job["id"], "status": status, "data": data})
                except (OSError, ValueError, KeyError):
                    self.stop.wait(1)
        finally:
            self.stop.set()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, required=True)
    args = parser.parse_args()
    worker = Workstation(json.loads(args.config.read_text(encoding="utf-8")))
    try:
        worker.run()
    except KeyboardInterrupt:
        pass

if __name__ == "__main__":
    main()
