# Sensor and chunk contract v3

New captures use the [SMKRAW03 binary container](binary-recordings.md) for storage and transfer. The ten-column CSV contract below describes exported and legacy RAW. Receipt hashes describe original transport bytes; export manifest hashes describe exported CSV.

RAW retains the original ten columns, including Unix seconds, monotonic watch uptime, three acceleration axes in m/s² and three angular-velocity axes in deg/s. Apple capture uses gravity-inclusive `CMDeviceMotion` acceleration and bias-corrected rotation rate in the Watch device coordinate frame. No wrist/orientation normalization occurs.

A collection is one manual recording. Its UUID remains the live/stop `sessionID`. The first RAW chunk uses that UUID, subsequent chunks get separate UUIDs. All chunks share `collection_id`, a zero-based `chunk_index`, and the unchanged clock anchor. RAW sequence numbers start at zero in each chunk; live preview sequence numbers run across the collection. Sequence continuity cannot establish sensor coverage: analyze uptime deltas.

Watch companion metadata includes requested Hz (20 default; 30, 50 and 60 selectable), source/units/frame, system model/OS, build revision, chunk duration/index, diagnostics, byte count and SHA-256. Hardware model precision, phone hardware/OS, peak memory and observer clock alignment are filled in the hardware report. Phone metadata supplies participant and hand/wrist context from the original collection draft, never from whichever account is logged in at receipt time. This metadata accompanies existing server uploads.

By default, chunks close at the first sensor callback reaching 1800 seconds from their first sample (research builds also offer 3600 seconds); sensor collection and the clock anchor continue. This is foreground rotation, not background runtime. Files write incrementally to disk. Closed RAW plus atomic metadata form the restart queue. Recovery trims incomplete final rows and marks unfinished chunks `process_restart`.

The phone validates RAW and checks SHA-256/bytes, synchronizes a staged copy, moves it to final storage, and saves/synchronizes metadata before sending a durable `chunk_receipt`. Identical duplicate files are re-acknowledged; changed bytes or IDs are rejected. A receipt must match local chunk ID, hash and byte count to release Watch RAW and chunk metadata. New acknowledged files have zero Watch retention; phone backups stay local. Existing legacy `Sent` backups are not silently deleted.

Unacknowledged Watch RAW has a 256 MiB limit and 32 MiB free-space reserve. Reaching either stops collection, retains collected samples and reports a storage error. Closed chunks retry on activation, reachability changes and every 60 seconds while the foreground app runs. Background delivery/relaunch timing is OS-controlled and requires physical acceptance. Legacy CSVs are recovered as individual collections; they lack newer sensor context and need manual documentation.

Manifest exports contain schema_version 1 and `chunks: [{raw, sha256, metadata}]`, with RAW basenames relative to the manifest. Save all exported files together. Required preparation metadata includes collection/index, participant, hands, requested rate, sensor source and revision. Unknown metadata is not invented. The common RAW units/time/identity contract is the proposed interface for a future Wear OS adapter; Apple/Wear sensor sources must remain distinguishable.

The server background gate stays disabled. Historical CSV one-hour trials are documented in the [physical test summary](watch-test-summary-20261012.md); the binary transport path requires its own physical acceptance. All-day recording remains unvalidated. No model is trained or enabled by this change.
