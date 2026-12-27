#!/usr/bin/env python3
"""Admit only the hash-pinned direct-client development dependency graph."""
import hashlib
import json
import plistlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / 'spec/dependency-policy/v0/direct-client-development.json'
VENDOR = 'Native/Dependencies/Citadel'
RESOLVED = 'Native/Terminal/Package.resolved'
CLOUD_PROJECT = 'Native/iOSCloud/MacCompanionCloud.xcodeproj/project.pbxproj'
CLOUD_SPEC = 'Native/iOSCloud/project.json'
CLOUD_PLIST = 'Native/iOSCloud/DirectScreenSharing-Info.plist'
CLOUD_RESOLVED = 'Native/iOSCloud/MacCompanionCloud.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'

def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()

def verify_standard_project(path):
    """Keep experimental inputs out even when a project digest is refreshed."""
    project = path.read_text()
    for marker in ('MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT', 'MACCOMPANION_HEVC_DECODER_QA',
                   'MACCOMPANION_PROTECTED_TRANSPORT_QA', 'MACCOMPANION_DEVICE_TRIAL',
                   'MACCOMPANION_INTERNAL_HP_BETA', 'MACCOMPANION_APP_STORE_HP',
                   'DesktopDeviceTrial', 'Native/HighPerformance',
                   'HighPerformanceRouteProbe', 'HPTransportQA', 'HPVideoQA',
                   'RFBTransport', 'RFBRendering', 'rootshell-vnc'):
        if marker in project:
            raise ValueError(f'Unexpected {marker} in Standard project {path.name}')

def verify_standard_application(app, *, archive_dsym=None):
    """Inspect the unstripped executable or its matching archive symbols."""
    path = app / 'Mac Companion'
    if archive_dsym is not None:
        from openssl_symbols import identities
        ids = identities(path)
        path = archive_dsym / 'Contents/Resources/DWARF/Mac Companion'
        if not ids or ids != identities(path):
            raise ValueError('Missing or mismatched Standard archive symbols.')
    symbols = subprocess.check_output(['xcrun', 'nm', '-U', path])
    required = (b'_OBJC_CLASS_$_CompanionVNCViewer', b'_OBJC_CLASS_$_CompanionVNCSession',
                b'DirectDesktopSSHTunnel')
    excluded = (b'HighPerformanceStartup', b'HighPerformanceVideo', b'_OBJC_CLASS_$_DesktopVideoSurface',
                b'DesktopControlStream', b'DesktopProtected', b'DesktopReplayWindow',
                b'DesktopHEVCDecoder', b'DesktopLaunchMetrics', b'DesktopPresentationMetrics',
                b'RFBTransport', b'RFBRendering', b'VideoStreamManager')
    if not all(marker in symbols for marker in required):
        raise ValueError('Missing Standard viewer, session or SSH symbols in development app.')
    if any(marker in symbols for marker in excluded) or (app / 'RootshelLVNC-LICENSE.txt').exists():
        raise ValueError('Unexpected High Performance dependency in Standard development app.')

def verify_cloud_project(path):
    """Allow only the release selector, independently of the project hashes."""
    project = path.read_text()
    for marker in ('MACCOMPANION_DEVICE_TRIAL', 'MACCOMPANION_INTERNAL_HP_BETA',
                   'MACCOMPANION_TRIAL_RULE_TESTS', 'HP_ROUTE_ENGINE_QA',
                   'HighPerformanceRouteProbe', 'Experiments/', 'HPVideoQA', 'rootshell-vnc'):
        if marker in project:
            raise ValueError(f'Unexpected {marker} in Cloud project {path.name}')
    for marker in ('MACCOMPANION_APP_STORE_HP', 'MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT',
                   'MACCOMPANION_HEVC_DECODER_QA', 'MACCOMPANION_PROTECTED_TRANSPORT_QA',
                   'Native/HighPerformance', 'HPTransportQA', 'RFBTransport', 'RFBRendering',
                   'RootshelLVNC-LICENSE.txt'):
        if marker not in project:
            raise ValueError(f'Missing {marker} in Cloud project {path.name}')
    lines = [line for line in project.splitlines() if 'MACCOMPANION_APP_STORE_HP' in line]
    if len(lines) != 1 or 'SWIFT_ACTIVE_COMPILATION_CONDITIONS' not in lines[0] or 'DEBUG' in lines[0]:
        raise ValueError('Cloud requires a dedicated App Store Release configuration')


def validate_cloud(policy, root=ROOT):
    assert set(policy) == {'projectFiles', 'resolvedLockfilePath', 'unusedPinsAllowedToBeOmitted'}
    assert set(policy['projectFiles']) == {CLOUD_PROJECT, CLOUD_SPEC, CLOUD_PLIST}
    assert policy['resolvedLockfilePath'] == CLOUD_RESOLVED
    assert policy['unusedPinsAllowedToBeOmitted'] == ['colorizeswift']
    for relative, digest in policy['projectFiles'].items():
        assert not (root / relative).is_symlink() and sha(root / relative) == digest
        if relative == CLOUD_PLIST:
            assert plistlib.loads((root / relative).read_bytes())['UIBackgroundModes'] == ['audio']
        else:
            verify_cloud_project(root / relative)
    assert not (root / CLOUD_RESOLVED).is_symlink()
    expected = {p['identity']: p for p in json.loads((root / RESOLVED).read_text())['pins']}
    pins = json.loads((root / CLOUD_RESOLVED).read_text())['pins']
    actual = {p['identity']: p for p in pins}
    assert len(actual) == len(pins)
    assert set(expected) - set(actual) <= set(policy['unusedPinsAllowedToBeOmitted'])
    assert actual == {k: expected[k] for k in actual}

def validate():
    policy = json.loads(POLICY.read_text())
    assert set(policy) == {'profile', 'releaseAdmitted', 'vendorPackage', 'sourceLockPath', 'sourceLockSHA256', 'resolvedLockfilePath', 'resolvedLockfileSHA256', 'uikitSwiftTermPressEndpoint', 'xcodeCloud'}
    adaptation = policy['uikitSwiftTermPressEndpoint']
    assert set(adaptation) == {'path', 'originalSHA256', 'adaptedSHA256', 'declarations', 'purpose', 'layout'}
    assert adaptation['path'] == 'Sources/SwiftTerm/iOS/iOSTerminalView.swift'
    methods = ('pressesEnded', 'pressesCancelled')
    signature = 'override func {}(_ presses: Set<UIPress>, with event: UIPressesEvent?)'
    assert adaptation['declarations'] == {
        'public ' + signature.format(method): 'open ' + signature.format(method) for method in methods
    }
    layout = adaptation['layout']
    assert set(layout) == {'path', 'originalSHA256', 'adaptedSHA256', 'declarations', 'purpose'}
    assert layout['path'] == 'Sources/SwiftTerm/Apple/AppleTerminalView.swift'
    declaration = '    func processSizeChange (newSize: CGSize) -> Bool {'
    backspace = '    var backspaceKeySendsControlH: Bool {'
    assert layout['declarations'] == {declaration: declaration.replace('func', 'public func', 1),
                                      backspace: backspace.replace('var', 'public var', 1)}
    for rule in (adaptation, layout):
        for name in ['originalSHA256', 'adaptedSHA256']:
            assert len(rule[name]) == 64 and all(c in '0123456789abcdef' for c in rule[name])
    assert policy['profile'] == 'maccompanion.direct-client-development-dependencies.v2'
    assert policy['releaseAdmitted'] is False and policy['vendorPackage'] == VENDOR
    assert policy['resolvedLockfilePath'] == RESOLVED and policy['sourceLockPath'] == 'Native/Terminal/source-lock.json'
    source_lock = ROOT / policy['sourceLockPath']
    assert sha(source_lock) == policy['sourceLockSHA256'] and sha(ROOT / RESOLVED) == policy['resolvedLockfileSHA256']
    source = json.loads(source_lock.read_text()); vendor = ROOT / VENDOR
    assert {str(p.relative_to(vendor)): sha(p) for p in sorted(vendor.rglob('*')) if p.is_file()} == source['Citadel']['files']
    assert all(not p.is_symlink() for p in vendor.rglob('*'))
    pins = json.loads((ROOT / RESOLVED).read_text())['pins']
    assert pins and len({p['identity'] for p in pins}) == len(pins)
    assert all(p['kind'] == 'remoteSourceControl' and p['location'].startswith('https://github.com/') and len(p['state']['revision']) == 40 for p in pins)
    assert next(p for p in pins if p['identity'] == 'swiftterm')['state']['revision'] == source['SwiftTerm']['revision']
    validate_cloud(policy['xcodeCloud'])
    return {VENDOR}, {RESOLVED, CLOUD_RESOLVED}

if __name__ == '__main__':
    validate(); print('Direct client development dependencies: vendor sources and complete package revisions hash-pinned; Release remains gated')
