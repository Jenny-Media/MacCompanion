"""Prepare the App Store transport before Xcode resolves the cloud project."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

from high_performance_qa_package import NOTICE, PROBE, ROOT, transport_package
from prepare_vnc_internal_testflight import STORE_POLICY, digest, verify_bundle_symbols

CLOUD = ROOT / 'Native/iOSCloud'
PACKAGE = CLOUD / 'HPTransportQA'
UPSTREAM = 'https://github.com/kitknox/rootshell-vnc.git'


def verify_package(package=PACKAGE):
    # Bind the whole generated tree, including the local SwiftPM manifest, to
    # the independent store policy before resolution and again after the build.
    sys.path.insert(0, str(PROBE))
    try:
        from prepare_candidate import tree_records
    finally:
        sys.path.pop(0)
    policy = json.loads((ROOT / STORE_POLICY).read_bytes())
    if (policy['profile'] != 'maccompanion.ios-app-store-candidate.v1'
            or digest(ROOT / 'Native/Terminal/Package.resolved') != policy['packageLockSHA256']
            or hashlib.sha256(tree_records(package)).hexdigest() != policy['transportPackageSHA256']
            or digest(package / NOTICE) != policy['transportLicenseSHA256']):
        raise ValueError('Cloud transport, notice or package lock differs from the App Store policy')


def prepare():
    if not PACKAGE.exists():
        revision = json.loads((ROOT / 'spec/fixtures/ios-hp-route-probe-v1.json').read_text())['engineRevision']
        with tempfile.TemporaryDirectory() as work:
            upstream = Path(work) / 'upstream.git'
            candidate = Path(work) / 'candidate'
            subprocess.run(['git', 'init', '--bare', '-q', upstream], check=True)
            subprocess.run(['git', '-C', upstream, 'fetch', '--depth=1', '--no-tags',
                            UPSTREAM, revision], check=True)
            subprocess.run([sys.executable, PROBE / 'prepare_candidate.py', '--upstream',
                            upstream, '--output', candidate], check=True)
            # Never resolve or execute the upstream package manifest.
            transport_package(candidate, PACKAGE, create=True)
    verify_package()


def verify_archive(archive):
    app = archive / 'Products/Applications/Mac Companion.app'
    widget = app / 'PlugIns/MacCompanionSessionActivity.appex'
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    extension = plistlib.loads((widget / 'Info.plist').read_bytes())
    if (info.get('UIBackgroundModes') != ['audio'] or 'UIBackgroundModes' in extension
            or info.get('ITSAppUsesNonExemptEncryption') is not False
            or info['CFBundleIdentifier'] != 'media.jenny.maccompanion.ios'
            or extension['CFBundleIdentifier'] != info['CFBundleIdentifier'] + '.session-status'
            or any(info[key] != extension[key] for key in ('CFBundleVersion', 'CFBundleShortVersionString'))
            or digest(app / NOTICE) != digest(PACKAGE / NOTICE)):
        raise ValueError('Unexpected cloud app, extension, PiP declaration or transport notice')
    verify_bundle_symbols(archive, app, info)
    verify_bundle_symbols(archive, widget, extension)
    dwarf = archive / 'dSYMs/Mac Companion.app.dSYM/Contents/Resources/DWARF' / info['CFBundleExecutable']
    symbols = subprocess.check_output(['xcrun', 'nm', '-U', dwarf])
    for name in (b'CompanionVNCViewer', b'HighPerformanceStartup', b'DesktopProtectedTransport',
                 b'DesktopVideoSurface', b'DesktopPictureInPicture'):
        if name not in symbols:
            raise ValueError(f'Missing release component {name.decode()}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path)
    args = parser.parse_args()
    if args.archive:
        verify_package()
        verify_archive(args.archive)
    else:
        prepare()
