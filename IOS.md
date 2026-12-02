# Building Orientir for iOS

The Xcode project targets iOS 15 or newer. Use Flutter 3.47.4 and the dependencies in pubspec.lock.

## Build with GitHub Actions

Commit the files in this project, including .github/workflows/ios.yml, to your GitHub repository. The workflow runs on a push affecting the iOS project. To run it manually after it reaches the default branch, open Actions, choose Build iOS, then Run workflow.

Download the Orientir-simulator artifact from a successful run. Extract the artifact and the zip inside it. With an iOS Simulator running on an Apple silicon Mac, install the extracted app with:

    xcrun simctl install booted /path/to/Runner.app
    xcrun simctl launch booted com.orientir.orientir

The Orientir-iphone-unsigned artifact is an unsigned device build. To install on an iPhone, sign the app using your Apple development team.

## Run on your iPhone

On a Mac with Xcode, run these commands from the project directory:

    if [ ! -d ios ]; then ln -s iOS ios; fi
    flutter pub get --enforce-lockfile
    flutter build ios --release --no-codesign
    open iOS/Runner.xcworkspace

In Xcode, select Runner, open Signing & Capabilities, select your Team, and choose a bundle identifier available to your team. Select your connected iPhone and press Run. For a distribution archive, configure distribution signing and run flutter build ipa.

## Device checks

Allow camera and microphone access and connect to your Orientir relay. Check the upright preview, scene description, and a spoken question on a physical iPhone. The Android background wake-word service is unavailable on iOS.
