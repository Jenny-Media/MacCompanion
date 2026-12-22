#!/usr/bin/env python3
"""Prepare an optimized direct-client archive without uploading it.

Requires a completed device development build and its exact source/dependency
evidence. Apple account signing/upload is a separate authorized action. This
does not authorize App Review or customer distribution. The Internal Only
trial and signed App Store candidates are mutually exclusive builds.
"""
import argparse
from build_cache import compiler_workspace
import hashlib
import json
import openssl_symbols
from pathlib import Path
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
STORE_POLICY = 'spec/dependency-policy/v0/ios-app-store.json'


def run(*args, **kwargs):
    subprocess.run([str(x) for x in args], check=True, **kwargs)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def internal_export_options(team, certificate, profiles):
    """Only the explicitly authorized upload step may send this archive to Apple."""
    return {
        'method': 'app-store-connect', 'destination': 'upload',
        'testFlightInternalTestingOnly': True, 'manageAppVersionAndBuildNumber': False,
        'signingStyle': 'manual', 'teamID': team, 'signingCertificate': certificate,
        'provisioningProfiles': profiles, 'uploadSymbols': True, 'stripSwiftSymbols': True
    }


def store_export_options(team, certificate, profiles):
    return {**internal_export_options(team, certificate, profiles),
            'testFlightInternalTestingOnly': False}


def verify_distribution_inputs(report, base):
    from build_vnc_ios_development import source_inputs
    if not report.get('openSSLSymbols'):
        raise SystemExit('Rebuild OpenSSL and the device app with source symbols before distribution.')
    if source_inputs() != report['inputs']:
        raise SystemExit('Device build inputs changed. Rebuild before distribution.')
    if not (base / openssl_symbols.NAME / openssl_symbols.DWARF).is_file():
        raise SystemExit('Missing the OpenSSL dSYM from device evidence. Rebuild before distribution.')
    if (report.get('appInfoSHA256') != digest(base / 'DirectScreenSharing-Info.plist')
            or report.get('projectSHA256') != digest(base / 'project.json')):
        raise SystemExit('Unexpected project or generated app metadata in device evidence.')


def prepare_signed_targets(spec, base, output):
    app = spec['targets']['MacCompanionIOS']
    # The evidence snapshot outlives the compiler workspace. Never regenerate
    # the widget plist into the managed device project's files.
    app['settings']['base']['INFOPLIST_FILE'] = str(base / 'DirectScreenSharing-Info.plist')
    spec['targets']['MacCompanionSessionActivity']['info']['path'] = str(output / 'Widget-Info.plist')
    for dependency in app['dependencies']:
        if dependency.get('embed'):
            dependency['codeSign'] = True


def configure_picture_in_picture(app, output):
    """Give only the High Performance app the AVKit playback declaration."""
    settings = app['settings']['base']
    info = plistlib.loads(Path(settings['INFOPLIST_FILE']).read_bytes())
    if 'UIBackgroundModes' in info:
        raise SystemExit('Unexpected background modes in the verified base app.')
    info['UIBackgroundModes'] = ['audio']
    path = output / 'HighPerformance-Info.plist'
    with path.open('xb') as file:
        plistlib.dump(info, file)
    settings['INFOPLIST_FILE'] = str(path)


def verify_bundle_symbols(archive, bundle, info):
    name = info['CFBundleExecutable']
    dwarf = archive / 'dSYMs' / (bundle.name + '.dSYM') / 'Contents/Resources/DWARF' / name
    ids = openssl_symbols.identities(bundle / name)
    if not ids or not dwarf.is_file() or ids != openssl_symbols.identities(dwarf):
        raise SystemExit('Expected matching debug symbols for ' + bundle.name)


def verify_store_inputs(report, project, transport_digest=None, license_path=None):
    policy = json.loads((ROOT / STORE_POLICY).read_bytes())
    if (policy['profile'] != 'maccompanion.ios-app-store-candidate.v1'
            or digest(ROOT / 'Native/Terminal/Package.resolved') != policy['packageLockSHA256']
            or report.get('projectSHA256') != digest(project)
            or not report.get('openSSLSymbols')):
        raise SystemExit('Expected the approved package lock, managed project and OpenSSL symbols.')
    if transport_digest is not None and (
            transport_digest != policy['transportPackageSHA256']
            or digest(license_path) != policy['transportLicenseSHA256']):
        raise SystemExit('Unexpected App Store transport or license.')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--build', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--version', required=True)
    parser.add_argument('--build-number', type=int, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--external-beta', action='store_true', help='Prepare an explicitly authorized external beta')
    mode.add_argument('--high-performance-transport', type=Path,
                      help='Verified transport candidate for signed TestFlight Internal Only testing')
    mode.add_argument('--app-store-transport', type=Path,
                      help='Pinned transport for the signed High Performance App Store candidate')
    mode.add_argument('--app-store-standard', action='store_true',
                      help='Signed Standard App Store rollback without the High Performance package')
    parser.add_argument('--distribution-team')
    parser.add_argument('--distribution-certificate', help='Existing Apple Distribution certificate SHA-1')
    parser.add_argument('--app-profile', type=Path)
    parser.add_argument('--widget-profile', type=Path)
    args = parser.parse_args()
    if not all((args.distribution_team, args.distribution_certificate, args.app_profile, args.widget_profile)):
        if args.high_performance_transport:
            parser.error('The trial requires signed Internal Only distribution.')
        if args.app_store_transport or args.app_store_standard:
            parser.error('App Store candidates require distribution signing for both targets.')
    with compiler_workspace(args.build, ROOT) as compiler:
        execute(args, parser, compiler)


def execute(args, parser, compiler):
    base, output = args.build.resolve(strict=True), args.output.resolve()
    if output.is_relative_to(ROOT) or output.exists() or args.build_number < 1:
        raise SystemExit('Use a fresh output directory outside the checkout and a positive build number.')
    report = json.loads((base / 'build-report.json').read_text())
    if report['sdk'] != 'iphoneos' or not report['normalSourceRoot'] or report['releaseAdmitted']:
        raise SystemExit('Expected the normal device development build report.')
    distribution = bool(args.distribution_team or args.external_beta)
    if distribution:
        verify_distribution_inputs(report, base)
    for relative, sha in report['inputs'].items():
        if digest(ROOT / relative) != sha:
            raise SystemExit('Application source changed: ' + relative)
    if digest(compiler / 'libvncclient/libvncclient.a') != report['libVNCClientSHA256']:
        raise SystemExit('Native library changed.')
    spec = json.loads((base / 'project.json').read_text())
    store = bool(args.app_store_transport or args.app_store_standard)
    transport = args.high_performance_transport or args.app_store_transport
    transport_digest = None
    inputs = dict(report['inputs'])
    inputs['scripts/prepare_vnc_internal_testflight.py'] = digest(Path(__file__))
    if transport or store:
        from high_performance_qa_package import verify_standard_inputs
        if (not report.get('managedBuildCache') or Path(report['evidenceRun']) != base
                or Path(report['cacheWorkspace']) != compiler
                or (base / 'project.json').read_bytes() != (compiler / 'project.json').read_bytes()):
            raise SystemExit('Expected current managed device evidence.')
        inputs['scripts/high_performance_qa_package.py'] = digest(ROOT / 'scripts/high_performance_qa_package.py')
    if store:
        from verify_direct_client_dependencies import verify_standard_application, verify_standard_project
        inputs[STORE_POLICY] = digest(ROOT / STORE_POLICY)
        verify_store_inputs(report, base / 'project.json')
        verify_standard_project(base / 'project.json')
    if transport:
        from high_performance_qa_package import NOTICE, add_transport, verify_inputs, verify_transport
        from verify_terminal_pro_simulator import add_video_qa_sources
        hp_inputs, _ = verify_inputs(report, compiler / 'DerivedData')
        if store and report.get('highPerformanceSources') != {
                k: v for k, v in hp_inputs.items() if k.startswith('Native/HighPerformance/')}:
            raise SystemExit('High Performance sources changed. Rebuild the device evidence.')
        inputs.update(hp_inputs)
    elif store:
        verify_standard_inputs(report, compiler / 'DerivedData')
    signing = (args.distribution_team, args.distribution_certificate, args.app_profile, args.widget_profile)
    if any(signing) and not all(signing):
        raise SystemExit('Distribution signing requires the team, certificate and both installed App Store profiles.')
    profiles = {}
    if all(signing):
        for name, path in (('MacCompanionIOS', args.app_profile), ('MacCompanionSessionActivity', args.widget_profile)):
            profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', str(path)]))
            bundle = spec['targets'][name]['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER']
            entitlement = profile['Entitlements']
            certificate_matches = any(hashlib.sha1(cert).hexdigest().upper() == args.distribution_certificate.upper()
                                      for cert in profile['DeveloperCertificates'])
            if (profile['TeamIdentifier'] != [args.distribution_team]
                    or entitlement['application-identifier'] != args.distribution_team + '.' + bundle
                    or entitlement.get('get-task-allow', True) or not entitlement.get('beta-reports-active')
                    or profile.get('ProvisionedDevices') or profile.get('ProvisionsAllDevices')
                    or not certificate_matches):
                raise SystemExit('Expected an exact matching App Store distribution profile: ' + name)
            profiles[name] = profile['UUID']
    config = 'Release' if store else 'InternalTesting'
    spec['name'] = 'MacCompanionStore' if store else 'InternalTestFlight'
    spec['configs'] = {config: 'release'}
    spec['options']['defaultConfig'] = config
    for target in spec['targets'].values():
        for source in target['sources']:
            path = Path(source['path'])
            if not path.is_absolute():
                source['path'] = str(base / path)
        settings = target['settings']['base']
        settings.update({'MARKETING_VERSION': args.version, 'CURRENT_PROJECT_VERSION': str(args.build_number),
                         'CODE_SIGNING_ALLOWED': 'NO', 'DEBUG_INFORMATION_FORMAT': 'dwarf-with-dsym',
                         'SWIFT_OPTIMIZATION_LEVEL': '-O', 'SWIFT_COMPILATION_MODE': 'wholemodule'})
    for name, uuid in profiles.items():
        spec['targets'][name]['settings']['base'].update({
            'DEVELOPMENT_TEAM': args.distribution_team, 'CODE_SIGN_STYLE': 'Manual',
            'CODE_SIGNING_ALLOWED': 'YES', 'CODE_SIGN_IDENTITY': args.distribution_certificate,
            'PROVISIONING_PROFILE_SPECIFIER': uuid,
            'CODE_SIGN_ENTITLEMENTS': str(output / (name + '.entitlements'))})
    app = spec['targets']['MacCompanionIOS']
    if profiles:
        prepare_signed_targets(spec, base, output)
    if app['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER'] != 'media.jenny.maccompanion.ios':
        raise SystemExit('Unexpected containing app identity.')
    # The existing composition selector is required to use the normal direct
    # client; DEBUG is excluded from this optimized TestFlight archive.
    app['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'MACCOMPANION_VNC_DEVELOPMENT'
    app['settings']['base']['SKIP_INSTALL'] = 'NO'
    for action in spec['schemes']['MacCompanionIOS'].values():
        if isinstance(action, dict) and 'config' in action:
            action['config'] = config
    output.mkdir(parents=True)
    if transport:
        package = output / 'HPTransportQA'
        configure_picture_in_picture(app, output)
        add_video_qa_sources(app)
        transport_digest = add_transport(spec, app, transport, package)
        if store:
            verify_store_inputs(report, base / 'project.json', transport_digest, package / NOTICE)
        selector = 'MACCOMPANION_APP_STORE_HP' if store else 'MACCOMPANION_INTERNAL_HP_BETA'
        app['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' ' + selector
    for target in spec['targets'].values():
        if any('Experiments' in Path(source['path']).resolve().parts for source in target['sources']):
            raise SystemExit('Experimental sources cannot enter the archive.')
    for name in profiles:
        bundle = spec['targets'][name]['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER']
        (output / (name + '.entitlements')).write_bytes(plistlib.dumps({
            'keychain-access-groups': [args.distribution_team + '.' + bundle]}))
    (output / 'project.json').write_text(json.dumps(spec, indent=2))
    run('/opt/homebrew/bin/xcodegen', 'generate', '--spec', output / 'project.json', '--project', output)
    project = output / (spec['name'] + '.xcodeproj')
    if args.app_store_standard:
        verify_standard_project(project / 'project.pbxproj')
    lock = project / 'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    lock.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / 'Native/Terminal/Package.resolved', lock)
    archive = output / 'Mac Companion.xcarchive'
    with (output / 'archive.log').open('w') as log:
        run('xcodebuild', '-project', project, '-scheme', 'MacCompanionIOS', '-configuration', config,
            '-destination', 'generic/platform=iOS', '-derivedDataPath', compiler / 'DerivedData',
            '-onlyUsePackageVersionsFromResolvedFile', '-skipPackagePluginValidation',
            '-archivePath', archive, 'archive', stdout=log, stderr=subprocess.STDOUT)
    if distribution:
        verify_distribution_inputs(report, base)
    for relative, sha in inputs.items():
        if digest(ROOT / relative) != sha:
            raise SystemExit('Sources changed during archive.')
    application = archive / 'Products/Applications/Mac Companion.app'
    modes = plistlib.loads((application / 'Info.plist').read_bytes()).get('UIBackgroundModes', [])
    if modes != (['audio'] if transport else []):
        raise SystemExit('Unexpected archived desktop playback declaration.')
    if report.get('openSSLSymbols'):
        openssl_symbols.install(archive, base / openssl_symbols.NAME, report['openSSLSymbols'])
    if store and json.loads(lock.read_bytes())['pins'] != json.loads((ROOT / 'Native/Terminal/Package.resolved').read_bytes())['pins']:
        raise SystemExit('Unexpected package resolution for the App Store candidate.')
    if transport:
        if verify_inputs(report, compiler / 'DerivedData')[0] != hp_inputs:
            raise SystemExit('Protected transport inputs changed during archive.')
        verify_transport(transport, package, transport_digest, application, lock,
                         archive_dsym=archive / 'dSYMs/Mac Companion.app.dSYM')
    elif store:
        verify_standard_inputs(report, compiler / 'DerivedData')
        verify_standard_application(application, archive_dsym=archive / 'dSYMs/Mac Companion.app.dSYM')
    if profiles:
        run('codesign', '--verify', '--strict', application / 'Frameworks/OpenSSL.framework')
        run('codesign', '--verify', '--deep', '--strict', application)
        for name, bundle in (('MacCompanionIOS', application), ('MacCompanionSessionActivity',
                              application / 'PlugIns/MacCompanionSessionActivity.appex')):
            info = plistlib.loads((bundle / 'Info.plist').read_bytes())
            verify_bundle_symbols(archive, bundle, info)
            if name == 'MacCompanionIOS' and info.get('ITSAppUsesNonExemptEncryption') is not False:
                raise SystemExit('Unexpected export compliance declaration in signed app.')
            if (info['CFBundleIdentifier'] != spec['targets'][name]['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER']
                    or info['CFBundleShortVersionString'] != args.version
                    or info['CFBundleVersion'] != str(args.build_number)):
                raise SystemExit('Unexpected archive identity or version: ' + bundle.name)
            expected = args.distribution_team + '.' + info['CFBundleIdentifier']
            entitlement = plistlib.loads(subprocess.check_output(
                ['codesign', '-d', '--entitlements', ':-', str(bundle)], stderr=subprocess.DEVNULL))
            if (entitlement.get('application-identifier') != expected
                    or entitlement.get('com.apple.developer.team-identifier') != args.distribution_team
                    or entitlement.get('keychain-access-groups') != [expected]
                    or entitlement.get('get-task-allow', True)):
                raise SystemExit('Unexpected distribution entitlements: ' + bundle.name)
    if transport or store:
        bundles = {spec['targets'][name]['settings']['base']['PRODUCT_BUNDLE_IDENTIFIER']: uuid
                   for name, uuid in profiles.items()}
        export = store_export_options if store else internal_export_options
        options = export(args.distribution_team, args.distribution_certificate, bundles)
        plist = 'AppStoreUpload.plist' if store else 'InternalOnlyUpload.plist'
        (output / plist).write_bytes(plistlib.dumps(options))
    (output / 'archive-report.json').write_text(json.dumps({
        'profile': ('maccompanion.ios-app-store-candidate.v1' if store else
                    'maccompanion.direct-client-internal-testflight-archive.v1'),
        'internalTestingOnly': not store and not args.external_beta, 'releaseAdmitted': False,
        'signed': bool(profiles), 'uploaded': False,
        'sourceCommit': subprocess.check_output(['git', '-C', str(ROOT), 'rev-parse', 'HEAD'], text=True).strip(),
        'distributionProfileUUIDs': profiles,
        'openSSLSymbols': report.get('openSSLSymbols'),
        'archive': str(archive), 'version': args.version, 'build': args.build_number,
        'sourceBuildReportSHA256': digest(base / 'build-report.json'), 'inputs': inputs,
        'highPerformanceTransportSHA256': transport_digest,
        'normalApplicationBinarySHA256': digest(application / 'Mac Companion')
    }, indent=2))
    kind = 'App Store candidate' if store else ('External beta' if args.external_beta else 'Internal TestFlight')
    print(kind + ' archive prepared:', archive)


if __name__ == '__main__':
    main()
