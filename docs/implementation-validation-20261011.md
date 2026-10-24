# Implementation and software validation — 2026-10-11

Historical implementation log with dated follow-up trials. Preserve the original results and test counts as evidence, rather than treating them as the current test suite or feature status. Current guidance is in the [documentation index](README.md) and [binary recording guide](binary-recordings.md).

Implemented the data-collection and preparation portion of `next-steps-20261011.md`. Model training and model deployment are excluded by request.

| Deliverable | Status |
| --- | --- |
| Research Watch 20/50 Hz selector and rate-dependent batching/gap diagnostics | Implemented; simulator build passes |
| Sensor, OS, revision, collection and chunk metadata | Implemented; participant/hand ownership inherited from original phone draft |
| Foreground 30-minute RAW rotation with stable collection identity | Implemented; exact 1800-second boundary tested with synthetic timestamps |
| Durable phone receipt using chunk ID + SHA-256 + bytes | Implemented; transport completion does not release Watch RAW |
| Restart recovery, duplicate re-ack, conflicting bytes rejection, offline capacity stop | Native synthetic tests pass |
| Whole-collection export with relative-path manifest | Implemented in recording detail; native manifest export tested |
| Collection count independent of number of chunks | Implemented; Flutter tests pass |
| Offline cadence JSON and six-axis plots | Implemented; timing error fixtures pass |
| Gap-aware six-axis preparation and anti-alias downsampling | Implemented; known high-frequency signal attenuation tested |
| Stable numeric labels, provenance, uncertainty, event levels and alignment plots | Implemented; unknown/self-reported spans stay unobserved |
| Experiment protocol and hardware report | Protocol and empty report template ready; real measurements pending |
| Actual human pilot, physical battery/transport acceptance | Pending physical-device work |
| Wear OS adapter | Pending lab platform/hardware decision |
| Training, trained inference and phone parity | Excluded; no model trained or enabled |

Validation performed:

- `flutter analyze`: no issues.
- `flutter test`: all 33 tests pass.
- `./tool/test_native_research.sh`: storage checks pass.
- `./tool/test_chunk_transport.sh`: rotation, receipt, restart, ownership, export, corruption/conflict and capacity checks pass.
- `./tool/test_capacity.sh`: 1,872,000 synthetic samples / 150,340,993 bytes / 20 Hz, no sequence gaps. Development-Mac disk/parser check only.
- `.venv-research/bin/python -m unittest discover -s research -p 'test_*.py'`: all 12 tests pass (including physical-report acceptance fixtures).
- `flutter build ios --simulator --debug`: succeeds.
- Watch simulator research build with `RESEARCH_DIAGNOSTICS`: succeeds.
- Synthetic generator → quality reports → preparation/alignment plots: succeeds. Two short chunks form one collection and an activity label crosses their boundary.

The synthetic fixture uses compressed timing and cannot establish 30-minute radio transfer performance. No physical sampling, battery, observed human activity, all-day runtime or deployed-server acceptance is claimed. Production background mode remains disabled. A local server contention fix is tested but has not been deployed.

Usage: [`research/README.md`](../research/README.md). Physical tasks: [`experiment-protocol.md`](experiment-protocol.md) and [`physical-validation-template.md`](physical-validation-template.md).

## Physical execution update

Signed research builds were installed on iPhone 17 Pro (iOS 26.6) and Apple Watch Series 11 (watchOS 26.5). The Watch app launches. After a temporary SQLite lock, the operator successfully logged into the phone app.

First physical capture: collection `2A14E7F4-4C19-48A6-8D06-4E7E177827B5`, requested 20 Hz, research condition `stationary`, 60-second automatic stop. Measured 1,204 samples over 59.9519 seconds, average 20.0661 Hz; median/p95/p99/max interval about 49.835/49.836/49.836/49.837 ms, zero duplicate timestamps/sequence gaps and no interval above 100 ms. Watch closed hash/size matches phone and downloaded server RAW; the durable phone receipt precedes Watch release. The operator subsequently confirmed completion of the assigned trial. The first 20 Hz stationary repeat passes; the other two repeats and movement comparisons remain pending. Thirty-minute delivery, resources, movement trials, offline recovery, interruptions and labels remain incomplete.

Run evidence and generated report are kept under ignored `research-output/physical-20261011/`. Instructions: [physical test runbook](physical-test-runbook.md). No training has run.


Two additional operator-confirmed stationary 20 Hz trials completed at 19:09/19:10 Taiwan time. Both contain 1,204 samples over approximately 59.952 seconds; rates are 20.06575 and 20.06589 Hz. Timing, six-axis RAW, Watch origin fingerprint, phone receipt and Watch release checks pass. These two Watch-started collections arrived without account/wrist context and have not uploaded to the server. They remain incomplete for full acceptance pending explicit phone ownership confirmation and downloaded server hash comparison. Original RAW is retained; ownership is not inferred from whichever account is currently logged in.

The operator explicitly confirmed ownership of both additional trials on the iPhone. Updated metadata now includes account/wrist context, and downloaded server RAW matches each original Watch/phone fingerprint exactly. All three stationary 20 Hz cases pass; 32 other physical cases remain incomplete. Pre-claim metadata/manifests and unchanged RAW are preserved beside the report.


## Data-flow-only long trial

The user narrowed ongoing validation to data flow, excluding further movement/sampling/label trials. The reported 20 Hz / 65-minute online attempt (collection `268E38DA-6C1F-4B1A-AB3C-5B4262881D75`) captured only 191.662 seconds from 19:18:28 to 19:21:39 Asia/Taipei, then stopped with `scene_background`. One partial file contains 3,847 six-axis samples / 762,040 bytes. Watch origin, durable phone copy and downloaded server RAW hashes/sizes match; Watch release occurred 1.814 seconds after closure, and device inventory shows no recording CSV retained. Partial delivery passes. Continuous 65-minute/30-minute-chunk acceptance fails; no rotation/boundary occurred. This is a foreground feasibility failure and does not demonstrate memory exhaustion. Preserve the scoped report at ignored `research-output/physical-20261011/data-flow-report.md`; remaining earlier proposed sampling/label cases are outside the current requested scope.


## Watch walking background implementation

Research Watch recording now waits for an authorized, running walking workout session. Its research-only Info.plist and entitlements include `workout-processing` and HealthKit. No GPS, workout builder, or Health workout save is used. In-session background transitions preserve capture; manual stop, deadline, sensor/storage errors and workout termination close partial files and end the runtime. Attempt/session guards reject stale callbacks and duplicate starts; phone requests receive success only after capture begins. Production retains its foreground behavior. Watch selector resizing and iPhone force-quit validation remain subsequent work.

Validation: native capture lifecycle checks passed (duplicate start, cancellation, stale success/failure, startup failure/retry, termination). Existing native transport/storage/diagnostics, Flutter analysis and 33 tests, and 12 Python tests passed. Signed physical research and normal foreground Watch simulator builds passed. Signed entitlement and installed plist were inspected for HealthKit/workout-processing. Physical short walking/background and subsequent 65-minute tests remain incomplete pending operator participation; the earlier `scene_background` trial remains failed, not reclassified by this implementation.


The subsequent operator-confirmed short walking trial passed: collection `79D0CAD7-8DF4-405C-AF0F-1407A63288C4`, 1,204 six-axis samples, 59.952 seconds, 20.06595 Hz, zero unexplained gaps. Watch lifecycle logs show at least 17.542 seconds in background with 352 samples. Normal trial-duration closure, origin/phone/server hash equality, durable receipt before Watch release; receipt latency 1.245 seconds. Full evidence and plot: ignored `research-output/physical-20261011/background-short/report.md`. The 65-minute walking/30-minute-chunk gate remains incomplete; no production background gate was enabled.


## Subsequent 65-minute walking online trial: PASS

Operator-confirmed collection `E9714BD6-F69C-4DB9-BF12-D906582E70AF` recorded 78,259 finite six-axis samples over 3,899.982 seconds, average 20.066245 Hz, with 30 + 30 + 5-minute chunks, zero unexplained gaps and matching Watch/phone/downloaded server hashes. Boundary intervals were 49.835/49.834 ms. Durable phone receipts arrived 9.786/10.497/2.765 seconds after closure, before later chunks closed; Watch release followed every receipt. Post-trial Watch inventory had no recording CSV. The long trial logged inactive/active transitions; short-trial app-background validation remains separate.

Watch resident memory (781 five-second readings): 52.67 MiB initial, 151.45 MiB peak, 127.28 MiB final. The trial completed without memory exhaustion, but memory rose over time; its cause and long-duration plateau need investigation before extending duration. Operator battery 68% to 56% (12 percentage points over 65 minutes, 11.08 percentage points/hour); separate Watch diagnostic endpoints 70% to 55% are preserved without substituting for operator readings. Evidence, hashes and plots: ignored `research-output/physical-20261011/background-65m/report.md`. No production gate changed and no model training occurred.


## Watch chunk selection and larger controls

The research Watch now offers **區塊長度 → 30 分鐘一個檔案 / 60 分鐘一個檔案**, independent of **試驗長度 → 60 秒 / 65 分鐘**. Chunk preference persists on the Watch and applies to the next collection; 65 minutes with 60-minute chunks produces a full hour chunk plus the final approximately five-minute chunk. Existing pending files retain their original chunk durations, metadata and hashes. Normal builds retain 30-minute chunks.

Research sample rate, condition, trial duration and chunk duration now use full-width navigation rows (minimum 64 points) and separate checkmarked choice buttons (minimum 56 points), wrapping text and scrollable content. Configuration stays disabled while preparing/recording/stopping. Root layouts were inspected on 40 mm and 46 mm Watch simulators; screenshot artifacts are ignored at `tmp/watch-options-ui/`.

Native transport tests now verify 3,600-second rotation, 1,800-second rotation, rejection of active/invalid changes, and recovery of pending files from collections with different configured durations. Native transport, lifecycle, storage and diagnostics tests passed; signed research Watch/iPhone, research Watch simulator and normal foreground Watch simulator builds passed. The new 60-minute rotation option has not yet passed a physical one-hour-chunk trial; the earlier 30-minute gate remains the measured result.


## 2026-10-12 moving trial with one-hour chunks: PASS

Collection `002B67EF-23A6-4FF1-9DE8-CE1B7FFBC01C` recorded 78,259 six-axis samples over 3,899.981 seconds at 20.066251 Hz. The configured 3,600-second rotation produced approximately 60 + 5-minute files; no unexplained gaps or duplicate/reversing timestamps, and the boundary interval was 49.838 ms. Watch origin, phone and downloaded server RAW hashes/sizes match. The hour file reached durable phone receipt 22.172 seconds after closure, then server completion 8.706 seconds later (30.878 seconds total). The final short file took 4.097 + 2.950 seconds (7.046 seconds total). Watch release follows both exact receipts.

Watch-only resource samples: 47.52 MiB initial, 59.34 MiB peak, 59.09 MiB final; most of capture stayed about 45–49 MiB. No sustained growth comparable to the previous trial was observed, but differing runs/builds do not establish a cause or prove a memory issue was fixed. Watch battery diagnostics approximately 55% to 45%, about 9.23 percentage points/hour; no exact operator battery endpoints supplied. Lifecycle logs show inactivity/activation, not a full-duration scene-background transition. Independent post-trial Watch file inventory timed out; cleanup is supported by matching chunk-release traces. Full RAW, hashes, trace evidence and plots: ignored `research-output/physical-20261012/hour-moving/report.md`. Physical one-hour rotation/data-flow acceptance passes for this trial; production background gates remain unchanged.
