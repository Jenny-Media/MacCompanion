"""The iOS library is a strict, independently pinned projection of the offline candidate."""
import os
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest

from prepare_candidate import profile

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'scripts'))
try:
    from high_performance_qa_package import picture_test_support, transport_package
finally:
    sys.path.pop(0)


@unittest.skipUnless(os.environ.get('HP_CANDIDATE_PACKAGE'), 'Generate the offline package first.')
class TransportPackageTests(unittest.TestCase):
    def setUp(self):
        self.source = Path(os.environ['HP_CANDIDATE_PACKAGE'])
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.library = Path(scratch.name) / 'HPTransportQA'
        expected = profile()['iosTransportQA']['packageSHA256']
        self.assertEqual(transport_package(self.source, self.library, create=True), expected)

    def verify(self):
        return transport_package(self.source, self.library, create=False)

    def test_only_injected_protected_transport_and_existing_bigint(self):
        manifest = (self.library / 'Package.swift').read_bytes()
        self.assertEqual(manifest.count(b'.package('), 1)
        self.assertIn(b'BigInt.git', manifest)
        root = self.library / 'Sources'
        self.assertEqual({p.name for p in root.iterdir()}, {'RFBProtocol', 'RFBTransport', 'RFBRendering'})
        self.assertEqual(len(list((root / 'RFBRendering').rglob('*.swift'))), 6)
        for path in root.rglob('*.swift'):
            for token in (b'import NIOSSL', b'import NIOTransportServices', b'actor TCPConnection',
                          b'TCPConnection(host:', b'enum SystemSOCKSProxy'):
                self.assertNotIn(token, path.read_bytes(), path.name)
        session = (root / 'RFBTransport/Session/TransportSession.swift').read_bytes()
        for required in (b'let requiresProtectedHighPerformance = true', b'self.tcp = connection',
                         b'let securityPolicy: VNCSecurityPolicy = .macAuthentication',
                         b'let displayCount = 1', b'let targetFrameRate = 60', b'let preferFullQualityVideo = false',
                         b'let requestsVirtualDisplays = true', b'try await report(.verifiedControl)'):
            self.assertIn(required, session)

    def test_picture_registration_and_test_support_are_separate(self):
        session = (self.library / 'Sources/RFBTransport/Session/TransportSession.swift').read_bytes()
        self.assertIn(b'protectedStartConsumed, protectedMediaReady,', session)
        self.assertIn(b'boundVideoOffer, !registeredVideo, videoReceiver == nil', session)
        self.assertIn(b'videoReceiver?.sources.contains(header.ssrc) == true', session)
        helper = picture_test_support(self.source)
        self.assertEqual(hashlib.sha256(helper).hexdigest(),
                         profile()['iosTransportQA']['picture']['testSupportSHA256'])
        self.assertIn(b'func protectedVideoPacket(', helper)
        self.assertIn(b'func makePicture(', helper)
        for file in (self.library / 'Sources').rglob('*.swift'):
            self.assertNotIn(b'SyntheticPictureSupport', file.read_bytes(), file.name)

    def test_modified_session_or_omitted_notice(self):
        session = self.library / 'Sources/RFBTransport/Session/TransportSession.swift'
        original = session.read_bytes()
        session.write_bytes(original.replace(b'let requiresProtectedHighPerformance = true',
                                             b'let requiresProtectedHighPerformance = false'))
        with self.assertRaises(SystemExit):
            self.verify()
        session.write_bytes(original)
        (self.library / 'RootshelLVNC-LICENSE.txt').unlink()
        with self.assertRaises(SystemExit):
            self.verify()

    def test_unpatched_udp_reader_is_not_admitted(self):
        path = Path('Sources/RFBTransport/Connection/PosixUDPChannel.swift')
        upstream = (self.source / path).read_bytes()
        projected = self.library / path
        self.assertNotEqual(projected.read_bytes(), upstream)
        projected.write_bytes(upstream)
        with self.assertRaises(SystemExit):
            self.verify()

    def test_unpatched_decoder_or_missing_error_delivery_is_not_admitted(self):
        for name in ('HEVCDecoder.swift', 'VideoStreamManager.swift'):
            with self.subTest(name=name):
                path = Path('Sources/RFBRendering/Video') / name
                projected = self.library / path
                original = projected.read_bytes()
                upstream = (self.source / path).read_bytes()
                self.assertNotEqual(original, upstream)
                projected.write_bytes(upstream)
                with self.assertRaises(SystemExit):
                    self.verify()
                projected.write_bytes(original)
        self.verify()

    def test_extra_files_including_manifest_overrides(self):
        for name in ('Package@swift-6.swift', 'Sources/RFBTransport/Connection/TCPConnection.swift'):
            extra = self.library / name
            extra.touch()
            with self.assertRaises(SystemExit):
                self.verify()
            extra.unlink()
        self.verify()

    def test_reject_links_even_when_target_matches(self):
        license = self.library / 'RootshelLVNC-LICENSE.txt'
        license.unlink()
        license.symlink_to((self.source / 'LICENSE').resolve())
        with self.assertRaises(SystemExit):
            self.verify()
