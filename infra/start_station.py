"""Start the local backend and its outbound relay worker together."""
import argparse
from hashlib import sha256
import json
import msvcrt
import os
from pathlib import Path
import re
import socket
import shutil
import subprocess
import sys
import threading
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_VISION = "qwen3-vl-4b-instruct"
VISION_MODELS = {
    f"qwen3-vl-{size}b-instruct": f"lmstudio-community/Qwen3-VL-{size}B-Instruct-GGUF"
    for size in (2, 4, 8, 32)
}


class StationVision:
    """Track the model instance loaded for this workstation and its local API."""

    def __init__(self, config_path, model):
        if model is not None and not isinstance(model, str):
            raise ValueError("Укажите имя модели LM Studio или null в поле model.")
        self.cli = Path(shutil.which("lms.exe") or Path.home() / ".lmstudio" / "bin" / "lms.exe")
        self.model = model
        self.identifier = ""
        if model:
            label = re.sub(r"[^a-zA-Z0-9_-]", "-", model.rsplit("/", 1)[-1])[:38]
            digest = sha256(f"{os.path.normcase(config_path)}\0{model}".encode("utf-8")).hexdigest()[:10]
            self.identifier = f"{label}-orientir-{digest}"
        self.started_api = False
        self.requested_model = False

    def command(self, *args, timeout=10):
        return subprocess.check_output(
            [str(self.cli), *args], stdin=subprocess.DEVNULL, stderr=subprocess.STDOUT,
            encoding="utf-8", errors="replace", timeout=timeout,
            creationflags=subprocess.CREATE_NO_WINDOW,
        )

    def server_status(self):
        return json.loads(self.command("server", "status", "--json", "--quiet"))

    def instances(self):
        return {entry["identifier"] for entry in json.loads(self.command("ps", "--json"))}

    def available_model(self):
        models = json.loads(self.command("ls", "--json"))
        for model in models:
            key = model.get("modelKey", "")
            if (key.lower().rsplit("/", 1)[-1] == self.model.lower()
                    and model.get("vision") is True):
                return key
        return None

    def download(self, stopping):
        repository = VISION_MODELS[self.model]
        print(f"Скачиваю {repository} (Q4_K_M) с Hugging Face. Это может занять время.", flush=True)
        home = Path.home() / ".lmstudio"
        settings = home / "settings.json"
        model_dir = home / "models"
        if settings.is_file():
            configured = json.loads(settings.read_text(encoding="utf-8")).get("downloadsFolder")
            if configured:
                model_dir = Path(configured)
        destination = model_dir / repository
        destination.mkdir(parents=True, exist_ok=True)
        label = repository.rsplit("/", 1)[-1].removesuffix("-GGUF")
        for filename in (f"mmproj-{label}-F16.gguf", f"{label}-Q4_K_M.gguf"):
            if stopping.is_set():
                return False
            target = destination / filename
            if target.is_file():
                continue
            pending = target.with_suffix(".gguf.part")
            process = subprocess.Popen(
                ["curl.exe", "--disable", "--fail", "--location", "--proto", "=https",
                 "--proto-redir", "=https", "--connect-timeout", "20", "--continue-at", "-",
                 "--output", str(pending), f"https://huggingface.co/{repository}/resolve/main/{filename}"],
                stdin=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW,
            )
            try:
                while process.poll() is None:
                    if stopping.wait(0.5):
                        return False
                if process.returncode:
                    raise subprocess.CalledProcessError(process.returncode, process.args)
                pending.replace(target)
            finally:
                terminate(process)
        return not stopping.is_set()

    def prepare(self, stopping):
        if not self.model or stopping.is_set():
            return
        if not self.cli.is_file():
            print("CLI LM Studio не найден. Доступен режим YOLO.", flush=True)
            return
        try:
            status = self.server_status()
            if stopping.is_set():
                return
            if status["running"]:
                if status["port"] != 1234:
                    print("LM Studio работает на другом порту. Доступен режим YOLO.", flush=True)
                    return
            else:
                self.started_api = True
                self.command("server", "start", "--bind", "127.0.0.1", "--port", "1234", timeout=30)
            if stopping.is_set():
                return
            loaded = self.instances()
            if stopping.is_set():
                return
            self.requested_model = True
            if self.identifier not in loaded:
                model = self.model
                if self.model in VISION_MODELS:
                    model = self.available_model()
                    if not model:
                        if not self.download(stopping):
                            return
                        for _ in range(10):
                            model = self.available_model()
                            if model or stopping.wait(1):
                                break
                    if not model:
                        raise ValueError("Downloaded vision model is unavailable")
                if stopping.is_set():
                    return
                print(f"Загружаю модель {self.model}.", flush=True)
                self.command("load", model, "--identifier", self.identifier, "--context-length", "4096",
                             "--parallel", "1", "-y", timeout=180)
            print(f"Модель {self.model} готова.", flush=True)
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
            detail = str(error)
            if isinstance(error, subprocess.CalledProcessError) and error.output:
                detail = error.output.strip().splitlines()[-1]
            print(f"LM Studio не готова ({type(error).__name__}): {detail}. Доступен режим YOLO.", flush=True)

    def close(self):
        if not (self.requested_model or self.started_api):
            return True
        try:
            loaded = self.instances()
            if self.requested_model and self.identifier in loaded:
                self.command("unload", self.identifier, timeout=25)
                loaded = self.instances()
                if self.identifier in loaded:
                    print(f"LM Studio всё ещё показывает модель {self.model} как загруженную.", flush=True)
                    return False
                print(f"Модель {self.model} выгружена из памяти.", flush=True)
            if self.started_api and not loaded:
                status = self.server_status()
                if status["running"] and status["port"] == 1234:
                    self.command("server", "stop", timeout=15)
                    print("Локальный API LM Studio остановлен.", flush=True)
            return True
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
            print(f"Не удалось освободить ресурсы LM Studio ({type(error).__name__}). Проверьте LM Studio.", flush=True)
            return False


def terminate(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=7)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def start(config_path, monitor, stopping):
    config = json.loads(config_path.read_text(encoding="utf-8"))
    upstream = urlsplit(config["relay"])
    local = urlsplit(config["local"])
    if (upstream.scheme != "https" or not upstream.hostname or upstream.username
            or upstream.path not in ("", "/") or upstream.query or upstream.fragment):
        raise ValueError("Для relay нужен адрес HTTPS.")
    if (local.scheme != "http" or local.hostname != "127.0.0.1" or not local.port
            or local.username or local.path not in ("", "/") or local.query or local.fragment):
        raise ValueError("Локальный обработчик должен слушать http://127.0.0.1:порт.")
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        probe.bind(("127.0.0.1", local.port))
    backend_env = os.environ.copy()
    backend_env.setdefault("OMP_NUM_THREADS", "2")
    backend_env.setdefault("MKL_NUM_THREADS", "2")
    children = []
    vision = StationVision(config_path, config.get("model", DEFAULT_VISION))
    model_thread = threading.Thread(target=vision.prepare, args=(stopping,))
    result = 0
    try:
        print("Запускаю рабочую станцию.", flush=True)
        children.append(subprocess.Popen(
            [sys.executable, "-u", "server.py", "--host", "127.0.0.1",
             "--port", str(local.port), "--vlm", vision.identifier],
            cwd=ROOT, env=backend_env, stdin=subprocess.DEVNULL,
        ))
        worker_args = [sys.executable, "-u", "infra/worker.py", "--config", str(config_path)]
        if monitor:
            worker_args.append("--monitor")
        children.append(subprocess.Popen(
            worker_args, cwd=ROOT, stdin=subprocess.DEVNULL,
        ))
        model_thread.start()
        while not stopping.wait(0.25):
            if any(process.poll() is not None for process in children):
                print("Обработчик или соединение остановилось. Проверьте сообщения выше.", flush=True)
                result = 1
                break
    except KeyboardInterrupt:
        pass
    finally:
        stopping.set()
        try:
            for process in reversed(children):
                terminate(process)
        finally:
            if model_thread.ident is not None:
                model_thread.join()
            if not vision.close():
                result = 1
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, default=ROOT / "infra" / "worker.local.json")
    parser.add_argument("--monitor", action="store_true")
    args = parser.parse_args()
    config_path = args.config.resolve()
    stopping = threading.Event()

    def stop_on_input_closed():
        try:
            os.read(sys.stdin.fileno(), 1)
        finally:
            stopping.set()

    if args.monitor:
        threading.Thread(target=stop_on_input_closed, daemon=True).start()
    try:
        if not config_path.is_file():
            print(f"Нет конфигурации станции: {config_path}.")
            return 1
        with config_path.with_suffix(".lock").open("ab+") as lock:
            if lock.tell() == 0:
                lock.write(b"0")
                lock.flush()
            lock.seek(0)
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError:
                print("Эта рабочая станция уже запущена.")
                return 0
            return start(config_path, args.monitor, stopping)
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError, KeyError) as error:
        print(f"Не удалось запустить рабочую станцию: {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
