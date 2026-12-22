#!/usr/bin/env python3
"""Link the private video QA sources for a generic iOS device, without installation."""
import argparse
import hashlib
import json
import plistlib
import re
from pathlib import Path
import shutil
import subprocess
import sys
import time

from build_cache import compiler_workspace
from prepare_swiftterm_build_tool import prepare as prepare_host_tool
from verify_terminal_pro_simulator import add_video_qa_sources
from high_performance_qa_package import NOTICE, VIDEO_SOURCES, add_transport, verify_transport, digest, verify_inputs

ROOT = Path(__file__).resolve().parents[1]
WRAPPER = 'Mac Companion Video QA.app'
PROBE = ROOT / 'Experiments/HighPerformanceRouteProbe'


def decoder_package(candidate, output, *, create):
    """Make a local package of the reviewed decoder files only. No engine manifest execution."""
    sys.path.insert(0, str(PROBE))
    try:
        from prepare_candidate import profile, verify_package, regular_bytes, tree_records
    finally:
        sys.path.pop(0)
    hashes = profile()['candidateSHA256']
    verify_package(candidate, hashes)
    files = {
        'Package.swift': b'''// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HPVideoQA", platforms: [.iOS(.v18)],
    products: [.library(name: "RFBRendering", targets: ["RFBRendering"])],
    targets: [.target(name: "RFBProtocol"), .target(name: "RFBRendering", dependencies: ["RFBProtocol"])])
''',
        'RootshelLVNC-LICENSE.txt': regular_bytes(candidate / 'LICENSE'),
        'Sources/RFBProtocol/DecoderLogging.swift': regular_bytes(PROBE / 'Candidate/DecoderLogging.swift'),
    }
    for name in VIDEO_SOURCES:
        files[f'Sources/RFBRendering/{name}.swift'] = regular_bytes(
            candidate / f'Sources/RFBRendering/Video/{name}.swift')
    if create:
        output.mkdir()
        for path, data in files.items():
            target = output / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
    records = tree_records(output)
    if len(records.splitlines()) != len(files) or any(regular_bytes(output / k) != v for k, v in files.items()):
        raise SystemExit('Unexpected device decoder package contents.')
    return hashlib.sha256(records).hexdigest()


def configure_trial(spec, evidence, path):
    """One local Debug build. Never accept project settings, credentials or a signing command."""
    if path.resolve().is_relative_to(ROOT):
        raise ValueError('Keep the device trial configuration outside the checkout.')
    data = json.loads(path.read_bytes())
    if (not isinstance(data, dict) or set(data) != {'team', 'version', 'build'}
            or not all(isinstance(value, str) for value in data.values())
            or not re.fullmatch('[A-Z0-9]{10}', data['team'])
            or not re.fullmatch(r'[0-9]+\.[0-9]+(?:\.[0-9]+)?', data['version'])
            or not re.fullmatch('[1-9][0-9]{0,3}', data['build'])):
        raise ValueError('Invalid development trial configuration.')
    app = spec['targets']['MacCompanionIOS']
    settings = app['settings']['base']
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' MACCOMPANION_DEVICE_TRIAL'
    for dependency in app['dependencies']:
        if dependency.get('embed'):
            dependency['codeSign'] = True
    spec['targets']['MacCompanionSessionActivity']['info']['path'] = str(evidence / 'Widget-Info.plist')
    for name, target in spec['targets'].items():
        target['settings']['base'].update({
            'CODE_SIGNING_ALLOWED': 'YES', 'CODE_SIGN_IDENTITY': 'Apple Development',
            'CODE_SIGN_STYLE': 'Automatic', 'DEVELOPMENT_TEAM': data['team'],
            'CODE_SIGN_ENTITLEMENTS': str(ROOT / 'Native/iOSCloud' / (name + '.entitlements')),
            'MARKETING_VERSION': data['version'], 'CURRENT_PROJECT_VERSION': data['build']})


def build(base, compiler, decoder, transport=None, device_trial=None, *, stress=None):
    report = json.loads((base / 'build-report.json').read_text())
    if (not report.get('managedBuildCache') or report.get('sdk') != 'iphoneos'
            or report['profile'] != 'maccompanion.normal-ios-direct-screen-sharing-development.v1'
            or Path(report['evidenceRun']) != base or Path(report['cacheWorkspace']) != compiler
            or (base / 'project.json').read_bytes() != (compiler / 'project.json').read_bytes()):
        raise SystemExit('Expected current managed Standard iphoneos evidence.')
    derived = compiler / 'DerivedData'
    inputs, transforms = verify_inputs(report, derived)
    prepare_host_tool(derived, transforms=transforms['swiftterm'])
    evidence = base / 'VideoDeviceQA' / str(time.time_ns())
    evidence.mkdir(parents=True)
    qa = compiler / 'VideoDeviceQA'
    qa.mkdir(exist_ok=True)
    spec = json.loads((base / 'project.json').read_text())
    spec['name'] = 'VideoDeviceQA'
    app = spec['targets']['MacCompanionIOS']
    for source in app['sources']:
        source['path'] = str(base / source['path'])
    add_video_qa_sources(app)
    package_digest = None
    transport_digest = None
    if transport:
        package = evidence / 'HPTransportQA'
        transport_digest = add_transport(spec, app, transport, package)
    if decoder:
        package = evidence / 'HPVideoQA'
        package_digest = decoder_package(decoder, package, create=True)
        spec.setdefault('packages', {})['HPVideoQA'] = {'path': str(package)}
        app['dependencies'].append({'package': 'HPVideoQA', 'product': 'RFBRendering'})
        app['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' MACCOMPANION_HEVC_DECODER_QA'
        notice = package / NOTICE
        app['sources'].append({'path': str(notice), 'buildPhase': 'resources'})
    if device_trial:
        if not transport or decoder or spec['configs'] != {'Debug': 'debug'}:
            raise SystemExit('A signed device trial requires the Debug transport profile.')
        configure_trial(spec, evidence, device_trial)
        from prepare_vnc_internal_testflight import configure_picture_in_picture
        configure_picture_in_picture(app, evidence)
    else:
        bundle = 'dev.maccompanion.videoqa.ios'
        app['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] = bundle
        app['settings']['base']['WRAPPER_NAME'] = WRAPPER
        widget = spec['targets']['MacCompanionSessionActivity']
        widget['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] = bundle + '.session-status'
    if stress is not None:
        if not transport or decoder or device_trial or spec['configs'] != {'Debug': 'debug'}:
            raise ValueError('Stress testing requires the isolated Debug transport target.')
        stress(spec, app, evidence)
    project = qa / 'project.json'
    project.write_text(json.dumps(spec, indent=2))
    shutil.copyfile(project, evidence / project.name)
    xcodeproj = qa / 'VideoDeviceQA.xcodeproj'
    subprocess.run([shutil.which('xcodegen') or '/opt/homebrew/bin/xcodegen', 'generate',
                    '--spec', project, '--project', qa], check=True)
    lock = xcodeproj / 'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    lock.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / 'Native/Terminal/Package.resolved', lock)
    products = derived / 'Build/Products/Debug-iphoneos'
    with (evidence / 'build.log').open('w') as log:
        subprocess.run(['xcodebuild', '-project', xcodeproj, '-scheme', 'MacCompanionIOS',
                        '-configuration', 'Debug', '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
                        '-derivedDataPath', derived, '-onlyUsePackageVersionsFromResolvedFile',
                        '-skipPackagePluginValidation', '-parallel-testing-enabled', 'NO',
                        '-maximum-concurrent-test-simulator-destinations', '1',
                        *([] if device_trial or stress else ['CODE_SIGNING_ALLOWED=NO']), 'build'],
                       check=True, stdout=log, stderr=subprocess.STDOUT)
    if json.loads(lock.read_bytes())['pins'] != report['terminalPackagePins'] or inputs != verify_inputs(report, derived)[0]:
        raise SystemExit('QA inputs changed while building.')
    product = products / ('Mac Companion.app' if device_trial else WRAPPER)
    binary = product / 'Mac Companion'
    symbols = subprocess.check_output(['xcrun', 'nm', '-U', binary])
    if (b'DesktopDeviceTrial' in symbols) != bool(device_trial):
        raise SystemExit('Unexpected physical trial linkage.')
    if 'DesktopDeviceTrial' in plistlib.loads((product / 'Info.plist').read_bytes()):
        raise SystemExit('A device build must not embed a test destination or host key.')
    if device_trial or stress:
        subprocess.run(['codesign', '--verify', '--deep', '--strict', product], check=True)
    if not all(s in symbols for s in (b'_OBJC_CLASS_$_DesktopVideoSurface', b'HighPerformanceStartup', b'HighPerformanceVideo')):
        raise SystemExit('The QA renderer or startup policy was not linked.')
    if transport:
        verify_transport(transport, package, transport_digest, product, lock)
    elif any(s in symbols for s in (b'RFBTransport', b'DesktopProtectedTransport',
                                    b'DesktopLaunchMetrics', b'DesktopPresentationMetrics')):
        raise SystemExit('Transport linked outside transport QA.')
    elif not decoder and ((product / NOTICE).exists() or any(s in symbols for s in (
            b'RFBRendering', b'DesktopHEVCDecoder', b'VideoStreamManager'))):
        raise SystemExit('Unexpected decoder dependency in surface-only QA.')
    if decoder:
        if (package_digest != decoder_package(decoder, package, create=False)
                or digest(product / notice.name) != digest(notice)
                or not all(s in symbols for s in (b'DesktopHEVCDecoder', b'VideoStreamManager', b'DesktopVideoUpdates'))
                or any(s in symbols for s in (b'VNCLogRelay', b'feedSynthetic'))):
            raise SystemExit('Unexpected decoder inputs, linked symbols or license.')
    subprocess.run(['ditto', product, evidence / product.name], check=True)
    if digest(evidence / product.name / binary.name) != digest(binary):
        raise SystemExit('QA snapshot differs from the built application.')
    (evidence / 'report.json').write_text(json.dumps({
        'inputs': inputs, 'standardEvidence': str(base), 'binarySHA256': digest(binary),
        'sdk': 'iphoneos', 'installed': False, 'releaseAdmitted': False, 'decoderPackageSHA256': package_digest,
        'transportPackageSHA256': transport_digest, 'deviceTrial': bool(device_trial),
        'isolatedStress': stress is not None
    }, indent=2, sort_keys=True))
    print('Generic iOS video QA build passed. Evidence at', evidence)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', type=Path, required=True, help='Managed Standard iphoneos run directory')
    profile = parser.add_mutually_exclusive_group()
    profile.add_argument('--decoder', type=Path, help='Verified offline candidate. Link only its six video sources.')
    profile.add_argument('--transport', type=Path, help='Verified candidate for the isolated protected transport build.')
    parser.add_argument('--device-trial', type=Path,
                        help='Local config for the signed Debug transport build using the existing app identity. No install.')
    args = parser.parse_args()
    with compiler_workspace(args.build, ROOT) as workspace:
        build(args.build.resolve(), workspace, args.decoder, args.transport, args.device_trial)
