"""Prepare a Windows workstation and start it using the existing launcher."""

import argparse
from getpass import getpass
from hashlib import sha256
import json
import msvcrt
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
from tempfile import NamedTemporaryFile


ROOT = Path(__file__).resolve().parents[1]
REQUIREMENTS = ROOT / "requirements.txt"
CONFIG = ROOT / "infra" / "worker.local.json"
RELAY = "https://orientir.ishakuswww.site:8447"
CPU_INDEX = "https://download.pytorch.org/whl/cpu"
PYPI = "https://pypi.org/simple"


def run(*args, env=None):
    subprocess.run(args, cwd=ROOT, check=True, env=env)


def git_path():
    found = shutil.which("git.exe")
    if found:
        return Path(found)
    for key, subdir in (("LOCALAPPDATA", "Programs/Git"), ("ProgramFiles", "Git")):
        if key in os.environ:
            candidate = Path(os.environ[key]) / subdir / "cmd" / "git.exe"
            if candidate.is_file():
                return candidate
    return None


def prepare_git():
    git = git_path()
    if not git:
        winget = shutil.which("winget.exe")
        if winget:
            print("Устанавливаю Git для Windows.", flush=True)
            run(winget, "install", "--id", "Git.Git", "--exact", "--source", "winget", "--scope", "user")
            git = git_path()
    if not git:
        raise ValueError("Установите Git для Windows с https://git-scm.com/download/win и повторите запуск.")
    os.environ["PATH"] = str(git.parent) + os.pathsep + os.environ.get("PATH", "")


def prepare_environment(directory):
    python = directory / "Scripts" / "python.exe"
    installed = directory / ".orientir-requirements"
    digest = sha256(REQUIREMENTS.read_bytes()).hexdigest()
    print("Проверяю окружение рабочей станции.", flush=True)
    if not python.is_file():
        run(sys.executable, "-m", "venv", str(directory))
    run(str(python), "-c", "import sys; assert (3, 10) <= sys.version_info[:2] <= (3, 12) and sys.maxsize > 2**32")
    if installed.is_file() and installed.read_text(encoding="ascii") == digest:
        return python

    prepare_git()
    print("Устанавливаю зависимости. При первом запуске это может занять несколько минут.", flush=True)
    pip = (str(python), "-m", "pip", "--disable-pip-version-check")
    env = os.environ.copy()
    env["PIP_CONFIG_FILE"] = os.devnull
    env.pop("PIP_EXTRA_INDEX_URL", None)
    run(*pip, "install", "--index-url", PYPI, "pip>=24.2", env=env)
    cpu_packages = [line.strip() for line in REQUIREMENTS.read_text(encoding="utf-8").splitlines()
                    if line.startswith(("torch==", "torchaudio=="))]
    run(*pip, "install", "--index-url", CPU_INDEX, *[package + "+cpu" for package in cpu_packages], env=env)
    run(*pip, "install", "--index-url", PYPI, "-r", str(REQUIREMENTS), env=env)
    run(*pip, "check", env=env)
    installed.write_text(digest, encoding="ascii")
    return python


def configure_station():
    if CONFIG.is_file():
        return
    print("Введите имя и токен станции, которые выдал оператор релэя.")
    name = input("Имя станции: ").strip()
    token = getpass("Токен станции: ").strip()
    if not re.fullmatch(r"[\w-]{1,40}", name) or not token:
        raise ValueError("Введите выданный токен и имя станции до 40 символов из букв, цифр, дефисов или подчёркиваний.")
    config = {
        "relay": RELAY,
        "name": name,
        "token": token,
        "local": "http://127.0.0.1:18765",
        "local_code": f"{secrets.randbelow(100_000_000):08d}",
    }
    payload = json.dumps(config, ensure_ascii=False, indent=2) + "\n"
    with NamedTemporaryFile(dir=CONFIG.parent, prefix=CONFIG.name + ".", suffix=".tmp",
                            mode="w", encoding="utf-8", delete=False) as file:
        pending = Path(file.name)
        try:
            file.write(payload)
            file.close()
            pending.rename(CONFIG)
        except FileExistsError:
            pass  # A simultaneous setup has already written its configuration.
        finally:
            pending.unlink(missing_ok=True)
    print("Конфигурация станции сохранена.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--venv", type=Path, default=ROOT / ".venv")
    parser.add_argument("--install-only", action="store_true")
    args = parser.parse_args()
    try:
        directory = args.venv.resolve()
        directory.mkdir(parents=True, exist_ok=True)
        with (directory / ".orientir-setup.lock").open("a+b") as lock:
            lock.seek(0)
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError:
                raise ValueError("Установка в эту папку уже запущена.") from None
            if not args.install_only:
                configure_station()
            python = prepare_environment(directory)
        if args.install_only:
            print("Окружение рабочей станции готово.")
            return 0
        subprocess.Popen([str(python.with_name("pythonw.exe")), "-B", "infra/station_app.pyw"], cwd=ROOT)
        return 0
    except (EOFError, KeyboardInterrupt):
        print("Установка остановлена.")
        return 1
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Не удалось подготовить рабочую станцию: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
