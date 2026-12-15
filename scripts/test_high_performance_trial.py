"""Check the trial configurator against both app targets, without signing."""
import json
from pathlib import Path
import tempfile
import unittest

from verify_high_performance_device import ROOT, configure_trial


class TrialVersionTests(unittest.TestCase):
    def configure(self, version):
        spec = json.loads((ROOT / 'Native/iOSCloud/project.json').read_text())
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'trial.json'
            path.write_text(json.dumps(dict(team='AAAAAAAAAA', version=version, build='1')))
            configure_trial(spec, Path(temp), path)
        for name in ('MacCompanionIOS', 'MacCompanionSessionActivity'):
            self.assertEqual(spec['targets'][name]['settings']['base']['MARKETING_VERSION'], version)

    def test_version(self):
        targets = json.loads((ROOT / 'Native/iOSCloud/project.json').read_text())['targets']
        versions = {target['settings']['base']['MARKETING_VERSION'] for target in targets.values()}
        self.assertEqual(len(versions), 1)
        for version in versions | {'1.2', '1.2.0'}:
            self.configure(version)
        for invalid in ['1', '1.', '1..2', '1.2.', '1.2.3.4', '1.2beta', '1.2\n']:
            with self.assertRaises(ValueError):
                self.configure(invalid)


if __name__ == '__main__':
    unittest.main()
