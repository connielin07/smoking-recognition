# Smoking history / Apple Watch six-axis capture

Flutter iPhone app, SwiftUI Watch companion and PHP / SQLite account and research website at https://service.cocotoget.com/.

Documentation: [current guides and historical validation reports](docs/README.md).

## User workflow

1. Install Runner and SmokingWatch with your signing team, then open the Watch app and allow motion access.
2. Continue as a guest or create an email account. Verify email (or complete email password reset) to receive a fixed research number automatically.
3. Save dominant hand and wearing wrist once in Settings. Tap **開始記錄抽菸**, then **結束並保存**. No activity/posture/quality form is required.
4. Keep the Watch app visible. Leaving it stops and saves manual recording. The iPhone receives complete RAW and, for owned account records, schedules a native disk-backed upload. Wi-Fi is the default; cellular can be enabled.
5. Home and History show actual self-reported recordings, not model predictions or puff counts. Technical annotations and intervals are managed on the research website.
6. Guest/legacy records require explicit ownership confirmation before upload. Other accounts' local records remain isolated. New phones can retrieve account history and cache it offline.

Credentials use Keychain. Offline logout clears local credentials and queues remote token revocation in Keychain. RAW backups remain local after upload. The model is not enabled, and background collection is not validated.

Requires iOS 15+ and watchOS 10+. Real sampling, WatchConnectivity and background transfers require physical-device acceptance.

## Data contract

Default target rate is **20 Hz**; the Watch rate menu offers **20/30/50/60 Hz**. Live batches contain roughly one second of samples. Actual cadence depends on the hardware and OS. No rate guarantee is
inferred from the configured interval. See [rate selection and limitations](docs/sampling-rates.md). Exported/legacy CSV columns:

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

The Watch writes every sample to a local binary file before sending a live preview. CSV is generated on export; existing CSV recordings remain supported. See [binary format and rollout](docs/binary-recordings.md).
Live messages can be missed; the screen counts sequence gaps and drops duplicate
preview samples. RAW rotates every 30 minutes while foreground recording continues; closed chunks and the final binary file are queued using `transferFile`.
The iPhone copies received files into its Documents/WatchRecordings directory
before the WatchConnectivity callback returns. Repeated deliveries of the same
UUID filename do not create duplicate recordings. Watch files remain pending until the iPhone validates and durably stores matching bytes, then acknowledges chunk ID, SHA-256 and size. Only that receipt releases Watch files.
Account-owned files are uploaded automatically through background URLSession; phone backups remain local. Transport completion alone never releases pending files. Offline pending RAW is capped at 256 MiB with a 32 MiB free-space reserve; hitting limits stops collection and retains collected samples.

## Research website and export

The website uses email/password accounts, server-assigned research numbers and researcher roles. Ordinary users can only read/upload their own recordings; researcher annotation and version history are separate from user reports.

The exported ten-column RAW CSV schema is unchanged. Website ZIP exports derived RAW CSV, session CSV and annotations CSV. Companion schema v2 retains existing columns and adds collection/mode/source and interval type. Cross-file intervals are clipped per chunk and related by collection ID. Empty counts stay unknown; simulated data stays explicitly simulated.

Metadata is saved atomically as JSON under Documents/WatchRecordings/Research. Native RAW summaries stream off the UI thread. Repeated same-ID uploads are idempotent; conflicting content is rejected. Existing Watch recordings never acquire the currently logged-in identity without explicit confirmation.

See [website setup](research-web/README.md), [background validation](docs/background-validation.md), [sensor/chunk contract](docs/sensor-contract.md), [experiment protocol](docs/experiment-protocol.md), and [offline quality/preparation tools](research/README.md), and [physical test execution](docs/physical-test-runbook.md). Research builds include on-device KNN training and MATLAB parity checks; see [training guide](docs/activity-training.md). Ordinary builds do not register the training channel.

## Session scope and recognition

Collection is **foreground only**. Leaving the Watch screen stops and saves the
session. Normal builds do not use a workout session or HealthKit entitlement. The separate
research build uses an authorized walking workout for controlled trials; see
[background validation](docs/background-validation.md). This does not enable the
production background gate or establish all-day recording. If the phone cannot send stop, the iPhone displays an error;
stop on the Watch. If the Watch app is terminated abruptly, its written RAW is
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
./tool/test_native_research.sh
./tool/test_chunk_transport.sh
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ios/Runner.xcodeproj -scheme SmokingWatch \
  -sdk watchsimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

Physical-device acceptance: record a labeled simulated-straw trial and a drinking
trial, confirm their quality, restart the phone app, and verify retained metadata
and matching session IDs across all three exported CSVs. For sensor acceptance,
record wrist motion for 30 seconds; confirm both
sets of axes update; stop; wait for the complete RAW file; export CSV and check monotonic sequence,
positive timestamp deltas near 0.05 seconds, approximately 600 rows, acceleration
near gravity when stationary, and rotation near zero when stationary. Repeat
with the phone disconnected, stop on Watch, reconnect and verify complete RAW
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
