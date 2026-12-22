"""Build a Debug-only experiment using a managed iOS build and the pinned QA transport."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from build_cache import compiler_workspace
from prepare_swiftterm_build_tool import prepare as prepare_host_tool
from high_performance_qa_package import add_transport, digest, verify_inputs, verify_transport
from verify_high_performance_device import build
from verify_terminal_pro_simulator import add_video_qa_sources

DEVICE_ID = 'dev.maccompanion.physicalqa.switch255'
SIM_ID = 'dev.maccompanion.returnqa.ios'


def configure(spec, app, evidence):
    del spec['targets']['MacCompanionSessionActivity']
    app['dependencies'] = [x for x in app['dependencies'] if 'target' not in x]
    settings = app['settings']['base']
    for key in ('HEADER_SEARCH_PATHS', 'LIBRARY_SEARCH_PATHS'):
        settings[key] = [f'"{p}"' if ' ' in p and not p.startswith('"') else p for p in settings[key]]
    entry = next(s for s in app['sources'] if s['path'].endswith('/Apps/MacCompanionIOS'))
    entry['excludes'].append('MacCompanionIOSApplication.swift')
    info = plistlib.loads(Path(settings['INFOPLIST_FILE']).read_bytes())
    info.pop('CFBundleURLTypes', None)
    info.update(CFBundleDisplayName='MC Switch QA', NSSupportsLiveActivities=False,
                UIBackgroundModes=['audio'],
                NSLocalNetworkUsageDescription='Receive an animated test pattern from the local QA Mac.')
    (evidence/'Return.plist').write_bytes(plistlib.dumps(info))
    settings.update(INFOPLIST_FILE=str(evidence/'Return.plist'), ENABLE_DEBUG_DYLIB='NO',
                    PRODUCT_BUNDLE_IDENTIFIER=DEVICE_ID if args.team else SIM_ID)
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' RETURN_QA'
    if args.team:
        for dep in app['dependencies']:
            if dep.get('embed'):
                dep['codeSign'] = True
        settings.update(CODE_SIGNING_ALLOWED='YES', CODE_SIGN_IDENTITY='Apple Development',
                        CODE_SIGN_STYLE='Automatic', DEVELOPMENT_TEAM=args.team)
    files = [HERE/'Playback.swift', HERE/'Probe.swift']
    app['sources'].extend({'path': str(f)} for f in files)
    (evidence/'return-inputs.json').write_text(json.dumps({f.name: digest(f) for f in files+[HERE/'build.py']}))


def simulator(base, workspace):
    report = json.loads((base/'build-report.json').read_bytes())
    assert report['sdk'] == 'iphonesimulator' and Path(report['cacheWorkspace']) == workspace
    derived = workspace/'DerivedData'
    inputs, transforms = verify_inputs(report, derived)
    prepare_host_tool(derived, transforms=transforms['swiftterm'])
    spec = json.loads((base/'project.json').read_bytes())
    assert spec['configs'] == {'Debug': 'debug'}
    spec['name'] = 'BackgroundReturnQA'
    app = spec['targets']['MacCompanionIOS']
    for src in app['sources']:
        src['path'] = str(base/src['path'])
    add_video_qa_sources(app)
    path = workspace/'BackgroundReturnQA'
    path.mkdir(exist_ok=True)
    evidence = base/'BackgroundReturnQA'/str(time.time_ns())
    evidence.mkdir(parents=True)
    transport = path/'HPTransportQA'
    sha = add_transport(spec, app, args.transport, transport)
    configure(spec, app, evidence)
    project = path/'BackgroundReturnQA.xcodeproj'
    (path/'project.json').write_text(json.dumps(spec, indent=2))
    shutil.copyfile(path/'project.json', evidence/'project.json')
    subprocess.run(['xcodegen','generate','--spec',path/'project.json','--project',path],check=True)
    lock = project/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    lock.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT/'Native/Terminal/Package.resolved',lock)
    products = derived/'Build/ReturnQA'
    (products/'Debug').mkdir(parents=True, exist_ok=True)
    shutil.copy2(derived/'Build/Products/Debug/SwiftTermBuildInfoGenerator', products/'Debug')
    with (evidence/'build.log').open('w') as log:
        subprocess.run(['xcodebuild','build','-scheme','MacCompanionIOS','-project',project,
                        '-configuration','Debug','-sdk','iphonesimulator','-destination','generic/platform=iOS Simulator',
                        '-derivedDataPath',derived,'SYMROOT='+str(products),'-onlyUsePackageVersionsFromResolvedFile',
                        '-skipPackagePluginValidation','-parallel-testing-enabled','NO',
                        '-maximum-concurrent-test-simulator-destinations','1'],check=True,stdout=log,stderr=subprocess.STDOUT)
    product = products/'Debug-iphonesimulator/Mac Companion.app'
    verify_transport(args.transport,transport,sha,product,lock,simulator=True)
    assert inputs == verify_inputs(report,derived)[0]
    subprocess.run(['ditto',product,evidence/product.name],check=True)
    print('Simulator evidence at',evidence)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--build',type=Path,required=True)
    parser.add_argument('--transport',type=Path,required=True)
    parser.add_argument('--team',help='Device builds only')
    args = parser.parse_args()
    base = args.build.resolve()
    with compiler_workspace(base, ROOT) as workspace:
        if args.team:
            if not re.fullmatch(r'[A-Z0-9]{10}',args.team):
                parser.error('Expected a development team')
            build(base,workspace,None,args.transport,stress=configure)
        else:
            simulator(base,workspace)
