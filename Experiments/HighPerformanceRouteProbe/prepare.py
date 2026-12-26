"""Create an isolated, development-only Xcode project outside the worktree."""
import argparse
import base64
import hashlib
import ipaddress
import json
from pathlib import Path
import plistlib
import subprocess
import shutil

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BASELINE = 'e0254635377d8941411294b0329527d9056825a8'
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--upstream', type=Path, required=True)
parser.add_argument('--address', type=ipaddress.IPv4Address)
parser.add_argument('--team')
parser.add_argument('--known-host', help='Exact trusted name in ~/.ssh/known_hosts')
parser.add_argument('--observe-display', action='store_true',
                    help='Generate the separate build 7 display observation experiment.')
parser.add_argument('--compile-only', action='store_true',
                    help='Generate an unsigned, nonconnecting build without a Mac target.')
args = parser.parse_args()
if args.compile_only:
    if any(x is not None for x in (args.address, args.team, args.known_host)):
        parser.error('--compile-only cannot include a target or team.')
elif not all((args.address, args.team, args.known_host)):
    parser.error('A physical build requires --address, --known-host and --team.')
elif not any(args.address in ipaddress.ip_network(net) for net in
           ['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16']):
    raise SystemExit('Use a private LAN IPv4 address.')
out = args.output.resolve()
if out == ROOT or ROOT in out.parents:
    raise SystemExit('Use a fresh directory outside the repository.')
out.mkdir(parents=True, exist_ok=False, mode=0o700)
sources = out / 'App'
sources.mkdir()
manifest = json.loads((ROOT / 'spec/fixtures/manifest.json').read_text())
entry = next(f for f in manifest['fixtures'] if f['kind'] == 'experiment.iosHPRoute.v1')
fixture = json.loads((ROOT / 'spec/fixtures' / entry['path']).read_text())
if entry['canonicalSHA256'] != hashlib.sha256(json.dumps(
        fixture, separators=(',', ':'), sort_keys=True).encode()).hexdigest():
    raise SystemExit('Indexed probe fixture mismatch.')
if args.observe_display:
    observations = fixture['displayObservation']
    for name in ('hooks.patch', 'ProbeDisplaySequence.swift', 'DisplayObservationTests.swift'):
        if hashlib.sha256((HERE / 'Observation' / name).read_bytes()).hexdigest() != observations['sha256'][name]:
            raise SystemExit('Display observation source mismatch.')
    if hashlib.sha256((HERE / 'protection.patch').read_bytes()).hexdigest() != fixture['candidateSHA256']['protection.patch']:
        raise SystemExit('Base transport patch mismatch.')
engine = out / 'Engine'
engine.mkdir()
revision = fixture['engineRevision']
with subprocess.Popen(['git', '-C', args.upstream, 'archive', revision,
                       'Package.swift', 'Sources', 'Tests', 'LICENSE'], stdout=subprocess.PIPE) as archive:
    subprocess.run(['tar', '-xf', '-', '-C', engine], stdin=archive.stdout, check=True)
    if archive.wait() != 0:
        raise SystemExit('Cannot extract pinned engine.')
subprocess.run(['git', 'apply', '--whitespace=error', HERE / 'protection.patch'], cwd=engine, check=True)
if args.observe_display:
    subprocess.run(['git', 'apply', '--whitespace=error', HERE / 'Observation/hooks.patch'],
                   cwd=engine, check=True)
    shutil.copyfile(HERE / 'Observation/ProbeDisplaySequence.swift',
                    engine / 'Sources/RFBTransport/Session/ProbeDisplaySequence.swift')
    # Reuse the indexed test peer and its fixture reader. Keep its test
    # credentials, socket pairs and packet generator in the test target.
    from prepare_candidate import lockfile, verify
    expected = fixture['candidateSHA256']
    lock = lockfile((engine / 'Package.swift').read_bytes())
    verify(lock, observations['sha256']['Package.resolved'], 'test dependencies')
    (engine / 'Package.resolved').write_bytes(lock)
    harness = (HERE / 'Tests/ProtectedTransportTests.swift').read_bytes()
    verify(harness, expected['ProtectedTransportTests.swift'], 'test peer')
    harness = harness.decode()
    reader = harness[harness.index('    private func example()'):harness.index('    func testDebugSwitches')]
    peer = harness[harness.index('    private final class SyntheticDesktop:'):
                   harness.index('    func testLoginToBoundControlAndAuthenticatedVideo')]
    peer = peer.replace('        let retirements = Retirements()\n', '').replace('        let handoff = Handoff()\n', '')
    peer = peer.replace('ProtectedControlEpoch.invalid', 'CocoaError(.fileReadCorruptFile)')
    support = engine / 'Tests/RFBTransportTests/Support/ScriptedHighPerformanceMac.swift'
    tests = (HERE / 'Observation/DisplayObservationTests.swift').read_text()
    with support.open('a') as output:
        output.write('\n' + tests.replace('    // INDEXED_PEER', reader + peer))
shutil.copyfile(HERE / 'Tests/DirectKeyTests.swift', engine / 'Tests/RFBTransportTests/DirectKeyTests.swift')
shutil.copyfile(engine / 'LICENSE', sources / 'RootshelLVNC-LICENSE.txt')

# Keep the original experimental bridge reproducible while shipping SSH
# ownership evolves. Never copy the shipping login store or viewer.
native = ROOT / 'Native'
def baseline(path):
    return subprocess.check_output(['git', 'show', BASELINE + ':Native/' + path], cwd=ROOT)

tunnel = baseline('VNC/DirectDesktopSSHTunnel.swift').decode()
label = 'let endpoint = DirectConnectionEndpoint(address: addresses[index], port: sshPort)'
assert tunnel.count(label) == 1
tunnel = tunnel.replace(label, '''guard let peer = parent.remoteAddress?.ipAddress,
                  peer == addresses[index] else { throw DesktopSSHFailure.socket }
            let endpoint = DirectConnectionEndpoint(address: peer, port: sshPort)''')
tunnel = tunnel[:tunnel.index('    static func failureStage')] + tunnel[tunnel.index('    static func open(addresses:'):]
terminal = baseline('Terminal/DirectTerminalSession.swift').decode()
delegates = terminal[terminal.index('func connectDirectSocket('):terminal.index('// The writer contains')]
endpoint = baseline('VNC/DirectMacIdentityV1.swift').decode()
endpoint = endpoint[endpoint.index('struct DirectConnectionEndpoint:'):endpoint.index('enum DirectMacConnection:')]
(sources / 'Tunnel.swift').write_text(tunnel + '\n' + delegates + endpoint)
for f in ['CompanionVNCDirectConnection.h','CompanionVNCDirectEndpoint.h','CompanionVNCDirectConnection.m']:
    (sources / f).write_bytes(baseline('VNC/' + f))

if args.compile_only:
    (sources / 'Target.swift').write_text(
        'enum LocalTarget { static let address = ""; static let pins: [String] = [] }\n')
else:
    # Use only keys already approved for the operator-selected Mac. Never learn
    # a key from the network, nor include the host or pins in source control.
    records = subprocess.check_output(
        ['ssh-keygen', '-F', args.known_host, '-f', Path.home() / '.ssh/known_hosts'], text=True)
    pins = []
    for record in records.splitlines():
        fields = record.split()
        if not fields or record.startswith('#'):
            continue
        if record.startswith('@') or len(fields) < 3:
            raise SystemExit('Unsupported known_hosts entry. Check trust on this Mac.')
        blob = base64.b64decode(fields[2], validate=True)
        pins.append('SHA256:' + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip('='))
    if not pins:
        raise SystemExit('No trusted host keys for this Mac.')
    (sources / 'Target.swift').write_text(
        'enum LocalTarget {\n    static let address = "' + str(args.address) +
        '"\n    static let pins = ' + json.dumps(pins) + '\n}\n')
settings = {
    'MARKETING_VERSION':'1.0', 'CURRENT_PROJECT_VERSION':'8',
    'PRODUCT_BUNDLE_IDENTIFIER':'dev.maccompanion.experiment.hproute',
    'PRODUCT_NAME':'HPRoute', 'GENERATE_INFOPLIST_FILE':'YES',
    'INFOPLIST_KEY_CFBundleDisplayName':'HP Route Test',
    'INFOPLIST_KEY_NSLocalNetworkUsageDescription':'Test protected Screen Sharing to your Mac on this LAN.',
    'INFOPLIST_KEY_UILaunchScreen_Generation':'YES',
    'INFOPLIST_KEY_UIApplicationSceneManifest_Generation':'YES',
    'INFOPLIST_KEY_UIRequiresFullScreen':'YES', 'SUPPORTS_MACCATALYST':'NO',
    'TARGETED_DEVICE_FAMILY':'1,2', 'SWIFT_VERSION':'5.0',
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'$(inherited) MACCOMPANION_VNC_DEVELOPMENT',
    'SWIFT_OBJC_BRIDGING_HEADER':'App/CompanionVNCDirectConnection.h',
    'DEVELOPMENT_TEAM':args.team, 'CODE_SIGN_STYLE':'Automatic',
    'CODE_SIGN_IDENTITY':'Apple Development'
}
if args.observe_display:
    settings['CURRENT_PROJECT_VERSION'] = str(observations['build'])
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' HP_ROUTE_DISPLAY_OBSERVATION'
if args.compile_only:
    for key in ('DEVELOPMENT_TEAM', 'CODE_SIGN_IDENTITY', 'CODE_SIGN_STYLE'):
        del settings[key]
    settings['CODE_SIGNING_ALLOWED'] = 'NO'
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' HP_ROUTE_COMPILE_ONLY'
from prepare_candidate import lockfile
engine_pins = json.loads(lockfile((engine / 'Package.swift').read_bytes()))['pins']
client_pins = json.loads((native / 'Terminal/Package.resolved').read_bytes())['pins']
versions = {pin['identity']: pin['state'].get('version') for pin in client_pins}
spec = dict(name='HPRoute',packages={
    'Engine':{'path':'Engine'},
    'Citadel':{'path':str(native / 'Dependencies/Citadel')},
    'swift-nio':{'url':'https://github.com/apple/swift-nio.git','exactVersion':versions['swift-nio']},
    'swift-nio-ssh':{'url':'https://github.com/Wellz26/swift-nio-ssh.git','exactVersion':versions['swift-nio-ssh']}
},targets={'HPRoute':{
    'type':'application','platform':'iOS','deploymentTarget':'18.0',
    'sources':[{'path':'App'}] + [{'path':str(p)} for p in sorted((HERE / 'Sources').glob('*.swift'))],
    'settings':{'base':settings},
    'dependencies':[{'package':'Engine','product':name} for name in
                    ('rootshellVNC','RFBTransport','RFBProtocol')] +
                   [{'package':'Citadel'}, {'package':'swift-nio','product':'NIO'},
                    {'package':'swift-nio-ssh','product':'NIOSSH'}]}})
(out / 'project.json').write_text(json.dumps(spec,indent=2))
subprocess.run(['xcodegen','generate','--spec','project.json'],cwd=out,check=True)
lock = out / 'HPRoute.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
lock.parent.mkdir(exist_ok=True, parents=True)
# Keep the probe on the same SSH and BigInt revisions as the direct client.
pins = {pin['identity']: pin for pin in engine_pins}
for pin in client_pins:
    if pin['identity'] in {'swift-asn1', 'swift-crypto', 'swift-log', 'swift-nio-ssh'}:
        pins[pin['identity']] = pin
lock.write_text(json.dumps({'pins': [pins[key] for key in sorted(pins)], 'version': 2}, indent=2))
