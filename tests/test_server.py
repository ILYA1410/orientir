import json
import os
from pathlib import Path
import shutil
import socket
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic, sleep
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import wave

import cv2
import numpy as np
import uvicorn

from server import MAX_AUDIO, MAX_JPEG, ROOT, VisionModel, create_app
from speech import DEFAULT_MODEL, SpeechUnavailable


class FixedRecognizer:
    def __init__(self, text="Что находится передо мной?", error=None):
        self.text = text
        self.error = error

    def transcribe(self, pcm):
        if self.error:
            raise self.error
        return self.text


class SpeechStartupTest(unittest.IsolatedAsyncioTestCase):
    async def test_failed_model_load_leaves_image_detector_available(self):
        app = create_app(ROOT / "yolov8n.onnx", code="12345678")
        with patch("server.SpeechRecognizer", autospec=True, side_effect=RuntimeError("missing weights")):
            with self.assertLogs("uvicorn.error", level="WARNING") as logs:
                async with app.router.lifespan_context(app):
                    self.assertIsNone(app.state.asr)
                    self.assertIsNotNone(app.state.detector)
        self.assertIn("missing weights", " ".join(logs.output))

    async def test_detector_can_load_from_unicode_project_path(self):
        with TemporaryDirectory(prefix="Ориентир ") as directory:
            model = Path(directory) / "yolov8n.onnx"
            shutil.copyfile(ROOT / model.name, model)
            app = create_app(model, code="12345678")
            async with app.router.lifespan_context(app):
                self.assertIsNotNone(app.state.detector)


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.real_asr = os.environ.get("ORIENTIR_TEST_REAL_ASR") == "1"
        cls.app = create_app(ROOT / "yolov8n.onnx", DEFAULT_MODEL if cls.real_asr else None,
                             code="12345678")
        cls.server = uvicorn.Server(uvicorn.Config(cls.app, log_level="error", ws="none"))
        cls.listener = socket.socket()
        cls.listener.bind(("127.0.0.1", 0))
        cls.base = f"http://127.0.0.1:{cls.listener.getsockname()[1]}"
        cls.thread = Thread(target=cls.server.run, kwargs={"sockets": [cls.listener]}, daemon=True)
        cls.thread.start()
        until = monotonic() + (120 if cls.real_asr else 10)
        while not cls.server.started:
            if monotonic() >= until or not cls.thread.is_alive():
                raise RuntimeError("Test server failed to start")
            sleep(0.02)
        _, frame = cv2.imencode(".jpg", np.zeros((480, 640, 3), np.uint8))
        cls.blank = frame.tobytes()

    @classmethod
    def tearDownClass(cls):
        cls.server.should_exit = True
        cls.thread.join(timeout=5)
        cls.listener.close()

    def request(self, path, body=None, code="12345678", timeout=6):
        request = Request(self.base + path, data=body, headers={"X-Orientir-Code": code})
        try:
            with urlopen(request, timeout=timeout) as response:
                return response.status, json.load(response)
        except HTTPError as error:
            with error:
                return error.code, json.load(error)

    def test_pairing_and_payload_limits(self):
        self.assertEqual(self.request("/health", code="00000000")[0], 401)
        self.assertEqual(self.request("/health")[0], 200)
        self.assertEqual(self.request("/frame", b"x" * (MAX_JPEG + 1))[0], 413)
        self.assertEqual(self.request("/frame", b"invalid")[0], 422)
        self.assertEqual(self.request("/ask?jpeg_bytes=0", b"")[0], 422)

    def test_blank_image_never_claims_a_clear_path(self):
        self.assertEqual(self.request("/frame", self.blank), (200, {"detections": []}))
        status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank)
        self.assertEqual(status, 200)
        self.assertEqual(value["source"], "detector")
        self.assertIn("не распознал", value["text"])

    def test_ask_rejects_incomplete_frame_and_partial_audio_sample(self):
        status, _ = self.request(f"/ask?jpeg_bytes={len(self.blank) + 1}", self.blank)
        self.assertEqual(status, 422)
        status, _ = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank + b"\0")
        self.assertEqual(status, 422)

    def test_ask_accepts_advertised_audio_limit_and_rejects_more(self):
        path = f"/ask?jpeg_bytes={len(self.blank)}"
        pcm = b"\0\1" * (MAX_AUDIO // 2)
        with patch.object(self.app.state, "asr", FixedRecognizer()):
            self.assertEqual(self.request("/health")[1]["max_audio_bytes"], len(pcm))
            self.assertEqual(self.request(path, self.blank + pcm)[0], 200)
            self.assertEqual(self.request(path, self.blank + pcm + b"\0\1")[0], 413)

    def test_real_objects_in_example_image(self):
        path = ROOT / ".toolchain" / "bus.jpg"
        if not path.is_file():
            self.skipTest("Optional Ultralytics example image is unavailable")
        status, value = self.request("/frame", path.read_bytes())
        self.assertEqual(status, 200)
        self.assertTrue({"человек", "автобус"} <= {item["label"] for item in value["detections"]})

    def test_russian_audio(self):
        if not self.real_asr:
            self.skipTest("Set ORIENTIR_TEST_REAL_ASR=1 for actual GigaAM inference")
        path = ROOT / ".toolchain" / "question-ru.wav"
        self.assertTrue(path.is_file(), "Russian audio fixture is required")
        self.assertTrue(self.request("/health")[1]["speech"], "GigaAM did not load")
        with wave.open(str(path), "rb") as file:
            self.assertEqual((file.getnchannels(), file.getsampwidth(), file.getframerate()), (1, 2, 16000))
            pcm = file.readframes(file.getnframes())
        status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank + pcm,
                                     timeout=50)
        self.assertEqual(status, 200, value)
        self.assertIn("передо мной", value["transcript"].lower())
        self.assertEqual(value["text"], "На снимке не распознал знакомых объектов.")

    def test_audio_question_returns_recognized_text(self):
        with patch.object(self.app.state, "asr", FixedRecognizer()):
            status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}",
                                         self.blank + b"\0\1" * 2400)
        self.assertEqual(status, 200)
        self.assertEqual(value["transcript"], "Что находится передо мной?")
        self.assertEqual(value["source"], "detector")

    def test_unavailable_speech_preserves_image_only_mode(self):
        with patch.object(self.app.state, "asr", None):
            self.assertFalse(self.request("/health")[1]["speech"])
            self.assertEqual(self.request(f"/ask?jpeg_bytes={len(self.blank)}",
                                           self.blank + b"\0\1" * 2400)[0], 503)
            self.assertEqual(self.request(f"/ask?jpeg_bytes={len(self.blank)}",
                                           self.blank)[0], 200)

    def test_silence_asks_user_to_repeat(self):
        with patch.object(self.app.state, "asr", FixedRecognizer(text="")):
            status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}",
                                         self.blank + b"\0\0" * 2400)
        self.assertEqual(status, 422)
        self.assertIn("Не удалось разобрать речь", value["detail"])

    def test_inference_failure_has_readable_error(self):
        with patch.object(self.app.state, "asr", FixedRecognizer(error=SpeechUnavailable())):
            status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}",
                                         self.blank + b"\0\1" * 2400)
        self.assertEqual(status, 503)
        self.assertIn("Попробуйте ещё раз", value["detail"])

    def test_invalid_audio_has_readable_error(self):
        with patch.object(self.app.state, "asr", FixedRecognizer(error=ValueError())):
            status, _ = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank + b"\0\1")
        self.assertEqual(status, 422)

    def test_vision_answers_even_when_yolo_finds_nothing(self):
        with patch.object(self.app.state, "vision", VisionModel("auto")):
            with patch("server.VisionModel.resolve", autospec=True, return_value=("vision-id", False)):
                with patch("server.describe_with_vlm", autospec=True,
                           return_value="На столе лежит книга."):
                    status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank)
        self.assertEqual(status, 200)
        self.assertEqual(value["source"], "vlm")
        self.assertEqual(value["text"], "На столе лежит книга.")

    def test_non_jpeg_does_not_reach_vision_model(self):
        invalid = b"not an image"
        with patch.object(self.app.state, "vision", VisionModel("auto")):
            with patch("server.VisionModel.resolve", autospec=True, return_value=("vision-id", False)):
                with patch("server.describe_with_vlm", autospec=True) as describe:
                    self.assertEqual(self.request(f"/ask?jpeg_bytes={len(invalid)}", invalid)[0], 422)
                    describe.assert_not_called()

    def test_failed_vision_falls_back_to_detector(self):
        with patch.object(self.app.state, "vision", VisionModel("auto")):
            with patch("server.VisionModel.resolve", autospec=True, return_value=("vision-id", False)):
                with patch("server.describe_with_vlm", autospec=True, side_effect=TimeoutError()):
                    status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank)
        self.assertEqual(status, 200)
        self.assertEqual(value["source"], "detector")
        self.assertIn("Модель описания недоступна", value["text"])

    def test_unloaded_vision_uses_detector(self):
        with patch.object(self.app.state, "vision", VisionModel("auto")):
            with patch("server.VisionModel.resolve", autospec=True, return_value=None):
                status, value = self.request(f"/ask?jpeg_bytes={len(self.blank)}", self.blank)
        self.assertEqual(status, 200)
        self.assertEqual(value["source"], "detector")

    def test_automatic_yolo_speech_is_muted_only_while_vision_is_ready(self):
        detection = {"label": "человек", "position": "в центре", "confidence": 0.9}
        with patch.object(self.app.state, "vision", VisionModel("auto")):
            with patch.object(self.app.state.detector, "detect", autospec=True, return_value=[detection]):
                with patch("server.VisionModel.resolve", autospec=True,
                           return_value=("vision-id", False)):
                    self.assertEqual(self.request("/frame", self.blank)[1]["detections"], [])
                with patch("server.VisionModel.resolve", autospec=True, return_value=None):
                    self.assertEqual(self.request("/frame", self.blank)[1]["detections"], [detection])
