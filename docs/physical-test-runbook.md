# Actual Watch test execution

This runbook covers recording and transport; see [activity training](activity-training.md) for model validation. Simulator/native fixtures verify software behavior only. A physical trial passes only with the prescribed continuous recording, observed activity and matching evidence.

## Build and install

Run `./tool/build_physical_research.sh` with the signing team configured in Xcode. It builds signed device artifacts with research diagnostics and 1,800-second rotation. Install the iPhone app first, wait for completion, then install its embedded Watch app; concurrent installations can conflict. Trust the development profile on each device if required.

```sh
xcrun devicectl device install app --device PHONE_UDID tmp/physical-research/Build/Products/Release-research-iphoneos/Runner.app
xcrun devicectl device install app --device WATCH_UDID tmp/physical-research/Build/Products/Release-research-iphoneos/Runner.app/Watch/SmokingWatch.app
```

Record phone/Watch model, OS, revision, signing/build settings, dedicated test account confirmation, dominant hand/wearing wrist, starting batteries, charging state and available storage. Do not put passwords/tokens/email in the report.

## Conduct trials

Use a dedicated account and Wi-Fi uploads. Save dominant hand/wearing wrist on the phone. Select rate, condition and duration on the research Watch screen before starting from the phone; keep the Watch app foreground. Short trials automatically stop after 60 seconds; long trials after 65 minutes. Keep the phone foreground for resource measurements. Record any lifecycle interruption as an actual failure of the relevant continuous trial.

1. At 20, 30, 50 and 60 Hz, perform stationary, wrist movement, hand-to-mouth and wrist lowering, each 60 seconds × three repeats. Each repeat is a separate collection.
2. Record 65 minutes online at each rate. Expect two approximately 30-minute chunks and a short final chunk. Observe queue/receipt progress during recording. Mark the hand-to-mouth sequence with Unix observer timestamps from minute 29 to 31; the same collection provides online and boundary evidence.
3. At the usable rate, record 65 minutes offline after confirming the phone's Bluetooth/Wi-Fi are disabled and WatchConnectivity is unreachable. Record reconnection Watch uptime; observe recovery for 30 minutes. Pending files remain incomplete until received.
4. Separately exercise leaving the Watch app, terminating/relaunching it, phone restart, disconnect/reconnect, and stop while disconnected. Confirm partial-data preservation, explicit reasons, original ownership and isolation from later collections.
5. Record idle 5 seconds → five simulated-straw gestures → idle 5 seconds → drinking/eating including spoon, fork and small snacks. Use `research/observer-events-template.csv`; distinguish simulated activity and uncertain/unobserved periods.

Use **Export diagnostics** on the Watch after all receipts arrive. Phone recording details export the entire collection, manifest and available Watch/phone traces. Save RAW beside its manifest and preserve exports unchanged. Download corresponding server RAW from website ZIPs after annotation confirmation and extract into a separate server evidence directory. Phone-only evidence cannot certify server delivery.

## Research-only faults and storage fixtures

Normal builds compile out instrumentation/fault switches. Research phone launch arguments consume a fault once per launch:

- `--research-drop-next-receipt`: durable phone copy succeeds; suppress one acknowledgement. Watch retains/retries RAW; phone re-acknowledges duplicate delivery.
- `--research-duplicate-next-delivery`: invoke the phone receiver twice for the same delivered file. This tests receiver idempotence, not duplicated radio packets.
- `--research-fail-next-storage`: fail before phone storage; no receipt is issued.

Launch through `xcrun devicectl device process launch --device PHONE_UDID com.connielin07.smokingRecognition.watchkitapp --research-drop-next-receipt` after explicitly closing the phone app between separate fault trials. Preserve traces and RAW; don't inject faults into acceptance trials intended to measure normal online delivery.

`./tool/test_chunk_transport.sh` uses reduced capacity/reserve fixtures without filling the Watch. Run `./tool/test_native_research.sh`, `./tool/test_research_diagnostics.sh`, `flutter analyze`, `flutter test`, and Python tests before physical acceptance.

## Binary RAW and historical evidence

New Watch/phone transport uses `.bin`; CSV is a derived export. Watch and phone transport hashes must match the original binary bytes. Export manifests hash CSV separately and carry `source_sha256` for binary provenance. Compare the same representation when checking a downloaded CSV; CSV and binary hashes are expected to differ. Keep both the transport fingerprint and exported CSV fingerprint.

The automated `physical_trials.py` receipt evaluator currently expects CSV transport hashes. Use it for the preserved historical CSV trials; it cannot certify new binary transport acceptance yet. Do not mark a binary trial passed solely from that evaluator or from matching CSV exports. See the [binary contract](binary-recordings.md) for current validation limits.

## One report with evidence

```sh
.venv-research/bin/python research/physical_trials.py init research-output/run-01/run.json
.venv-research/bin/python research/physical_trials.py attach research-output/run-01/run.json rate-20-stationary-1 research-output/run-01/evidence.json
.venv-research/bin/python research/physical_trials.py report research-output/run-01/run.json --output research-output/run-01/report
```

Edit run `setup` with measured device/session details. Evidence paths are relative to the run JSON's directory. One example:

```json
{
  "manifest": "trial/COLLECTION_manifest.json",
  "traces": ["trial/phone-trace.jsonl", "trial/watch-trace.jsonl"],
  "server_raw_directory": "server-raw",
  "physical_devices_confirmed": true,
  "observed_condition_confirmed": true,
  "devices_uncharged_confirmed": true,
  "observer_events": "observer-events.csv"
}
```

Only set confirmation flags after observing the stated facts. For offline evidence also supply `offline_connectivity_confirmed` and `reconnected_watch_uptime_s`. For interruptions supply `interruption_observations_confirmed` with an accompanying observation log. Labels need `spoon_fork_snacks_confirmed`. Attach the same long-trial evidence to its online and boundary case. Missing evidence remains incomplete; measured acceptance violations fail. Cadence JSON/plots retain the original rate and gaps; boundary/label plots are derived artifacts and do not replace RAW. Resource reports use memory, free space and battery points/hour without inventing a battery budget.

The report has 35 cases. Preserve individual timing/error details and diagnostics beside it; operator confirmation is still required for conditions/recovery which software cannot observe. Compare stationary/moving cadence in the per-case JSON and plots before considering resampling.

After the 30-minute acceptance gate passes, build with `RESEARCH_CHUNK_SECONDS=3600 RESEARCH_30_MIN_PASSED=yes ./tool/build_physical_research.sh`, record 65 minutes at the accepted rate and repeat integrity/resource checks. Do not enable that override before actual acceptance. Background recording and Wear OS are separate future validations.


## Selecting one-hour chunks on the Watch

After the physical 30-minute gate has passed, open the research Watch app and choose **區塊長度 → 60 分鐘一個檔案**. Select **試驗長度 → 65 分鐘** separately, then start from the iPhone to keep explicit account ownership. Expected output is approximately 60 + 5 minutes, not one 65-minute file. The 30-minute setting remains available and is the default for a fresh installation; the Watch remembers subsequent choices. Large setting rows open scrollable choice lists; tap a choice to select it and return. Configuration is locked during startup, recording and stop.

The previous 65-minute run showed increasing resident memory. Retain resource traces and compare growth when physically testing the one-hour option; do not treat fixture rotation tests as hardware endurance acceptance.
