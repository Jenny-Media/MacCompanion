"""Check the trial configurator against both app targets, without signing."""
import json
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from verify_high_performance_device import ROOT, configure_trial
from prepare_vnc_internal_testflight import prepare_signed_targets, verify_bundle_symbols, verify_distribution_inputs
from prepare_vnc_internal_testflight import configure_picture_in_picture
from build_vnc_ios_development import source_inputs
import openssl_symbols
from unittest.mock import patch
from prepare_vnc_internal_testflight import digest, internal_export_options, store_export_options, verify_store_inputs


class TrialVersionTests(unittest.TestCase):
    def test_playback_modes_are_isolated_to_high_performance(self):
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp)
            source = output / 'Standard.plist'
            original = plistlib.dumps({'ExampleKey': 'original'})
            source.write_bytes(original)
            settings = {'INFOPLIST_FILE': str(source)}
            app = {'settings': {'base': settings}}
            configure_picture_in_picture(app, output)
            self.assertEqual(source.read_bytes(), original)
            result = plistlib.loads(Path(settings['INFOPLIST_FILE']).read_bytes())
            self.assertEqual(result, {'ExampleKey': 'original', 'UIBackgroundModes': ['audio']})
            with self.assertRaisesRegex(SystemExit, 'Unexpected background modes'):
                configure_picture_in_picture(app, output)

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


class StoreCandidateTests(unittest.TestCase):
    def test_requires_signing_and_isolates_archive_modes(self):
        script = ROOT / 'scripts/prepare_vnc_internal_testflight.py'
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / 'archive'
            command = [sys.executable, '-B', str(script), '--build', temp, '--output', str(output),
                       '--version', '1.2', '--build-number', '1']
            hp = ['--app-store-transport', temp]
            rollback = ['--app-store-standard']
            for mode in (hp, rollback):
                for extra in ([], ['--external-beta'], ['--high-performance-transport', temp],
                              rollback if mode == hp else hp):
                    result = subprocess.run(command + mode + extra, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 2)
                    self.assertIn('not allowed' if extra else 'distribution signing', result.stderr)
                    self.assertFalse(output.exists())

    def test_distribution_refuses_legacy_symbols_and_source_membership_drift(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            inputs = source_inputs()
            self.assertIn('project.yml', inputs)
            report = {'inputs': inputs}
            with self.assertRaisesRegex(SystemExit, 'Rebuild OpenSSL'):
                verify_distribution_inputs(report, base)
            report['openSSLSymbols'] = {'file': 'checksum'}
            with self.assertRaisesRegex(SystemExit, 'Missing the OpenSSL'):
                verify_distribution_inputs(report, base)
            dwarf = base / openssl_symbols.NAME / openssl_symbols.DWARF
            dwarf.parent.mkdir(parents=True)
            dwarf.touch()
            project = base / 'project.json'
            app_info = base / 'DirectScreenSharing-Info.plist'
            project.write_bytes(b'{}')
            app_info.write_bytes(b'verified')
            report.update(appInfoSHA256=digest(app_info), projectSHA256=digest(project))
            verify_distribution_inputs(report, base)
            for path in ('Apps/MacCompanionIOS/Added.swift', 'Native/VNC/Added.png'):
                with patch('build_vnc_ios_development.source_inputs', return_value={**inputs, path: 'extra'}):
                    with self.assertRaisesRegex(SystemExit, 'inputs changed'):
                        verify_distribution_inputs(report, base)
            app_info.write_bytes(b'changed')
            with self.assertRaisesRegex(SystemExit, 'metadata'):
                verify_distribution_inputs(report, base)

    def test_signing_binds_snapshot_and_nested_products(self):
        app = {'settings': {'base': {'INFOPLIST_FILE': '/compiler/app.plist'}},
               'dependencies': [{'embed': True, 'codeSign': False}, {'embed': False}]}
        widget = {'info': {'path': '/compiler/widget.plist'}}
        spec = {'targets': {'MacCompanionIOS': app, 'MacCompanionSessionActivity': widget}}
        prepare_signed_targets(spec, Path('/evidence'), Path('/output'))
        self.assertEqual(app['settings']['base']['INFOPLIST_FILE'], '/evidence/DirectScreenSharing-Info.plist')
        self.assertEqual(widget['info']['path'], '/output/Widget-Info.plist')
        self.assertIs(app['dependencies'][0]['codeSign'], True)
        self.assertNotIn('codeSign', app['dependencies'][1])

    def test_widget_requires_its_own_matching_dsym(self):
        with tempfile.TemporaryDirectory() as temp, patch('openssl_symbols.identities') as ids:
            archive = Path(temp)
            bundle = archive / 'Widget.appex'
            info = {'CFBundleExecutable': 'Widget'}
            ids.return_value = [('app', 'arm64')]
            with self.assertRaisesRegex(SystemExit, 'Widget.appex'):
                verify_bundle_symbols(archive, bundle, info)
            file = archive / 'dSYMs/Widget.appex.dSYM/Contents/Resources/DWARF/Widget'
            file.parent.mkdir(parents=True)
            file.touch()
            ids.side_effect = [[('app', 'arm64')], [('widget', 'arm64')]]
            with self.assertRaisesRegex(SystemExit, 'Widget.appex'):
                verify_bundle_symbols(archive, bundle, info)
            ids.side_effect = None
            verify_bundle_symbols(archive, bundle, info)

    def test_store_export_is_distinct_and_preserves_symbols(self):
        for build, internal in ((internal_export_options, True), (store_export_options, False)):
            options = build('team', 'certificate', {'app': 'a', 'widget': 'b'})
            self.assertIs(options['testFlightInternalTestingOnly'], internal)
            self.assertIs(options['uploadSymbols'], True)
            self.assertIs(options['manageAppVersionAndBuildNumber'], False)
            self.assertEqual(options['method'], 'app-store-connect')

    def test_store_requires_current_evidence_and_independent_pins(self):
        project = ROOT / 'Native/iOSCloud/project.json'
        report = {'projectSHA256': digest(project), 'openSSLSymbols': {'file': 'checksum'}}
        verify_store_inputs(report, project)
        for changed in ({'projectSHA256': 'stale'}, {'openSSLSymbols': None}):
            with self.assertRaises(SystemExit):
                verify_store_inputs({**report, **changed}, project)
        pin = json.loads((ROOT / 'spec/fixtures/ios-hp-route-probe-v1.json').read_text())['iosTransportQA']['packageSHA256']
        policy = json.loads((ROOT / 'spec/dependency-policy/v0/ios-app-store.json').read_text())
        self.assertEqual(pin, policy['transportPackageSHA256'])
        for package in (pin, 'changed'):
            with self.assertRaisesRegex(SystemExit, 'transport or license'):
                verify_store_inputs(report, project, package, project)


if __name__ == '__main__':
    unittest.main()
