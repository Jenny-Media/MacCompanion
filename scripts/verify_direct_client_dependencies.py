#!/usr/bin/env python3
"""Admit only the hash-pinned direct-client development dependency graph."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / 'spec/dependency-policy/v0/direct-client-development.json'
VENDOR = 'Native/Dependencies/Citadel'
RESOLVED = 'Native/Terminal/Package.resolved'
CLOUD_PROJECT = 'Native/iOSCloud/MacCompanionCloud.xcodeproj/project.pbxproj'
CLOUD_SPEC = 'Native/iOSCloud/project.json'
CLOUD_RESOLVED = 'Native/iOSCloud/MacCompanionCloud.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
HIGH_PERFORMANCE_VENDOR = 'Native/Dependencies/RootshelLVNC'

def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()

def validate_cloud(policy, root=ROOT):
    assert set(policy) == {'projectFiles', 'resolvedLockfilePath', 'unusedPinsAllowedToBeOmitted', 'additionalPins'}
    assert set(policy['projectFiles']) == {CLOUD_PROJECT, CLOUD_SPEC}
    assert policy['resolvedLockfilePath'] == CLOUD_RESOLVED
    assert policy['unusedPinsAllowedToBeOmitted'] == ['colorizeswift']
    for relative, digest in policy['projectFiles'].items():
        assert not (root / relative).is_symlink() and sha(root / relative) == digest
    assert not (root / CLOUD_RESOLVED).is_symlink()
    expected = {p['identity']: p for p in json.loads((root / RESOLVED).read_text())['pins']}
    additional = {p['identity']: p for p in policy['additionalPins']}
    assert len(policy['additionalPins']) == len(additional)
    assert set(additional) == {'swift-nio-ssl', 'swift-nio-transport-services'}
    assert not (set(expected) & set(additional))
    expected |= additional
    pins = json.loads((root / CLOUD_RESOLVED).read_text())['pins']
    actual = {p['identity']: p for p in pins}
    assert len(actual) == len(pins)
    assert set(expected) - set(actual) <= set(policy['unusedPinsAllowedToBeOmitted'])
    assert actual == {k: expected[k] for k in actual}

def validate():
    policy = json.loads(POLICY.read_text())
    assert set(policy) == {'profile', 'releaseAdmitted', 'vendorPackage', 'sourceLockPath', 'sourceLockSHA256', 'resolvedLockfilePath', 'resolvedLockfileSHA256', 'uikitSwiftTermPressEndpoint', 'xcodeCloud', 'highPerformanceEngine'}
    engine = policy['highPerformanceEngine']
    assert set(engine) == {'path', 'repository', 'revision', 'files'}
    assert engine['path'] == HIGH_PERFORMANCE_VENDOR
    assert engine['repository'] == 'https://github.com/kitknox/rootshell-vnc'
    assert engine['revision'] == '93d900fdebafef20239df732f0a72cb071b29796'
    engine_root = ROOT / HIGH_PERFORMANCE_VENDOR
    assert not engine_root.is_symlink() and all(not p.is_symlink() for p in engine_root.rglob('*'))
    assert {str(p.relative_to(engine_root)): sha(p) for p in sorted(engine_root.rglob('*')) if p.is_file()} == engine['files']
    adaptation = policy['uikitSwiftTermPressEndpoint']
    assert set(adaptation) == {'path', 'originalSHA256', 'adaptedSHA256', 'originalDeclaration', 'adaptedDeclaration', 'purpose'}
    assert adaptation['path'] == 'Sources/SwiftTerm/iOS/iOSTerminalView.swift'
    assert adaptation['originalDeclaration'] == 'public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?)'
    assert adaptation['adaptedDeclaration'] == adaptation['originalDeclaration'].replace('public', 'open', 1)
    for name in ['originalSHA256', 'adaptedSHA256']:
        assert len(adaptation[name]) == 64 and all(c in '0123456789abcdef' for c in adaptation[name])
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
    return {VENDOR, HIGH_PERFORMANCE_VENDOR}, {RESOLVED, CLOUD_RESOLVED}

if __name__ == '__main__':
    validate(); print('Direct client development dependencies: vendor sources and complete package revisions hash-pinned; Release remains gated')
