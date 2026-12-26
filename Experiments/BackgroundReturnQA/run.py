"""Run against an explicitly selected idle simulator. Never boots, resets or shuts one down."""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import subprocess as sp
import sys
import time
import uuid

from results import DURATIONS, check, report, trial

HERE = Path(__file__).resolve().parent
BUNDLE = 'dev.maccompanion.returnqa.ios'
DUO = 'com.apple.CoreSimulator.SimDeviceType.iPhone-Duo'


def sim(*args):
    return sp.run(['xcrun', 'simctl', *args], capture_output=True, text=True,
                  timeout=30, check=True).stdout.strip()


@contextlib.contextmanager
def reserve(device, model, runtime, folder):
    locks = Path('/private/tmp/codex-simulator-locks')
    locks.mkdir(exist_ok=True)
    with contextlib.ExitStack() as stack:
        for lock in [locks/device, locks/(device+'.lock'), Path(f'/private/tmp/maccompanion-simulator-{device}.lock')]:
            lock.mkdir()
            stack.callback(lock.rmdir)
            owner = lock/'owner'
            owner.write_text(f'{folder} {os.getpid()}')
            stack.callback(owner.unlink)
        devices = json.loads(sim('list', 'devices', 'available', '-j'))['devices'][runtime]
        found = next(x for x in devices if x['udid'] == device)
        check(found['state'] == 'Booted' and found['deviceTypeIdentifier'] == model,
              'Expected an already booted QA simulator of the requested type')
        for command in sp.check_output(['ps', '-axo', 'command'], text=True).splitlines():
            if device in command and re.search(r'(/xcodebuild |/xctest |simctl spawn|simctl io |/xctrunner |simctl launch )', command):
                raise RuntimeError('Active simulator job')
        jobs = sim('spawn', device, 'launchctl', 'list')
        check(not any(BUNDLE in line and line.split()[0].isdigit() for line in jobs.splitlines()),
              'QA app is already running')
        yield


def wait_for(path, flag, pid=None, timeout=15):
    until = time.monotonic() + timeout
    while time.monotonic() < until:
        log = path.read_text() if path.exists() else ''
        if flag in log and (pid is None or f'pid={pid}\n' in log):
            return
        time.sleep(.2)
    raise TimeoutError(flag)


def port():
    for _ in range(32):
        with socket.socket() as tcp, socket.socket(type=socket.SOCK_DGRAM) as udp:
            tcp.bind(('127.0.0.1', 0))
            n = tcp.getsockname()[1]
            if n > 49000:
                try:
                    udp.bind(('127.0.0.1', n))
                    return n
                except OSError:
                    continue
    raise RuntimeError('No local TCP/UDP port available')


def screenshot_options(model, requested, display):
    if not requested:
        return None
    if display is not None:
        return (f'--display={display}',)
    if model == DUO:
        print('Skipping iPhone Duo screenshots. Choose a display with --display to capture.', file=sys.stderr)
        return None
    return ()


def capture(device, path, options):
    try:
        sim('io', device, 'screenshot', *options, str(path))
    except (sp.SubprocessError, OSError) as error:
        print(f'Skipping {path.name} after screenshot failure ({type(error).__name__})', file=sys.stderr)


def run(device, folder, case, behavior, screenshot):
    delay = int(case[2:])
    server_port = str(port())
    stream = folder/(case+'.stream')
    args = ['--start', '--stream', '127.0.0.1', server_port]
    if case.startswith('M'):
        args.append('--mirror')
    if case[1] != 'r':
        args.append('--enable-pip' if case[1] == 'y' else '--disable-pip')
    receiver = Path(sim('get_app_container', device, BUNDLE, 'data'))/'tmp/return-events.txt'
    pid = None
    with stream.open('x') as log:
        sender = sp.Popen([sys.executable, '-Bu', HERE/'stream.py', '--port', server_port,
                           '--seconds', str(delay+65), '--behavior', behavior], stdout=log, stderr=sp.STDOUT)
        try:
            wait_for(stream, ' ready')
            pid = int(sim('launch', device, BUNDLE, *args).split()[-1])
            wait_for(receiver, ' ready ', pid)
            time.sleep(2)
            sim('launch', device, 'com.apple.Preferences')
            try:
                wait_for(receiver, ' background possible=', pid)
                deadline = time.monotonic() + delay
                if screenshot is not None:
                    time.sleep(delay/2)
                    capture(device, folder/(case+'.png'), screenshot)
                time.sleep(max(0, deadline-time.monotonic()))
            finally:
                returned = sim('launch', device, BUNDLE)
            check(int(returned.split()[-1]) == pid, 'Process changed')
            wait_for(receiver, ' fresh ', pid)
            time.sleep(1)
        finally:
            sender.terminate()
            sender.wait(timeout=10)
            if pid:
                if receiver.exists():
                    (folder/(case+'.log')).write_bytes(receiver.read_bytes())
                sim('terminate', device, BUNDLE)
    return trial(folder, case, behavior)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--simulator', required=True)
    parser.add_argument('--model', required=True, help='CoreSimulator deviceTypeIdentifier')
    parser.add_argument('--runtime', required=True, help='CoreSimulator runtime identifier')
    parser.add_argument('--build', type=Path, required=True, help='Dated BackgroundReturnQA build directory')
    parser.add_argument('--out', type=Path, required=True, help='New evidence directory outside the checkout')
    parser.add_argument('--behavior', choices=['pause', 'stream', 'drop'], default='pause')
    parser.add_argument('--cases', nargs='+', help='Override the default matrix, e.g. Vn30 Mn30')
    parser.add_argument('--screenshots', action='store_true', help='QA simulator with synthetic data only')
    parser.add_argument('--display', type=int, help='Explicit simulator display ID for screenshots (required on Duo)')
    args = parser.parse_args()
    if args.display is not None and (not args.screenshots or args.display < 1):
        parser.error('--display requires --screenshots and a positive display ID')
    screenshot = screenshot_options(args.model, args.screenshots, args.display)
    device = str(uuid.UUID(args.simulator)).upper()
    folder = args.out.resolve()
    check(not folder.is_relative_to(HERE.parents[1]), 'Keep results outside source control')
    build = args.build.resolve()
    product = build/'Mac Companion.app'
    inputs = json.loads((build/'return-inputs.json').read_bytes())
    check(inputs == {f: hashlib.sha256((HERE/f).read_bytes()).hexdigest()
                     for f in ('build.py', 'Probe.swift', 'Playback.swift')}, 'Stale QA app')
    info = plistlib.loads((product/'Info.plist').read_bytes())
    check(info['CFBundleIdentifier'] == BUNDLE and info['DTPlatformName'] == 'iphonesimulator', 'Expected QA build')
    cases = args.cases or [f'{profile}{mode}{d}' for mode in ('r', 'n') for d in DURATIONS for profile in 'VM']
    if not args.cases:
        cases[0] = 'Vy30'  # Enable once. Relaunch without supplying the preference thereafter.
    check(len(cases) == len(set(cases)) and all(re.fullmatch('[VM][ynr](30|60|180|300)', c) for c in cases),
          'Invalid or duplicate case')
    check(args.behavior == 'pause' or all(c[1] == 'n' for c in cases), 'Fault cases require PiP off')
    folder.mkdir(mode=0o700)
    with reserve(device, args.model, args.runtime, folder):
        sim('install', device, str(product))
        for case in cases:
            if (folder/'stop').exists():
                raise SystemExit('Stopped between trials')
            print(case, run(device, folder, case, args.behavior, screenshot), file=sys.stderr, flush=True)
    if not args.cases:
        report(folder)


if __name__ == '__main__':
    main()
