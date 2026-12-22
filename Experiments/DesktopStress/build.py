"""Build the separate, development-signed, device-only stress viewer."""
import argparse
import json
import plistlib
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from verify_high_performance_device import build, compiler_workspace, digest

BUNDLE = 'dev.maccompanion.physicalqa.switch255'


def configure(spec, app, evidence):
    # Keep the release app entry point, widgets, credentials and signing
    # entitlements out of this temporary QA-only installation.
    del spec['targets']['MacCompanionSessionActivity']
    app['dependencies'] = [x for x in app['dependencies'] if 'target' not in x]
    for dep in app['dependencies']:
        if dep.get('embed'):
            dep['codeSign'] = True
    sources = app['sources']
    settings = app['settings']['base']
    # Xcode tokenizes each search path again, including paths on external
    # volumes. Keep the managed header and library directories intact.
    for key in ('HEADER_SEARCH_PATHS', 'LIBRARY_SEARCH_PATHS'):
        settings[key] = [f'"{p}"' if ' ' in p and not p.startswith('"') else p
                         for p in settings[key]]
    entry = next(s for s in sources if s['path'].endswith('/Apps/MacCompanionIOS'))
    entry['excludes'].append('MacCompanionIOSApplication.swift')
    qa = ROOT / 'Experiments/NormalVNCViewportQA'
    header = (qa / 'VideoPresentationQA.h').read_text()
    interfaces = header[header.index('@interface HostedVideoViewer'):header.index('@end', header.index('@interface CompanionVNCViewer (ProtectedGestureTesting)'))+4]
    (evidence / 'Stress.h').write_text(
        '#import "' + settings['SWIFT_OBJC_BRIDGING_HEADER'] + '"\n' + interfaces +
        '\nint ReadMarker(id<CompanionDesktopVideoSurface> _Nullable surface, UIImage * _Nullable frame, double width);\n'
        'void QAWithholdPair(void);\nvoid QADelayFirstReceipts(void);\n')
    obj = (qa / 'DesktopVideoSurfaceTests.m').read_text()
    (evidence / 'Stress.m').write_text(
        '#import "Stress.h"\n' + obj[obj.index('@interface CompanionVNCViewer (ProtectedMenuTesting)'):
                                    obj.index('@interface CompanionVNCViewer (VideoPresentationQA)')] +
        (HERE / 'Marker.m').read_text())
    # Exercise the real reuse decision, failing just the idle channel on cue.
    # Generate test copies in the private evidence directory, never in Native.
    vnc = ROOT / 'Native/VNC'
    group = next(s for s in sources if s['path'] == str(vnc))
    for filename in ('DirectDesktopSSHTunnel.swift', 'VNCRemoteDesktopView.swift'):
        group['excludes'].append(filename)
        source = (vnc / filename).read_text()
        if filename == 'DirectDesktopSSHTunnel.swift':
            hook = '    func openModeSwitchStream() async throws -> DirectDesktopSSHTunnel? {'
            if source.count(hook) != 1:
                raise ValueError('Review the SSH fault injection hook.')
            source = source.replace(hook, hook + """
        if SwitchFault.trigger() {
            try? await channel.close()
            try? await channel.closeFuture.get()
        }""")
        else:
            source += """
extension VNCRemoteDesktopView.Coordinator {
    var stressSSH: DesktopSSHSession? { desktopSSH }
    func activateAfterSimulatedInactivity() {
        returnInline()
        viewer?.foregrounded()
    }
}
"""
        (evidence / filename).write_text(source)
        sources.append({'path': str(evidence / filename)})
    hp = ROOT / 'Native/HighPerformance'
    group = next(s for s in sources if s['path'] == str(hp))
    # Sample only the QA copies. A source change must not silently disable
    # a check or insert a decoder teardown record on every progress poll.
    for filename in (
        'DesktopHEVCDecoder.swift', 'DesktopVideoUpdates.swift', 'DesktopProtectedTransport.swift',
        'HighPerformanceStartup.swift', 'DesktopProtectedSession.swift', 'DesktopLaunchMetrics.swift',
        'DesktopVideoSurface.m', 'HighPerformanceVideo.swift', 'DesktopPictureInPicture.swift',
    ):
        group.setdefault('excludes', []).append(filename)
        source = (hp / filename).read_text().replace('#if MACCOMPANION_DEVICE_TRIAL && DEBUG', '#if DEBUG')

        def trace(anchor, line):
            if source.count(anchor) != 1:
                raise ValueError(f'Review the QA hook in {filename} at {anchor}')
            return source.replace(anchor, anchor + '\n            ' + line)

        if filename == 'DesktopPictureInPicture.swift':
            # A background stopPictureInPicture() request can be ignored until
            # foreground. Withdraw the media source so AVKit ends playback
            # itself. Do not call the delegate or any recovery methods here.
            source += """
extension DesktopPictureInPicture {
    func endTestPlayback() { pip?.contentSource = nil }
    func coveredByCanvas(_ canvas: UIView) -> Bool {
        guard let host = canvas.superview, playback.superview === host else { return false }
        host.layoutIfNeeded()
        return !playback.frame.isEmpty && canvas.frame == playback.frame &&
            host.subviews.firstIndex(of: playback)! < host.subviews.firstIndex(of: canvas)!
    }
}
"""
        if filename == 'HighPerformanceStartup.swift':
            source += '\nextension HighPerformanceStartup { var qaVideoRecovery: Bool { videoInputBlocked } }\n'
        if filename == 'DesktopProtectedTransport.swift':
            source = trace('lossRecovery?.presented(update)', r'if !videoInputBlocked {print("QA \(Int(Date().timeIntervalSince1970*1000)) resumed",update)}')
            source = trace('self.watchLoss(binding, stalled: stalled, foreground: foreground, redraw: redraw)', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) gap",binding.videoProgress.decoded)')
            source = trace('if !wasBlocked { stalled() }', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) refresh",wasBlocked ? 1 : 0,binding.videoProgress.decoded)')
            source = trace('case .exhausted:', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) exhausted")')
        if filename == 'DesktopProtectedSession.swift':
            source = trace('written = valid() && startup.inputDisplay(for: self, releasing: release) == batch.display', r'if batch.motion {print("QA \(Int(Date().timeIntervalSince1970*1000)) motionWrite",written ? 1 : 0)}')
        if filename == 'DesktopLaunchMetrics.swift':
            source = trace('if offsets[.layoutConfirmed] == nil {', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) layoutError",rejection?.rawValue ?? "none")')
            source = trace('guard offsets[stage] == nil else { return }', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) stamp",stage.rawValue)')
        if filename == 'HighPerformanceVideo.swift':
            source = trace('self.redrawFence = threshold', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) renderFence",threshold)')
            source = trace('guard update > fence else { return }', r'print("QA \(Int(Date().timeIntervalSince1970*1000)) renderReceipt",update)')
            source = source.replace('            while attempts < 10 {','            var qaPoll = 0\n            while attempts < 10 {')
            anchor='                guard viewer.canRender(surface, for: session), surface.retryCoveredUpdate() else { continue }'
            if source.count(anchor) != 1:
                raise ValueError('Review the redraw sampling hook.')
            source = source.replace(anchor, r'''                qaPoll += 1
                if qaPoll < 4 || qaPoll % 5 == 0 {
                    print("QA \(Int(Date().timeIntervalSince1970*1000)) check",qaPoll,viewer.canRender(surface, for: session) ? 1 : 0,surface.presentedCount,session.running ? 1 : 0, surface.isPresented ? 1 : 0)
                }
''' + anchor)
        if filename == 'HighPerformanceStartup.swift':
            source = trace('let visible = reveal()', r'if !visible {print("QA \(Int(Date().timeIntervalSince1970*1000)) hidden")}')
        if filename == 'DesktopVideoSurface.m':
            source = 'static int qaWithheld; void QAWithholdPair(void) { qaWithheld = 2; }\n' + source
            # Only the isolated lateFirst case delays delivery. Keep the real
            # drawable, timestamp, epoch comparison and presentation logic.
            source = 'static _Atomic int qaLate; void QADelayFirstReceipts(void) { qaLate = 1; }\n' + source
            source = trace('_presentedCount++;', 'if (qaLate) qaLate = 0;')
            source = source.replace('#import "DesktopVideoSurface.h"','#import "'+str(hp/'DesktopVideoSurface.h')+'"').replace('#import "../VNC/CompanionVNCFramebufferBounds.h"','#import "'+str(vnc/'CompanionVNCFramebufferBounds.h')+'"')
            source = trace('CAMetalLayer *_display;', r'unsigned _scheduledQA, _receiptsQA, _zeroQA, _nilQA, _staleQA;')
            source = trace('dispatch_group_enter(_work);','_scheduledQA++;')
            source = trace('if (_retired || epoch != _drawEpoch || !_pending[@(update)]) return;', '_nilQA++;')
            anchor = '''        dispatch_async(dispatch_get_main_queue(), ^{
            DesktopVideoSurface *surface = weak;'''
            if source.count(anchor) != 1:
                raise ValueError('Review the first presentation callback hook.')
            source = source.replace(anchor, r'''        void (^deliver)(void) = ^{
            DesktopVideoSurface *surface = weak;
            if (surface && !surface->_retired && !surface->_presentedCount) {
                printf("QA %lld firstReceipt %llu %llu %d\n",(long long)(NSDate.date.timeIntervalSince1970*1000),
                    (unsigned long long)epoch,(unsigned long long)surface->_drawEpoch,time>0);
                fflush(stdout);
            }''')
            end = '''        });
    }];
    [buffer addCompletedHandler:'''
            if source.count(end) != 1:
                raise ValueError('Review the first presentation dispatch hook.')
            source = source.replace(end, '''        };
        if (qaLate && time > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1250 * NSEC_PER_MSEC), dispatch_get_main_queue(), deliver);
        } else {
            dispatch_async(dispatch_get_main_queue(), deliver);
        }
    }];
    [buffer addCompletedHandler:''')
            source = trace('DesktopVideoSurface *surface = weak;', r'if(surface && epoch != surface->_drawEpoch) surface->_staleQA++;')
            source = trace('- (void)presented:(uint64_t)update time:(CFTimeInterval)time {', r'_receiptsQA++; if(time<=0) _zeroQA++;')
            source = trace('_receiptsQA++; if(time<=0) _zeroQA++;', r'''if (qaWithheld && _shown && _pending[@(update)]) {
                --qaWithheld;
                printf("QA %lld withheld %llu\n",(long long)(NSDate.date.timeIntervalSince1970 * 1000),update);
                fflush(stdout);
                return;
            }''')
            source = trace('_retired = YES;', r'''printf("QA %lld metal %u %u %u %u %u %llu %llu %lu %d %d\n",(long long)(NSDate.date.timeIntervalSince1970*1000),_scheduledQA,_receiptsQA,_zeroQA,_nilQA,_staleQA,(unsigned long long)_presentedCount,(unsigned long long)_drawEpoch,(unsigned long)_pending.count,(int)(_display.superlayer!=nil),(int)(dispatch_group_wait(_work,DISPATCH_TIME_NOW)==0)); fflush(stdout);''')
        if filename == 'DesktopHEVCDecoder.swift':
            hook = '        let progress = decoder.manager.decodeProgress\n        if progress.decoderOutputCount'
            if source.count(hook) != 1:
                raise ValueError('Review decoder sampling hook.')
            source = source.replace(hook, hook.split('\n')[0] + r'''
        let stat = decoder.manager.lossStatsSnapshot
        print("QA \(Int(Date().timeIntervalSince1970*1000)) decoder", progress.submittedFrameCount, progress.decoderOutputCount, stat.gapsDetected, stat.irapsDecoded, stat.framesDroppedWhileGated, stat.gatedBandCount)
        print("QA \(Int(Date().timeIntervalSince1970*1000)) assembled", output.completedCount)
        if progress.decoderOutputCount''')
        (evidence / filename).write_text(source)
        sources.append({'path': str(evidence / filename)})
    sources.extend({'path': str(f)} for f in [evidence / 'Stress.m', HERE / 'Phone.swift'])
    info = plistlib.loads(Path(settings['INFOPLIST_FILE']).read_bytes())
    info.pop('CFBundleURLTypes', None)
    info.update(CFBundleDisplayName='MC Switch QA', NSSupportsLiveActivities=False, UIBackgroundModes=['audio'],
                NSLocalNetworkUsageDescription='Connect to the isolated Mac Companion QA guest for display switching tests.')
    (evidence / 'Stress.plist').write_bytes(plistlib.dumps(info))
    settings.update(INFOPLIST_FILE=str(evidence / 'Stress.plist'), PRODUCT_BUNDLE_IDENTIFIER=BUNDLE,
                    SWIFT_OBJC_BRIDGING_HEADER=str(evidence / 'Stress.h'),
                    CODE_SIGNING_ALLOWED='YES', CODE_SIGN_IDENTITY='Apple Development', CODE_SIGN_STYLE='Automatic',
                    DEVELOPMENT_TEAM=args.team, ENABLE_DEBUG_DYLIB='NO')
    settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' DESKTOP_STRESS'
    (evidence / 'stress-inputs.json').write_text(json.dumps({
        f.name: digest(f) for f in [HERE / 'Phone.swift', HERE / 'Marker.m', Path(__file__)]
    }))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', type=Path, required=True)
    parser.add_argument('--team', required=True)
    parser.add_argument('--transport', type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch('[A-Z0-9]{10}', args.team):
        parser.error('Expected a development team ID.')
    with compiler_workspace(args.build, ROOT) as workspace:
        build(args.build.resolve(), workspace, None, args.transport, stress=configure)
