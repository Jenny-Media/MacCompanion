"""Admit key release, cancellation and layout access adaptations for the pinned iOS/visionOS UIKit frontend.

No dependency implementation or pin is changed. The complete package tree is
verified before writing, then the native builder records the actual adapted
tree before and after compilation. Other platforms never enable this exception.
"""
import hashlib
import json
from pathlib import Path
import stat
import subprocess

from dependency_checkout_provenance import verify_checkouts

ROOT = Path(__file__).resolve().parents[1]


def prepare(derived_data: Path, *, pins=None, allow_cloud_transport=False, verify_only=False):
    packages = derived_data / 'SourcePackages'
    package = packages / 'checkouts/SwiftTerm'
    policy = json.loads((ROOT / 'spec/dependency-policy/v0/direct-client-development.json').read_text())['uikitSwiftTermPressEndpoint']
    endpoints = ('pressesEnded', 'pressesCancelled')
    declarations = [f'public override func {method}(_ presses: Set<UIPress>, with event: UIPressesEvent?)'
                    for method in endpoints]
    layout = '    func processSizeChange (newSize: CGSize) -> Bool {'
    backspace = '    var backspaceKeySendsControlH: Bool {'
    files = {}
    for name, rule, changes in (
        ('Sources/SwiftTerm/iOS/iOSTerminalView.swift', policy,
         {old: old.replace('public', 'open', 1) for old in declarations}),
        ('Sources/SwiftTerm/Apple/AppleTerminalView.swift', policy['layout'],
         {layout: layout.replace('func', 'public func', 1),
          backspace: backspace.replace('var', 'public var', 1)}),
    ):
        if rule['path'] != name or rule['declarations'] != changes:
            raise RuntimeError(f'Unexpected SwiftTerm access policy for {name}.')
        before = subprocess.check_output(['git', '-C', str(package), 'show', 'HEAD:' + name])
        after = before
        for old, new in changes.items():
            if before.count(old.encode()) != 1:
                raise RuntimeError(f'Unexpected SwiftTerm declaration in {name}.')
            after = after.replace(old.encode(), new.encode())
        if (hashlib.sha256(before).hexdigest() != rule['originalSHA256'] or
                hashlib.sha256(after).hexdigest() != rule['adaptedSHA256']):
            raise RuntimeError(f'SwiftTerm adaptation does not match its admitted hashes for {name}.')
        files[name] = (before, after)
    transforms = {'swiftterm': files}
    if pins is None:
        pins = json.loads((ROOT / 'Native/Terminal/Package.resolved').read_text())['pins']
    verify_checkouts(packages, pins, transforms=transforms, allow_cloud_transport=allow_cloud_transport)
    for name, (before, after) in files.items():
        path = package / name
        if not verify_only and path.read_bytes() == before:
            mode = stat.S_IMODE(path.stat().st_mode)
            try:
                path.chmod(mode | stat.S_IWUSR)
                path.write_bytes(after)
            finally:
                path.chmod(mode)
    verify_checkouts(packages, pins, transforms=transforms, allow_cloud_transport=allow_cloud_transport)
    return transforms
