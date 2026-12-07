# Orientir Plus

[Русский](README.md) · **English**

<p align="center">
  <img src="docs/images/orientir-logo.png" width="250" alt="Orientir Plus logo">
</p>

[**Download the Android APK**](https://github.com/ILYA1410/orientir/releases/download/v0.5.4/Orientir-0.5.4-arm64-v8a.apk) · [All builds](https://github.com/ILYA1410/orientir/releases) · [Connection guide](ANDROID.md#установка-на-телефон)

[Download **iOS** builds](https://github.com/ILYA1410/orientir/releases/tag/v0.5.3-ios) · [iPhone guide (Russian)](iOS.md)

## About

**Orientir Plus** helps blind and low-vision users get information about their surroundings through a phone camera. For example, users can find out which objects are in view indoors or ask the app to read a sign by a building entrance.

- **Scene inspection.** The app names familiar objects in the frame, such as people, buses, or furniture.
- **Questions and text reading.** The app accepts short questions in Russian and answers using a recent frame. A vision model on the workstation can describe the full scene and read legible signs when available.
- **Wake phrase.** Say «Ориентир, слушай» to start recording a question. [Set up voice activation](#voice-activation-on-android).
- **Accessibility.** The camera, controls, and answer stay on one screen. The main controls are large and high-contrast. The app displays and speaks each answer, and users can expand longer descriptions.

The app checks service availability at launch. The HTTPS relay chooses a ready workstation for each request. One model recognizes speech and another analyzes the image. The app receives a text response and reads it aloud using the system voice.

![A person using a white cane and a phone on a city sidewalk](docs/images/orientir-scene.png)

Release 0.5.4 focuses on scene inspection through the camera. Pedestrian navigation belongs to a separate stage of the project. Scene descriptions provide supplementary information about the surroundings.

## Team

| Name | Organization |
| --- | --- |
| Sergey Komarov | School No. 281, class 10 A |
| Pyotr Yurov | School No. 281, class 10 A |
| Timofey Motyavin | School No. 281, class 10 A |
| Ilya Akhmetshin | Inzhinirium, Bauman Moscow State Technical University |

## Resources

- [Project documentation (Russian)](https://docs.google.com/document/d/16N1CsvoQIpFzEvc8ee1KBn4GZ19q8PfW/edit)
- [Project presentation (Russian)](https://docs.google.com/presentation/d/1ee4-OYMk5CXkNv_OHZYn45NfUqU7KrOH/edit)
- [License](LICENSE)

## Progress

| Date (DD.MM.YYYY) | Tasks and milestones |
| --- | --- |
| 05.10.2026 | Chose the topic, project name, and intended audience. |
| 12.10.2026 | Reviewed sources and drafted the introduction and methodology. |
| 19.10.2026 | Outlined scene inspection, text reading, and spoken questions. |
| 26.10.2026 | Defined which frames the phone sends to the computer and when to refresh them. |
| 02.11.2026 | Prepared an inspection prototype that recognizes familiar objects. |
| 09.11.2026 | Connected Russian speech recognition to spoken questions and replies. |
| 16.11.2026 | Added a model that describes snapshots and reads visible text on request. |
| 23.11.2026 | Checked the phone-to-PC workflow and prepared the high-contrast camera screen. |
| 30.11.2026 | Prepared the Android release, HTTPS connectivity, and a backup workstation. |
| 07.12.2026 | First-time installation and reconnection on several devices. |
| 14.12.2026 | Voice activation, TalkBack, and large-text checks. |
| 21.12.2026 | Comparison of response times and the accuracy of descriptions and text reading. |
| 28.12.2026 | Workstation failover and reconnection checks. |
| 04.01.2027 |  |
| 11.01.2027 |  |
| 18.01.2027 |  |
| 25.01.2027 |  |
| 01.02.2027 |  |
| 08.02.2027 |  |
| 15.02.2027 |  |
| 22.02.2027 |  |

## Voice activation on Android

> [!TIP]
> **«Ориентир, слушай»** starts recording a question on Android 8 or later.
>
> 1. Open Orientir and wait for **«Подключено»** (Connected). In **«Настройки»** (Settings), turn on **«Голосовая активация»** (Voice activation).
> 2. Allow microphone access. On Android 13 or later, allow notifications too. If you previously denied either permission, grant it in Android's app settings and then turn voice activation back on in Orientir.
> 3. Say **«Ориентир, слушай»**. When **«Говорите. Запись идёт.»** (Speak. Recording is in progress.) appears, ask your question. Recording stops automatically. Tap the on-screen button to end it early.
> 4. If the app is in the background, tap the **«Ориентир услышал вас»** notification and unlock your phone if prompted. Turn off voice activation in the app settings or tap **«Выключить»** in the notification.

You can also tap **«Спросить голосом»** (Ask by voice) inside the app. The phone recognizes the wake phrase, and the workstation processes the question and the camera frame.

## Android 0.5.4

| File | Use |
| --- | --- |
| [ARM64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.4/Orientir-0.5.4-arm64-v8a.apk) | Install on ARM64 Android devices |
| [x86_64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.4/Orientir-0.5.4-x86_64.apk) | Install on an x86_64 Android emulator |

Open the APK and grant camera access. The app connects to the project server without an access key and shows whether a workstation is ready.

### [**Install or build for Android (Russian)**](ANDROID.md)

## iOS 0.5.3

| File | Use |
| --- | --- |
| [iPhone IPA](https://github.com/ILYA1410/orientir/releases/download/v0.5.3-ios/Orientir-0.5.3-ios-unsigned.ipa) | For iPhone with iOS 15 or later. Requires Apple code signing before installation. |
| [Simulator ZIP](https://github.com/ILYA1410/orientir/releases/download/v0.5.3-ios/Orientir-0.5.3-ios-simulator.zip) | For the iOS Simulator on an Apple silicon Mac. |

### [**iPhone guide (Russian)**](iOS.md)

## HTTPS relay and workstation

The phone connects to the VPS at `https://orientir.ishakuswww.site:8447`. The workstation agent connects to the same address over outbound HTTPS. It passes jobs to the local backend at `127.0.0.1:18765` and returns the results. The Windows PC needs outbound access to the relay.

The relay terminates HTTPS and holds request data in memory while the workstation processes the image and audio. If a ready workstation stops responding, the relay can use another registered workstation. The agent sends a heartbeat every two seconds, and the relay considers it stale after eight seconds.

### Start a Windows workstation

1. [Download the project ZIP](https://github.com/ILYA1410/orientir/archive/refs/heads/main.zip) and extract it on your Windows PC.
2. Get a workstation name and token from the relay operator. Double-click `setup-orientir.cmd` in the extracted folder and enter them. The installer hides the token as you type, installs dependencies, saves the configuration, and opens the workstation window.
3. Wait for **«Обработчик — Готов»** (Backend ready) and **«HTTPS-релэй — На связи»** (Relay connected), then leave the window open. The first setup needs internet access to download dependencies and the speech model. To get detailed descriptions and read signs, [download the vision model in LM Studio](ANDROID.md#описание-кадра-через-qwen). The workstation starts the local API and loads the downloaded model.
4. Install the [Android APK](#android-054) on your phone. It connects to the project server without a key. Tap **«Описать, что передо мной»** (Describe what is in front of me) to check the connection.

After setup, double-click **`start-orientir.cmd`** to start the backend, relay agent, and the workstation's own vision model instance. Click **«Остановить»** (Stop) or close the window to stop the processes and release the model's video memory. If Orientir started the LM Studio API and it has no models left loaded, the workstation stops that API too. It loads the resources again at the next start.

The installer supports Windows x64 and can install Python and Git through WinGet. When WinGet is unavailable, install [Python 3.10–3.12](https://www.python.org/downloads/windows/) and [Git for Windows](https://git-scm.com/download/win), then run setup again. Use a separate name and token for each PC. Install LM Studio for detailed descriptions and reading, and add `lms.exe` to `PATH` or use `~/.lmstudio/bin/lms.exe`. LM Studio assigns the model to the available hardware. The workstation can use YOLO without LM Studio.

### Workstation window

#### Check that the workstation is ready

Open `start-orientir.cmd` to start the workstation. If the window is open and the workstation is stopped, click **«Запустить»** (Start).

| Status in the window | What it tells you |
| --- | --- |
| **Обработчик — Готов** | The local backend can process camera frames. |
| **HTTPS-релэй — На связи** | The agent has reached the relay. The relay can route requests to this PC once the backend is ready. |
| **Русская речь — GigaAM готова** | Russian speech recognition is ready. |
| **Модель кадра** | A loaded vision model can describe the scene and read signs. In **«Режим YOLO»** (YOLO mode), the workstation recognizes familiar objects. |

![Workstation window with the backend and relay ready and an example voice request in the table.](docs/images/workstation-requests.png)

#### Follow a request from the phone

1. In the Android app, tap **«Описать, что передо мной»** or ask a question by voice.
2. Open **«Запросы»** (Requests). After the workstation processes the request, the table shows its type, image and audio sizes, delivery status, and processing time. Select the row to see its details.
3. For troubleshooting, select **«Показывать текст запросов и ответов»** to see the transcribed question and answer for new requests. Tell users before enabling it on a shared workstation. Clearing the checkbox clears the displayed text. The activity log stays in memory.

**«Клиенты за 30 с»** shows recent activity on the relay. The relay derives client labels from network addresses, so several phones sharing one public address may appear as one client. The **«Кадры»** (Frames) and **«Запросы»** counters show what this workstation processed.

#### Troubleshoot and stop the workstation

- Open **«Диагностика»** (Diagnostics) to see startup messages and errors. For **HTTP 401** or **HTTP 403**, check the workstation name and token with the operator. If the status is **«Нет связи»** (Disconnected), check that the PC can reach the relay.
- If the vision status is **«Режим YOLO»** and you need text reading, [check the Qwen and LM Studio installation](ANDROID.md#описание-кадра-через-qwen), then restart the workstation.
- Click **«Остановить»** and wait for **«Станция остановлена»** (Workstation stopped). The backend and agent shut down, and the workstation's model releases its video memory. Click **«Запустить»** to start again.

![Diagnostics tab showing example messages for GigaAM and vision model startup.](docs/images/workstation-diagnostics.png)

#### Configure the workstation manually

To use a different relay address or backend port, [install dependencies manually](ANDROID.md#ручная-установка-зависимостей), save the following configuration as `infra/worker.local.json`, and run `start-orientir.cmd`. For a console launch, pass `--config infra/worker.local.json`. Use a separate name and token for a backup workstation.

```json
{
  "relay": "https://orientir.ishakuswww.site:8447",
  "name": "backup",
  "token": "<workstation token>",
  "local": "http://127.0.0.1:18765",
  "local_code": "<local backend code>"
}
```

| Key | Where it is used |
| --- | --- |
| Phone key (`phone_token` on the VPS) | The app sends this key to a private relay. On Android it can be set under **«Ключ доступа»** in developer mode. |
| `token` | The PC agent sends this token with its `name`. Both must match the workstation entry on the VPS. |
| `local_code` | The agent sends this code to the backend on the same PC. The startup script gives the backend the value from the same file. |
| `model` | Optional downloaded model key from `lms ls`. The default is `qwen3-vl-4b-instruct`. Setting it to `null` disables LM Studio for this workstation. |

Keep keys, local configuration files, and certificate private keys out of Git.

### Check the connection

Use PowerShell to check the public endpoint without a key.

```powershell
curl.exe -i https://orientir.ishakuswww.site:8447/health
```

On the project relay, `200` indicates a ready workstation and `503` means the workstations need checking. A private test relay asks for a key and returns `401` when it is missing. Use **«Описать, что передо мной»** on the phone to check the full request path.

### Relay service on the VPS

The VPS runs `orientir-relay.service` as an unprivileged user. The service listens on port 8447 and uses a Let's Encrypt certificate. A separate job renews the certificate.

To update the relay, back up `/opt/orientir-relay/relay.py`, replace it with the current `infra/relay.py`, and restart `orientir-relay.service`. The service continues to use `/etc/orientir-relay/config.json` and its existing TLS certificate.

#### Phone access without a key

The project relay uses the top-level setting `"public_access": true` in `/etc/orientir-relay/config.json`. Requests without a key are subject to per-address limits, an overall rate limit, and a concurrent request limit. Workstation tokens and authentication for service operations remain in use. Operators can keep a separate test relay private and connect to it through the app's developer mode.

## Interface design

### Camera and main controls

The app opens to the camera. The connection status appears above the preview, and large buttons sit below it. When **«Подключено»** (Connected) appears, point the camera at an object or a sign and tap **«Описать, что передо мной»** (Describe what is in front of me). Tap **«Спросить голосом»** (Ask by voice) to ask about the scene, or **«Читать текст»** (Read text) to read a sign.

### Reading and listening to answers

When the answer is ready, the app displays the text and reads it aloud in Russian. A longer answer expands on the same screen. Read the full text, return to the camera, or reopen the last description. Tap **«Повторить подсказку»** (Repeat hint) to hear it again.

| Camera | Full answer |
| :---: | :---: |
| <img src="docs/images/android-camera.png" width="235" alt="Orientir's main screen with the camera on and the scene description button"> | <img src="docs/images/android-answer.png" width="235" alt="Expanded Orientir answer describing a blue electric bus on route m90"> |
| *Example camera screen. The status under the logo reads “Connected.” The yellow button describes the scene, which shows an electric bus on Varvarka Street.* [Photograph, CC0](https://commons.wikimedia.org/wiki/File:Moscow,_Varvarka_Street,_Kamaz-6282_on_route_m90,_July_2025_02.jpg) | *Example expanded answer. The button below the description brings the camera back, and the other controls remain available at the bottom.* |

### Settings

Open the menu in the upper right. Use **«Крупный шрифт»** (Large text) for larger labels, **«Голосовая активация»** (Voice activation) to enable the wake phrase, and **«Остановить осмотр»** (Stop inspection) to turn off the camera. The project server is preset under **«Адрес и ключ доступа»**. Turn on **«Режим разработчика»** (Developer mode) to change the address or key.

| Settings menu | Server address and access key |
| :---: | :---: |
| <img src="docs/images/android-menu.png" width="235" alt="Orientir settings menu with large text and voice activation"> | <img src="docs/images/android-connection.png" width="235" alt="Preset server address and empty access key field with developer mode off"> |
| *The Android settings menu. Check marks indicate which options are enabled.* | *The project server address is preset, and the access key field is empty. The app connects automatically. Turn on Developer mode to change the address or enter a key for another server.* |

<details>
<summary>Colors, dimensions, and transitions</summary>

### Colors and controls

- The background uses `#F3F7FA`, primary text uses `#051428`, and secondary text uses `#24394E`.
- The camera area uses `#0B2038`. The yellow `#FFD559` button starts a scene description. The Orientir arrow sits inside a turquoise `#02DAEE` circle.
- The main controls are at least 56 dp tall. A 390 dp screen has 16 dp side margins. Labels wrap with larger text.
- **«Настройки»** (Settings) opens a menu for connection settings, larger text, voice activation, and stopping inspection. Developer mode unlocks the address and key fields. The app checks the connection automatically and shows its status in the header.

### Transitions and feedback

The expanded answer animates over 600 ms with the `easeInOutCubicEmphasized` curve. Short feedback transitions take 220–360 ms. If an answer exceeds five lines at the current width and text size, the camera area collapses to make room for the full answer. The camera stays active through the transition.

While the app processes a request, a ring appears around the Orientir arrow. With reduced motion enabled, the arrow stays still and the spatial transition is disabled. Buttons retain visible focus, pressed, and disabled states.

### Connection and testing

The phone reaches the workstation through the HTTPS relay. The app reports connection, camera, and microphone errors. Answers appear on the scrollable screen and are spoken in Russian. The workstation processes the short voice recording in memory.

Flutter tests cover the screen states. The reference images use a neutral placeholder for the live camera feed. [Reference images](test/goldens)

</details>

## License

All rights to the original Orientir Plus project materials belong to the project team members. [Terms of use (Russian)](LICENSE) · [Third-party licenses](THIRD_PARTY_NOTICES.md)

Ilya Akhmetshin supervises the project.

The project team members are Sergey Komarov (school team captain), Pyotr Yurov, and Timofey Motyavin.
