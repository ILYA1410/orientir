# Orientir Plus

[Русский](README.md) · **English**

<p align="center">
  <img src="docs/images/orientir-logo.png" width="250" alt="Orientir Plus logo">
</p>

[**Download the Android APK**](https://github.com/ILYA1410/orientir/releases/download/v0.5.3/Orientir-0.5.3-arm64-v8a.apk) · [All builds](https://github.com/ILYA1410/orientir/releases) · [Connection guide](ANDROID.md#установка-на-телефон)

**Orientir is coming to iPhone!** Release 0.5.3-ios includes an iOS Simulator build and an iPhone IPA alongside the Android APKs. Installing the IPA on a device requires signing with your Apple team. [Download the builds](https://github.com/ILYA1410/orientir/releases/tag/v0.5.3-ios) · [iPhone guide (Russian)](iOS.md)

## About

**Orientir Plus** helps blind and low-vision users get information about their surroundings through a phone camera. For example, users can find out which objects are in view indoors or ask the app to read a sign by a building entrance.

- **Scene inspection.** The app names familiar objects in the frame, such as people, buses, or furniture.
- **Questions and text reading.** The app accepts short questions in Russian and answers using a recent frame. A vision model on the workstation can describe the full scene and read legible signs when available.
- **Wake phrase.** Enable voice activation in the Android app and say «Ориентир, слушай» to start recording a question. [Phone setup (Russian)](ANDROID.md#голосовая-активация-на-телефоне).
- **Accessibility.** The camera, controls, and answer stay on one screen. The main controls are large and high-contrast. The app displays and speaks each answer, and users can expand longer descriptions.

The app checks service availability at launch. The HTTPS relay chooses a ready workstation for each request. One model recognizes speech and another analyzes the image. The app receives a text response and reads it aloud using the system voice.

![A person using a white cane and a phone on a city sidewalk](docs/images/orientir-scene.png)

Release 0.5.3 focuses on scene inspection through the camera. Pedestrian navigation belongs to a separate stage of the project. Scene descriptions provide supplementary information about the surroundings.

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
- [Interface design](DESIGN.md)
- [Windows workstation user guide (Russian)](infra/README.md#окно-рабочей-станции)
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

## Android 0.5.3

| File | Use |
| --- | --- |
| [ARM64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.3/Orientir-0.5.3-arm64-v8a.apk) | Install on ARM64 Android devices |
| [x86_64 APK](https://github.com/ILYA1410/orientir/releases/download/v0.5.3/Orientir-0.5.3-x86_64.apk) | Install on an x86_64 Android emulator |

Open the APK and grant camera access. The app checks availability and shows whether a workstation is ready. If the relay is private, enter its access key once from the settings menu.

[Install or build for Android (Russian)](ANDROID.md) · [Workstation and HTTPS relay setup (Russian)](infra/README.md)
