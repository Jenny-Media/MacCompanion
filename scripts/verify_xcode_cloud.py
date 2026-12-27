#!/usr/bin/env python3
"""Check the persistent cloud project's release boundaries and dependency pins."""
import json
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import urllib.error

from build_cloud_ios_dependencies import download_source, openssl
import openssl_symbols
from verify_direct_client_dependencies import CLOUD_PLIST, validate_cloud, verify_standard_application, verify_standard_project
from prepare_cloud_transport import verify_archive, verify_package
from prepare_cloud_ios_packages import approve_swiftterm, configure

ROOT = Path(__file__).resolve().parents[1]
CLOUD = ROOT / 'Native/iOSCloud'


class OpenSSLSymbolTests(unittest.TestCase):
    def test_install_requires_matching_source_symbols(self):
        with tempfile.TemporaryDirectory() as tmp, patch('openssl_symbols.subprocess.check_output') as run:
            root = Path(tmp)
            source = root / openssl_symbols.NAME
            dwarf = source / openssl_symbols.DWARF
            dwarf.parent.mkdir(parents=True)
            dwarf.write_bytes(b'fixture')
            files = {str(openssl_symbols.DWARF): openssl_symbols.digest(dwarf)}
            uuid = 'UUID: AAA (arm64) path'
            info = b'DW_TAG_subprogram DW_AT_decl_file'
            archive = root / 'archive'
            for outputs in ([uuid, 'UUID: BBB (arm64) path'], [uuid, uuid, b''], ['', '']):
                run.side_effect = outputs
                with self.assertRaises(ValueError):
                    openssl_symbols.install(archive, source, files)
                self.assertFalse(archive.exists())
            run.side_effect = [uuid, uuid, info] * 4
            openssl_symbols.install(archive, source, files)
            installed = archive / 'dSYMs' / source.name / openssl_symbols.DWARF
            self.assertEqual(installed.read_bytes(), dwarf.read_bytes())
            installed.write_bytes(b'unexpected')
            with self.assertRaisesRegex(ValueError, 'changed'):
                openssl_symbols.install(archive, source, files)


class CloudProjectTests(unittest.TestCase):
    def test_normal_direct_sources_and_synced_membership(self):
        spec = json.loads((CLOUD / 'project.json').read_text())
        app = spec['targets']['MacCompanionIOS']
        folders = {v['path'] for v in app['sources'] if v.get('type') == 'syncedFolder'}
        self.assertEqual(folders, {'../../Apps/MacCompanionIOS', '../../Native/SessionActivity',
                                  '../../Native/Terminal', '../../Native/VNC', '../../Native/HighPerformance'})
        pbx = (CLOUD / 'MacCompanionCloud.xcodeproj/project.pbxproj').read_text()
        self.assertIn('PBXFileSystemSynchronizedRootGroup', pbx)
        for excluded in ['CompanionVNCTransport.h', 'CompanionVNCTransport.m', '"source-lock.json"']:
            self.assertIn(excluded, pbx)
        for value in [pbx, json.dumps(spec)]:
            for forbidden in ['Experiments/', '/Users/', '/private/tmp/', 'PROVISIONING_PROFILE_SPECIFIER']:
                self.assertNotIn(forbidden, value)

    def test_release_signing_and_entry_point(self):
        spec = json.loads((CLOUD / 'project.json').read_text())
        for name, target in spec['targets'].items():
            settings = target['settings']['base']
            self.assertEqual(settings['CODE_SIGN_STYLE'], 'Automatic')
            self.assertEqual(settings['DEVELOPMENT_TEAM'], '$(MACCOMPANION_DEVELOPMENT_TEAM)')
            self.assertEqual(settings['MARKETING_VERSION'], '1.2.1')
            self.assertEqual(settings['CODE_SIGN_IDENTITY'], '$(inherited)')
            entitlements = plistlib.loads((CLOUD / (name + '.entitlements')).read_bytes())
            self.assertEqual(entitlements, {'keychain-access-groups':
                                           ['$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)']})
        app = spec['targets']['MacCompanionIOS']
        self.assertEqual(app['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'],
                         '$(inherited) MACCOMPANION_VNC_DEVELOPMENT')
        self.assertNotIn('DEBUG', json.dumps(app['settings']['configs']['Release']))
        self.assertEqual(spec['schemes']['MacCompanionIOS']['archive']['config'], 'Release')
        info = plistlib.loads((CLOUD / 'DirectScreenSharing-Info.plist').read_bytes())
        self.assertIs(info['ITSAppUsesNonExemptEncryption'], False)
        self.assertTrue(info['NSSupportsLiveActivities'])
        self.assertEqual(info['UIBackgroundModes'], ['audio'])
        self.assertNotIn('UIBackgroundModes', plistlib.loads((CLOUD / 'SessionActivity-Info.plist').read_bytes()))
        release = app['settings']['configs']['Release']
        self.assertEqual(set(release['SWIFT_ACTIVE_COMPILATION_CONDITIONS'].split()), {
            '$(inherited)', 'MACCOMPANION_VNC_DEVELOPMENT', 'MACCOMPANION_APP_STORE_HP',
            'MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT', 'MACCOMPANION_HEVC_DECODER_QA',
            'MACCOMPANION_PROTECTED_TRANSPORT_QA'})
        self.assertNotIn('MACCOMPANION_APP_STORE_HP', str(app['settings']['configs']['Debug']))
        self.assertIn('MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT=1', release['GCC_PREPROCESSOR_DEFINITIONS'])
        self.assertEqual(spec['packages']['HPTransportQA'], {'path': 'HPTransportQA'})
        self.assertEqual({dep['product'] for dep in app['dependencies'] if dep.get('package') == 'HPTransportQA'},
                         {'RFBRendering', 'RFBTransport'})
        # Rollback builds retain their independent Standard-only admission.
        with self.assertRaises(ValueError):
            verify_standard_project(CLOUD / 'project.json')

    def test_release_checks_reject_incomplete_inputs(self):
        with tempfile.TemporaryDirectory() as folder:
            package = Path(folder)
            (package / 'Package.swift').write_text('unexpected manifest')
            with self.assertRaisesRegex(ValueError, 'App Store policy'):
                verify_package(package)
            app = package / 'Products/Applications/Mac Companion.app'
            widget = app / 'PlugIns/MacCompanionSessionActivity.appex'
            widget.mkdir(parents=True)
            for bundle in (app, widget):
                (bundle / 'Info.plist').write_bytes(plistlib.dumps({}))
            with self.assertRaisesRegex(ValueError, 'PiP'):
                verify_archive(package)

    def test_live_policy_checks_generated_package_before_manifest_evaluation(self):
        import validate_dependency_policy as policy
        with tempfile.TemporaryDirectory() as folder:
            package = Path(folder) / 'HPTransportQA'
            package.mkdir()
            (package / 'Package.swift').write_text('unapproved manifest')
            with patch('prepare_cloud_transport.PACKAGE', package), patch.object(policy, 'dump_package') as dump:
                with self.assertRaisesRegex(ValueError, 'App Store policy'):
                    policy.live_snapshot()
                dump.assert_not_called()

    def test_packages_match_normal_pins(self):
        lock = CLOUD / 'MacCompanionCloud.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
        actual = {p['identity']: p for p in json.loads(lock.read_text())['pins']}
        expected = {p['identity']: p for p in json.loads((ROOT / 'Native/Terminal/Package.resolved').read_text())['pins']}
        # Xcode can omit the unused historical ColorizeSwift pin on iOS.
        self.assertLessEqual(set(expected) - set(actual), {'colorizeswift'})
        self.assertEqual(actual, {k: expected[k] for k in actual})
        spec = json.loads((CLOUD / 'project.json').read_text())
        terminal = json.loads((ROOT / 'Native/Terminal/source-lock.json').read_text())
        self.assertEqual(spec['packages']['SwiftTerm']['revision'], terminal['SwiftTerm']['revision'])
        self.assertEqual(spec['packages']['Citadel']['path'], '../../Native/Dependencies/Citadel')

    def test_modified_openssl_archive_rejected_before_compilation(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            lock = json.loads((ROOT / 'Native/VNC/source-lock.json').read_text())
            (path / ('openssl-' + lock['opensslVersion'] + '.tar.gz')).write_bytes(b'not the pinned source')
            with self.assertRaisesRegex(ValueError, 'differs from the production source lock'):
                openssl(path)

    def test_cloud_authority_rejects_project_and_package_drift(self):
        policy = json.loads((ROOT / 'spec/dependency-policy/v0/direct-client-development.json').read_text())['xcodeCloud']
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            paths = [*policy['projectFiles'], policy['resolvedLockfilePath'], 'Native/Terminal/Package.resolved']
            for relative in paths:
                target = root / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / relative, target)
            validate_cloud(policy, root)
            project = root / 'Native/iOSCloud/MacCompanionCloud.xcodeproj/project.pbxproj'
            original = project.read_bytes()
            project.write_bytes(original + b'\n// unapproved project change\n')
            with self.assertRaises(AssertionError):
                validate_cloud(policy, root)

            project.write_bytes(original)
            # Hash updates alone cannot change the production configuration.
            for relative in policy['projectFiles']:
                path = root / relative
                saved = path.read_bytes()
                if relative == CLOUD_PLIST:
                    mutations = [saved.replace(b'audio', b'location')]
                else:
                    mutations = [saved + marker for marker in (
                        b'MACCOMPANION_DEVICE_TRIAL', b'MACCOMPANION_INTERNAL_HP_BETA',
                        b'HPVideoQA', b'HighPerformanceRouteProbe', b'Experiments/')]
                    mutations += [saved.replace(marker, b'') for marker in (
                        b'MACCOMPANION_APP_STORE_HP', b'RFBRendering', b'RFBTransport',
                        b'MACCOMPANION_PROTECTED_TRANSPORT_QA', b'RootshelLVNC-LICENSE.txt')]
                for index, mutation in enumerate(mutations):
                    with self.subTest(file=relative, index=index):
                        path.write_bytes(mutation)
                        policy['projectFiles'][relative] = hashlib.sha256(path.read_bytes()).hexdigest()
                        with self.assertRaises((ValueError, AssertionError)):
                            validate_cloud(policy, root)
                path.write_bytes(saved)
                policy['projectFiles'][relative] = hashlib.sha256(saved).hexdigest()
            validate_cloud(policy, root)
            lock = root / policy['resolvedLockfilePath']
            original = lock.read_bytes()
            value = json.loads(original)
            value['pins'][0]['state']['revision'] = '0' * 40
            lock.write_text(json.dumps(value))
            with self.assertRaises(AssertionError):
                validate_cloud(policy, root)
            value = json.loads(original)
            value['pins'] = [p for p in value['pins'] if p['identity'] != 'swiftterm']
            lock.write_text(json.dumps(value))
            with self.assertRaises(AssertionError):
                validate_cloud(policy, root)

    def test_standard_app_requires_positive_symbols_and_excludes_video_qa(self):
        standard = b'_OBJC_CLASS_$_CompanionVNCViewer\n_OBJC_CLASS_$_CompanionVNCSession\nDirectDesktopSSHTunnel'
        with tempfile.TemporaryDirectory() as folder, patch('subprocess.check_output') as nm:
            app = Path(folder)
            nm.return_value = standard
            verify_standard_application(app)
            for symbols in [b'', b'DirectDesktopSSHTunnel', standard + b'\n_OBJC_CLASS_$_DesktopVideoSurface',
                            standard + b'\nHighPerformanceStartup', standard + b'\nDesktopProtectedTransport',
                            standard + b'\nRFBRendering']:
                with self.subTest(symbols=symbols), self.assertRaises(ValueError):
                    nm.return_value = symbols
                    verify_standard_application(app)
            nm.return_value = standard
            (app / 'RootshelLVNC-LICENSE.txt').touch()
            with self.assertRaises(ValueError):
                verify_standard_application(app)

    def test_incomplete_download_resumes_without_promoting_partial_content(self):
        payload = b'complete source archive'
        artifact = {'url': 'https://example.invalid/pinned-source', 'sha256': hashlib.sha256(payload).hexdigest()}
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / 'source.tar.gz'
            attempts = []
            def download(url, destination):
                self.assertFalse(archive.exists())
                attempts.append(destination)
                offset = destination.stat().st_size if destination.exists() else 0
                self.assertEqual(offset, 3 * (len(attempts) - 1))
                with destination.open('ab') as stream:
                    stream.write(payload[offset:offset + 3] if len(attempts) < 3 else payload[offset:])
                if len(attempts) < 3:
                    raise urllib.error.ContentTooShortError('incomplete response', None)
            with patch('build_cloud_ios_dependencies.time.sleep'):
                download_source(artifact, archive, download)
            self.assertEqual(archive.read_bytes(), payload)
            self.assertEqual(len(attempts), 3)
            self.assertEqual(len(set(attempts)), 1)

    def test_unsupported_resume_preserves_partial_and_restarts_in_new_file(self):
        payload = b'complete pinned source'
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / 'source.tar.gz'
            attempts = []
            def download(url, destination):
                attempts.append(destination)
                destination.write_bytes(b'partial' if len(attempts) == 1 else payload)
                if len(attempts) == 1:
                    raise subprocess.CalledProcessError(33, ['curl'])
            with patch('build_cloud_ios_dependencies.time.sleep'):
                download_source({'url': 'https://example.invalid/source', 'sha256': hashlib.sha256(payload).hexdigest()}, archive, download)
            self.assertNotEqual(attempts[0], attempts[1])
            self.assertEqual(attempts[0].read_bytes(), b'partial')
            self.assertEqual(archive.read_bytes(), payload)

    def test_failed_transfers_stop_after_bounded_attempts_without_promoting(self):
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / 'source.tar.gz'
            attempts = []
            def download(url, destination):
                attempts.append(destination)
                destination.write_bytes(b'incomplete')
                raise subprocess.CalledProcessError(18, ['curl'])
            with patch('build_cloud_ios_dependencies.time.sleep'):
                with self.assertRaises(subprocess.CalledProcessError):
                    download_source({'url': 'https://example.invalid/source', 'sha256': '0' * 64}, archive, download)
            self.assertEqual(len(attempts), 5)
            self.assertFalse(archive.exists())
            self.assertEqual(attempts[-1].read_bytes(), b'incomplete')

    def test_complete_pinned_content_can_survive_a_transport_length_error(self):
        payload = b'complete pinned source'
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / 'source.tar.gz'
            def download(url, destination):
                destination.write_bytes(payload)
                raise subprocess.CalledProcessError(18, ['curl'])
            download_source({'url': 'https://example.invalid/source', 'sha256': hashlib.sha256(payload).hexdigest()}, archive, download)
            self.assertEqual(archive.read_bytes(), payload)

    def test_complete_download_with_wrong_hash_is_not_promoted(self):
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / 'source.tar.gz'
            def download(url, destination):
                destination.write_bytes(b'unapproved source')
            with self.assertRaisesRegex(ValueError, 'does not match'):
                download_source({'url': 'https://example.invalid/source', 'sha256': '0' * 64}, archive, download)
            self.assertFalse(archive.exists())

    def test_plugin_approval_is_revision_scoped_and_preserves_other_approvals(self):
        with tempfile.TemporaryDirectory() as folder:
            security = Path(folder)
            unrelated = {'fingerprint': 'a' * 40, 'packageIdentity': 'other', 'targetName': 'OtherPlugin'}
            path = security / 'plugins.json'
            path.write_text(json.dumps([unrelated]))
            revision = json.loads((ROOT / 'Native/Terminal/source-lock.json').read_text())['SwiftTerm']['revision']
            approve_swiftterm(security, revision)
            approve_swiftterm(security, revision)
            self.assertEqual(json.loads(path.read_text()), [unrelated, {
                'fingerprint': revision, 'packageIdentity': 'swiftterm', 'targetName': 'SwiftTermBuildInfoPlugin'}])

    def test_unverified_packages_do_not_receive_plugin_approval(self):
        with tempfile.TemporaryDirectory() as folder:
            derived = Path(folder) / 'DerivedData'
            security = Path(folder) / 'security'
            with patch('prepare_cloud_ios_packages.prepare_frontend', side_effect=ValueError('tampered source')):
                with patch('prepare_cloud_ios_packages.prepare') as host_tool:
                    with self.assertRaisesRegex(ValueError, 'tampered source'):
                        configure(derived, security)
                    host_tool.assert_not_called()
            self.assertFalse(security.exists())

    def test_changed_packages_after_build_reject_provenance(self):
        with tempfile.TemporaryDirectory() as folder:
            derived = Path(folder)
            snapshot = {'swiftterm': {'sourceTreeSHA256': 'expected'}}
            (derived / 'maccompanion-cloud-packages.json').write_text(json.dumps(snapshot))
            with patch('prepare_cloud_ios_packages.prepare_frontend', return_value={'swiftterm': {}}), \
                 patch('prepare_cloud_ios_packages.verify_checkouts', side_effect=ValueError('changed source')) as verify:
                with self.assertRaisesRegex(ValueError, 'changed source'):
                    configure(derived, derived / 'security', verify_only=True)
                self.assertEqual(verify.call_args.kwargs['previous'], snapshot)

    def test_cloud_build_and_post_build_verification_use_the_same_frontend_adaptation(self):
        transforms = {'swiftterm': {'Sources/SwiftTerm/iOS/iOSTerminalView.swift': (b'original', b'adapted')}}
        snapshot = {'swiftterm': {'sourceTreeSHA256': 'adapted source'}}
        with tempfile.TemporaryDirectory() as folder:
            derived = Path(folder)
            security = derived / 'security'
            with patch('prepare_cloud_ios_packages.prepare_frontend', return_value=transforms) as frontend, \
                 patch('prepare_cloud_ios_packages.verify_checkouts', return_value=snapshot) as verify, \
                 patch('prepare_cloud_ios_packages.prepare') as host_tool:
                configure(derived, security)
                self.assertEqual(verify.call_args.kwargs['transforms'], transforms)
                self.assertIs(verify.call_args.kwargs['allow_cloud_transport'], True)
                host_tool.assert_called_once_with(derived, transforms=transforms['swiftterm'])
                self.assertEqual(json.loads((derived / 'maccompanion-cloud-packages.json').read_text()), snapshot)
                approvals = (security / 'plugins.json').read_bytes()
                host_tool.reset_mock()
                configure(derived, security, verify_only=True)
                self.assertIs(frontend.call_args.kwargs['verify_only'], True)
                self.assertEqual(verify.call_args.kwargs['previous'], snapshot)
                self.assertEqual(verify.call_args.kwargs['transforms'], transforms)
                host_tool.assert_not_called()
                self.assertEqual((security / 'plugins.json').read_bytes(), approvals)


if __name__ == '__main__':
    unittest.main()
