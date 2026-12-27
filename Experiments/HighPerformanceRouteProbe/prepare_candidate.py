"""Reproduce the offline SwiftPM transport and decoder tests without preparing an app."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FIXTURES = ROOT / 'spec/fixtures'
# The two offline-only pins from ce98a221. Cloud checkouts may be shallow.
# The indexed SHA-256 of the resulting lock still has to match exactly.
OFFLINE_PINS = {
    'swift-nio-ssl': ('2.36.0', '173cc69a058623525a58ae6710e2f5727c663793'),
    'swift-nio-transport-services': ('1.26.0', '60c3e187154421171721c1a38e800b390680fb5d'),
}
DEPENDENCIES = {'bigint', 'swift-atomics', 'swift-collections', 'swift-nio',
                'swift-nio-ssl', 'swift-nio-transport-services', 'swift-system'}


def verify(data, expected, name):
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit(f'Unexpected {name} digest.')


def profile():
    manifest = json.loads((FIXTURES / 'manifest.json').read_bytes())
    entry, = (item for item in manifest['fixtures'] if item['kind'] == 'experiment.iosHPRoute.v1')
    fixture = json.loads((FIXTURES / entry['path']).read_bytes())
    verify(json.dumps(fixture, sort_keys=True, separators=(',', ':')).encode(),
           entry['canonicalSHA256'], 'fixture')
    return fixture


def lockfile(package):
    # Share the app's revisions. Only the offline engine tests need NIO TLS
    # and Transport Services from the historical cloud project.
    shared = json.loads(regular_bytes(ROOT / 'Native/Terminal/Package.resolved'))
    selected = {name: {'identity': name, 'kind': 'remoteSourceControl',
                       'location': f'https://github.com/apple/{name}.git',
                       'state': {'version': version, 'revision': revision}}
                for name, (version, revision) in OFFLINE_PINS.items()}
    selected.update({p['identity']: p for p in shared['pins'] if p['identity'] in DEPENDENCIES})
    if selected.keys() != DEPENDENCIES:
        raise SystemExit('Incomplete engine dependency lock.')
    pins = selected.values()
    lock = {'originHash': hashlib.sha256(package).hexdigest(),
            'pins': sorted(pins, key=lambda pin: pin['identity']), 'version': 3}
    return (json.dumps(lock, indent=2, sort_keys=True, separators=(',', ' : ')) + '\n').encode()


def regular_bytes(path):
    if path.is_symlink() or not path.is_file():
        raise SystemExit(f'Expected a regular file for {path.name}.')
    return path.read_bytes()


def tree_records(root):
    if root.is_symlink() or not root.is_dir():
        raise SystemExit(f'Expected a directory for {root.name}.')
    records = {}
    for path in root.rglob('*'):
        if not path.is_symlink() and path.is_dir():
            continue
        name = path.relative_to(root).as_posix().encode()
        if b'\n' in name or b'\r' in name:
            raise SystemExit('Unexpected newline in candidate path.')
        records[name] = hashlib.sha256(regular_bytes(path)).hexdigest().encode()
    return b''.join(records[name] + b'  ' + name + b'\n' for name in sorted(records))


def verify_package(out, expected):
    if out.is_symlink() or not out.is_dir():
        raise SystemExit('Expected a candidate package directory.')
    if any(out.glob('Package@*.swift')) or any(out.glob('.optimize-debug')):
        raise SystemExit('Unexpected candidate build override.')
    for name in ('LICENSE', 'Package.swift', 'Package.resolved'):
        verify(regular_bytes(out / name), expected[name], name)
    for tree in ('Sources', 'Tests'):
        verify(tree_records(out / tree), expected[tree], tree)
    print('Verified offline package, lock, license, Sources and Tests.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--output', type=Path)
    mode.add_argument('--verify', type=Path)
    mode.add_argument('--check-inputs', action='store_true', help='Verify repository inputs without fetching or building upstream.')
    parser.add_argument('--upstream', type=Path)
    args = parser.parse_args()
    fixture = profile()
    expected = fixture['candidateSHA256']
    if args.verify:
        verify_package(args.verify, expected)
        return
    revision = fixture['engineRevision']
    patches = [HERE / 'protection.patch', HERE / 'Candidate/transport.patch',
               HERE / 'Candidate/video.patch', HERE / 'Candidate/delivery.patch',
               HERE / 'Candidate/privacy.patch', HERE / 'Candidate/control.patch']
    additions = [ROOT / 'Native/Dependencies/HighPerformance/ProtectedTransport.swift',
                 ROOT / 'Native/HighPerformance/DesktopRSAEnvelope.swift',
                 ROOT / 'Native/HighPerformance/DesktopReplayWindow.swift']
    integration_tests = [HERE / 'Tests' / name for name in (
        'TaggedVideoTests.swift', 'ProtectedTransportTests.swift', 'ControlSocketTests.swift')]
    integration_tests += [ROOT / 'Native/HighPerformance' / name for name in (
        'DesktopVideoUpdates.swift', 'DesktopHEVCDecoder.swift', 'DesktopControlStream.swift',
        'DesktopRFBControl.swift', 'ScreenSharingKeyQuery.swift')]
    for path in patches + additions + integration_tests:
        verify(regular_bytes(path), expected[path.name], path.name)
    verify(regular_bytes(ROOT / 'Native/Dependencies/HighPerformance/ios.patch'), fixture['iosTransportQA']['patchSHA256'], 'iOS transport changes')
    if args.check_inputs:
        print('Verified local High Performance candidate inputs.')
        return
    if not args.upstream:
        parser.error('Generation requires --upstream.')
    out = args.output.resolve()
    if out == ROOT or ROOT in out.parents:
        parser.error('Use a fresh directory outside the worktree.')
    out.mkdir(parents=True, exist_ok=False, mode=0o700)
    with subprocess.Popen(['git', '-C', args.upstream, 'archive', revision,
                           'Package.swift', 'Sources', 'Tests', 'LICENSE'], stdout=subprocess.PIPE) as archive:
        with archive.stdout:
            subprocess.run(['tar', '-xf', '-', '-C', out], stdin=archive.stdout, check=True)
        if archive.wait():
            raise SystemExit('Could not archive the pinned engine.')
    if (out / 'LICENSE').read_bytes() != (HERE / 'RootshelLVNC-LICENSE.txt').read_bytes():
        raise SystemExit('Upstream license mismatch.')
    for patch in patches:
        subprocess.run(['git', 'apply', '--whitespace=error', patch], cwd=out, check=True)
    (out / 'Package.resolved').write_bytes(lockfile((out / 'Package.swift').read_bytes()))
    for source in additions:
        shutil.copyfile(source, out / 'Sources/RFBTransport/Crypto' / source.name)
    shutil.copyfile(HERE / 'Tests/DirectKeyTests.swift', out / 'Tests/RFBTransportTests/DirectKeyTests.swift')
    for source in integration_tests:
        shutil.copyfile(source, out / 'Tests/RFBTransportTests' / source.name)
    verify_package(out, expected)


if __name__ == '__main__':
    main()
