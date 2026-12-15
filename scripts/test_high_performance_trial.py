"""Check the trial configurator against both app targets, without signing."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from verify_high_performance_device import ROOT, configure_trial
from prepare_vnc_internal_testflight import internal_export_options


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


class InternalBetaTests(unittest.TestCase):
    def test_transport_requires_signed_internal_archive(self):
        script = ROOT / 'scripts/prepare_vnc_internal_testflight.py'
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / 'archive'
            command = [sys.executable, '-B', str(script), '--build', temp, '--output', str(output),
                       '--version', '1.2', '--build-number', '1', '--high-performance-transport', temp]
            for extra, reason in (([], 'signed Internal Only'), (['--external-beta'], 'not allowed')):
                result = subprocess.run(command + extra, capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn(reason, result.stderr)
                self.assertFalse(output.exists())

    def test_internal_export_preserves_build_and_profiles(self):
        profiles = {'app': 'a', 'widget': 'b'}
        options = internal_export_options('team', 'certificate', profiles)
        self.assertIs(options['testFlightInternalTestingOnly'], True)
        self.assertIs(options['manageAppVersionAndBuildNumber'], False)
        self.assertEqual(options['method'], 'app-store-connect')
        self.assertEqual(options['signingStyle'], 'manual')
        self.assertEqual(options['provisioningProfiles'], profiles)


if __name__ == '__main__':
    unittest.main()
