# Watch sampling rates

The menu selects the desired **recorded average rate**. Core Motion's requested
update interval is not a guarantee of the delivered rate. On the tested Watch
running watchOS 26.5, direct 30 Hz and 60 Hz requests delivered approximately
16.72 Hz and 33.44 Hz respectively; direct 20 Hz and 50 Hz requests delivered
approximately 20.07 Hz and 50.16 Hz.

For 30 Hz and 60 Hz recordings, the app now requests 100 Hz from Core Motion
and retains the first real sensor sample at or after each target deadline.
Deadlines use the original monotonic sensor clock. The app keeps the retained
samples' original timestamps and synchronized six-axis values. It does not
interpolate values, invent timestamps, duplicate samples, or fill interruptions.
Consequently, individual intervals vary with the source sensor ticks even when
the recorded average is close to the selected rate. Analysis that needs a
uniform time grid should resample explicitly and retain the original RAW file.
New recordings use binary RAW; CSV is generated on export.

20 Hz and 50 Hz keep their existing native capture path. The 30/60 Hz modes can
consume more sensor power because their acquisition request is 100 Hz. If the
source delivers fewer than 95% of the target rate over at least two seconds,
the app stops with `sampling_rate_unavailable`, preserves partial data, and
shows a rate error instead of silently treating the stream as the target rate.

Capture metadata includes `requested_hz`, `sensor_requested_hz`, and
`sampling_method` (`native` or `timestamp_selection`). Diagnostics also include
the measured source rate and source/selected sample counts. CSV columns and
units are unchanged; displayed `sampling_hz` continues to use the retained
samples' actual timestamp span.

Run `sh tool/test_motion_sample_rate.sh` for rate accuracy, timestamp preservation,
duplicate rejection, interruptions, native modes, and insufficient-input tests.
Changing the menu or passing these tests alone does not establish a physical
device's rate. Verify actual on-device timestamps before accepting a new Watch
or OS configuration.

Apple references:

- [Core Motion update interval](https://developer.apple.com/documentation/coremotion/cmmotionmanager/devicemotionupdateinterval)
- [Getting processed device-motion data](https://developer.apple.com/documentation/coremotion/getting-processed-device-motion-data)
