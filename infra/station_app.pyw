"""Local Windows control panel for the Orientir workstation."""

import argparse
from collections import deque
from ctypes import windll
from datetime import datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
import tkinter as tk
from tkinter import ttk

from worker import EVENT_PREFIX
from start_station import DEFAULT_VISION


ROOT = Path(__file__).resolve().parents[1]
WINDOW_ICON = Path(__file__).resolve().with_name("orientir.ico")
MAX_ROWS = 100
BLUE = "#0A2944"
INK = "#122538"
MUTED = "#405970"
SURFACE = "#F0F4F7"
MODEL_OPTIONS = {
    "YOLO (без модели описания)": None,
    "Qwen3-VL 2B · лёгкая": "qwen3-vl-2b-instruct",
    "Qwen3-VL 4B · рекомендуемая": DEFAULT_VISION,
    "Qwen3-VL 8B · мощный ПК": "qwen3-vl-8b-instruct",
    "Qwen3-VL 32B · большая память": "qwen3-vl-32b-instruct",
}


class StationWindow:
    def __init__(self, root, config):
        self.root = root
        self.config = config
        self.process = None
        self.closing = False
        self.events = deque(maxlen=256)
        self.request_details = {}
        self.logs = deque(maxlen=30)
        self.show_text = tk.BooleanVar(value=False)
        self.frame_count = 0
        self.question_count = 0
        self.active = False

        root.title("Ориентир Плюс — рабочая станция")
        if WINDOW_ICON.is_file():
            root.iconbitmap(default=str(WINDOW_ICON))
        root.geometry("1050x720")
        root.minsize(770, 600)
        root.configure(background=SURFACE)
        root.protocol("WM_DELETE_WINDOW", self.close)

        style = ttk.Style(root)
        style.theme_use("clam")
        style.configure("TFrame", background=SURFACE)
        style.configure("TLabel", font=("Segoe UI", 11), background=SURFACE, foreground=INK)
        style.configure("TButton", font=("Segoe UI", 10), padding=(13, 8))
        style.configure("TCheckbutton", font=("Segoe UI", 10), background=SURFACE, foreground=INK)
        style.configure("Treeview", font=("Segoe UI", 10), rowheight=29)
        style.configure("Treeview.Heading", font=("Segoe UI Semibold", 10))

        header = tk.Frame(root, background=BLUE, padx=23, pady=17)
        header.pack(fill="x")
        tk.Label(header, text="Ориентир Плюс", background=BLUE, foreground="white",
                 font=("Segoe UI Semibold", 20)).pack(anchor="w")
        tk.Label(header, text="Рабочая станция", background=BLUE, foreground="#BCEBF4",
                 font=("Segoe UI", 11)).pack(anchor="w")

        content = ttk.Frame(root, padding=(21, 13, 21, 16))
        content.pack(fill="both", expand=True)
        toolbar = ttk.Frame(content)
        toolbar.pack(fill="x", pady=(0, 12))
        self.start_button = ttk.Button(toolbar, text="Запустить", command=self.start)
        self.start_button.pack(side="left")
        self.stop_button = ttk.Button(toolbar, text="Остановить", command=self.stop, state="disabled")
        self.stop_button.pack(side="left", padx=7)
        ttk.Checkbutton(toolbar, text="Показывать текст запросов и ответов", variable=self.show_text,
                        command=self.text_preference).pack(side="right")

        model_row = ttk.Frame(content)
        model_row.pack(fill="x", pady=(0, 10))
        ttk.Label(model_row, text="Модель кадра").pack(side="left")
        selected = DEFAULT_VISION
        if config.is_file():
            try:
                selected = json.loads(config.read_text(encoding="utf-8")).get("model", DEFAULT_VISION)
            except (OSError, ValueError):
                pass
        choices = MODEL_OPTIONS.copy()
        if isinstance(selected, str) and selected not in choices.values():
            choices[selected] = selected
        self.model_options = choices
        self.model_choice = tk.StringVar(value=next(
            (label for label, value in choices.items() if value == selected),
            "Qwen3-VL 4B · рекомендуемая",
        ))
        self.model_picker = ttk.Combobox(model_row, textvariable=self.model_choice,
                                         values=list(choices), state="readonly", width=35)
        self.model_picker.pack(side="left", padx=10)
        ttk.Label(model_row, text="Скачивание при запуске · смена после остановки").pack(side="left")

        tiles = ttk.Frame(content)
        tiles.pack(fill="x")
        self.states = {}
        for col, (key, label) in enumerate((("backend", "Обработчик"), ("relay", "HTTPS-релэй"),
                                           ("speech", "Русская речь"), ("vision", "Модель кадра"))):
            tiles.columnconfigure(col, weight=1, uniform="state")
            tile = tk.Frame(tiles, background="white", highlightthickness=1, highlightbackground="#C5D3DE",
                            padx=12, pady=9)
            tile.grid(row=0, column=col, sticky="nsew", padx=(0, 8 if col < 3 else 0))
            tk.Label(tile, text=label, background="white", foreground=MUTED,
                     font=("Segoe UI", 10)).pack(anchor="w")
            self.states[key] = tk.Label(tile, text="Остановлено", background="white", foreground=INK,
                                       font=("Segoe UI Semibold", 11), anchor="w", wraplength=165)
            self.states[key].pack(fill="x")

        self.connection = ttk.Label(content, text="Клиенты за 30 с · —", wraplength=720)
        self.connection.pack(anchor="w", pady=(13, 5))
        self.counters = ttk.Label(content, text="Кадры: 0   Запросы: 0")
        self.counters.pack(anchor="w", pady=(0, 8))

        tabs = ttk.Notebook(content)
        tabs.pack(fill="both", expand=True)
        requests = ttk.Frame(tabs, padding=8)
        diagnostics = ttk.Frame(tabs, padding=8)
        tabs.add(requests, text="Запросы")
        tabs.add(diagnostics, text="Диагностика")
        columns = ("time", "type", "client", "sizes", "status", "duration")
        self.table = ttk.Treeview(requests, columns=columns, show="headings", height=6, selectmode="browse")
        for key, label, width in zip(columns, ("Время", "Запрос", "Клиент", "Кадр / звук", "Передача", "Время, мс"),
                                      (80, 140, 78, 125, 240, 95)):
            self.table.heading(key, text=label)
            self.table.column(key, width=width, minwidth=58, stretch=key in {"type", "status"})
        scroll = ttk.Scrollbar(requests, command=self.table.yview)
        self.table.configure(yscrollcommand=scroll.set)
        scroll.pack(side="right", fill="y")
        self.table.pack(fill="both", expand=True)
        self.table.bind("<<TreeviewSelect>>", self.detail)
        self.details = self.text_box(requests, 5)
        self.set_text(self.details, "Выберите запрос, чтобы посмотреть результат.")
        self.diagnostics = self.text_box(diagnostics, 10)
        self.notice = ttk.Label(content, text="Станция остановлена.", wraplength=720)
        self.notice.pack(fill="x", pady=(7, 0))

        self.root.after(120, self.update_events)

    @staticmethod
    def text_box(parent, height):
        output = tk.Text(parent, height=height, wrap="word", background="white", foreground=INK,
                         font=("Segoe UI", 11), padx=8, pady=6, state="disabled")
        output.pack(fill="both", expand=True, pady=(5, 0))
        return output

    @staticmethod
    def set_text(widget, value):
        widget.configure(state="normal")
        widget.delete("1.0", "end")
        widget.insert("1.0", value)
        widget.configure(state="disabled")

    def start(self):
        if self.process:
            return
        if not self.config.is_file():
            self.notice.configure(text="Запустите setup-orientir.cmd для настройки станции.")
            return
        try:
            config = json.loads(self.config.read_text(encoding="utf-8"))
            for legacy_field in ("token", "name", "local_code"):
                config.pop(legacy_field, None)
            config["model"] = self.model_options[self.model_choice.get()]
            pending = self.config.with_name(self.config.name + ".model.tmp")
            pending.write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            pending.replace(self.config)
        except (OSError, ValueError, KeyError) as error:
            self.notice.configure(text=f"Не удалось сохранить выбор модели: {error}")
            return
        python = Path(sys.executable).with_name("python.exe")
        env = dict(os.environ, PYTHONUTF8="1", PYTHONUNBUFFERED="1")
        try:
            self.process = subprocess.Popen(
                [str(python), "-u", "-B", str(ROOT / "infra" / "start_station.py"),
                 "--config", str(self.config), "--monitor"],
                cwd=ROOT, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
                creationflags=subprocess.CREATE_NO_WINDOW,
            )
        except OSError as error:
            self.notice.configure(text=f"Не удалось запустить станцию. {error}")
            return
        self.start_button.configure(state="disabled")
        self.model_picker.configure(state="disabled")
        self.stop_button.configure(state="normal")
        for status in self.states.values():
            status.configure(text="Запуск…")
        self.notice.configure(text="Запускаю обработчик, релэй и модель кадра.")
        threading.Thread(target=self.read_events, args=(self.process,), daemon=True).start()

    def read_events(self, process):
        with process.stdout:
            for line in process.stdout:
                line = line.strip()
                if line.startswith(EVENT_PREFIX):
                    try:
                        self.events.append(json.loads(line[len(EVENT_PREFIX):]))
                    except ValueError:
                        continue
                elif line:
                    self.events.append({"kind": "log", "text": line[:400]})
        self.events.append({"kind": "exit", "status": process.wait()})

    def stop(self):
        if self.process and not self.process.stdin.closed:
            self.stop_button.configure(state="disabled")
            self.notice.configure(text="Останавливаю процессы и выгружаю модель…")
            self.process.stdin.close()

    def close(self):
        self.closing = True
        if self.process:
            self.stop()
        else:
            self.root.destroy()

    def update_events(self):
        while self.events:
            event = self.events.popleft()
            kind = event["kind"]
            if kind == "state":
                self.update_state(event)
            elif kind == "started":
                self.active = True
            elif kind == "finished":
                self.active = False
                self.add_request(event)
            elif kind == "log":
                self.logs.append(event["text"])
                self.set_text(self.diagnostics, "\n".join(self.logs))
            elif kind == "exit":
                if self.process and not self.process.stdin.closed:
                    self.process.stdin.close()
                self.process = None
                if self.closing:
                    self.root.destroy()
                    return
                self.active = False
                self.start_button.configure(state="normal")
                self.model_picker.configure(state="readonly")
                self.stop_button.configure(state="disabled")
                for status in self.states.values():
                    status.configure(text="Остановлено")
                self.connection.configure(text="Клиенты за 30 с · —")
                text = "Станция остановлена." if event["status"] == 0 else "Станция завершилась. Проверьте вкладку «Диагностика»."
                self.notice.configure(text=text)
        self.counters.configure(text=f"Кадры: {self.frame_count}   Запросы: {self.question_count}"
                                + ("   ·   Обработка запроса" if self.active else ""))
        self.root.after(120, self.update_events)

    def update_state(self, event):
        self.states["backend"].configure(text="Готов" if event["backend"] else "Запускается")
        self.states["relay"].configure(text="На связи" if event["relay"] else event["problem"] or "Нет связи")
        self.states["speech"].configure(text="GigaAM готова" if event["speech"] else "Ожидание")
        self.states["vision"].configure(text=(event.get("model") or "Модель готова") if event["vision"] else "Режим YOLO")
        clients = event.get("clients")
        if isinstance(clients, list):
            excerpt = ", ".join(value[:6] for value in clients[:8]) if clients else ""
            self.connection.configure(text=f"Клиенты за 30 с · {len(clients)}" + (f"   {excerpt}" if excerpt else ""))
        else:
            text = "релэй этой версии не передаёт список" if event["relay"] else "нет связи с релэем"
            self.connection.configure(text=f"Клиенты за 30 с · {text}")
        if self.process and not self.process.stdin.closed:
            if event["backend"] and event["relay"]:
                notice = "Станция принимает запросы."
            elif event["problem"] in {"HTTP 401", "HTTP 403"}:
                notice = "Релэй отклонил подключение. Проверьте версию сервера."
            else:
                notice = "Ожидание готовности локального обработчика и релэя."
            self.notice.configure(text=notice)

    def add_request(self, event):
        if event["frame"]:
            self.frame_count += 1
        else:
            self.question_count += 1
        if event["frame"] and event["outcome"] == "relay" and event["status"] < 300:
            return
        kind = ("Кадр" if event["frame"] else "Чтение текста" if event["reading"] else
                "Голосовой вопрос" if event["audio_size"] else "Описание кадра")
        delivery = {"relay": "Передан релэю", "expired": "Запрос устарел", "offline": "Релэй не принял"}[event["outcome"]]
        iid = self.table.insert("", 0, values=(
            datetime.now().strftime("%H:%M:%S"), kind, (event["client"] or "—")[:6],
            f"{event['jpeg_size'] / 1024:.0f} / {event['audio_size'] / 1024:.0f} КБ",
            f"{delivery} · HTTP {event['status']}", event["elapsed_ms"],
        ))
        self.request_details[iid] = {
            "source": event["source"], "labels": event["labels"],
            "transcript": event["transcript"] if self.show_text.get() else "",
            "response": event["response"] if self.show_text.get() or event["status"] >= 400 else "",
        }
        rows = self.table.get_children()
        if len(rows) > MAX_ROWS:
            self.request_details.pop(rows[-1], None)
            self.table.delete(rows[-1])

    def detail(self, _event=None):
        rows = self.table.selection()
        event = self.request_details.get(rows[0]) if rows else None
        if event is None:
            self.set_text(self.details, "Выберите запрос, чтобы посмотреть результат.")
            return
        parts = []
        if event["source"]:
            parts.append("Обработчик: " + {"vlm": "модель кадра", "detector": "YOLO"}.get(event["source"], event["source"]))
        if event["labels"]:
            parts.append("Объекты: " + ", ".join(event["labels"]))
        if event["transcript"]:
            parts.append("Вопрос: " + event["transcript"])
        if event["response"]:
            parts.append("Ответ: " + event["response"])
        self.set_text(self.details, "\n\n".join(parts) or "Текст для этого запроса не сохранён.")

    def text_preference(self):
        if not self.show_text.get():
            for event in self.request_details.values():
                event["transcript"] = event["response"] = ""
            self.detail()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, default=ROOT / "infra" / "worker.local.json")
    args = parser.parse_args()
    windll.shell32.SetCurrentProcessExplicitAppUserModelID("Orientir.Plus.Station")
    root = tk.Tk()
    app = StationWindow(root, args.config.resolve())
    root.after_idle(app.start)
    root.mainloop()


if __name__ == "__main__":
    main()
