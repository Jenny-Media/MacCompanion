import os
from pathlib import Path
import shutil
import tempfile
import unittest

from prepare_candidate import profile, verify_package


@unittest.skipUnless(os.environ.get('HP_CANDIDATE_PACKAGE'), 'Generate the offline package first.')
class CandidatePackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = Path(os.environ['HP_CANDIDATE_PACKAGE'])
        cls.expected = profile()['candidateSHA256']
        verify_package(cls.source, cls.expected)

    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.copy = Path(scratch.name)
        for path in ['Sources', 'Tests']:
            shutil.copytree(self.source / path, self.copy / path)
        for path in ['Package.swift', 'Package.resolved', 'LICENSE']:
            shutil.copyfile(self.source / path, self.copy / path)

    def test_contents_and_membership(self):
        for name in ['LICENSE', 'Package.swift', 'Package.resolved',
                     'Sources/RFBTransport/Crypto/ProtectedTransport.swift',
                     'Sources/RFBRendering/Video/VideoStreamManager.swift',
                     'Sources/RFBTransport/Session/TransportSession.swift',
                     'Sources/RFBProtocol/Logging/VNCDiagnostics.swift',
                     'Sources/RFBProtocol/Logging/VNCLogger.swift',
                     'Tests/RFBTransportTests/Support/ScriptedHighPerformanceMac.swift',
                     'Tests/RFBTransportTests/DesktopControlStream.swift',
                     'Tests/RFBTransportTests/DesktopRFBControl.swift',
                     'Tests/RFBTransportTests/ScreenSharingKeyQuery.swift',
                     'Tests/RFBTransportTests/DesktopVideoUpdates.swift']:
            with self.subTest(name=name):
                path = self.copy / name
                path.write_bytes(path.read_bytes() + b'\n')
                with self.assertRaises(SystemExit):
                    verify_package(self.copy, self.expected)
                shutil.copyfile(self.source / name, path)
        test = self.copy / 'Tests/RFBTransportTests/ProtectedTransportTests.swift'
        renamed = test.rename(test.with_name('Renamed.swift'))
        with self.assertRaises(SystemExit):
            verify_package(self.copy, self.expected)
        renamed.rename(test)
        (self.copy / 'Sources/Extra.swift').touch()
        with self.assertRaises(SystemExit):
            verify_package(self.copy, self.expected)

    def test_source_link_to_same_contents(self):
        path = Path('Sources/RFBTransport/Crypto/DesktopReplayWindow.swift')
        (self.copy / path).unlink()
        (self.copy / path).symlink_to((self.source / path).resolve())
        with self.assertRaises(SystemExit):
            verify_package(self.copy, self.expected)

    def test_unreviewed_build_overrides(self):
        for name in ['Package@swift-6.swift', '.optimize-debug']:
            with self.subTest(name=name):
                override = self.copy / name
                override.touch()
                with self.assertRaises(SystemExit):
                    verify_package(self.copy, self.expected)
                override.unlink()
