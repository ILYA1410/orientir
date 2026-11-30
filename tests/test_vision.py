import base64
import json
import unittest
from unittest.mock import patch

from server import VisionModel, describe_with_vlm


def model(vision=True, loaded=True, reasoning=None):
    return {
        "type": "llm",
        "key": "qwen/vision-model",
        "capabilities": {"vision": vision, "reasoning": reasoning},
        "loaded_instances": [{"id": "loaded-vision"}] if loaded else [],
    }


class VisionDiscoveryTest(unittest.TestCase):
    def resolve(self, models, requested="auto"):
        with patch("server.build_opener", autospec=True) as build:
            build.return_value.open.return_value.__enter__.return_value.read.return_value = json.dumps(
                {"models": models}
            ).encode()
            return VisionModel(requested).resolve()

    def test_auto_selects_loaded_vision_among_text_and_unloaded_models(self):
        self.assertEqual(
            self.resolve([model(vision=False), model(loaded=False), model()]),
            ("loaded-vision", False),
        )

    def test_text_only_or_unloaded_models_are_not_ready(self):
        self.assertIsNone(self.resolve([model(vision=False), model(loaded=False)]))

    def test_explicit_model_key_and_loaded_alias_are_supported(self):
        for requested in ("qwen/vision-model", "loaded-vision"):
            with self.subTest(requested=requested):
                self.assertEqual(
                    self.resolve([model()], requested), ("loaded-vision", False)
                )
        self.assertIsNone(self.resolve([model()], "another-model"))

    def test_reasoning_off_requires_advertised_support(self):
        self.assertEqual(
            self.resolve([model(reasoning={"allowed_options": ["off", "on"]})]),
            ("loaded-vision", True),
        )
        self.assertEqual(
            self.resolve([model(reasoning={"allowed_options": ["on"]})]),
            ("loaded-vision", False),
        )

    def test_offline_studio_returns_unavailable(self):
        with patch("server.build_opener", autospec=True) as build:
            build.return_value.open.side_effect = ConnectionRefusedError()
            self.assertIsNone(VisionModel("auto").resolve())

    def test_failed_inference_temporarily_restores_fallback(self):
        vision = VisionModel("auto")
        with patch("server.build_opener", autospec=True) as build:
            build.return_value.open.return_value.__enter__.return_value.read.return_value = json.dumps(
                {"models": [model()]}
            ).encode()
            self.assertEqual(vision.resolve(), ("loaded-vision", False))
            self.assertEqual(vision.resolve(), ("loaded-vision", False))
            self.assertEqual(build.return_value.open.call_count, 1)
            vision.mark_failed()
            self.assertIsNone(vision.resolve())
            self.assertEqual(build.return_value.open.call_count, 1)


class VisionRequestTest(unittest.TestCase):
    def test_image_and_question_are_sent_without_unsupported_reasoning_parameter(self):
        with patch("server.build_opener", autospec=True) as build:
            build.return_value.open.return_value.__enter__.return_value.read.return_value = json.dumps(
                {"output": [{"type": "message", "content": "На столе книга."}]}
            ).encode()
            text = describe_with_vlm("loaded-vision", b"jpeg-fixture", "Что на столе?")
            request = build.return_value.open.call_args.args[0]
            payload = json.loads(request.data)
        self.assertEqual(text, "На столе книга.")
        self.assertEqual(payload["model"], "loaded-vision")
        self.assertNotIn("reasoning", payload)
        self.assertFalse(payload["store"])
        self.assertEqual(payload["input"][0]["content"], "Что на столе?")
        self.assertEqual(
            base64.b64decode(payload["input"][1]["data_url"].split(",")[1]),
            b"jpeg-fixture",
        )

    def test_empty_model_answer_is_rejected_for_fallback(self):
        with patch("server.build_opener", autospec=True) as build:
            build.return_value.open.return_value.__enter__.return_value.read.return_value = b'{"output": []}'
            with self.assertRaises(ValueError):
                describe_with_vlm("loaded-vision", b"jpeg-fixture", "Что видно?")
