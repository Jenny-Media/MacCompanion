"""One real app switch on the dedicated USB phone, without a debugger."""
import argparse
from pathlib import Path
import re
import time

from driver import Case, Driver
from lab import Lab, BUNDLE, require

POLICIES = {'pause': 1, 'drop': 1, 'pip': 2, 'idle': 2, 'saved': 3, 'close': 4, 'interrupt': 5}


def verify_return(rows, radio, samples, policy, seconds):
    def one(key):
        found = [row for row in rows if row[1] == key]
        require(len(found) == 1, 'expected-one-' + key)
        return found[0]

    def stamps(prefix):
        return [int(line.split()[len(prefix.split())]) for line in radio.splitlines() if line.startswith(prefix+' ')]

    require(rows[-1][1] == 'done' and not any(row[1] in ('failure','stop') for row in rows),
            'case-did-not-complete')
    floating = policy in ('pip', 'saved', 'idle')
    enabled = floating or policy == 'close'
    dropped = policy in ('drop', 'interrupt')
    if enabled:
        one('canvasCovered')
    else:
        inactive = one('inactiveReturn')
        require(int(inactive[3]) > int(inactive[2]) > 0, 'stale-inline-return')
    if dropped:
        one('returnDial')
    require(len(stamps('open 22')) == (2 if dropped else 1), 'unexpected-ssh-count')
    if policy == 'interrupt':
        backgrounds = [int(row[0]) for row in rows if row[1] == 'background']
        returns = [int(row[0]) for row in rows if row[1] == 'back']
        require(len(backgrounds) == len(returns) == 2 and
                backgrounds[0] < returns[0] < backgrounds[1] < returns[1], 'missing-second-interruption')
        require(returns[0] - backgrounds[0] >= seconds * 1000 and
                one('explicitRetry')[2:] == ['2','1','102'], 'replayed-return')
        require(len(stamps('open 5900')) == len(stamps('closed 5900')) == 1 and
                len(stamps('test-closed-idle')) == len(stamps('held-greeting')) == 1 and
                stamps('closed 5900')[0] < stamps('test-closed-idle')[0] < returns[0] and
                returns[0]-500 <= stamps('held-greeting')[0] < backgrounds[1]+500 and
                one('drained')[2] == '1', 'wrong-interruption-boundary')
        return dict(sshConnections=2, desktopConnections=1, explicitRetry=True)
    left, back = one('background'), one('back')
    start, end = int(left[0]), int(back[0])
    require(left[3:] == ['0', str(int(enabled))] and int(back[2]) >= seconds*1000,
            'wrong-background-state')
    window = one('window')
    require(window[2] == str(int(enabled)) and window[4] == '1', 'window-or-input-state')
    frames = int(window[3])
    minimum = seconds if floating else 4
    require(frames >= minimum if enabled else frames == 0, 'missing-background-frames')
    require(one('drained')[2] == str(int(not floating)), 'wrong-release')
    opens = stamps('open 5900')
    closed = stamps('closed 5900')
    require(len(opens) == len(closed) == (1 if floating else 2), 'unexpected-video-count')
    require(opens[0] < start and closed[-1] > end, 'missing-live-desktop')
    if not floating:
        release = int(one('closeWindow')[0]) if enabled else start
        require(start <= release < end and release-1500 < closed[0] < end and opens[1] >= end-500,
                'desktop-not-released-in-background')
    ssh = stamps('open 22')
    fault = stamps('test-closed-idle')
    require(len(ssh) == (2 if dropped else 1) and len(fault) == int(dropped), 'unexpected-ssh-count')
    if dropped:
        require(closed[0] < fault[0] < end and ssh[1] >= end-500, 'idle-fault-missed')
    require(one('recovered')[2:] == (['2','1','0'] if dropped else ['1','1','1']), 'unexpected-owner')
    presented = one('presentedAgain')
    require(int(presented[0]) >= end and any(row[1:3] == ['fresh','1'] and
            int(row[0]) >= int(presented[0]) for row in rows), 'missing-fresh-frame')
    points = [tuple(map(int, row[3:7])) for row in rows if row[1:3] == ['point','1'] and int(row[0]) >= end]
    observed = {tuple(sample[1:]) for sample in samples if end-500 <= sample[0] <= closed[-1]+500}
    require(len(points) == len(set(points)) == 2 and set(points) <= observed, 'guest-movement-missing')
    return dict(backgroundMS=int(back[2]), pipFrames=int(window[3]), inlineMS=int(presented[2]),
                sshConnections=len(ssh), desktopConnections=len(opens))


def run(driver, display, policy, seconds):
    lab = driver.lab
    (lab.root/'mode').write_text({'interrupt':'interruptIdle','drop':'closeIdle'}.get(policy,'clean'))
    lab.usb('device','process','launch','--device',lab.dest,'--terminate-existing',BUNDLE,
            '--','--vm-return-qa',check=True)
    local = driver.output/'transfer.tmp'
    def read(name):
        try:
            return local.read_text() if lab.copy('from',local,name) else ''
        finally:
            local.unlink(missing_ok=True)

    def wait(key, timeout):
        deadline = time.monotonic()+timeout
        while time.monotonic() < deadline:
            driver.check()
            text = read('results.txt')
            rows = [line.split()[1:] for line in text.splitlines()
                    if re.fullmatch(r'QA [0-9]{13} [A-Za-z][A-Za-z0-9 ._-]{0,180}',line)]
            if rows and (rows[0][1:] == ['waiting',driver.build['binarySHA256']]):
                if key == 'waiting' and len(rows) == 1:
                    return rows
                if key != 'waiting' and rows[0] == launch:
                    (driver.output/'return.events').write_text(''.join('QA '+' '.join(r)+'\n' for r in rows))
                    require(all(row[1] != 'failure' for row in rows),'phone-failure')
                    if any(row[1] == key for row in rows):
                        return rows
            driver.delay(.45)
        raise RuntimeError('timed-out-'+key)

    driver.delay(1.3)
    launch = wait('waiting', 20)[0]
    require(read('wifi') == lab.settings['phone'], 'phone-route-changed')
    lab.deliver(Case('coldMirror' if display == 'mirror' else 'cold', POLICIES[policy], seconds=seconds))
    wait('prepared',58)
    lab.usb('device','process','launch','--device',lab.dest,'com.apple.mobiletimer',check=True)
    if policy == 'idle':
        driver.delay(seconds-4)
        driver.motion = False
        driver.next_beat = 0
        driver.delay(7)
    else:
        driver.delay(seconds+3)
    lab.usb('device','process','launch','--device',lab.dest,BUNDLE,check=True)
    if policy == 'interrupt':
        driver.wait(lambda: 'held-greeting' in driver.radio.read_text(), 20, 'missing-ssh-replacement')
        lab.usb('device','process','launch','--device',lab.dest,'com.apple.mobiletimer',check=True)
        driver.delay(10)
        lab.usb('device','process','launch','--device',lab.dest,BUNDLE,check=True)
    if policy == 'idle':
        driver.delay(2)
        driver.motion = True
        driver.next_beat = 0
    rows = wait('done',58)
    driver.delay(3)
    driver.restored()
    return verify_return(rows, driver.radio.read_text(), driver.samples, policy, seconds)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lab',type=Path)
    parser.add_argument('name')
    parser.add_argument('display',choices=('virtual','mirror'))
    parser.add_argument('policy',choices=POLICIES)
    parser.add_argument('seconds',type=int,choices=(30,60,180,300))
    args = parser.parse_args()
    lab = Lab(args.lab)
    require(re.fullmatch('[a-z0-9-]+',args.name),'invalid-case-name')
    driver = Driver(lab, lab.root/args.name)
    try:
        driver.start()
        print(args.display, args.policy, run(driver, args.display, args.policy, args.seconds))
    finally:
        driver.close()
