#!/usr/bin/env python3
"""Offline quality reporting and gap-aware dataset preparation. No model training."""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import platform
import sys
from pathlib import Path
from uuid import UUID

import numpy as np

HEADER = ["session_id", "sequence", "timestamp_unix_s", "watch_uptime_s",
          "ax_m_s2", "ay_m_s2", "az_m_s2", "gx_deg_s", "gy_deg_s", "gz_deg_s"]
AXES = HEADER[4:]
LABELS = json.loads((Path(__file__).resolve().parents[1] / "data-contract/labels-v1.json").read_text())


def read_raw(path):
    """Read one unchanged RAW file; timing errors are reported, not silently sorted away."""
    rows = []
    session = None
    with Path(path).open(newline="", encoding="utf-8-sig") as handle:
        reader = csv.reader(handle)
        if next(reader, None) != HEADER:
            raise ValueError(f"{path}: RAW header differs from the ten-column contract")
        for line, row in enumerate(reader, 2):
            if len(row) != 10:
                raise ValueError(f"{path}:{line}: expected ten columns")
            current = str(UUID(row[0])).upper()
            if session is not None and current != session:
                raise ValueError(f"{path}:{line}: mixed session IDs")
            session = current
            if not row[1].isdigit():
                raise ValueError(f"{path}:{line}: invalid sequence")
            values = [float(value) for value in row[1:]]
            if not all(math.isfinite(value) for value in values) or values[1] <= 0 or values[2] < 0:
                raise ValueError(f"{path}:{line}: invalid sensor value/time")
            rows.append(values)
    if not rows:
        raise ValueError(f"{path}: no sensor samples")
    return session, np.asarray(rows, dtype=float)


def file_hash(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as handle:
        for data in iter(lambda: handle.read(65536), b""):
            digest.update(data)
    return digest.hexdigest()


def analyze(path, requested_hz=20.0, max_gap=None):
    if requested_hz <= 0 or not math.isfinite(requested_hz):
        raise ValueError("requested rate must be positive and finite")
    threshold = max_gap if max_gap is not None else 2 / requested_hz
    if threshold <= 0 or not math.isfinite(threshold):
        raise ValueError("maximum gap must be positive and finite")
    session, rows = read_raw(path)
    sequence, wall, uptime = rows[:, 0], rows[:, 1], rows[:, 2]
    dt, ds, dw = np.diff(uptime), np.diff(sequence), np.diff(wall)
    positive = dt[dt > 0]
    span = float(uptime[-1] - uptime[0])
    bins = np.floor(uptime - uptime[0]).astype(int)
    per_second = [{"second": int(second), "count": int(count)} for second, count in zip(*np.unique(bins, return_counts=True))]
    # Include empty bins explicitly, with a cap for a corrupt timestamp spanning years.
    if span >= 0 and span <= 7 * 86400:
        counts = {row["second"]: row["count"] for row in per_second}
        per_second = [{"second": second, "count": counts.get(second, 0)} for second in range(int(math.floor(span)) + 1)]
    gaps = [{"after_sequence": int(sequence[i]), "start_unix_s": float(wall[i]),
             "end_unix_s": float(wall[i + 1]), "interval_s": float(value),
             "excess_over_expected_s": max(0.0, float(value) - 1 / requested_hz)}
            for i, value in enumerate(dt) if value > threshold + 1e-9]
    timing_valid = bool(np.all(dt > 0) and np.all(dw > 0) and np.all(ds > 0))
    result = {
        "schema_version": 1, "raw": str(Path(path).resolve()), "session_id": session,
        "sha256": file_hash(path), "bytes": Path(path).stat().st_size,
        "requested_hz": requested_hz, "max_gap_s": threshold,
        "sample_count": len(rows), "start_unix_s": float(wall[0]), "end_unix_s": float(wall[-1]),
        "duration_s": span, "measured_average_hz": (len(rows) - 1) / span if span > 0 else None,
        "median_interval_s": float(np.median(positive)) if len(positive) else None,
        "p95_interval_s": float(np.quantile(positive, .95)) if len(positive) else None,
        "p99_interval_s": float(np.quantile(positive, .99)) if len(positive) else None,
        "max_interval_s": float(np.max(positive)) if len(positive) else None,
        "duplicate_sequences": len(sequence) - len(np.unique(sequence)),
        "duplicate_uptimes": len(uptime) - len(np.unique(uptime)),
        "duplicate_wall_times": len(wall) - len(np.unique(wall)),
        "sequence_reversals": int(np.sum(ds < 0)), "uptime_reversals": int(np.sum(dt < 0)),
        "wall_time_reversals": int(np.sum(dw < 0)),
        "sequence_gaps": int(sequence[0] + np.sum(np.maximum(ds - 1, 0))),
        "wall_uptime_delta_error_max_s": float(np.max(np.abs(dw - dt))) if len(dt) else None,
        "gap_intervals": gaps,
        "gap_interval_total_s": sum(gap["interval_s"] for gap in gaps),
        "per_second_counts": per_second, "timing_valid": timing_valid,
        "coverage_pass": timing_valid and len(rows) > 1 and not gaps,
        "note": "Coverage pass uses the configured gap threshold; it is not a hardware validation or a fixed-rate guarantee. First/last second counts may be partial."
    }
    return result, rows


def plot_quality(report, rows, output):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    time = rows[:, 2] - rows[0, 2]
    figure, axes = plt.subplots(4, 1, figsize=(12, 10), sharex=True)
    axes[0].plot(time[1:], np.diff(rows[:, 2]) * 1000, linewidth=.7)
    axes[0].axhline(1000 / report["requested_hz"], color="black", linestyle="--", label="Requested interval")
    axes[0].set_ylabel("Interval (ms)"); axes[0].legend()
    counts = report["per_second_counts"]
    axes[1].step([x["second"] for x in counts], [x["count"] for x in counts], where="post")
    axes[1].set_ylabel("Samples / second")
    # Plot all gaps; thin only sensor traces to keep report rendering bounded.
    stride = max(1, len(rows) // 20000)
    for i in range(3):
        axes[2].plot(time[::stride], rows[::stride, 3 + i], linewidth=.6, label=AXES[i])
        axes[3].plot(time[::stride], rows[::stride, 6 + i], linewidth=.6, label=AXES[3 + i])
    axes[2].set_ylabel("ACC (m/s²)"); axes[3].set_ylabel("GYR (deg/s)")
    axes[2].legend(loc="upper right"); axes[3].legend(loc="upper right")
    axes[3].set_xlabel("Watch uptime since first sample (s)")
    for ax in axes:
        ax.grid(alpha=.2)
    figure.suptitle(f"{report['session_id']} · requested {report['requested_hz']:g} Hz · gaps {len(report['gap_intervals'])}")
    figure.tight_layout(); figure.savefig(output, dpi=150); plt.close(figure)


def read_labels(path):
    result = []
    if path is None:
        return result
    with Path(path).open(newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            row["collection_id"] = str(UUID(row["collection_id"])).upper()
            row["start_unix_s"] = float(row["start_unix_s"])
            row["end_unix_s"] = float(row["end_unix_s"])
            row["uncertainty_s"] = float(row["uncertainty_s"])
            if not all(math.isfinite(row[key]) for key in ["start_unix_s", "end_unix_s", "uncertainty_s"]) or row["start_unix_s"] >= row["end_unix_s"] or row["uncertainty_s"] < 0:
                raise ValueError("label has invalid interval or uncertainty")
            if row["activity"] not in LABELS["labels"] or row["event_kind"] not in LABELS["event_kinds"] or row["source"] not in LABELS["observation_sources"]:
                raise ValueError("label activity, event kind or source is invalid")
            if row["source"] == "simulation" and row["activity"] == "smoking":
                raise ValueError("actual smoking cannot use simulation ground truth")
            if not row.get("annotator", "").strip():
                raise ValueError("label needs annotator identity")
            for previous in result:
                if row["collection_id"] == previous["collection_id"] and row["event_kind"] == previous["event_kind"] and max(row["start_unix_s"], previous["start_unix_s"]) < min(row["end_unix_s"], previous["end_unix_s"]):
                    raise ValueError("overlapping labels of the same event kind are ambiguous")
            result.append(row)
    return result


def uniform_segment(rows, target_hz, max_gap):
    """Interpolate short jitter only; split before calling this function at long gaps."""
    from scipy.signal import resample_poly
    from fractions import Fraction
    time, values = rows[:, 2], rows[:, 3:]
    if len(time) < 2:
        return None
    if np.any(np.diff(time) <= 0) or np.any(np.diff(time) > max_gap + 1e-9):
        raise ValueError("resampling requires a strictly increasing segment without long gaps")
    rate = 1 / float(np.median(np.diff(time)))
    source_grid = time[0] + np.arange(int(math.floor((time[-1] - time[0]) * rate + 1e-7)) + 1) / rate
    uniform = np.column_stack([np.interp(source_grid, time, values[:, axis]) for axis in range(6)])
    if target_hz < rate * .99:
        # Polyphase FIR anti-alias filtering happens BEFORE decimation.
        ratio = Fraction(target_hz / rate).limit_denominator(10000)
        filtered = resample_poly(uniform, ratio.numerator, ratio.denominator, axis=0, padtype="line")
        actual_rate = rate * ratio.numerator / ratio.denominator
        filtered_time = time[0] + np.arange(len(filtered)) / actual_rate
        grid = time[0] + np.arange(int(math.floor((filtered_time[-1] - time[0]) * target_hz + 1e-7)) + 1) / target_hz
        data = np.column_stack([np.interp(grid, filtered_time, filtered[:, axis]) for axis in range(6)])
        filtered_mask = np.ones(len(grid), dtype=bool)
    else:
        grid = time[0] + np.arange(int(math.floor((time[-1] - time[0]) * target_hz + 1e-7)) + 1) / target_hz
        data = np.column_stack([np.interp(grid, time, values[:, axis]) for axis in range(6)])
        filtered_mask = np.zeros(len(grid), dtype=bool)
    grid = grid[grid <= time[-1] + 1e-8]; data = data[:len(grid)]; filtered_mask = filtered_mask[:len(grid)]
    right = np.clip(np.searchsorted(time, grid), 0, len(time) - 1)
    left = np.maximum(right - 1, 0)
    nearest = np.minimum(np.abs(grid - time[left]), np.abs(grid - time[right]))
    interpolated = nearest > 1e-7
    # Label clock uses the original per-sample wall/uptime mapping.
    wall = np.interp(grid, time, rows[:, 1])
    return grid, wall, data, interpolated, filtered_mask


def plot_prepared(csv_path, output):
    """Visual alignment QA; draw each segment separately so gaps stay visible."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    with Path(csv_path).open(newline="") as handle:
        rows = list(csv.DictReader(handle))
    if not rows:
        return
    start = float(rows[0]["timestamp_unix_s"])
    figure, axes = plt.subplots(3, 1, figsize=(12, 8), sharex=True)
    for segment in sorted({row["segment_index"] for row in rows}):
        points = [row for row in rows if row["segment_index"] == segment]
        stride = max(1, len(points) // 20000)
        time = [float(row["timestamp_unix_s"]) - start for row in points]
        for index, name in enumerate(AXES):
            axes[index // 3].plot(time[::stride], [float(row[name]) for row in points[::stride]], linewidth=.7, label=name)
        codes = [float(row["activity_code"]) if row["activity_code"] else np.nan for row in points]
        axes[2].step(time, codes, where="post", color="black")
    axes[0].set_ylabel("ACC (m/s²)"); axes[1].set_ylabel("GYR (deg/s)")
    for ax in axes[:2]:
        handles, names = ax.get_legend_handles_labels()
        unique = dict(zip(names, handles))
        ax.legend(unique.values(), unique.keys(), loc="upper right")
    axes[2].set_ylabel("Observed activity code"); axes[2].set_ylim(-.5, 11.5)
    axes[2].set_xlabel("Seconds from first prepared sample")
    for ax in axes:
        ax.grid(alpha=.2)
    figure.suptitle("Label alignment · blank labels are unknown · gaps are excluded")
    figure.tight_layout(); figure.savefig(output, dpi=150); plt.close(figure)


def prepare(manifest_path, output, target_hz, max_gap, labels_path=None):
    if not 0 < target_hz <= 200 or not math.isfinite(target_hz) or not math.isfinite(max_gap) or max_gap <= 0:
        raise ValueError("invalid target rate or gap threshold")
    manifest_path = Path(manifest_path).resolve()
    manifest = json.loads(manifest_path.read_text())
    if manifest.get("schema_version") != 1 or not manifest.get("chunks"):
        raise ValueError("manifest needs schema_version 1 and a nonempty chunks list")
    labels = read_labels(labels_path)
    groups, hashes, seen_sessions = {}, [], set()
    for chunk in manifest["chunks"]:
        raw = (manifest_path.parent / chunk["raw"]).resolve()
        metadata = chunk["metadata"]
        # Each chunk carries immutable research context; never infer it from login state.
        for key in ["collection_id", "chunk_index", "participant_id", "wearing_wrist", "dominant_hand", "sensor_source", "requested_hz", "software_revision"]:
            if key not in metadata or metadata[key] in [None, ""]:
                raise ValueError(f"{raw}: metadata missing {key}")
        if metadata["wearing_wrist"] not in ["left", "right"] or metadata["dominant_hand"] not in ["left", "right"]:
            raise ValueError("invalid wrist/hand metadata")
        if not isinstance(metadata["chunk_index"], int) or metadata["chunk_index"] < 0:
            raise ValueError("chunk index must be a nonnegative integer")
        report, rows = analyze(raw, float(metadata["requested_hz"]), max_gap)
        if not report["timing_valid"] or report["sequence_gaps"]:
            raise ValueError(f"{raw}: repair/inspect RAW timing or sequence gaps before preparing")
        if report["session_id"] in seen_sessions:
            raise ValueError("duplicate RAW session in manifest")
        seen_sessions.add(report["session_id"])
        if chunk.get("sha256") and chunk["sha256"] != report["sha256"]:
            raise ValueError(f"{raw}: manifest hash mismatch")
        collection = str(UUID(metadata["collection_id"])).upper()
        groups.setdefault(collection, []).append((metadata, rows, report))
        hashes.append({"session_id": report["session_id"], "raw": str(raw), "sha256": report["sha256"], "metadata": metadata})
    output = Path(output).resolve()
    if output.exists() and any(output.iterdir()):
        raise ValueError("output directory must be empty; RAW and earlier preparations are never overwritten")
    if any(Path(entry["raw"]).is_relative_to(output) for entry in hashes):
        raise ValueError("processed output must be separate from RAW inputs")
    for label in labels:
        if label["collection_id"] not in groups:
            raise ValueError("label references a collection absent from manifest")
    # Validate every collection before emitting files.
    collections = {}
    for collection, chunks in groups.items():
        chunks.sort(key=lambda item: item[0]["chunk_index"])
        indices = [chunk[0]["chunk_index"] for chunk in chunks]
        if indices != list(range(len(indices))):
            raise ValueError("chunk indices must start at zero and be contiguous")
        context = chunks[0][0]
        for metadata, _, _ in chunks:
            if any(metadata[key] != context[key] for key in ["participant_id", "wearing_wrist", "dominant_hand", "sensor_source", "requested_hz"]):
                raise ValueError("collection changes sensor/participant context")
        rows = np.concatenate([chunk[1] for chunk in chunks])
        if np.any(np.diff(rows[:, 1]) <= 0) or np.any(np.diff(rows[:, 2]) <= 0):
            raise ValueError("chunks overlap, reverse timing, or contain a watch clock reset")
        if np.any(np.abs(np.diff(rows[:, 1]) - np.diff(rows[:, 2])) > .01):
            raise ValueError("wall clock anchor changed across collection")
        for label in labels:
            if label["collection_id"] == collection and (label["start_unix_s"] < rows[0, 1] or label["end_unix_s"] > rows[-1, 1] + 1 / target_hz + 1e-6):
                raise ValueError("label falls outside collection coverage")
        cuts = np.flatnonzero(np.diff(rows[:, 2]) > max_gap + 1e-9) + 1
        segments = np.split(rows, cuts)
        if not any(len(segment) > 1 for segment in segments):
            raise ValueError("collection has no continuous span usable for preparation")
        collections[collection] = (context, segments, chunks)
    output.mkdir(parents=True, exist_ok=True)
    outputs = []
    for collection, (context, segments, chunks) in collections.items():
        collection_labels = [row for row in labels if row["collection_id"] == collection]
        csv_path = output / f"{collection}_prepared.csv"
        skipped = 0
        with csv_path.open("w", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["collection_id", "segment_index", "timestamp_unix_s", "watch_uptime_s", *AXES,
                             "interpolated", "anti_alias_filtered", "coverage_valid", "activity_code", "label_observed", "label_source", "label_uncertainty_s"])
            for segment_index, segment in enumerate(segments):
                result = uniform_segment(segment, target_hz, max_gap)
                if result is None:
                    skipped += len(segment); continue
                grid, wall, values, interpolated, filtered = result
                for index, timestamp in enumerate(wall):
                    observed = next((label for label in collection_labels if label["event_kind"] == "activity" and label["start_unix_s"] <= timestamp < label["end_unix_s"]), None)
                    source = observed["source"] if observed else ""
                    ground_truth = bool(observed and source in LABELS["ground_truth_sources"])
                    code = LABELS["labels"][observed["activity"]] if ground_truth else ""
                    writer.writerow([collection, segment_index, f"{timestamp:.9f}", f"{grid[index]:.9f}", *values[index],
                                     int(interpolated[index]), int(filtered[index]), 1, code, int(ground_truth), source,
                                     observed["uncertainty_s"] if observed else ""])
        plot_prepared(csv_path, output / f"{collection}_alignment.png")
        outputs.append({"collection_id": collection, "participant_id": context["participant_id"],
                        "file": csv_path.name, "segments": len(segments), "single_samples_omitted": skipped,
                        "observed_average_hz": [chunk[2]["measured_average_hz"] for chunk in chunks],
                        "upsampling_requested": any(chunk[2]["median_interval_s"] and target_hz > 1 / chunk[2]["median_interval_s"] * 1.01 for chunk in chunks),
                        "gap_intervals": [gap for chunk in chunks for gap in chunk[2]["gap_intervals"]],
                        "boundary_gaps": [{"start_unix_s": float(left[1][-1, 1]), "end_unix_s": float(right[1][0, 1])}
                                          for left, right in zip(chunks, chunks[1:]) if right[1][0, 2] - left[1][-1, 2] > max_gap + 1e-9]})
    result = {"schema_version": 1, "target_hz": target_hz, "max_gap_s": max_gap, "python": platform.python_version(), "tool_sha256": file_hash(__file__),
              "manifest_sha256": file_hash(manifest_path), "labels_sha256": file_hash(labels_path) if labels_path else None,
              "raw_inputs": hashes, "collections": outputs, "labels": labels, "label_schema": LABELS,
              "note": "No samples are emitted inside excluded gaps. coverage_valid=1 applies only to emitted spans; absent time is never a negative label. Upsampling creates no new sensor information. Filter edges remain part of the output and should be excluded from later feature windows if necessary."}
    (output / "preparation.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    quality = commands.add_parser("quality", help="RAW cadence report and six-axis plot")
    quality.add_argument("raw", nargs="+", type=Path)
    quality.add_argument("--requested-hz", type=float, default=20)
    quality.add_argument("--max-gap-s", type=float)
    quality.add_argument("--output", type=Path, required=True)
    quality.add_argument("--no-plots", action="store_true")
    preprocess = commands.add_parser("prepare", help="join chunks, split gaps, resample and align observed labels")
    preprocess.add_argument("manifest", type=Path)
    preprocess.add_argument("--labels", type=Path)
    preprocess.add_argument("--target-hz", type=float, required=True)
    preprocess.add_argument("--max-gap-s", type=float, required=True)
    preprocess.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        if args.command == "quality":
            if args.output.exists() and any(args.output.iterdir()):
                raise ValueError("output directory must be empty")
            if any(path.resolve().is_relative_to(args.output.resolve()) for path in args.raw):
                raise ValueError("output must be separate from RAW")
            args.output.mkdir(parents=True, exist_ok=True)
            failed = False
            for index, raw in enumerate(args.raw):
                report, rows = analyze(raw, args.requested_hz, args.max_gap_s)
                stem = f"{index:03d}_{report['session_id']}"
                (args.output / f"{stem}.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
                if not args.no_plots:
                    plot_quality(report, rows, args.output / f"{stem}.png")
                failed |= not report["coverage_pass"]
                print(f"{raw.name}: {report['sample_count']} rows, {report['measured_average_hz']} Hz, {len(report['gap_intervals'])} timing gaps")
            return 2 if failed else 0
        result = prepare(args.manifest, args.output, args.target_hz, args.max_gap_s, args.labels)
        print(f"Prepared {len(result['collections'])} collections; RAW unchanged; no model trained")
        return 0
    except (ValueError, KeyError, OSError) as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
