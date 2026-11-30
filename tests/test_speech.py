from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import numpy as np
import torch

from speech import MIN_AUDIO_BYTES, SpeechRecognizer, SpeechUnavailable


class AudioProbe:
    """External model double that exposes the waveform received by inference."""

    def __init__(self):
        self.waveform = None
        self.lengths = None
        self.head = object()
        self.decoding = SimpleNamespace(decode=self.decode)

    def __call__(self, waveform, lengths):
        self.waveform = waveform.clone()
        self.lengths = lengths.clone()
        return waveform, lengths

    def decode(self, head, encoded, lengths):
        return [("  Что находится\nпередо мной?  ", [], [])]


class SpeechTest(unittest.TestCase):
    def setUp(self):
        self.model = AudioProbe()
        with patch("gigaam.load_model", autospec=True, return_value=self.model):
            self.recognizer = SpeechRecognizer(Path("unused-test-cache"))

    def test_android_pcm_is_signed_little_endian_normalized_mono(self):
        samples = np.tile(np.array([-32768, -256, 0, 256, 32767], dtype="<i2"), 480)
        text = self.recognizer.transcribe(samples.tobytes())
        self.assertEqual(text, "Что находится передо мной?")
        self.assertEqual(self.model.waveform.shape, (1, len(samples)))
        np.testing.assert_allclose(self.model.waveform.numpy()[0], samples / 32768.0)
        self.assertEqual(self.model.waveform.dtype, torch.float32)
        self.assertEqual(self.model.lengths.tolist(), [len(samples)])

    def test_silence_does_not_invent_words(self):
        self.assertEqual(self.recognizer.transcribe(bytes(MIN_AUDIO_BYTES)), "")
        self.assertIsNone(self.model.waveform)

    def test_invalid_pcm_is_rejected_before_inference(self):
        for pcm in (
            b"",
            b"\0\1",
            bytes(MIN_AUDIO_BYTES - 2),
            bytes(MIN_AUDIO_BYTES + 1),
        ):
            with self.subTest(length=len(pcm)), self.assertRaises(ValueError):
                self.recognizer.transcribe(pcm)
        self.assertIsNone(self.model.waveform)

    def test_model_failure_is_reported_as_speech_unavailable(self):
        self.model.decoding.decode = lambda *args: (_ for _ in ()).throw(
            RuntimeError("device error")
        )
        with self.assertRaises(SpeechUnavailable) as caught:
            self.recognizer.transcribe(b"\0\1" * 2400)
        self.assertIsInstance(caught.exception.__cause__, RuntimeError)
