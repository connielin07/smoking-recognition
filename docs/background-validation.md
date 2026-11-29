# Six-axis background feasibility and acceptance

Production collection remains manual. `background_enabled` is false in the server API and App; the server rejects background uploads. A researcher role does not bypass this gate.

Apple Watch normal apps suspend after leaving the foreground. Extended runtime has purpose-specific limits (self-care 10 minutes, mindfulness/physical therapy one hour, alarm 30 minutes). These APIs are not an eligible general 24-hour smoking-monitoring mechanism. Do not fake workouts, location or audio, or continuously restart sessions. SensorRecorder offers accelerometer recording only; it does not preserve this six-axis contract. This implementation has not established an eligible all-day six-axis runtime mechanism.

Production Watch retains the recording on inactive transitions (including wrist lowering) and stops/saves on background transitions. This does not establish uninterrupted inactive sampling; physical sensor coverage still requires validation. It captures lifecycle events, start/end battery, stop reason, maximum sample interval and discontinuity count. These accompany transferred RAW as diagnostics, are persisted on iPhone, and uploaded in recording context. Unfinished trailing binary records or legacy CSV rows are trimmed after restart; retained valid samples remain available. Interrupted recordings are not resumed blindly.

`tool/build_research_validation.sh` builds a distinct diagnostic artifact under ignored tmp/research-validation and a Watch diagnostic build. Its Watch research build uses a genuine walking `HKWorkoutSession` with `workout-processing` and HealthKit authorization. It does not save a Health workout or collect GPS; an active session may affect Activity rings. This is not an all-day background implementation. Researchers see the validation state in App settings; there is no fake enabled background toggle.

## Completed laboratory checks

- Simulator builds verify software compatibility, not physical sampling or battery.
- `tool/test_capacity.sh` writes and streams a 26-hour-equivalent synthetic CSV: 1,872,000 samples at 20 Hz, 150,340,993 bytes, no sequence gaps. This tests disk/parser capacity on the development Mac, not Watch free storage or 26-hour radio transfer.
- RAW ten-column schema and legacy parsing remain compatible.

## Physical acceptance still required

Record actual iPhone/Watch model, OS, battery, free storage and collection mode. Run manual recording through wrist lowering, screen lock, app switching, phone disconnect/reconnect, low battery, process termination and restart. Compare start/end RAW timestamps, sequence gaps and diagnostics. Distinguish unobserved gaps from negative smoking labels.

Only if an eligible runtime mechanism is established, implement it in the research build and validate 24 hours of complete six-axis sampling, battery use and a 26-hour offline storage/transport buffer. Save the report before changing the production gate. Foreground manual recording now rotates 30-minute chunks with unique file IDs and a shared collection ID, following the 2026-10-05 meeting. This is independent of eligible background runtime. Production background collection remains disabled until the separate acceptance requirements above pass.

Phone URLSession background upload is independent of Watch sampling. iOS force quit may interrupt background relaunch; reopening should restore queue processing. Users can pause/stop or revoke permissions.

Sources: https://developer.apple.com/documentation/watchkit/using-extended-runtime-sessions and https://developer.apple.com/forums/thread/685525.

Remote stop uses an immediate session-scoped message when reachable and a queued WatchConnectivity user-info command otherwise. The phone remains in recording state until the matching Watch stop acknowledgement arrives. Deferred commands for previous session IDs cannot stop a new recording. Delivery timing and wrist-down behavior require physical validation.

## Research walking runtime (2026-10-11)

The signed research build (`sh tool/build_physical_research.sh`) starts six-axis capture only after the walking workout reports running. Authorize on the Watch with **授權步行試驗** before starting from iPhone. Lowering the wrist, returning to the clock and opening another Watch app no longer explicitly stop capture during an active workout. Research selection controls are disabled while preparing/recording/stopping. Denial, startup timeout and runtime failure are explicit failures; there is no foreground fallback. Manual stop and trial completion end both capture and the workout. Force quit retains recoverable files and never automatically resumes a session.

Runtime callbacks are scoped to the workout object and capture attempt. Duplicate starts wait for the same startup; canceled or earlier attempts cannot start a later collection. Phone start success requires actual recording confirmation. Closed files retain the existing hash/size receipt deletion rule. Normal builds use the original foreground runtime without HealthKit entitlement or workout background mode. The background capability is selected by Research scheme configurations (and the scripts that invoke them), not enabled in the production Info.plist.

Automated lifecycle checks cover duplicate starts, cancellation during startup, late callbacks, failure/retry and termination (`sh tool/test_capture_lifecycle.sh`). These do not exercise real HealthKit permission dialogs, sensor delivery or watchOS scheduling. Short physical walking/background acceptance **passed** on 2026-10-11: collection `79D0CAD7-8DF4-405C-AF0F-1407A63288C4` captured 1,204 samples over 59.952 seconds, including at least 17.542 seconds of logged background recording without gaps. Watch/phone/downloaded server RAW hashes match; durable phone receipt precedes Watch release. This does not validate 30-minute chunks, 65-minute endurance, specific other-app identity, or independently prove iPhone lock state. Long-duration physical acceptance remains **incomplete**. Evidence: ignored `research-output/physical-20261011/background-short/report.md`.

First short physical gate: select 20 Hz / 線上 chunk / 60 秒 and walk safely. Authorize first; start from iPhone so the collection belongs to the test account. After recording is confirmed, lower the wrist, return to the Watch clock, open another Watch app and lock the iPhone; note the approximate time of each transition. Reopen the iPhone after completion and preserve RAW plus diagnostics. Require increasing six-axis timestamps, approximately 60 seconds of data, no unexplained gaps, normal `trial_duration` stop and matching Watch/phone/server hashes. Do not run the 65-minute gate until this short gate passes. Then repeat a real walking 65-minute recording and verify 30 + 30 + final short chunks, boundary continuity and durable receipts before subsequent chunk closure.


The subsequent real walking 20 Hz / 65-minute online trial passed continuous capture and 30-minute-chunk data flow: 78,259 samples at 20.066245 Hz, three approximately 30/30/5-minute chunks, intact boundaries, origin/phone/server hash equality and timely durable receipts. The earlier failed foreground trial remains failed. Memory grew from 52.67 MiB to a 151.45 MiB observed peak (127.28 MiB final); investigate before longer trials. This long run logs inactivity, not a full-duration `scene_background` interval. All-day/background eligibility and production gates remain unvalidated. Evidence: ignored `research-output/physical-20261011/background-65m/report.md`.
