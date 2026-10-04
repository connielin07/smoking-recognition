# Apple development setup

This Mac uses Apple Silicon and macOS 27. Flutter 3.47.5 and Dart 3.13.4
are installed in `/Users/lin/develop/flutter`. The SDK and user Ruby tools are
on the PATH in `~/.zprofile`. VS Code has the Flutter and Dart extensions and
its Flutter SDK path configured. Restart existing terminals and VS Code to
pick up the configuration.

CocoaPods 1.17.0 is installed in the user Ruby gem directory. macOS's bundled
Ruby 2.6 required compatible dependency versions: ffi 1.17.4 built from source,
zeitwerk 2.6.18, i18n 1.14.8, and activesupport 6.1.7.10. `pod --version` passes.
Flutter's iOS artifacts are cached. Xcode 27.0 is installed, with iOS 27 and
watchOS 27 SDKs and simulator runtimes. Analysis and all 31 Flutter tests
passed during account and motion-capture development. iPhone and Watch simulator builds
also passed; physical sensor capture and CSV delivery still need validation.

## Xcode installation reference

Download stable Xcode 27 using either the
[Mac App Store](https://apps.apple.com/app/xcode/id497799835) or
[Apple Developer downloads](https://developer.apple.com/download/all/?q=Xcode%2027).
Sign in with an Apple Account; a paid Developer Program membership is not
required to download Xcode. For the website download, open the `.xip` file,
then move the extracted `Xcode.app` into `/Applications`.

Apple lists Xcode 27 as compatible with macOS 27 and with iOS 26 and watchOS
26 devices. Xcode 26.6 is listed for macOS 26.x and bundles iOS 26.5 and
watchOS 26.5 SDKs; the Xcode version does not name the device OS version.
See [Apple's compatibility table](https://developer.apple.com/xcode/system-requirements).

Open Xcode, review and accept its license, and complete first-launch component
installation. Then run in Terminal (the first command requires your Mac password):

```sh
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS
xcodebuild -downloadPlatform watchOS
flutter doctor -v
```

Use Xcode > Settings > Components to install older simulator runtimes offered
by Apple. An exact iOS 26.6 or watchOS 26.5 simulator runtime must be available
from Apple to test that specific simulator version. A newer SDK can build for
older device OS versions; leave the app's minimum iOS version at 15.0 unless
the app itself needs newer APIs.

To request the specific simulator versions, Apple's documented command is:

```sh
xcodebuild -downloadPlatform iOS -buildVersion 26.6
xcodebuild -downloadPlatform watchOS -buildVersion 26.5
```

These commands depend on runtime availability for the selected Xcode. Availability of these exact
older runtimes has not been verified on this Mac.

## Build the iPhone app

From this repository:

```sh
flutter pub get
flutter analyze
flutter test
flutter build ios --simulator
open ios/Runner.xcworkspace
```

For a physical iPhone, connect and trust the Mac, enable Developer Mode on the
device, and select your development team under Runner > Signing & Capabilities
in Xcode. Verify detection with `flutter devices`, then use `flutter run -d`
with the device identifier.

## Apple Watch

The repository includes the native SwiftUI **SmokingWatch** target, embedded
in Runner. It records accelerometer and gyroscope data and uses
WatchConnectivity to send live samples and completed CSV files to the iPhone.
Flutter receives the data through native platform channels. Select the same
signing team for Runner and SmokingWatch, then run Runner on the physical
iPhone and SmokingWatch on its paired Watch. See the [README](../README.md)
for recording, export, and physical-device validation steps.

## Official references

- [Flutter manual installation](https://docs.flutter.dev/install/manual)
- [Flutter iOS setup](https://docs.flutter.dev/platform-integration/ios/setup)
- [Flutter supported platforms](https://docs.flutter.dev/reference/supported-platforms)
- [Apple Xcode components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)
- [CocoaPods installation](https://guides.cocoapods.org/using/getting-started.html)
