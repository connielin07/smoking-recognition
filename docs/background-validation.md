# Six-axis background feasibility and acceptance

Production collection remains manual. `background_enabled` is false in the server API and App; the server rejects background uploads. A researcher role does not bypass this gate.

Apple Watch normal apps suspend after leaving the foreground. Extended runtime has purpose-specific limits (self-care 10 minutes, mindfulness/physical therapy one hour, alarm 30 minutes). These APIs are not an eligible general 24-hour smoking-monitoring mechanism. Do not fake workouts, location or audio, or continuously restart sessions. SensorRecorder offers accelerometer recording only; it does not preserve this six-axis contract. This implementation has not established an eligible all-day six-axis runtime mechanism.

Production Watch retains the recording on inactive transitions (including wrist lowering) and stops/saves on background transitions. This does not establish uninterrupted inactive sampling; physical sensor coverage still requires validation. It captures lifecycle events, start/end battery, stop reason, maximum sample interval and discontinuity count. These accompany transferred RAW as diagnostics, are persisted on iPhone, and uploaded in recording context. Unfinished trailing CSV rows are trimmed after restart; retained valid samples remain available. Interrupted recordings are not resumed blindly.

`tool/build_research_validation.sh` builds a distinct diagnostic artifact under ignored tmp/research-validation and a Watch diagnostic build. It is a foreground feasibility build, not an all-day background implementation. Researchers see the validation state in App settings; there is no fake enabled background toggle.

## Completed laboratory checks

- Simulator builds verify software compatibility, not physical sampling or battery.
- `tool/test_capacity.sh` writes and streams a 26-hour-equivalent synthetic CSV: 1,872,000 samples at 20 Hz, 150,340,993 bytes, no sequence gaps. This tests disk/parser capacity on the development Mac, not Watch free storage or 26-hour radio transfer.
- RAW ten-column schema and legacy parsing remain compatible.

## Physical acceptance still required

Record actual iPhone/Watch model, OS, battery, free storage and collection mode. Run manual recording through wrist lowering, screen lock, app switching, phone disconnect/reconnect, low battery, process termination and restart. Compare start/end RAW timestamps, sequence gaps and diagnostics. Distinguish unobserved gaps from negative smoking labels.

Only if an eligible runtime mechanism is established, implement it in the research build and validate 24 hours of complete six-axis sampling, battery use and a 26-hour offline storage/transport buffer. Save the report before changing the production gate. Then add ten-minute chunk rotation with unique session IDs and shared collection ID. Until then, production background/chunk rotation remains intentionally disabled.

Phone URLSession background upload is independent of Watch sampling. iOS force quit may interrupt background relaunch; reopening should restore queue processing. Users can pause/stop or revoke permissions.

Sources: https://developer.apple.com/documentation/watchkit/using-extended-runtime-sessions and https://developer.apple.com/forums/thread/685525.

Remote stop uses an immediate session-scoped message when reachable and a queued WatchConnectivity user-info command otherwise. The phone remains in recording state until the matching Watch stop acknowledgement arrives. Deferred commands for previous session IDs cannot stop a new recording. Delivery timing and wrist-down behavior require physical validation.
