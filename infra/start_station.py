"""Start the local backend and its outbound relay worker together."""
import argparse
import json
import msvcrt
import os
import socket
import subprocess
import sys
import threading
from time import monotonic
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]


def vision_models():
    try:
        with urlopen("http://127.0.0.1:1234/api/v1/models", timeout=2) as response:
            return json.load(response)["models"]
    except (OSError, ValueError, KeyError):
        return None


def model_command(args, timeout, stopping):
    if stopping.is_set():
        return False
    with subprocess.Popen(args, creationflags=subprocess.CREATE_NO_WINDOW) as process:
        try:
            deadline = monotonic() + timeout
            while not stopping.wait(0.25):
                result = process.poll()
                if result is not None:
                    if result:
                        raise subprocess.CalledProcessError(result, args)
                    return True
                if monotonic() >= deadline:
                    raise subprocess.TimeoutExpired(args, timeout)
            return False
        finally:
            terminate(process)


def prepare_model(config, stopping):
    models = vision_models()
    if models and any(
        (model.get("capabilities") or {}).get("vision") and model.get("loaded_instances")
        for model in models
    ):
        return
    cli = Path.home() / ".lmstudio" / "bin" / "lms.exe"
    if not cli.is_file():
        print("CLI LM Studio не найден. Если модель не запущена, доступен режим YOLO.")
        return
    try:
        if models is None:
            if not model_command(
                [str(cli), "server", "start", "--bind", "127.0.0.1", "--port", "1234"],
                30, stopping,
            ):
                return
        model = config.get("model", "qwen3-vl-4b-instruct")
        if model:
            model_command(
                [str(cli), "load", model, "--context-length", "4096",
                 "--parallel", "1", "--gpu", "max", "-y"],
                180, stopping,
            )
    except (OSError, subprocess.SubprocessError):
        print("LM Studio не готова. Если модель не запущена, доступен режим YOLO.")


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
    backend_env.update(ORIENTIR_LOCAL_CODE=config["local_code"])
    backend_env.setdefault("OMP_NUM_THREADS", "2")
    backend_env.setdefault("MKL_NUM_THREADS", "2")
    children = []
    model_thread = threading.Thread(target=prepare_model, args=(config, stopping), daemon=True)
    try:
        print("Запускаю рабочую станцию.", flush=True)
        children.append(subprocess.Popen(
            [sys.executable, "-u", "server.py", "--host", "127.0.0.1",
             "--port", str(local.port), "--vlm", "auto"],
            cwd=ROOT, env=backend_env, stdin=subprocess.DEVNULL,
        ))
        worker_args = [sys.executable, "-u", "infra/worker.py", "--config", str(config_path)]
        if monitor:
            worker_args.append("--monitor")
        children.append(subprocess.Popen(
            worker_args, cwd=ROOT, stdin=subprocess.DEVNULL,
        ))
        model_thread.start()
        while all(process.poll() is None for process in children):
            if stopping.wait(0.25):
                return 0
        print("Обработчик или соединение остановилось. Проверьте сообщения выше.")
        return 1
    finally:
        stopping.set()
        for process in reversed(children):
            terminate(process)
        if model_thread.ident is not None:
            model_thread.join(timeout=3)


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
