"""Construct the optional iOS QA library from indexed inputs. Never execute the engine manifest."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / 'Experiments/HighPerformanceRouteProbe'
VIDEO_SOURCES = ('HEVCDecoder', 'VideoStreamManager', 'DecodedFormatProbe', 'RTPDemuxer',
                 'CompoundHEVCDONReorderBuffer', 'SequentialHEVCAccessUnitAssembler')
NOTICE = 'RootshelLVNC-LICENSE.txt'
FLAG = 'MACCOMPANION_PROTECTED_TRANSPORT_QA'

# Keep the app's lock authoritative. SwiftPM receives only the existing BigInt
# product. The QA adapter uses the app's existing SwiftNIO directly.
MANIFEST = b'''// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HPTransportQA", platforms: [.iOS(.v18)],
    products: [
        .library(name: "RFBTransport", targets: ["RFBTransport"]),
        .library(name: "RFBRendering", targets: ["RFBRendering"])
    ],
    dependencies: [.package(url: "https://github.com/attaswift/BigInt.git", exact: "5.7.0")],
    targets: [
        .target(name: "RFBProtocol", linkerSettings: [.linkedLibrary("z")]),
        .target(name: "RFBTransport", dependencies: ["RFBProtocol", "BigInt"],
                swiftSettings: [.define("MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT"), .define("MACCOMPANION_VNC_DEVELOPMENT")]),
        .target(name: "RFBRendering", dependencies: ["RFBProtocol"])
    ])
'''


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_standard_inputs(report, derived):
    from dependency_checkout_provenance import verify_checkouts
    from prepare_uikit_swiftterm import prepare
    for name, expected in report['inputs'].items():
        if digest(ROOT / name) != expected:
            raise SystemExit('Rebuild the Standard development app after changing ' + name)
    transforms = prepare(derived, verify_only=True)
    verify_checkouts(derived / 'SourcePackages', report['terminalPackagePins'],
                     previous=report['packageSources'], transforms=transforms)
    return transforms


def verify_inputs(report, derived):
    transforms = verify_standard_inputs(report, derived)
    sources = [p for p in (ROOT / 'Native/HighPerformance').rglob('*') if p.is_file()]
    sources += [ROOT / 'scripts/verify_high_performance_device.py', ROOT / 'scripts/verify_terminal_pro_simulator.py',
                Path(__file__).resolve(), PROBE / 'prepare_candidate.py',
                ROOT / 'spec/fixtures/ios-hp-route-probe-v1.json', ROOT / 'spec/fixtures/ios-high-performance-v1.json',
                ROOT / 'spec/fixtures/manifest.json']
    return {str(p.relative_to(ROOT)): digest(p) for p in sources}, transforms


def transport_sources(candidate):
    sys.path.insert(0, str(PROBE))
    try:
        from prepare_candidate import profile, regular_bytes, verify_package
    finally:
        sys.path.pop(0)
    reference = profile()
    verify_package(candidate, reference['candidateSHA256'])
    adapter = 'Sources/RFBTransport/Crypto/ProtectedTransport.swift'
    if regular_bytes(candidate / adapter) != regular_bytes(ROOT / 'Native/Dependencies/HighPerformance/ProtectedTransport.swift'):
        raise SystemExit('Unexpected shared transport adapter.')
    lock = json.loads(regular_bytes(ROOT / 'Native/Terminal/Package.resolved'))
    engine = json.loads(regular_bytes(candidate / 'Package.resolved'))
    identity = reference['iosTransportQA']['packages']
    shared = [p for p in engine['pins'] if p['identity'] in identity]
    if identity != ['bigint'] or len(shared) != 1 or shared[0] not in lock['pins']:
        raise SystemExit('Expected the exact shared BigInt pin.')
    files = {'Package.swift': MANIFEST, NOTICE: regular_bytes(candidate / 'LICENSE')}
    for module in ('RFBProtocol', 'RFBTransport'):
        for source in (candidate / 'Sources' / module).rglob('*.swift'):
            path = source.relative_to(candidate).as_posix()
            if path.endswith('/Connection/SOCKS5Proxy.swift'):
                continue
            contents = regular_bytes(source)
            if path.endswith('/Connection/TCPConnection.swift'):
                # Only the interface descriptions are needed. The API never
                # offers the upstream connector, proxy or TLS implementation.
                start = contents.index(b'public enum NetworkPathInterfaceKind:')
                end = contents.index(b'/// Async TCP byte stream backed by')
                contents = contents[start:end]
                path = 'Sources/RFBTransport/Connection/NetworkPath.swift'
            files[path] = contents
    for name in VIDEO_SOURCES:
        path = 'Sources/RFBRendering/Video/' + name + '.swift'
        files[path] = regular_bytes(candidate / path)
    restrict_transport(files)
    return files


def restrict_transport(files):
    from prepare_candidate import profile, regular_bytes, verify
    patch = regular_bytes(ROOT / 'Native/Dependencies/HighPerformance/ios.patch')
    verify(patch, profile()['iosTransportQA']['patchSHA256'], 'iOS transport changes')
    with tempfile.TemporaryDirectory() as temp:
        paths = ('Sources/RFBTransport/Session/TransportSession.swift',
                 'Sources/RFBTransport/Connection/PosixUDPChannel.swift',
                 'Sources/RFBTransport/Crypto/MacAuthenticator.swift',
                 'Sources/RFBTransport/Crypto/DesktopReplayWindow.swift',
                 'Sources/RFBTransport/Crypto/ProtectedTransport.swift',
                 'Sources/RFBTransport/Session/AppleMediaRTPIngress.swift',
                 'Sources/RFBRendering/Video/HEVCDecoder.swift',
                 'Sources/RFBRendering/Video/VideoStreamManager.swift')
        for name in paths:
            path = Path(temp) / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(files[name])
        subprocess.run(['git', 'apply', '--whitespace=error', '-'], input=patch, cwd=temp, check=True)
        for name in paths:
            files[name] = regular_bytes(Path(temp) / name)


def transport_package(candidate, output, *, create):
    files = transport_sources(candidate)
    from prepare_candidate import profile, tree_records, verify
    if create:
        output.mkdir()
        for name, contents in files.items():
            path = output / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(contents)
    # Recheck all files, including dotfiles and manifests, before and after
    # each build. No SwiftPM state or extra source is expected in this tree.
    records = tree_records(output)
    if len(records.splitlines()) != len(files) or any(
            not (output / name).is_file() or (output / name).read_bytes() != data for name, data in files.items()):
        raise SystemExit('Unexpected iOS QA transport package contents.')
    verify(records, profile()['iosTransportQA']['packageSHA256'], 'iOS transport package')
    return hashlib.sha256(records).hexdigest()


def add_transport(spec, app, candidate, output):
    digest = transport_package(candidate, output, create=not output.exists())
    spec.setdefault('packages', {})['HPTransportQA'] = {'path': str(output)}
    for product in ('RFBRendering', 'RFBTransport'):
        app['dependencies'].append({'package': 'HPTransportQA', 'product': product})
    app['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' MACCOMPANION_HEVC_DECODER_QA ' + FLAG
    app['sources'].append({'path': str(output / NOTICE), 'buildPhase': 'resources'})
    return digest


def verify_transport(candidate, output, digest, product, lock, *, simulator=False, archive_dsym=None):
    if (transport_package(candidate, output, create=False) != digest
            or (product / NOTICE).read_bytes() != (output / NOTICE).read_bytes()
            or json.loads(lock.read_bytes())['pins'] != json.loads((ROOT / 'Native/Terminal/Package.resolved').read_bytes())['pins']):
        raise SystemExit('Unexpected QA package, license or dependency resolution.')
    binary = product / 'Mac Companion'
    symbol_file = binary
    if archive_dsym is not None:
        # Xcode strips the archive. Only accept its matching device symbols.
        symbol_file = archive_dsym / 'Contents/Resources/DWARF/Mac Companion'
        def uuids(path):
            rows = subprocess.check_output(['xcrun', 'dwarfdump', '--uuid', path]).splitlines()
            return [row.split()[1:3] for row in rows if row.startswith(b'UUID: ')]
        ids = uuids(binary)
        if simulator or not ids or ids != uuids(symbol_file):
            raise SystemExit('Expected matching iOS archive and dSYM UUIDs.')
    symbols = subprocess.check_output(['xcrun', 'nm', symbol_file])
    commands = subprocess.check_output(['xcrun', 'vtool', '-show-build', binary])
    platforms = {line.split()[1] for line in commands.splitlines() if line.split()[:1] == [b'platform']}
    if (platforms != {b'IOSSIMULATOR' if simulator else b'IOS'}
            or (b'simulateFirstCreationFailure' in symbols) != simulator
            or (b'simulateRuntimeFailure' in symbols) != simulator):
        raise SystemExit('The decoder failure injection must be confined to the simulator.')
    if not simulator and any(s in symbols for s in (b'prepareLoopbackTest', b'loopbackSocket', b'testLoopback')):
        raise SystemExit('The loopback route adapter must be confined to the simulator.')
    if archive_dsym is not None:
        required = (b'DesktopDeviceTrial', b'_OBJC_CLASS_$_DesktopVideoSurface',
                    b'DirectDesktopSSHTunnel', b'CompanionVNCSession', b'CompanionVNCViewer')
        diagnostics = (b'DesktopGate ', b'DesktopTrial ', b'DesktopKey parsed', b'DesktopControl ',
                       b'DesktopDecode submitted', b'HP Route Test')
        contents = binary.read_bytes()
        if not all(s in symbols for s in required) or any(s in contents for s in diagnostics):
            raise SystemExit('Missing beta engine, SSH or fallback, or found development diagnostics.')
    if (not all(s in symbols for s in (b'DesktopRFBControl', b'DesktopProtectedTransport', b'ProtectedDesktopDecoder',
                                      b'DesktopProtectedLaunch', b'DesktopLaunchMetrics', b'DesktopPresentationMetrics',
                                      b'DesktopProtectedRecovery',
                                      b'DesktopProtectedSession', b'sendPresentedInput',
                                      b'DesktopProtectedPicture', b'RFBTransport', b'TransportSession', b'VideoStreamManager'))
            or any(s in symbols for s in (b'NIOSSL', b'CNIOBoringSSL', b'NIOTransportServices', b'feedSynthetic',
                                          b'SyntheticPictureSupport', b'PictureControlPeer',
                                          b'SystemSOCKSProxy', b'RFBTransport13TCPConnection'))):
        raise SystemExit('Unexpected linked symbols in protected transport QA.')


def picture_test_support(candidate):
    """Reuse the pinned peer's packet writer and local pixel generator in the XCTest bundle only."""
    root = candidate / 'Tests/RFBTransportTests'
    peer = (root / 'Support/ScriptedHighPerformanceMac.swift').read_text()
    begin = peer.index('    static func protectedVideoPacket(')
    end = peer.index('\n}', begin)
    tests = (root / 'TaggedVideoTests.swift').read_text()
    pixels = tests[tests.index('    private final class Encoded:'):tests.index('    static func checkPicture(')]
    pixels = pixels.replace('func makePicture(_ light:', 'func makePicture(width: Int32, height: Int32, _ light:')
    pixels = pixels.replace('width: 640, height: 480', 'width: width, height: height')
    pixels = pixels.replace('nil, 640, 480,', 'nil, Int(width), Int(height),')
    pixels = pixels.replace('stride * 240', 'stride * (Int(height) / 2)')
    return ('''import CommonCrypto
import Foundation
import VideoToolbox
import XCTest

enum SyntheticPictureSupport {
''' + pixels + peer[begin:end] + '\n}\n').encode()
