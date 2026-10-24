import csv
import json
import tempfile
import unittest
from pathlib import Path
from uuid import uuid4

import numpy as np
from data_tools import HEADER, analyze, prepare, read_labels, uniform_segment, plot_quality


class DataTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.collection = str(uuid4()).upper()

    def tearDown(self):
        self.tmp.cleanup()

    def raw(self, times, session=None, seq=None):
        session = session or self.collection
        path = self.root / f"{session}.csv"
        with path.open("w", newline="") as handle:
            writer = csv.writer(handle); writer.writerow(HEADER)
            for index, t in enumerate(times):
                writer.writerow([session, seq[index] if seq else index, 1700000000 + t, 10 + t, np.sin(t), 2, 9.8, 0, 0, 0])
        return path

    def manifest(self, paths):
        result = []
        for index, path in enumerate(paths):
            result.append({"raw": path.name, "metadata": {"collection_id": self.collection, "chunk_index": index,
                "participant_id": "P001", "wearing_wrist": "left", "dominant_hand": "right", "sensor_source": "CMDeviceMotion",
                "requested_hz": 20, "software_revision": "synthetic-test"}})
        path = self.root / "manifest.json"
        path.write_text(json.dumps({"schema_version": 1, "chunks": result}))
        return path

    def labels(self, rows):
        path = self.root / "labels.csv"
        with path.open("w", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["collection_id", "start_unix_s", "end_unix_s", "activity", "event_kind", "source", "annotator", "uncertainty_s"])
            for start, end, activity, source in rows:
                writer.writerow([self.collection, 1700000000 + start, 1700000000 + end, activity, "activity", source, "observer-1", .01])
        return path

    def test_stationary_quality(self):
        path = self.raw(np.arange(101) / 20)
        report, rows = analyze(path)
        self.assertTrue(report["coverage_pass"])
        self.assertAlmostEqual(report["measured_average_hz"], 20)
        self.assertAlmostEqual(report["p95_interval_s"], .05)
        plot_quality(report, rows, self.root / "plot.png")
        self.assertGreater((self.root / "plot.png").stat().st_size, 1000)

    def test_sequential_sensor_pause_and_jitter(self):
        report, _ = analyze(self.raw([0, .05, .101, .15, 3, 3.05]))
        self.assertEqual(report["sequence_gaps"], 0)
        self.assertEqual(len(report["gap_intervals"]), 1)
        self.assertFalse(report["coverage_pass"])
        self.assertEqual(report["per_second_counts"][1]["count"], 0)

    def test_duplicates_reversals_and_sequence_loss(self):
        report, _ = analyze(self.raw([0, .05, .05, .04, .2], seq=[0, 1, 1, 2, 4]))
        self.assertFalse(report["timing_valid"])
        self.assertEqual(report["duplicate_uptimes"], 1)
        self.assertEqual(report["duplicate_sequences"], 1)
        self.assertEqual(report["uptime_reversals"], 1)
        self.assertEqual(report["sequence_gaps"], 1)

    def test_join_boundary_label_and_unknown(self):
        a = self.raw([0, .05, .1])
        b = self.raw([.15, .2, .25], str(uuid4()).upper())
        labels = self.labels([(.05, .2, "drinking", "external_observation")])
        result = prepare(self.manifest([a, b]), self.root / "prepared", 20, .1, labels)
        self.assertEqual(result["collections"][0]["segments"], 1)
        with (self.root / "prepared" / f"{self.collection}_prepared.csv").open() as handle:
            rows = list(csv.DictReader(handle))
        self.assertEqual(len(rows), 6)
        self.assertEqual([row["activity_code"] for row in rows], ["", "3", "3", "3", "", ""])
        self.assertEqual(rows[0]["label_observed"], "0")
        self.assertEqual(a.read_text().splitlines()[0], ",".join(HEADER))

    def test_never_bridge_actual_gap(self):
        a = self.raw([0, .05, .1])
        b = self.raw([2, 2.05, 2.1], str(uuid4()).upper())
        result = prepare(self.manifest([a, b]), self.root / "prepared", 50, .1)
        self.assertEqual(result["collections"][0]["segments"], 2)
        self.assertTrue(result["collections"][0]["upsampling_requested"])
        with (self.root / "prepared" / f"{self.collection}_prepared.csv").open() as handle:
            rows = list(csv.DictReader(handle))
        self.assertFalse(any(10.1 + 1e-7 < float(row["watch_uptime_s"]) < 12 for row in rows))
        self.assertTrue(any(row["interpolated"] == "1" for row in rows))

    def test_anti_alias_before_downsampling(self):
        time = np.arange(1000) / 50
        values = np.sin(2 * np.pi * 18 * time)
        rows = np.column_stack([np.arange(1000), 1700000000 + time, time, np.tile(values[:, None], (1, 6))])
        _, _, result, _, filtered = uniform_segment(rows, 20, .1)
        self.assertTrue(filtered.all())
        self.assertLess(np.sqrt(np.mean(result[20:-20, 0] ** 2)), .05)

    def test_reject_chunk_context_conflict_and_overlap(self):
        a = self.raw([0, .05, .1])
        b = self.raw([.1, .15, .2], str(uuid4()).upper())
        with self.assertRaisesRegex(ValueError, "overlap"):
            prepare(self.manifest([a, b]), self.root / "prepared", 20, .1)
        labels = self.labels([(0, .2, "drinking", "external_observation"), (.1, .3, "eating", "external_observation")])
        with self.assertRaisesRegex(ValueError, "overlapping"):
            read_labels(labels)

    def test_self_report_never_becomes_ground_truth(self):
        path = self.raw([0, .05, .1])
        prepare(self.manifest([path]), self.root / "prepared", 20, .1, self.labels([(0, .15, "smoking", "user_report")]))
        with (self.root / "prepared" / f"{self.collection}_prepared.csv").open() as handle:
            rows = list(csv.DictReader(handle))
        self.assertTrue(all(row["activity_code"] == "" and row["label_observed"] == "0" for row in rows))


if __name__ == "__main__":
    unittest.main()
