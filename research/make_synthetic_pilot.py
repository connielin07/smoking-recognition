#!/usr/bin/env python3
"""Generate a small, explicitly synthetic cross-chunk fixture. Never a real pilot."""
import argparse
import csv
import json
import math
from pathlib import Path
from uuid import uuid4

from data_tools import HEADER, file_hash


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("output already exists; choose a new directory")
    args.output.mkdir(parents=True)
    collection = str(uuid4()).upper()
    chunks = []
    # Six-second collection; a straw interval crosses the three-second file boundary.
    for index in range(2):
        session = collection if index == 0 else str(uuid4()).upper()
        path = args.output / f"{session}.csv"
        with path.open("w", newline="") as handle:
            writer = csv.writer(handle); writer.writerow(HEADER)
            for sequence in range(60):
                t = index * 3 + sequence / 20
                motion = math.sin(2 * math.pi * t) if 1 <= t < 5 else 0
                writer.writerow([session, sequence, 1700000000 + t, 10 + t, motion, .5 * motion, 9.80665, 10 * motion, 0, 0])
        chunks.append({"raw": path.name, "sha256": file_hash(path), "metadata": {
            "collection_id": collection, "chunk_index": index, "participant_id": "SYNTHETIC_ONLY",
            "requested_hz": 20, "wearing_wrist": "left", "dominant_hand": "right", "sensor_source": "synthetic_fixture",
            "software_revision": "synthetic-generator-v1", "record_source": "simulation", "chunk_seconds": 3}})
    (args.output / "manifest.json").write_text(json.dumps({"schema_version": 1, "synthetic": True, "chunks": chunks}, indent=2) + "\n")
    with (args.output / "observer-events.csv").open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["collection_id", "start_unix_s", "end_unix_s", "activity", "event_kind", "source", "annotator", "uncertainty_s", "activity_description"])
        for start, end, label in [(0, 1, "idle"), (1, 5, "simulated_straw"), (5, 6, "idle")]:
            writer.writerow([collection, 1700000000 + start, 1700000000 + end, label, "activity", "simulation", "synthetic-generator", 0, "synthetic fixture only"])
    print(f"Synthetic fixture saved in {args.output}. No human recordings or model training.")


if __name__ == "__main__":
    main()
