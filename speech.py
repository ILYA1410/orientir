"""Local GigaAM recognition of Android PCM audio, without temporary audio files."""

from pathlib import Path
from threading import Lock

import numpy as np


AUDIO_RATE = 16000
DEFAULT_MODEL = "v3_e2e_rnnt"
MIN_AUDIO_BYTES = 4800  # 150 ms, matching the Android client's minimum.


class SpeechUnavailable(RuntimeError):
    """The loaded recognizer could not process this request."""


class SpeechRecognizer:
    def __init__(
        self, cache: Path, model_name: str = DEFAULT_MODEL, device: str = "cpu"
    ):
        # Image-only operation does not require importing PyTorch or GigaAM.
        import gigaam
        import torch

        self._torch = torch
        self._device = torch.device(device)
        self._lock = Lock()
        # On Windows, SentencePiece can open the relative cache path under a Unicode project path.
        if cache.is_absolute() and cache.is_relative_to(Path.cwd()):
            cache = cache.relative_to(Path.cwd())
        self._model = gigaam.load_model(
            model_name,
            device=device,
            download_root=str(cache),
            fp16_encoder=device == "cuda",
            use_flash=False,
        )

    def transcribe(self, pcm: bytes) -> str:
        if len(pcm) < MIN_AUDIO_BYTES or len(pcm) % 2:
            raise ValueError("Expected at least 150 ms of mono PCM16LE at 16 kHz")
        samples = np.frombuffer(pcm, dtype="<i2").astype(np.float32) / 32768.0
        if not np.any(samples):
            return ""
        torch = self._torch
        try:
            with self._lock, torch.inference_mode():
                audio = torch.from_numpy(samples).unsqueeze(0).to(self._device)
                lengths = torch.tensor(
                    [samples.size], device=self._device, dtype=torch.long
                )
                encoded, encoded_lengths = self._model(audio, lengths)
                # The pinned GigaAM decoder returns (text, token IDs, token frames).
                # Its RNNT head remains float32 when the encoder uses CUDA FP16.
                decoded = self._model.decoding.decode(
                    self._model.head,
                    encoded.float(),
                    encoded_lengths,
                )
                return " ".join(decoded[0][0].split())
        except Exception as error:
            raise SpeechUnavailable("GigaAM inference failed") from error
