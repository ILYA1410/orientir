# Сторонние компоненты

- Корневой [LICENSE](LICENSE) описывает авторские материалы команды. Прежние публикации и унаследованные части сохраняют предоставленные для них права. [Историческое уведомление MIT](docs/licenses/previous-mit.txt).
- `yolov8n.onnx` — экспорт Ultralytics YOLOv8n, COCO, 640×640, ONNX opset 12. Метаданные указывают Ultralytics, версию экспортёра 8.4.14 и AGPL-3.0. При распространении или развёртывании решения с этой моделью применяются её условия, включая соответствующие требования к исходному коду. Этот файл обрабатывается на рабочей станции отдельно от APK. [Условия Ultralytics](https://www.ultralytics.com/license).
- [OpenCV](https://opencv.org/license/) начиная с 4.5.0 — Apache-2.0. [FastAPI](https://github.com/fastapi/fastapi) — MIT. [Uvicorn](https://github.com/Kludex/uvicorn) — BSD-3-Clause. [AnyIO](https://github.com/agronholm/anyio) — MIT. [NumPy](https://numpy.org/doc/stable/license.html) — BSD-3-Clause.
- [Truststore](https://github.com/sethmlarson/truststore) — MIT. Использует системное хранилище сертификатов Windows для HTTPS-соединения станции с релэем.
- [GigaAM](https://github.com/salute-developers/GigaAM/tree/7447938d791c4f3e643386ee22c33777004293a5) и веса GigaAM v3 — MIT согласно репозиторию разработчика. Используется `v3_e2e_rnnt`; веса и токенизатор скачиваются с CDN разработчика отдельно от исходного кода проекта. Зависимость закреплена на ревизии `7447938d791c4f3e643386ee22c33777004293a5`.
- [PyTorch](https://github.com/pytorch/pytorch/blob/main/LICENSE) и [TorchAudio](https://github.com/pytorch/audio/blob/main/LICENSE) — BSD-style; лицензии сторонних компонентов находятся в их дистрибутивах.
- Flutter и Dart-пакеты указаны в `pubspec.lock`. Лицензии пакетов доступны через стандартный реестр лицензий Flutter и в самих пакетах.
- Индикатор Material 3 Expressive в версиях до 0.5.2: [material3_indicators](https://github.com/JAICHANGPARK/material3_indicators), MIT, Copyright (c) 2026 JAICHANGPARK. Полный текст лицензии входит в пакет и стандартный реестр лицензий Flutter тех выпусков.
- Qwen3-VL Instruct (2B, 4B, 8B, 32B) — Apache-2.0, модели и GGUF-компоненты загружаются из [LM Studio Community на Hugging Face](https://huggingface.co/lmstudio-community). LM Studio устанавливается отдельно. У офлайн-голосов могут быть собственные условия.
# Android voice activation

Vosk Android and `vosk-model-small-ru-0.22` by Alpha Cephei are licensed under Apache 2.0. The build script downloads the model from [the Vosk model catalog](https://alphacephei.com/vosk/models). JNA uses the Apache 2.0 / LGPL dual license.

Android classifies question audio locally with the WebRTC VAD module from
[Android Voice Activity Detection](https://github.com/gkonovalov/android-vad)
(MIT wrapper; WebRTC BSD-style license), distributed as
[`com.cloudflare.realtimekit.android-vad:webrtc`](https://central.sonatype.com/artifact/com.cloudflare.realtimekit.android-vad/webrtc).

