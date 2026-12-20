#!/usr/bin/env python3
"""Build the normal iOS app with independently admitted VNC production sources.

Generated development project; no Experimental app source is linked.
Permanent release dependency/signing gates remain authoritative.
"""
import argparse
from direct_app_naming import APP_BUNDLE_NAME, verify as verify_app_name
from build_cache import BuildSession, toolchain_identity, write_if_changed
import hashlib
import json
import os
import openssl_symbols
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / "Native/VNC"
LOCK = json.loads((HERE / 'source-lock.json').read_text())

def run(*args, **kwargs):
    subprocess.run([str(x) for x in args], check=True, **kwargs)

def output(*args):
    return subprocess.check_output([str(x) for x in args], text=True).strip()

def cmake_source_options(build, source):
    """Migrate the generated cache when its admitted source directory changes."""
    cache = build / 'CMakeCache.txt'
    expected = 'CMAKE_HOME_DIRECTORY:INTERNAL=' + str(source.resolve())
    return ['--fresh'] if cache.exists() and expected not in cache.read_text().splitlines() else []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--openssl', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True, help='Evidence directory outside the checkout; compiler files are reused separately')
    parser.add_argument('--cache-root', type=Path, help='Override MACCOMPANION_BUILD_CACHE_ROOT')
    parser.add_argument('--cold', action='store_true', help='Use a fresh compiler workspace without deleting existing caches')
    parser.add_argument('--sdk', choices=['iphoneos', 'iphonesimulator'], required=True)
    parser.add_argument('--prepare-only', action='store_true', help='Verify/build native dependencies and prepare the project without compiling the app or publishing an app report')
    args = parser.parse_args()
    identity = {'kind': 'native-ios', 'sdk': args.sdk, 'arch': 'arm64', 'toolchain': toolchain_identity((args.sdk,))}
    if args.prepare_only:
        identity['prepareOnly'] = True
    with BuildSession(ROOT, args.output, identity, cache_root=args.cache_root, cold=args.cold) as session:
        args.output = session.workspace
        build(args, parser, session)


def source_inputs(root=ROOT):
    """Snapshot complete folder membership, including inputs XcodeGen discovers."""
    roots = ('Native/VNC', 'Native/SessionActivity', 'Native/Terminal', 'Native/Dependencies',
             'Apps/MacCompanionIOS', 'Apps/MacCompanionSessionActivity', 'Packages/MacCompanionKit/Sources')
    files = [p for folder in roots for p in sorted((root / folder).rglob('*')) if p.is_file()]
    files += [root / 'scripts' / name for name in (
        'build_vnc_ios_development.py', 'build_cache.py', 'direct_app_naming.py', 'openssl_symbols.py',
        'prepare_macos_vnc_cursor.py', 'prepare_vnc_read_service.py', 'prepare_uikit_swiftterm.py',
        'prepare_swiftterm_build_tool.py', 'dependency_checkout_provenance.py', 'verify_direct_client_dependencies.py')]
    files += [root / 'project.yml', root / 'spec/dependency-policy/v0/direct-client-development.json',
              root / 'spec/privacy-manifest/v0/targets/ios-app/PrivacyInfo.xcprivacy']
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in files}


def high_performance_sources():
    """Record candidate source membership separately from the Standard graph."""
    return {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted((ROOT / 'Native/HighPerformance').rglob('*')) if p.is_file()}


def build(args, parser, session):
    sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
    terminal_lock = json.loads((ROOT / 'Native/Terminal/source-lock.json').read_text())
    vendor = ROOT / terminal_lock['Citadel']['localPath']
    if {str(p.relative_to(vendor)): sha(p) for p in sorted(vendor.rglob('*')) if p.is_file()} != terminal_lock['Citadel']['files']:
        raise SystemExit('Vendored SSH source does not match its recorded upstream patch hashes.')
    from verify_direct_client_dependencies import validate, verify_standard_application, verify_standard_project
    validate()
    inputs = source_inputs()
    hp_sources = high_performance_sources() if args.sdk == 'iphoneos' and not args.prepare_only else None
    args.output = args.output.resolve()
    if args.output.is_relative_to(ROOT):
        raise SystemExit('Generated build output must be outside the checkout.')
    if output('git', '-C', args.source, 'rev-parse', 'HEAD') != LOCK['revision']:
        raise SystemExit('Unexpected LibVNCClient revision.')
    if output('git', '-C', args.source, 'status', '--porcelain'):
        raise SystemExit('LibVNCClient source is modified.')
    provenance = json.loads((args.openssl / (args.sdk + '-provenance.json')).read_text())
    framework = args.openssl / args.sdk / 'OpenSSL.framework'
    if provenance['inputs']['source']['sha256'] != LOCK['opensslSourceSHA256']:
        raise SystemExit('Unexpected OpenSSL source provenance.')
    if provenance['inputs']['sdk'] != args.sdk or not provenance['sourceBuilt']:
        raise SystemExit('OpenSSL platform provenance mismatch.')
    for path, digest in provenance['files'].items():
        if hashlib.sha256((framework / path).read_bytes()).hexdigest() != digest:
            raise SystemExit('OpenSSL framework hash mismatch.')
    # Retain a per-run snapshot. The compiler may reuse its dependencies
    # directory and the source builder may advance its current generation.
    symbols = provenance.get('debugSymbols')
    if symbols is not None:
        source = framework.parent / openssl_symbols.NAME
        snapshot = session.run / openssl_symbols.NAME
        shutil.copytree(source, snapshot)
        openssl_symbols.verify(framework / 'OpenSSL', snapshot, symbols)
    args.output.mkdir(parents=True, exist_ok=True)
    from prepare_macos_vnc_cursor import prepare as prepare_cursor, verify as verify_cursor
    cursor_source, cursor_tree, cursor_provenance = prepare_cursor(args.source, args.output, LOCK)
    deps = args.output / 'dependencies'
    deps.mkdir(exist_ok=True)
    cached_framework = deps / 'OpenSSL.framework'
    cached_files = {str(p.relative_to(cached_framework)): sha(p) for p in cached_framework.rglob('*') if p.is_file()}
    if cached_files != provenance['files']:
        shutil.copytree(framework, cached_framework, dirs_exist_ok=True)
    sdk = output('xcrun', '--sdk', args.sdk, '--show-sdk-path')
    build = args.output / 'libvncclient'
    definitions = {
        'CMAKE_SYSTEM_NAME': 'iOS', 'CMAKE_OSX_SYSROOT': sdk,
        'CMAKE_POLICY_VERSION_MINIMUM': '3.5',
        'CMAKE_OSX_ARCHITECTURES': 'arm64', 'CMAKE_OSX_DEPLOYMENT_TARGET': '26.0',
        'CMAKE_C_COMPILER': output('xcrun', '--find', 'clang'),
        'BUILD_SHARED_LIBS': 'OFF', 'WITH_OPENSSL': 'ON', 'WITH_ZLIB': 'ON',
        'OPENSSL_INCLUDE_DIR': framework / 'Headers',
        'OPENSSL_SSL_LIBRARY': framework / 'OpenSSL',
        'OPENSSL_CRYPTO_LIBRARY': framework / 'OpenSSL',
        'ZLIB_INCLUDE_DIR': Path(sdk) / 'usr/include',
        'ZLIB_LIBRARY': Path(sdk) / 'usr/lib/libz.tbd',
        'CMAKE_IGNORE_PREFIX_PATH': '/opt/homebrew',
        'WITH_LZO': 'OFF', 'WITH_JPEG': 'OFF', 'WITH_PNG': 'OFF',
        'WITH_SDL': 'OFF', 'WITH_GTK': 'OFF', 'WITH_LIBSSHTUNNEL': 'OFF',
        'WITH_GNUTLS': 'OFF', 'WITH_SYSTEMD': 'OFF', 'WITH_GCRYPT': 'OFF',
        'WITH_FFMPEG': 'OFF', 'WITH_SASL': 'OFF', 'WITH_XCB': 'OFF',
        'WITH_EXAMPLES': 'OFF', 'WITH_TESTS': 'OFF',
        'WITH_WEBSOCKETS': 'OFF', 'WITH_TIGHTVNC_FILETRANSFER': 'OFF'
    }
    run(shutil.which('cmake') or '/opt/homebrew/bin/cmake', *cmake_source_options(build, cursor_source), '-S', cursor_source, '-B', build,
        *['-D' + k + '=' + str(v) for k, v in definitions.items()])
    run(shutil.which('cmake') or '/opt/homebrew/bin/cmake', '--build', build, '--target', 'vncclient', '-j', '6')
    resolved = args.output / 'normal-project.json'
    run(shutil.which('xcodegen') or '/opt/homebrew/bin/xcodegen', 'dump', '--spec', ROOT / 'project.yml', '--type', 'json', '--file', resolved, '--quiet')
    original = json.loads(resolved.read_text())
    target = original['targets']['MacCompanionIOS']
    for source in target['sources']:
        source['path'] = str(ROOT / source['path'])
        if source['path'] == str(ROOT / 'Apps/MacCompanionIOS'):
            source.setdefault('excludes', []).append('Info.plist')
    target['sources'].append({'path': str(ROOT / 'Native/SessionActivity')})
    target['sources'].append({'path': str(ROOT / 'Native/Terminal'), 'excludes': ['source-lock.json', 'Package.resolved']})
    target['sources'].append({'path': str(HERE), 'excludes': ['source-lock.json', 'CompanionVNCTransport.m', 'CompanionVNCTransport.h']})
    shutil.copyfile(args.source / 'COPYING', args.output / 'LibVNCClient-COPYING.txt')
    target['sources'].append({'path': 'LibVNCClient-COPYING.txt', 'buildPhase': 'resources'})
    target['dependencies'] = [
        {'sdk': 'Vision.framework'}, {'sdk': 'VisionKit.framework'},
        {'package': 'Citadel'}, {'package': 'SwiftTerm'},
        {'framework': str(build / 'libvncclient.a'), 'embed': False},
        {'framework': str(deps / 'OpenSSL.framework'), 'embed': True, 'codeSign': False}]
    base = target['settings']['base']
    base.update({'CURRENT_PROJECT_VERSION': str(base['CURRENT_PROJECT_VERSION']),
        'INFOPLIST_FILE': str(ROOT / base['INFOPLIST_FILE']),
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS': '$(inherited) DEBUG MACCOMPANION_VNC_DEVELOPMENT',
        'SWIFT_OBJC_BRIDGING_HEADER': str(HERE / 'MacCompanionVNC-Bridging-Header.h'),
        'CLANG_ENABLE_OBJC_ARC': 'YES', 'ENABLE_DEBUG_DYLIB': 'NO', 'CODE_SIGNING_ALLOWED': 'NO',
        'HEADER_SEARCH_PATHS': [str(cursor_source / 'include'), str(build / 'include')],
        'LIBRARY_SEARCH_PATHS': [str(build)], 'ARCHS': 'arm64', 'ONLY_ACTIVE_ARCH': 'YES', 'OTHER_LDFLAGS': ['$(inherited)', '-lz']})
    import plistlib
    direct_info = plistlib.loads((ROOT / base['INFOPLIST_FILE']).read_bytes())
    # Preserve the approved standard-encryption declaration for distribution outside France.
    direct_info['ITSAppUsesNonExemptEncryption'] = False
    direct_info['NSBonjourServices'] = ['_rfb._tcp', '_ssh._tcp', '_device-info._tcp']
    direct_info['NSSupportsLiveActivities'] = True
    # WindowGroup needs scene lifecycle admission even when only one app scene
    # is allowed. Keep additional app windows disabled until privacy and session
    # ownership are ready for them; Split View still resizes this same scene.
    direct_info['UIApplicationSceneManifest'] = {
        'UIApplicationSupportsMultipleScenes': False, 'UISceneConfigurations': {}}
    direct_info['CFBundleURLTypes'] = [{'CFBundleURLName': 'Mac Companion Session', 'CFBundleURLSchemes': ['maccompanion-session']}]
    direct_info.pop('NSCameraUsageDescription', None)
    direct_info['NSFaceIDUsageDescription'] = 'Unlock Mac Companion to access your saved Macs and remote sessions.'
    info_path = args.output / 'DirectScreenSharing-Info.plist'
    write_if_changed(info_path, plistlib.dumps(direct_info))
    info_digest = sha(info_path)
    base['INFOPLIST_FILE'] = str(info_path)
    if args.sdk == 'iphonesimulator':
        import plistlib
        keychain = 'dev.maccompanion.simulator.media.jenny.maccompanion.ios'
        entitlements = args.output / 'SimulatorDevelopment.entitlements'
        write_if_changed(entitlements, plistlib.dumps({'application-identifier': keychain, 'keychain-access-groups': [keychain]}))
        base.update({'CODE_SIGNING_ALLOWED': 'YES', 'CODE_SIGN_IDENTITY': '-', 'CODE_SIGN_ENTITLEMENTS': str(entitlements)})
    widget = {
        'type': 'app-extension', 'platform': 'iOS',
        'sources': [{'path': str(ROOT / 'Apps/MacCompanionSessionActivity')}, {'path': str(ROOT / 'Native/SessionActivity')},
                    {'path': str(ROOT / 'spec/privacy-manifest/v0/targets/ios-app/PrivacyInfo.xcprivacy'), 'buildPhase': 'resources'}],
        'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': base['PRODUCT_BUNDLE_IDENTIFIER'] + '.session-status',
            'PRODUCT_NAME': 'MacCompanionSessionActivity', 'SWIFT_VERSION': '6.0',
            'IPHONEOS_DEPLOYMENT_TARGET': '26.0', 'TARGETED_DEVICE_FAMILY': '1,2',
            'MARKETING_VERSION': str(base['MARKETING_VERSION']), 'CURRENT_PROJECT_VERSION': str(base['CURRENT_PROJECT_VERSION']),
            'CODE_SIGNING_ALLOWED': 'YES' if args.sdk == 'iphonesimulator' else 'NO', 'CODE_SIGN_IDENTITY': '-',
            'APPLICATION_EXTENSION_API_ONLY': 'YES', 'SKIP_INSTALL': 'YES', 'ENABLE_DEBUG_DYLIB': 'NO'}},
        'info': {'path': str(args.output / 'SessionActivity-Info.plist'),
                 'properties': {'CFBundleDisplayName': 'Mac Companion Session', 'CFBundleShortVersionString': '$(MARKETING_VERSION)', 'CFBundleVersion': '$(CURRENT_PROJECT_VERSION)', 'NSExtension': {'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'}}}}
    target['dependencies'].append({'target': 'MacCompanionSessionActivity', 'embed': True, 'codeSign': False})
    spec = {'name': 'NormalVNCDevelopment', 'configs': {'Debug': 'debug'},
        'options': {**original.get('options', {}), 'createIntermediateGroups': False, 'defaultConfig': 'Debug'},
        'settings': original.get('settings', {}),
        'packages': {'Citadel': {'path': str(ROOT / 'Native/Dependencies/Citadel')}, 'SwiftTerm': {k: v for k, v in json.loads((ROOT / 'Native/Terminal/source-lock.json').read_text())['SwiftTerm'].items() if k in ['url', 'revision']}},
        'targets': {'MacCompanionIOS': target, 'MacCompanionSessionActivity': widget},
        'schemes': {'MacCompanionIOS': {'build': {'targets': {'MacCompanionIOS': 'all'}}, **{action: {'config': 'Debug'} for action in ['run', 'test', 'profile', 'analyze', 'archive']}}}}
    write_if_changed(args.output / 'project.json', json.dumps(spec, indent=2))
    verify_standard_project(args.output / 'project.json')
    run(shutil.which('xcodegen') or '/opt/homebrew/bin/xcodegen', 'generate', '--use-cache', '--cache-path', args.output / '.xcodegen-cache', '--spec', args.output / 'project.json', '--project', args.output)
    verify_standard_project(args.output / 'NormalVNCDevelopment.xcodeproj/project.pbxproj')
    package_lock = args.output / 'NormalVNCDevelopment.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    package_lock.parent.mkdir(parents=True, exist_ok=True)
    write_if_changed(package_lock, (ROOT / 'Native/Terminal/Package.resolved').read_bytes())
    if args.prepare_only:
        verify_cursor(cursor_source, cursor_tree)
        if inputs != source_inputs():
            raise SystemExit('Application sources changed during preparation.')
        session.prepared(args.output / 'NormalVNCDevelopment.xcodeproj')
        return
    with (args.output / 'resolve.log').open('w') as log:
        run('xcodebuild', '-project', args.output / 'NormalVNCDevelopment.xcodeproj', '-scheme', 'MacCompanionIOS',
            '-derivedDataPath', args.output / 'DerivedData', '-onlyUsePackageVersionsFromResolvedFile',
            '-resolvePackageDependencies', stdout=log, stderr=subprocess.STDOUT)
    from prepare_uikit_swiftterm import prepare as prepare_frontend
    transforms = prepare_frontend(args.output / 'DerivedData')
    from prepare_swiftterm_build_tool import prepare
    prepare(args.output / 'DerivedData', transforms=transforms['swiftterm'])
    from dependency_checkout_provenance import verify_checkouts
    expected_pins = json.loads((ROOT / 'Native/Terminal/Package.resolved').read_text())['pins']
    package_sources = verify_checkouts(args.output / 'DerivedData/SourcePackages', expected_pins, transforms=transforms)
    with (args.output / 'build.log').open('w') as log:
        run('xcodebuild', '-project', args.output / 'NormalVNCDevelopment.xcodeproj', '-scheme', 'MacCompanionIOS',
            '-configuration', 'Debug', '-sdk', args.sdk,
            '-destination', 'generic/platform=iOS Simulator' if args.sdk == 'iphonesimulator' else 'generic/platform=iOS',
            '-derivedDataPath', args.output / 'DerivedData', '-onlyUsePackageVersionsFromResolvedFile', '-skipPackagePluginValidation', 'build', stdout=log, stderr=subprocess.STDOUT)
    expected_pins = json.loads((ROOT / 'Native/Terminal/Package.resolved').read_text())['pins']
    if json.loads(package_lock.read_text())['pins'] != expected_pins:
        raise SystemExit('Resolved terminal package revisions changed during build.')
    verify_checkouts(args.output / 'DerivedData/SourcePackages', expected_pins, previous=package_sources, transforms=transforms)
    app = args.output / ('DerivedData/Build/Products/Debug-' + args.sdk) / APP_BUNDLE_NAME
    naming = verify_app_name(app, 'ios')
    verify_standard_application(app)
    if plistlib.loads((app / 'Info.plist').read_bytes()).get('ITSAppUsesNonExemptEncryption') is not False:
        raise SystemExit('Built app is missing the approved export compliance metadata.')
    verify_cursor(cursor_source, cursor_tree)
    if inputs != source_inputs() or sha(info_path) != info_digest:
        raise SystemExit('Application sources changed during the build. Rebuild the final sources.')
    report = {'profile': 'maccompanion.normal-ios-direct-screen-sharing-development.v1',
        'openSSLSymbols': symbols,
        'projectSHA256': sha(args.output / 'project.json'),
        'appInfoSHA256': info_digest, 'highPerformanceSources': hp_sources,
        'appNaming': naming, 'normalSourceRoot': True, 'releaseAdmitted': False, 'sdk': args.sdk, 'app': str(app),
        'packageSources': package_sources, 'swiftTermPressEndpoint': json.loads((ROOT / 'spec/dependency-policy/v0/direct-client-development.json').read_text())['uikitSwiftTermPressEndpoint'],
        'cursorAdapter': cursor_provenance, 'upstream': LOCK, 'terminalDependencies': terminal_lock, 'terminalPackagePins': expected_pins, 'libVNCClientSHA256': sha(build / 'libvncclient.a'), 'inputs': inputs,
        'normalApplicationBinarySHA256': sha(app / 'Mac Companion'), 'screenSharingProfile': 'standard', 'installed': False}
    report = session.publish(report, app)
    print('Normal VNC app:', report['app'])

if __name__ == '__main__':
    main()
