# Next steps after the 2026-10-05 meeting

Historical proposal and repository snapshot from 2026-10-11. The baseline table and pending-work statements below describe that date, not current implementation status. Use the [documentation index](README.md), [binary flow](binary-recordings.md), and [physical test summary](watch-test-summary-20261012.md) for subsequent changes and measurements.

Implementation update (2026-10-11): software for configurable research sampling, foreground 30-minute rotation, durable receipt acknowledgement, collection export, quality reporting, gap-aware resampling, label alignment and the experiment protocol is implemented. Model training and mobile model deployment are excluded at the user's request. Physical sampling/transport/battery validation, actual pilot collection and any Wear OS implementation remain pending. See `research/README.md` and `docs/experiment-protocol.md` for usage, and `docs/implementation-validation-20261011.md` for implementation/test status.

Planning date: 2026-10-11. Based on `/Users/lin/Downloads/會議記錄三20261005.md` and inspection of this repository. This is a proposed implementation and experiment plan; physical acceptance has not been established by this review.

## Recommended next milestone

Produce a reproducible, labeled six-axis pilot dataset with a sampling-quality report and demonstrated loss-free 30-minute chunk delivery. Use that dataset to build a desktop baseline before adding recognition to the phone.

The existing capture/upload/annotation infrastructure is a useful starting point. Reliable measurements and labels are the immediate bottleneck.

## Baseline review before implementation

| Meeting requirement | Repository evidence | Remaining work |
| --- | --- | --- |
| Preserve six axes and timestamps | `ios/WatchApp/MotionRecorder.swift` writes ten-column CSV with Unix time, uptime, sequence, ACC and GYR | Keep originals immutable; document that Apple data is gravity-inclusive acceleration and bias-corrected angular velocity, not raw sensor ADC readings |
| Verify sampling, investigate 50 Hz | Recorder requests 20 Hz; native/server summaries calculate average sampling rate | Add configurable research rate and detailed cadence analysis; compare 20/50 Hz on hardware |
| Transfer 30-minute chunks, release watch storage | CSV is written incrementally to disk; transfer starts after stop; transport completion moves files into `Sent` | Implement rotation, durable receipt acknowledgement and bounded retention; disk writing already bounds the live sample batch, but backups currently accumulate |
| Handle events spanning chunks | Server supports collection IDs and clipped interval exports | Watch/phone must propagate a shared collection ID; preprocessing/inference must preserve continuity across valid boundaries |
| Phone storage and automatic server backup | Native phone storage and disk-backed uploads exist | Verify end-to-end on real devices, including offline recovery and byte integrity |
| Timed confounder labels and evaluation | Website supports activity intervals and annotation versions | Freeze a numeric label dictionary, capture independently observed timing, add sequence plots and evaluation |
| Desktop training, then phone parity | Demo energy heuristic exists; real Watch UI does not use it | Add offline preprocessing/training/evaluation and later mobile inference |
| Google watch / Android phone | Android has a Flutter activity shell; no Wear OS recorder is present | Confirm procurement and platform priority; implement a separate sensor/transport adapter if Android is required |

## 1. Establish sampling quality first

Deliverables: a versioned sensor contract, an offline Python CSV quality tool, and a physical-device report.

- Record requested rate, hardware/OS, sensor source, units, wrist, dominant hand, collection mode and software revision in companion metadata. Preserve the existing RAW columns.
- Analyze uptime deltas: median, p95/p99, maximum interval, per-second sample counts, duplicates, timestamp reversals, sequence gaps and durations without observations. Plot cadence over time alongside all six axes.
- Do not treat sequential row numbers as proof of uninterrupted sensing: the recorder assigns a sequence only when a callback arrives. A sensor pause can leave sequence numbers contiguous.
- Make the research target rate configurable. Run repeated stationary, wrist-motion and hand-to-mouth trials at requested 20 Hz and 50 Hz. Include wrist lowering and phone disconnection. Report measured rates rather than claiming the requested interval guarantees them.
- Treat the meeting's 48–52 Hz range as an initial criterion for a 50 Hz trial; average rate alone cannot establish quality. Agree a maximum gap and usable-window policy before training.
- Choose the training rate from measurements and the experiment requirements. Resampling 20 Hz observations onto a 50 Hz grid does not create 50 Hz information.

Exit: a real-device report supports a rate choice, identifies coverage limits, and defines how invalid spans will be excluded. The quality tool flags synthetic jitter, gaps and duplicates correctly.

## 2. Implement and validate 30-minute chunk transport

Dependencies: shared collection metadata and a usable recording mode on the selected hardware. Work can begin in a foreground research build; chunking does not establish background capture.

- Rotate the active CSV every 30 minutes without stopping sensor collection. Each chunk gets a unique session ID, shared collection ID and chunk index. Define sequence numbering and preserve uptime across rotation.
- Transfer closed chunks while the next chunk records. Persist the queue and chunk metadata so restart and offline recovery are deterministic.
- Add an application-level acknowledgement after the phone has durably stored and validated the file. Include chunk identity, byte count and content hash; make duplicate receipt/acknowledgement safe. WatchConnectivity transport completion alone is insufficient for deletion.
- Release acknowledged Watch files under a bounded retention policy. Retain unacknowledged data; define storage limits and an explicit stop/error behavior when offline storage fills. Phone RAW backups remain available.
- Measure actual file size, transfer latency, queue backlog, peak memory, free storage and battery change on both devices. Verify the complete chain: Watch → phone → server → downloaded RAW.
- Test disconnect/reconnect, process termination, failed phone storage, lost acknowledgements, duplicate delivery and an event deliberately spanning a chunk boundary. Compare hashes and boundary timing; require no unexplained missing/duplicate samples.
- Check the existing server's 50 MB upload limit against measured chunk sizes before considering one-hour chunks.

Exit: at least two consecutive 30-minute chunks arrive intact, a boundary-spanning event remains continuous, and storage is released only after durable receipt. Attempt one-hour chunks only after this passes.

`docs/background-validation.md` currently proposes ten-minute rotation after all-day validation. Reconcile that document with the meeting's newer 30-minute pilot proposal when implementing this milestone. Keep the production background gate disabled until its separate acceptance requirements are met.

## 3. Freeze the pilot protocol and labels

Deliverables: `docs/experiment-protocol.md`, a versioned label dictionary and a pilot export.

- Use the meeting's ordered blocks: idle 5 seconds → five target puffs/gestures → idle 5 seconds → confounder block. Add drinking, eating with spoon/fork, small snacks, face touching and other relevant hand-to-mouth actions. Record posture and hand/wrist combinations.
- Keep actual smoking and simulated-straw gestures distinct. A simulated gesture dataset alone cannot validate smoking recognition.
- Define 0 as observed idle, assign stable codes within 1–10 to agreed activities, and reserve 11 for observed others. Unlabeled time and missing sensor coverage need separate masks, not idle/others labels.
- Use a timestamped observer event log or synchronized reference recording. Quantify timing alignment error. Store source, annotator and uncertainty; preserve user reports separately from verified observations.
- Separate activity intervals, individual puff/gesture events and smoking episodes. The same label duration should not silently serve all three tasks.
- Start with a small multi-participant feasibility pilot, then use its quality and class coverage to size the main study. Split participants/collections before generating overlapping windows.

Exit: all retained pilot spans have interpretable labels or explicit unknown/invalid masks; exported RAW and annotations align on one time basis, including chunk boundaries.

## 4. Build the desktop baseline

Deliverables: a reproducible Python pipeline with pinned dependencies, dataset manifest, quality report, trained baseline and held-out evaluation.

- Join chunks by collection ID and monotonic timing before windowing. Do not bridge actual recording gaps. Keep labels, wrist orientation and device source explicit.
- Resample six axes to the selected uniform rate only inside acceptable spans. Flag interpolated points, cap interpolated gap length, and use anti-alias filtering when reducing rate. Keep processed data separate from RAW.
- Start with time-domain features and a simple classifier, such as logistic regression or a random forest. Select window duration/overlap on training and validation data.
- Fit preprocessing and model parameters using training data only. Hold out participants and preserve complete collections in one split; overlapping windows must not leak into the test set.
- Report per-class precision, recall, F1 and confusion matrices, false positives per hour on negative recordings, and event/episode metrics using predefined matching rules. Plot Ground Truth and Prediction on the same timeline.
- Use the existing heuristic only as an explicitly identified comparison. Do not apply published accuracy figures to this implementation.

Exit: an untouched test set has reproducible results, confounder errors are visible, and a model/preprocessing version is ready for mobile parity testing.

## 5. Port inference and test parity

- Select the phone runtime after choosing the baseline model. Export preprocessing settings, label mapping, weights and model version together.
- Replay identical held-out inputs through desktop and phone implementations. Compare feature values, scores and decisions with defined tolerances; then measure phone latency, memory and battery on hardware.
- Maintain sliding-window state across valid chunks and reset across true gaps. Verify the same boundary-spanning fixtures on desktop and phone.
- Treat the meeting's 97% desktop / 95–96% phone figures as examples, not acceptance targets. Require measured parity and agreed detection/false-positive targets.
- Defer on-device training until the desktop baseline and mobile inference are stable.

## Platform dependency and ownership

The working capture implementation is Apple-specific. Continue using it for the pilot if available devices can support the agreed protocol. In parallel with procurement decisions, specify a common cross-platform data contract. If Google/Wear OS is the primary experimental platform, its recorder and durable transport become a prerequisite for that platform's pilot; do not assume the Android shell provides them. Evaluate sampling and runtime behavior separately for each platform, and distinguish device domains in model evaluation.

Student/team: sampling report, chunk transport, protocol/labels, dataset and desktop baseline. Teacher/lab: confirm hardware availability/specifications, provide the referenced drinking protocol and chapters 7–9, and review the final experiment and acceptance criteria.

## First implementation work package

1. Add the offline RAW quality tool and focused fixtures for timing failures.
2. Add requested-rate/device metadata and a configurable 20/50 Hz research recorder; adjust rate-dependent diagnostics and UI together.
3. Execute the hardware sampling matrix and save its report.
4. Implement collection propagation, 30-minute rotation and durable receipt acknowledgement with recovery tests.
5. Finalize the label dictionary/protocol and collect the labeled pilot before training.

Planning review used source and documentation inspection. It did not run the app, rerun the existing test suite, verify deployed server behavior, or establish physical sampling/battery results.
