# Smoking Recognition / Apple Watch motion capture

Flutter iPhone app with a native SwiftUI watchOS companion. On iOS, the app uses
Apple Watch sensor data; other platforms retain the explicitly labeled demo mode.

## Run on your iPhone and Watch

1. Run `flutter pub get`, then open `ios/Runner.xcworkspace` in Xcode.
2. Select your signing team for **Runner** and **SmokingWatch**. Keep their bundle
   identifiers related: `<iPhone bundle>.watchkitapp`; if changing identifiers,
   also update `WKCompanionAppBundleIdentifier` in `ios/WatchApp/Info.plist`.
3. Run **Runner** on your iPhone. The embedded Watch companion can be installed
   from the iPhone's Watch app, or run **SmokingWatch** on the paired Watch in Xcode.
4. Open **腕部動作記錄** on the Watch and allow Motion access. On iPhone enter a
   guest nickname, open device management to check the paired Watch, then start.
   You can also start/stop directly on the Watch without an immediate phone link.
5. Keep the Watch app visible while recording. Tap stop on either device.
   Open iPhone device management to refresh and share received CSV files to Files,
   AirDrop, or another destination. If disconnected, stop on the Watch; use
   **重試傳送** after reconnecting if delivery has not completed.

Requires iOS 15+ and watchOS 10+. Real sensors and WatchConnectivity file transfers
must be checked with a paired physical iPhone and Apple Watch; the simulator
cannot validate sensor capture or file delivery.

## Data contract

Target rate is **20 Hz**, with up to 20 samples per live message (roughly one
second). Actual cadence depends on the hardware and OS. No rate guarantee is
inferred from the configured interval. CSV columns:

```
session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s
```

Core Motion `CMDeviceMotion` provides synchronized six-axis data. Acceleration is
`(userAcceleration + gravity) * 9.80665`, including gravity, in **m/s²**.
Gyroscope values are bias-corrected `rotationRate * 180/pi` in **degrees/second**,
not raw gyroscope readings. Axes are in the Watch device coordinate frame; no
left/right wrist or orientation correction is applied. Unix timestamps use an
initial wall-clock/uptime anchor; monotonic Watch uptime and zero-based sequence
numbers are retained for timing and loss analysis.

The Watch writes every sample to a local CSV before sending a live preview.
Live messages can be missed; the screen counts sequence gaps and drops duplicate
preview samples. After stop, the complete CSV is queued using `transferFile`.
The iPhone copies received files into its Documents/WatchRecordings directory
before the WatchConnectivity callback returns. Repeated deliveries of the same
UUID filename do not create duplicate recordings. Watch files remain pending
until transport completes, then move to a local `Sent` backup directory.
No cloud upload or automatic backup deletion is configured. OS transport success
is not an application-level acknowledgement of iPhone storage success; monitor
storage errors and preserve the Watch backup if a transfer fails to appear.

## Session scope and recognition

Collection is **foreground only**. Leaving the Watch screen stops and saves the
session. No workout session, HealthKit entitlement, or continuous background
recording is enabled. If the phone cannot send stop, the iPhone displays an error;
stop on the Watch. If the Watch app is terminated abruptly, its written CSV is
recovered as a pending transfer on the next launch.

Real Watch screens display sensor data without smoking predictions. The old
energy-threshold recognizer is a demo heuristic, not either paper's trained
model. Paper performance figures do not apply to this app. Existing demo reports
are kept, but new installations no longer start with fabricated history.

## References used

- `/Users/lin/Desktop/smoking/jmir.pdf`: Sense2Quit, JMIR 2025, volume 27,
  e67186, p. 4: wrist accelerometer + gyroscope, approximately 20 Hz, Flutter
  phone app. This guides the sensor pair and target rate.
- `/Users/lin/Desktop/smoking/scientificReport.pdf`: Scientific Reports 2026,
  16:15719: smartphone sensor study with ACC/GYR/MAG, event labels and trained
  models. It supports collecting timestamped data for later model work, but its
  smartphone sampling protocol and model results are not Watch validation.
- `/Users/lin/Desktop/smoking/20260917_projectSample2.pdf`: visual flow reference
  for guest entry, device management, live signals, analysis and history. It
  shows a multi-sensor TUG app, not an Apple Watch protocol.

Apple API references: [Core Motion](https://developer.apple.com/documentation/coremotion/cmmotionmanager),
[device motion](https://developer.apple.com/documentation/coremotion/cmdevicemotion),
[WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity),
[file transfer](https://developer.apple.com/documentation/watchconnectivity/wcsession/transferfile(_:metadata:)).

## Verification

```
flutter analyze
flutter test
flutter build ios --simulator
xcodebuild -project ios/Runner.xcodeproj -scheme SmokingWatch \
  -sdk watchsimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

Physical-device acceptance: record wrist motion for 30 seconds; confirm both
sets of axes update; stop; wait for a CSV; export and check monotonic sequence,
positive timestamp deltas near 0.05 seconds, approximately 600 rows, acceleration
near gravity when stationary, and rotation near zero when stationary. Repeat
with the phone disconnected, stop on Watch, reconnect and verify complete CSV
receipt. Also check Motion denial, leaving the Watch screen, phone app relaunch,
and interrupting an active Watch recording.

## Xcode: SharedPreferencesPlugin cannot resolve Flutter

Use the **Runner** scheme with **Edit Scheme > Run > Build Configuration = Debug**
for simulator development. Keep Archive on Release for distribution.
The Release configuration targets physical iPhones; using it to run on a simulator
can cause the Flutter prepare pre-action to copy a device framework while Swift
packages compile for the simulator, producing `Unable to resolve module dependency:
Flutter`. The checked-in Runner Run action uses Release for physical iPhones;
switch Run to Debug when selecting a simulator.

Open `ios/Runner.xcworkspace`. If Xcode still shows the previous diagnostic, use
**Product > Clean Build Folder** and build again. Flutter's required **Run Prepare
Flutter Framework Script** pre-action must use build settings from **Runner**;
it is already configured in this project. Do not add Flutter or iOS plugins to
the SmokingWatch target.
