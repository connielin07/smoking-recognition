# Apple Watch 50 Hz long-trial comparison

Date: 2026-10-17. Times are Asia/Taipei. Each trial lasted approximately 65 minutes. Battery values below use the operator readings supplied for these trials.

| Measurement | 30 + 30 + 5 minutes | 60 + 5 minutes |
|---|---|---|
| Start | 18:03:02 | 19:17:17 |
| Target rate | 50 Hz | 50 Hz |
| Actual average rate | 50.160748 Hz | 50.160668 Hz |
| Samples | 195,627 | 195,627 |
| Maximum interval | 19.939 ms | 19.938 ms |
| Gaps / duplicated timestamps | 0 / 0 | 0 / 0 |
| Watch resident memory: start → observed peak → end | 34.98 → 51.41 → 44.08 MiB | 32.95 → 67.27 → 67.27 MiB |
| Operator battery | 82% → 64% | 64% → 39% |
| Battery used | 18 percentage points | 25 percentage points |
| Equivalent consumption | 16.62 percentage points/hour | 23.08 percentage points/hour |

Both trials have essentially the same sampling rate, about 0.32% above target, and pass the initial 48–52 Hz tolerance. All six axes and chunk boundaries are intact. Memory sampling was approximately every five seconds; no memory exhaustion or power-related interruption occurred. The 60-minute-chunk run had a higher memory peak and used 7 more battery percentage points, but these runs do not isolate chunk length as the cause.

Battery consumption rates assume the operator readings bracket exactly 65 minutes. Separate Watch diagnostic endpoints were approximately 80% → 65% and 65% → 45%; they differ in source/timing/granularity and have not replaced the operator readings.

## Transfer timings

Times include queueing and scheduling. The server column is the additional delay from durable phone receipt to upload completion, **not pure network upload duration**.

| Trial / file | Watch → iPhone | Additional delay to server completion | Total |
|---|---:|---:|---:|
| 30+30+5, chunk 1 (~30 min) | 54.9 s | 36 min 08 s | 37 min 02 s |
| 30+30+5, chunk 2 (~30 min) | 30.4 s | 6 min 36 s | 7 min 07 s |
| 30+30+5, chunk 3 (~5 min) | 10.7 s | 1 min 44 s | 1 min 55 s |
| 60+5, chunk 1 (~60 min) | 141.8 s | 91 min 26 s | 93 min 48 s |
| 60+5, chunk 2 (~5 min) | 127.4 s | 86 min 19 s | 88 min 27 s |

The server completion delays are substantial, particularly the 60 + 5-minute run. No upload-start event is available, so this evidence cannot distinguish queueing, account/annotation actions, app scheduling, connectivity or actual network transmission duration. Bluetooth versus Wi-Fi use was not logged.

All five downloaded server RAW files match the original Watch and durable phone fingerprints. Matching phone acknowledgements precede Watch releases; earlier chunks arrive durably before later chunk closure.

Detailed evidence: [full report, RAW, hashes, traces and plots](../research-output/physical-20261017/50hz-long-comparison/report.md). Local evidence is ignored by Git; links require those local files. No model training or production background-gate changes occurred.
