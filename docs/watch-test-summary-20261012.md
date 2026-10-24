# Apple Watch data-flow test summary

Test dates: 2026-10-11–2026-10-12, Asia/Taipei. Tests cover six-axis recording and data delivery; no model training or recognition-accuracy testing.

## Sampling rate

All four trials targeted **20 Hz** and measured approximately **20.066 Hz**, about **0.33% above target**, with no unexplained gaps or duplicate timestamps.

| Trial | Start (Taipei) | Target rate | Measured rate | Samples | Recorded duration |
|---|---|---:|---:|---:|---:|
| Stationary, 60 seconds | 2026-10-11 22:37:08 | 20 Hz | 20.066150 Hz | 1,204 | 59.952 s |
| Moving, 60 seconds | 2026-10-11 22:38:30 | 20 Hz | 20.066488 Hz | 1,204 | 59.951 s |
| 65 minutes, 30-minute chunks | 2026-10-11 21:27:00 | 20 Hz | 20.066245 Hz | 78,259 | 3,899.982 s |
| Moving, 65 minutes, 60-minute chunks | 2026-10-11 23:11:50 | 20 Hz | 20.066251 Hz | 78,259 | 3,899.981 s |

The short moving and stationary trials differed by only **0.000338 Hz (0.001683%)**. Both had a maximum sample interval of **49.836 ms**. No meaningful sampling-rate difference was observed in these two short recordings; this does not establish the result across other rates, devices, or movement conditions.

Both long trials retained all six axes and continuous timestamps across chunk boundaries. The 30-minute-chunk trial produced approximately **30 + 30 + 5 minutes**; the 60-minute-chunk trial produced approximately **60 + 5 minutes**. Recording continued while earlier files transferred.

## Watch memory and battery consumption

| Long trial | Resident memory: start → observed peak → end | Battery consumption |
|---|---|---|
| 30 + 30 + 5 minutes | **52.67 → 151.45 → 127.28 MiB**; memory grew during recording | Operator reading **68% → 56%**: **12 percentage points** over 65 minutes, approximately **11.1 percentage points/hour** |
| 60 + 5 minutes, moving | **47.52 → 59.34 → 59.09 MiB**; mostly **45–49 MiB** during recording | Watch diagnostic readings approximately **55% → 45%**: approximately **10 percentage points** over 65 minutes, **9.2 percentage points/hour** |

Memory was much steadier in the latest trial. Neither trial had an observed crash or memory-exhaustion interruption. Differences between runs and builds prevent attributing the improvement to chunk length alone or proving that the earlier memory-growth issue has been fixed.

Memory readings were sampled approximately every five seconds; peaks between readings may not be captured. The two battery measurements come from different sources: operator readings versus Watch diagnostics. Battery consumption is approximate and is not a measurement of power in watts or a projection of all-day battery life.

Memory and battery figures for the two short trials were not included in this comparison.

## Transfer times

Times begin when each Watch file closes. Watch → iPhone ends at durable phone receipt; the additional server time ends at server upload completion. These measurements include queuing, scheduling, and saving, rather than pure network throughput.

| Trial/file | Watch → iPhone | Additional time to server | Total: Watch file closure → server completion |
|---|---:|---:|---:|
| 60 s stationary, 22:37 | 0.89 s | 1.70 s | **2.59 s** |
| 60 s moving, 22:38 | 1.60 s | 1.85 s | **3.45 s** |
| First 30-minute chunk | 9.8 s | 6.9 s | **16.6 s** |
| Second 30-minute chunk | 10.5 s | 24.0 s | **34.5 s** |
| Final 5-minute chunk, 30-minute-chunk trial | 2.8 s | 2.9 s | **5.7 s** |
| 60-minute chunk | 22.2 s | 8.7 s | **30.9 s** |
| Final 5-minute chunk, 60-minute-chunk moving trial | 4.1 s | 2.9 s | **7.0 s** |

Totals were calculated from original timestamps before rounding, so displayed components may not sum exactly to the displayed total. These trials do not establish that movement or chunk length caused the transfer-time differences.

For both long trials, Watch closed-file hashes and sizes matched durable iPhone RAW and downloaded server RAW exactly. Watch release followed durable iPhone acknowledgement. Earlier chunks were acknowledged before the next chunk closed.

## Evidence and limits

| Trial | Collection ID | Local evidence report |
|---|---|---|
| Stationary, 60 seconds | `747DB4FE-F667-4C01-809A-073896A97862` | [Stationary versus moving](../research-output/physical-20261011/moving-vs-stationary/report.md) |
| Moving, 60 seconds | `9237E840-C14F-464A-9712-B47C446008A8` | [Stationary versus moving](../research-output/physical-20261011/moving-vs-stationary/report.md) |
| 65 minutes, 30-minute chunks | `E9714BD6-F69C-4DB9-BF12-D906582E70AF` | [30-minute-chunk report](../research-output/physical-20261011/background-65m/report.md) |
| Moving, 65 minutes, 60-minute chunks | `002B67EF-23A6-4FF1-9DE8-CE1B7FFBC01C` | [60-minute-chunk report](../research-output/physical-20261012/hour-moving/report.md) |

Evidence reports link to preserved RAW, metadata, diagnostic traces, hashes, and cadence/resource plots. The `research-output` directory is ignored by Git; these links require the local evidence files.

The long trials establish continuous capture and online chunk delivery for these 20 Hz research recordings. They do not establish all-day recording, full-duration app-background behavior, force-quit continuity, offline backlog recovery, 50 Hz performance, or recognition accuracy. The earlier failed foreground-only long attempt remains a separate failed trial. Production background gates remain unchanged.


## Additional 50 Hz long trials — 2026-10-17

[50 Hz comparison: sampling, memory, transfer delays and battery](watch-50hz-long-comparison-20261017.md). Both 65-minute trials captured 195,627 samples at approximately 50.1607 Hz without gaps or duplicated timestamps. The 30 + 30 + 5-minute run had 51.41 MiB observed peak memory and used 18 battery percentage points by operator readings; the 60 + 5-minute run peaked at 67.27 MiB and used 25 percentage points. Watch-to-phone receipt took 54.9/30.4/10.7 seconds versus 141.8/127.4 seconds. Server completion occurred substantially later and includes waiting/scheduling rather than isolated upload time. All five origin/phone/downloaded server RAW fingerprints match. These later results establish 50 Hz capture/delivery for these trials separately from the original 20 Hz summary above.
