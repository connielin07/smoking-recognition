import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np
from data_tools import file_hash
from physical_trials import cases, evaluate, write_report
import test_data_tools


class PhysicalReportTests(unittest.TestCase):
    setUp = test_data_tools.DataTests.setUp
    tearDown = test_data_tools.DataTests.tearDown
    raw = test_data_tools.DataTests.raw
    manifest = test_data_tools.DataTests.manifest
    # Exercise report acceptance with fixtures; these do not establish hardware passes.
    def evidence(self, times):
        raw = self.raw(times)
        manifest = self.manifest([raw])
        data = json.loads(manifest.read_text())
        data['chunks'][0]['sha256'] = file_hash(raw)
        data['chunks'][0]['metadata']['trial_condition'] = 'stationary'
        manifest.write_text(json.dumps(data))
        return {'manifest': manifest.name, 'observed_condition_confirmed': True,
                'physical_devices_confirmed': True}

    def test_missing_trials_remain_incomplete(self):
        run = self.root / 'run.json'
        run.write_text(json.dumps({'setup': {}, 'evidence': {}}))
        report = write_report(run, self.root / 'report')
        self.assertEqual(len(cases()), 35)
        self.assertTrue(all(row['status'] == 'incomplete' for row in report.values()))

    @patch('physical_trials.plot_quality')
    def test_short_recording_is_failure(self, _):
        out = self.root / 'report'; out.mkdir()
        result = evaluate(cases()[0], self.evidence(np.arange(101) / 20), self.root, out)
        self.assertEqual(result['status'], 'fail')
        self.assertTrue(any('duration' in reason for reason in result['reasons']))

    @patch('physical_trials.plot_quality')
    def test_operator_confirmation_required(self, _):
        out = self.root / 'report'; out.mkdir()
        evidence = self.evidence(np.arange(1200) / 20)
        evidence['observed_condition_confirmed'] = False
        self.assertEqual(evaluate(cases()[0], evidence, self.root, out)['status'], 'incomplete')

    def test_synthetic_evidence_rejected(self):
        evidence = self.evidence(np.arange(1200) / 20)
        path = self.root / evidence['manifest']
        data = json.loads(path.read_text()); data['synthetic'] = True
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            evaluate(cases()[0], evidence, self.root, self.root)


if __name__ == '__main__':
    unittest.main()
