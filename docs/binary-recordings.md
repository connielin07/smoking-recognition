# Binary recordings and CSV export

New Watch recordings use binary files from capture through WatchConnectivity, iPhone storage, and server upload. Existing CSV remains readable and uploadable; the apps do not migrate or overwrite existing RAW. Export/share still produces the existing ten-column CSV contract. No interpolation, quantization, compression, or sensor timestamp changes are introduced.

## SMKRAW03 format

All offsets are bytes. Header length: 44; record length: 72.

| Offset | Type | Value |
| --- | --- | --- |
| 0 | 8 ASCII bytes | `SMKRAW03` |
| 8 | 36 ASCII bytes | Uppercase session UUID including hyphens |
| 44 + 72n | little-endian UInt64 | Sequence, starting at zero per chunk |
| +8 | little-endian Float64 | Unix timestamp, seconds |
| +16 | little-endian Float64 | Watch monotonic uptime, seconds |
| +24, +32, +40 | little-endian Float64 | ax, ay, az, m/s² |
| +48, +56, +64 | little-endian Float64 | gx, gy, gz, degrees/s |

At 60 Hz this is 4,320 bytes/second, approximately 7.78 MB per 30-minute chunk. All eight numeric values retain their original IEEE-754 double bits. Swift CSV conversion uses round-trippable Double strings; PHP uses 17 significant digits.

The journal identifies binary transfers with `type=motionBinary`, `schema=3`. SHA-256 and byte length always describe the original transport bytes. The Watch retains bytes until the phone has validated, synchronized and saved both RAW and metadata and returned an exact receipt. Recovery truncates only an unfinished trailing binary record; legacy CSV recovery still truncates an unfinished line. Invalid headers, incomplete records, nonfinite numbers and nonincreasing sequences/timestamps are rejected by readers.

CSV exports are derived files under `Exports/CSV` on iPhone. Collection manifests hash the exported CSV and retain `source_sha256` and `source_format` for binary provenance. Binary originals remain unchanged. Server download generates CSV into a temporary file for its ZIP and removes temporary files after delivery.

## Local loading

The account view renders cached credentials before loading history. Server list refresh runs separately; Watch/status/upload events refresh local state without repeating network history requests. Failed or pending network requests do not block local display.

`SummaryIndex` stores derived summaries separately from annotations, keyed by filename, size, modification time and index version. Existing CSV is scanned once on its first indexed read; later refreshes and launches reuse the summary. Receive and export integrity checks still inspect original bytes. The index can be deleted and rebuilt without losing recordings or annotations.

## Rollout

Deploy `research-web/storage.php`, `research-web/accounts.php`, and `research-web/public/index.php` together before installing the updated apps. The status response advertises `raw_formats: ["csv", "SMKRAW03"]`. Until that capability appears, the phone retains binary recordings locally without attempting an incompatible upload; CSV uploads continue. Capability checks are throttled to once per minute and retry on subsequent sync opportunities. No server database migration is required.

Update the paired iPhone and Watch apps together: old phone versions do not understand binary Watch transfers. Old Watch CSV transfers remain accepted by the updated phone. Build/test success does not confirm physical background transfer; a device recording/receipt/export smoke test is still required.

## Validation

- `sh tool/test_chunk_transport.sh`: binary rotation, recovery, receipts, ownership, capacity, malformed input, bit-exact CSV round trip, legacy pending CSV, immutable originals.
- `sh tool/test_native_research.sh`: legacy CSV annotation and export compatibility.
- `flutter test`: includes local display during a pending/offline server request and event burst request coalescing.
- `php research-web/tests/storage_test.php`: equivalent binary/CSV summary, charts and export; invalid binary rejection. Optional `BINARY_FIXTURE=/path/to/swift.bin` verifies Swift/PHP interoperability.
- `php research-web/tests/accounts_test.php`: binary upload, duplicate/conflict handling, unchanged storage, account ownership alongside existing account tests.

### Local verification on 2026-10-20

Both iOS and watchOS Debug simulator builds succeeded; all 34 Flutter tests and Flutter analysis passed. Native chunk tests passed in normal and research diagnostics builds, alongside legacy storage, sampling-rate and Watch-settings tests. PHP storage tests passed with a Swift-generated five-sample binary fixture. PHP upload/account tests passed using PHP WASM; that runtime lacks Argon2, so its test bootstrap substituted bcrypt for the existing password hash constant. This verifies upload/ownership behavior, not production Argon2 support. All three changed PHP production files passed syntax checks.

On this Mac, a copy of 46 existing CSV recordings took 1.704 seconds to summarize initially, then 0.00142 seconds with a fresh storage instance and persisted summaries. These timings measure local storage only, not iPhone UI or network latency. The signed Release apps were subsequently installed and launched on the paired physical iPhone and Watch; see the installation verification below.


### Server rollout and initial screen loading, 2026-10-20

Production now advertises `raw_formats: ["csv", "SMKRAW03"]`. PHP 7.4 native storage/account tests and production PHP syntax checks passed before deployment. The 44 existing recordings were converted from 130,276,221 CSV bytes to 48,275,848 binary bytes (62.94% smaller). All 44 binary summaries were validated by the production PHP reader; production CSV export of the largest file preserved all eight floating-point values bit for bit across 180,579 samples.

The private server backup is `/var/lib/smoking-research/backups/before-binary-20261019T172419Z/` (UTC timestamp). It contains a consistent SQLite backup, all original CSV files, SHA-256 manifest, prior PHP files and deployment result. SQLite integrity is `ok`; recording rows, identities, annotation/version history and collection context were preserved. Active RAW selection prefers `.bin`. Original CSV files also remain in `raw/` for exact duplicate retries from old app versions. Binary is stored in files; SQLite retains metadata. Neither the SQLite storage choice nor conversion of existing server files saves Watch battery; the Watch's binary capture/transfer path provides that benefit. Actual battery and transfer-duration improvements require physical measurement.

`research-web/stage_binary.py` stages a conversion from a verified private backup without changing live data. It validates IDs, finite/monotonic samples, exact numeric round trips, existing summary agreement, and backup hashes before producing a binary manifest. Staging output must be a new private directory. Installation requires validating the staged bytes and using the matching PHP reader before selecting binary files.

On iOS, Watch connectivity status now returns immediately and later connection updates arrive through events. Local history no longer waits for Watch activation, and Watch status events do not rescan history. Account and hand preferences render before cold history scans; the initial load begins after the first frame. Keychain account-state reads and background upload-session creation run off the main thread. Regression tests cover a pending Watch activation, pending local history scan, offline server and bursts of Watch events. The signed iOS/watchOS Release build passed. Physical initial-screen timing remains unmeasured.


### Web-read permission correction

The deployment-owned binary files originally had mode `0660` and could not be read by PHP-FPM's `www-data` identity. This was corrected on all 44 converted files to mode `0644` inside private `2770` parent directories, matching the existing approach for deployment-owned configuration. Original bytes and SHA-256 fingerprints were preserved. CLI tests alone did not catch this; subsequent authenticated HTTP verification covers every existing recording's preview and the largest full CSV export. Backups and staging directories remain private.


### Physical app update, 2026-10-20

Installed the signed Release build on the paired iPhone and Watch using their existing identifiers. Both apps launched successfully. All 54 original iPhone RAW/export recording files matched their pre-update SHA-256 fingerprints, and all four persisted Watch capture preferences matched their pre-update values. Watch storage had no active or pending recording files before installation. No recording was started for validation. Backups, installation/launch receipts and verification are under `tmp/app-update-20261020/`; physical startup latency and end-to-end binary recording/transfer remain unmeasured.
