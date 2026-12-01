# Orientir Plus

[Русский](README.md) · **English**

<p align="center">
  <img src="docs/images/orientir-logo.png" width="250" alt="Orientir Plus logo">
</p>

[**Download the Android APK**](https://github.com/ILYA1410/orientir/releases/download/v0.5.1/Orientir-0.5.1-arm64-v8a.apk) · [All builds](https://github.com/ILYA1410/orientir/releases) · [Connection guide](ANDROID.md#установка-на-телефон)

## About

**Orientir Plus** helps blind and low-vision users get spoken descriptions of what's in view of an Android phone camera. The phone sends frames to a computer running the model and speaks the results.

- **Scene inspection.** The app names familiar objects in the frame, such as people, buses, or furniture.
- **Voice and text.** Users can ask a short question in Russian or ask the app to read a sign. Detailed descriptions and text reading require a vision model loaded on the computer.
- **Connection.** The computer processes frames and speech. The phone reaches it through an HTTPS relay. The app needs a connection key and at least one running workstation.

![A person using a white cane and a phone on a city sidewalk](docs/images/orientir-scene.png)

Pedestrian directions and transit guidance are planned. The camera can describe what appears in the frame. It cannot determine whether a path is safe.

## Team

| Name |
| --- |
| Sergey Komarov |
| Pyotr Yurov |
| Timofey Motyavin |

## Resources

- [Project documentation](https://drive.google.com/drive/folders/1EBsTP-q1SbxnTxcNimr7OtmbBELNIYJq?usp=sharing)
- [Interface design](DESIGN.md)
- [License](LICENSE)

## Progress

Completed work is grouped into weekly milestones. December entries marked “Plan” describe upcoming work. Final fixes and testing are scheduled for February.

| Date (DD.MM.YYYY) | Work completed or planned |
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
| 07.12.2026 | Plan: check first-time installation and reconnection on several phones. |
| 14.12.2026 | Plan: check voice activation, TalkBack, and large text. |
| 21.12.2026 | Plan: compare response times and the accuracy of scene descriptions and text reading. |
| 28.12.2026 | Plan: check primary workstation failure, failover, and reconnection. |
| 04.01.2027 |  |
| 11.01.2027 |  |
| 18.01.2027 |  |
| 25.01.2027 |  |
| 01.02.2027 |  |
| 08.02.2027 |  |
| 15.02.2027 |  |
| 22.02.2027 |  |

## Android 0.5.1

| File | Use |
| --- | --- |
| [ARM64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.1/Orientir-0.5.1-arm64-v8a.apk) | Install on an Android phone, including the Redmi Note 11 |
| [x86_64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.1/Orientir-0.5.1-x86_64.apk) | Install on an x86_64 Android emulator |

Open the APK, grant camera access, and enter the phone key in the connection settings. The camera opens on launch and the app restores saved connections automatically.

[Install or build for Android (Russian)](ANDROID.md) · [Workstation and HTTPS relay setup (Russian)](infra/README.md)
