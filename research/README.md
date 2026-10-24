# Offline research tools (no model training)

These tools read exported/legacy CSV, not `.bin` directly. Export new binary recordings as CSV before running them. The v1 numeric label dictionary does not yet cover all newer website activities; do not silently remap those labels. The physical receipt evaluator expects historical CSV transport hashes and cannot yet certify binary transport receipts. See the [current documentation index](../docs/README.md).

Use Python 3.11+ and a separate environment:

```sh
python3 -m venv .venv-research
.venv-research/bin/python -m pip install -r research/requirements.txt
.venv-research/bin/python -m unittest discover -s research -p 'test_*.py'
./tool/test_chunk_transport.sh
```

## Sampling report

```sh
.venv-research/bin/python research/data_tools.py quality /path/to/RAW.csv \
  --requested-hz 50 --max-gap-s 0.04 --output research-output/quality-run-01
```

Output: JSON cadence/coverage report and PNG of intervals, per-second counts and six axes. `--no-plots` skips PNG generation. Exit 0 means the configured coverage check passes, 2 means timing/coverage failed but reports were written, and 1 means invalid input. Use a fresh output directory for every run. Reports do not certify real hardware or guarantee fixed sampling.

## Prepare labeled data

In the iPhone recording detail, choose **匯出整次錄製與研究資訊**. Save manifest and all RAW chunks together without renaming files. Existing/guest records may lack research context; document and fill required metadata explicitly before preparing them. Preserve the original manifest and record any edits.

Fill an observer CSV using `observer-events-template.csv` and the experiment protocol. Activity, gesture and episode events remain separate. Activity rows form the output label waveform; full events and their uncertainty remain in `preparation.json`. Unobserved spans have empty labels. Self-reports and signal interpretations keep their provenance and do not become observed labels.

```sh
.venv-research/bin/python research/data_tools.py prepare /path/to/COLLECTION_manifest.json \
  --labels /path/to/observer-events.csv --target-hz 20 --max-gap-s 0.1 \
  --output research-output/prepared-run-01
```

Chunks are ordered by index and joined only with valid monotonic clocks and consistent participant/device context. Long gaps split segments; no samples are generated inside those gaps. Sequence loss, overlaps, missing chunks and clock resets reject preparation. Within each valid segment, six axes are aligned on a uniform grid. Downsampling uses anti-alias FIR filtering via [SciPy resample_poly](https://docs.scipy.org/doc/scipy/reference/generated/scipy.signal.resample_poly.html). Upsampling is identified and adds no sensor information.

Outputs: one CSV and label-alignment PNG per collection plus a hashed input manifest/report. CSV records interpolation/filtering flags, segment index, coverage validity and observed-label source/uncertainty. Filter edges are not removed automatically; exclude them when defining later feature windows. `coverage_valid=1` refers only to emitted spans, not to absent time or model validity.

## Try an explicitly synthetic fixture

```sh
.venv-research/bin/python research/make_synthetic_pilot.py research-output/synthetic
.venv-research/bin/python research/data_tools.py quality research-output/synthetic/[0-9A-F]*.csv \
  --requested-hz 20 --output research-output/synthetic-quality
.venv-research/bin/python research/data_tools.py prepare research-output/synthetic/manifest.json \
  --labels research-output/synthetic/observer-events.csv --target-hz 20 --max-gap-s 0.1 \
  --output research-output/synthetic-prepared
```

This six-second fixture compresses the chunk boundary to three seconds to exercise tooling. It is not a 30-minute hardware transfer test or a human pilot. RAW is immutable; prepared outputs use a different directory. No classifier, feature fitting, model weights or training commands are included.

## Physical acceptance

Follow [the physical test runbook](../docs/physical-test-runbook.md) for signed device builds, observer actions, fault injection and `physical_trials.py` evidence/report commands. Missing trials remain incomplete. Synthetic data cannot establish hardware acceptance.
