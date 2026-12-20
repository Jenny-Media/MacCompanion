"""Physical test driver. Device credentials are delivered over USB for one use."""
from collections import deque, defaultdict
from dataclasses import dataclass, asdict
import json
import fcntl
from pathlib import Path
import re
import subprocess
import sys
import threading
import time

from lab import Lab, BUNDLE, require
from install import build_identity


@dataclass(frozen=True)
class Case:
    mode: str
    count: int = 1
    fault: str = 'clean'
    seconds: int = 0
    delay: float = 0
    other: bool = False


def event_lines(stream, path, events):
    with path.open("x") as output:
        for raw in stream:
            line = raw.decode(errors="replace").strip()
            if re.fullmatch(r'QA [0-9]{13} [A-Za-z][A-Za-z0-9 ._-]{0,180}', line):
                print(line, file=output, flush=True)
                events.append(line.split()[1:])


class Driver:
    def __init__(self, lab, output, *, header=None):
        self.header = header
        self.lab = lab
        self.build = build_identity(lab)
        self.output = output
        output.mkdir(mode=0o700)
        self.samples = deque(maxlen=90000)
        self.guest = self.relay = self.console = None
        self.next_beat = 0
        self.motion = True
        self.closed_ms = 0
        self.next_device_check = 0
        self.next_wake = 0

    def observe(self):
        with (self.output/'positions').open('x') as log:
            for line in self.guest.stdout:
                row = line.split()
                if len(row) == 5 and all(v.isdigit() for v in row):
                    # Timestamp on receipt. The guest may sleep on a different clock.
                    point = (time.time_ns()//1000000, *map(int,row[1:]))
                    self.samples.append(point)
                    print(*point, file=log, flush=True)

    def check(self):
        require(not (self.lab.root/'stop').exists(), 'operator-stop')
        require(self.guest.poll() is None, 'guest-target-exited')
        require(self.relay.poll() is None, 'relay-exited')
        if self.samples:
            require(time.time()*1000-self.samples[-1][0] < 6000, 'guest-observer-stalled')
        if time.monotonic() >= self.next_beat:
            self.guest.stdin.write(b'M' if self.motion else b'Q')
            self.guest.stdin.flush()
            self.next_beat = time.monotonic()+5
        if time.monotonic() >= self.next_device_check:
            self.lab.check_device()
            self.lab.route(self.lab.settings['phone'])
            self.next_device_check = time.monotonic()+60

    def wait(self, condition, limit, reason):
        end = time.monotonic()+limit
        while True:
            self.check()
            if condition():
                return
            require(time.monotonic() < end, reason)
            time.sleep(.15)

    def delay(self, seconds):
        end = time.monotonic()+seconds
        self.wait(lambda:time.monotonic()>=end,seconds+2,'delay-timeout')

    def start(self):
        lab = self.lab
        self.lock = (lab.root/'driver.lock').open('a')
        fcntl.flock(self.lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        lab.check_device()
        require(not (lab.root/'stop').exists(), 'operator-stop')
        (lab.root/'stop-relay').unlink(missing_ok=True)
        self.guest = subprocess.Popen(lab.guest_command(
            f'test "$(stat -f%Su /dev/console)" = {lab.settings["user"]} && exec /usr/bin/caffeinate -di {lab.sample}/target'),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=(self.output/'guest.log').open('x'))
        threading.Thread(target=self.observe,daemon=True).start()
        self.radio = self.output/'relay.log'
        self.relay = subprocess.Popen([sys.executable,'-B',str(Path(__file__).with_name('relay.py')),str(lab.root),
                                       *([self.header] if self.header else [])],
                                       stdout=self.radio.open('x'),stderr=subprocess.STDOUT)
        self.wait(lambda: self.samples and 'ready' in self.radio.read_text(), 30,'lab-did-not-start')
        self.restored()

    def restored(self):
        since = time.time_ns()//1000000
        self.wait(lambda: len(self.samples)>=2 and self.samples[-2][0]>=since
                  and all(self.samples[i][1:3]==(1024,768) for i in (-1,-2)),
                  32, 'guest-layout-not-restored')
        if time.monotonic() >= self.next_wake:
            # The disposable guest can stop emitting video when its console
            # sleeps, even with the target's idle assertion. Never wake during
            # a session or between the two steps of a timed relaunch.
            self.check()
            subprocess.run(self.lab.guest_command(
                f'test "$(stat -f%Su /dev/console)" = {self.lab.settings["user"]} && /usr/bin/caffeinate -u -t 2'),
                timeout=12, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.next_wake=time.monotonic()+180

    def close(self):
        if self.console and self.console.poll() is None:
            self.console.terminate()
        if self.guest:
            try:
                self.guest.stdin.close()
            except BrokenPipeError:
                pass
        if self.relay:
            # Give the relay time to join its scoped SSH forward.
            (self.lab.root/'stop-relay').touch()
            try:
                self.relay.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.relay.terminate()
        if self.guest:
            try:
                self.guest.wait(timeout=8)
            except subprocess.TimeoutExpired:
                self.guest.terminate()

    def run(self, tag, case, permit=False):
        events = []
        lab = self.lab
        if case.fault=='finalLoss':
            self.motion = True
            self.next_beat = 0
        self.check()
        previous = self.closed_ms
        since = time.time_ns()//1000000
        lab.check_device()
        lab.route(lab.settings['phone'])
        log = self.output / (tag+'.events')
        print(tag, case.mode, case.count, case.fault, case.seconds, flush=True)
        (lab.root/'final-window').unlink(missing_ok=True)
        (lab.root/'udp-start').unlink(missing_ok=True)
        (lab.root/'mode').write_text(case.fault)
        offset = self.radio.stat().st_size
        self.console = subprocess.Popen(['xcrun','devicectl','device','process','launch','--device',lab.dest,
                                         '--terminate-existing','--console',BUNDLE],
                                        stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        reader = threading.Thread(target=event_lines,args=(self.console.stdout,log,events),daemon=True)
        reader.start()
        self.wait(lambda:events or self.console.poll() is not None,35,'launch-timeout')
        require(events and events[0][1]=='waiting','check-phone-unlocked')
        require(events[0][2:]==[self.build['binarySHA256']], 'changed-qa-build')
        wifi = self.output / (tag+'.wifi')
        try:
            require(lab.copy('from',wifi,'wifi') and wifi.read_text()==lab.settings['phone'], 'phone-route-changed')
        finally:
            wifi.unlink(missing_ok=True)
        if case.delay:
            require(previous > 0, 'no-prior-close')
            # The login is submitted about 1.33 seconds after USB delivery.
            self.delay(max(0,case.delay-1.33-(time.time()*1000-previous)/1000))
        if not lab.deliver(case):
            self.wait(lambda:len(events)>1,10,'usb-input-undelivered')
        if permit:
            self.delay(2)
            subprocess.run(['bash',str(Path(__file__).with_name('permit.sh')),str(lab.root)],check=True,timeout=130)
        cursor = 0
        soak_start = None
        delay_started = False
        def complete():
            nonlocal cursor, soak_start, delay_started
            if self.console.poll() is not None:
                reader.join(timeout=1)
                require(events[-1][1] in ('done','failure'), 'phone-exited')
            require(int(time.time()*1000)-int(events[-1][0]) < 65000,'phone-stalled')
            if case.fault=='delay2200' and not delay_started and any(
                    e[1:]==['stamp','udpReady'] for e in events):
                marker=lab.root/'udp-start'
                marker.with_suffix('.tmp').write_text(str(time.monotonic()))
                marker.with_suffix('.tmp').replace(marker)
                delay_started=True
            if case.mode in ('soak','missLive'):
                while cursor < len(events):
                    event = events[cursor]
                    cursor += 1
                    if event[1]=='soakBegin':
                        soak_start = int(event[0])
                    if case.seconds in (1800,3600) and event[1]=='segment':
                        self.motion = event[2]=='2'
                        self.next_beat = 0
                        if self.motion and case.fault=='finalLoss':
                            (lab.root/'final-window').touch(exist_ok=False)
                if soak_start is not None and case.seconds not in (1800,3600):
                    self.motion = (int(events[-1][0])-soak_start)//1200000 % 3 != 1
            return events[-1][1] in ('done','failure')
        self.wait(complete, 85+case.count*55+case.seconds,'test-deadline')
        self.closed_ms = time.time_ns()//1000000
        self.motion = True
        def radio_since_start():
            with self.radio.open('rb') as f:
                f.seek(offset)
                return f.read().decode()
        # Do not send subsequent input until both the viewer and relay have
        # shut down their streams. A new launch cannot inherit an old receipt.
        self.delay(.35)
        self.wait(lambda: streams_closed(radio_since_start()),10,'transport-not-closed')
        radio=radio_since_start()
        if events[-1][1]=='failure':
            print('stop', [e[1:] for e in events if e[1] in ('stale','stage','stop','failure')], flush=True)
            if events[-1][2] in ('response','open','freeze','freshness','soak') or events[-1][2].startswith('replace-'):
                result=stopped_case(case, events,[s for s in list(self.samples) if s[0]>=since], radio)
            else:
                raise RuntimeError('phone-'+events[-1][2])
        else:
            result=verify(case,events,[s for s in list(self.samples) if s[0]>=since],radio)
        if case.delay or tag.endswith('-reopen'):
            result['requestMS'] = int(next(e[0] for e in events if e[1]=='start'))-previous
            result['sshOpenMS'] = int(next(r.split()[2] for r in radio.splitlines() if r.startswith('open 22 ')))-previous
            if result.get('aliasConflict'):
                require(result['sshOpenMS'] < 16500, 'late-alias-rejection')
            if case.delay and not case.other:
                require(result['sshOpenMS'] >= 14500,'premature-same-record-reopen')
        return result


def streams_closed(radio):
    lines = radio.splitlines()
    return all(sum(line.startswith(f'open {port} ') for line in lines) ==
               sum(line.startswith(f'closed {port} ') for line in lines) for port in (22,5900))


def control_sessions(radio):
    """Count disjoint control sessions, including at most one greeting probe each."""
    active = sessions = 0
    probed = False
    for line in radio.splitlines():
        if line.startswith('open 5900 '):
            if active == 0:
                sessions += 1
                probed = False
            else:
                require(active == 1 and not probed, 'unverified-replacement-stop')
                probed = True
            active += 1
        elif line.startswith('closed 5900 '):
            active -= 1
            require(active >= 0 and line.split()[3:] == [str(active)], 'unverified-replacement-stop')
    require(active == 0, 'unverified-replacement-stop')
    return sessions


def injection(case,radio):
    rows=[list(map(int,r.split()[2:])) for r in radio.splitlines() if r.startswith('fault '+case.fault+' ')]
    total=sum(sum(r) for r in rows)
    if case.fault!='clean':
        require(total>0, 'missing-fault')
    return total


def failed_injection(case, events, radio):
    # The final segment is armed only at minute 20. A confirmed failure
    # before the first drop still counts, but cannot earn impairment credit.
    if case == Case('soak', fault='finalLoss', seconds=1800):
        lines = radio.splitlines()
        rows = [line for line in lines if line.startswith('fault ')]
        if rows == ['fault finalLoss 0 0']:
            armed = [line for line in lines if line.startswith('final-window ')]
            require(not any(line.startswith('final-drop ') for line in lines)
                    and len(armed) <= 1 and (not armed or any(e[1:3]==['segment','2'] for e in events)),
                    'wrong-loss-window')
            return 0
    return injection(case, radio)


def exhausted_soak(events, samples, radio, decoder):
    """Recognize the bounded recovery exit, never an arbitrary disconnect."""
    def indexes(kind):
        return [i for i,e in enumerate(events) if e[1]==kind]
    def single(kind):
        found = indexes(kind)
        require(len(found)==1, 'unconfirmed-exhaustion')
        return found[0]
    initial, exhausted, stop = map(single, ('initial','exhausted','stop'))
    failure = events[stop]
    require(single('start') < single('connected') < initial < exhausted < stop
            and failure[2] == events[-1][2] and failure[2] in ('soak','response','freshness','freeze')
            and failure[3] in ('-1','142') and failure[4:]==['1','1']
            and events[initial][3:5]==['2048','1280']
            and any(e[1:3]==['metrics','highPerformance'] and min(map(int,e[4:6]))>=0 for e in events)
            and any(e[1]=='resources' for e in events)
            and not any(e[1]=='ended' for e in events[:exhausted])
            and 'open 22 ' in radio and control_sessions(radio)==1, 'unconfirmed-exhaustion')
    if failure[2]=='soak':
        require(initial < single('soakBegin') < exhausted,'unconfirmed-exhaustion')
    refreshes = [i for i in indexes('refresh') if initial < i < exhausted]
    require(refreshes and events[refreshes[-1]][2] in ('0','1')
            and any(events[i][2]=='0' for i in refreshes)
            and decoder and decoder[1]>0 and decoder[2]>0
            and exhausted < single('decoder') and exhausted < single('metal')
            and exhausted < single('surface') and int(events[single('surface')][3])>0,
            'unconfirmed-exhaustion')
    when = int(events[exhausted][0])
    require(any(-1000 < ts-when < 500 and (a,b)==(1024,640) for ts,a,b,_,_ in samples),'wrong-layout')
    require(not any(e[1] in ('point','motionWrite','response','soaked') for e in events[exhausted:]),
            'input-after-freeze')
    # A request in flight when recovery started may lack its final reply.
    points, replies = indexes('point'), indexes('response')
    require(len(points)-len(replies) in ((0,1) if failure[2]=='response' else (0,))
            and all(p < r < (points[i+1] if i+1<len(points) else exhausted)
                    and events[p][2]==events[r][2] and int(events[r][3])==3*(i%2)
                    for i,(p,r) in enumerate(zip(points,replies))), 'missing-prior-response')


def stopped_case(case, events, samples, radio):
    # A controlled video impairment can leave a responsive desktop with
    # stale pixels. Classify it as a product failure, never a successful
    # recovery. No further input is allowed in that session.
    stale=[e for e in events if e[1]=='stale']
    points=[e for e in events if e[1]=='point']
    stop=next((e for e in events if e[1]=='stop'),None)
    require(stop and events[-1][1]=='failure' and streams_closed(radio),'unexpected-stop')
    require(not any(e[1]=='resources' and int(e[2])>=2 for e in events),'thermal')
    if case.mode=='cold' and case.other and case.delay and events[-1][2]=='open' and stop[3]=='149':
        # A second saved identity reaches the SAME disposable VM during
        # teardown. Preserve the refusal separately from decoder failures.
        require(not points and not any(e[1] in ('initial','connected','decoder') for e in events)
                and any(e[1:3]==['metrics','protectedSetup'] and int(e[4])>=0 for e in events)
                and 'open 5900 ' in radio and 'open 22 ' in radio,'unverified-alias-stop')
        return dict(**asdict(case),failed='display-state',stage=149,aliasConflict=True,points=0)
    decoder=next((list(map(int,e[2:])) for e in reversed(events) if e[1]=='decoder'),None)
    if case.mode.startswith('standard') and stop[2]=='replace-'+str(case.count):
        boundary=next(i for i,e in enumerate(events) if e[1:]==['busy',str(case.count)])
        replacement=events[boundary+1:]
        require(not any(e[1] in ('point','connected','standardReady') for e in replacement)
                and any(e[1:4]==['metrics','interrupted','portsBusy'] for e in replacement)
                and len(points)==case.count*2==sum(e[1]=='response' for e in events)
                and stop[3]=='1' and 'open 22 ' in radio,'unconfirmed-fallback-stop')
        for t,_,_,w,h,x,y in points:
            require(any(-750 < ts-int(t) < 2500 and (a,b,c,d)==tuple(map(int,(w,h,x,y)))
                        for ts,a,b,c,d in samples),'guest-input-mismatch')
        return dict(**asdict(case),failed='interrupted-standard',stage=1,points=len(points),
                    beforeInput=True,finished=case.count-1,decoder=decoder,affected=0)
    if stop[3]=='144' and case.mode=='ssh' and stop[2].startswith('replace-'):
        # The replacement channel authenticated, but the guest supplied no
        # usable video before its deadline. Never classify a trust error here.
        leg=int(stop[2].split('-')[1])
        boundary=next(i for i,e in enumerate(events) if e[1:]==['arm-ssh',str(leg)])
        replacement=events[boundary+1:]
        require(0 < leg <= case.count and sum(e[1]=='pass' for e in events)==leg-1
                and sum(e[1]=='response' for e in events)==len(points)==leg*2
                and not any(e[1] in ('point','connected','ready') for e in replacement)
                and any(e[1:4]==['metrics','protectedSetup','silent'] and int(e[4])>=0 for e in replacement)
                and any(e[1:]==['stage','144'] for e in replacement)
                and radio.count('open 22 ')==leg+1 and control_sessions(radio)==leg+1,
                'unverified-replacement-stop')
        for t,_,_,w,h,x,y in points:
            require(any(-750 < ts-int(t) < 2500 and (a,b,c,d)==tuple(map(int,(w,h,x,y)))
                        for ts,a,b,c,d in samples),'guest-input-mismatch')
        return dict(**asdict(case),failed='silent-replacement',stage=144,points=len(points),
                    beforeInput=True,finished=leg-1,decoder=decoder,affected=0)
    if events[-1][2]=='open' and stop[3] in ('127','128','129','130','144'):
        require(not points and not any(e[1]=='initial' for e in events)
                and any(e[1:3]==['metrics','protectedSetup'] and int(e[4])>=0 for e in events)
                and any(e[1:]==['stage',stop[3]] for e in events)
                and 'open 5900 ' in radio and 'open 22 ' in radio,'unverified-video-stop')
        require(stop[3] in ('127','128','144') or (decoder and (stop[3]=='129' or decoder[1]>0)), 'no-decoder-on-stop')
        if stop[3]=='144':
            require(any(e[1:4]==['metrics','protectedSetup','silent'] for e in events),'missing-silent-stage')
        return dict(**asdict(case), failed='video-startup',stage=int(stop[3]),points=0,
                    beforeInput=True,finished=0,decoder=decoder,affected=failed_injection(case,events,radio))
    if events[-1][2]=='open' and case.fault!='clean' and any(e[1]=='standard' for e in events):
        require(not points and any(e[1:3]==['metrics','standard'] for e in events),
                'unconfirmed-fallback')
        return dict(**asdict(case),failed='unexpected-standard',stage=int(stop[3]),points=0,
                    beforeInput=True,finished=0,decoder=decoder,affected=failed_injection(case,events,radio))
    require(decoder,'no-decoder-on-stop')
    stationary=next((e for e in events if e[1]=='stationary'),None)
    exhausted = case.mode=='soak' and any(e[1]=='exhausted' for e in events)
    if exhausted:
        exhausted_soak(events,samples,radio,decoder)
    elif stationary:
        # A failed attempt is conclusive only with an intact marker, a
        # matching live guest, and no new input once freshness was lost.
        ts,_,leg,bits,frames,w,h=stationary
        require(int(bits)>=0 and int(frames)>0 and any(e[1]=='initial' for e in events),'no-visible-marker')
        require(any(-1000<t-int(ts)<500 and (a,b)==(int(w),int(h)) for t,a,b,_,_ in samples),'wrong-layout')
        require(not points or int(points[-1][0])<int(ts),'input-after-freeze')
        require(len(points)==sum(e[1]=='response' for e in events),'missing-prior-response')
    elif stale:
        require(len(stale)==1 and points and int(stale[0][0])>=int(points[-1][0]),'input-after-freeze')
        # A live virtual desktop can ignore the very first pointer move.
        # An unchanged (0,0) in the guest is evidence only if the phone
        # observed the off-target marker AND continuing frame delivery
        # throughout the wait. Do not infer this from missing samples.
        t,_,leg,w,h,x,y=points[-1]
        # Observe the full wait. A stationary guest reports roughly twice
        # per second, so clipping both ends can discard over a second of
        # evidence. Require coverage of both boundaries as well as the span.
        stationary_origin=[(ts,a,b,c,d) for ts,a,b,c,d in samples
                           if int(t)<=ts<=int(stale[0][0])]
        delays=[e for e in events if e[1]=='delayed' and int(e[0])>int(t)]
        if (case.mode in ('modes','ssh','resize','mixed') and leg!='0' and stale[0][2:4]==[leg,'0']
                and len(delays)>=3 and all(int(e[4])>=0 and int(e[4])%4==1 for e in delays)
                and int(delays[-1][5])>int(delays[0][5])+5
                and len(stationary_origin)>=15
                and stationary_origin[-1][0]-stationary_origin[0][0]>=10000
                and stationary_origin[0][0]-int(t)<1200
                and int(stale[0][0])-stationary_origin[-1][0]<1200
                and all((a,b,c,d)==(int(w),int(h),0,0) for _,a,b,c,d in stationary_origin)
                and all(0<v[0]-u[0]<1200 for u,v in zip(stationary_origin,stationary_origin[1:]))):
            for t,_,_,w,h,x,y in points[:-1]:
                require(any(-750 < ts-int(t) < 2500 and (a,b,c,d)==tuple(map(int,(w,h,x,y)))
                            for ts,a,b,c,d in samples),'guest-input-mismatch')
            require(sum(e[1]=='response' for e in events)==len(points)-1,'missing-prior-response')
            return dict(**asdict(case),failed='missed-first-move',stage=-1,points=len(points),
                        beforeInput=False,stationaryOrigin=True,finished=int(leg)-1,decoder=decoder,affected=0)
    else:
        raise RuntimeError('unclassified-stop')
    for t,_,leg,w,h,x,y in points:
        require(any(-750 < ts-int(t) < 2500 and (a,b,c,d)==tuple(map(int,(w,h,x,y)))
                    for ts,a,b,c,d in reversed(samples)), 'guest-input-mismatch')
    finished=sum(e[1] in ('pass','standardPass','resized') for e in events)
    return dict(**asdict(case), failed='video-exhausted' if exhausted else events[-1][2],stage=int(stop[3]),
                affected=failed_injection(case,events,radio),points=len(points),finished=finished,
                beforeInput=bool(stationary),decoder=decoder)


def verify_soak(case, events, radio, samples=()):
    # Require a single uninterrupted viewer. A late disconnect can leave
    # the old surface's counters intact and a stale "soaked" in the trace.
    def one(name):
        matches = [i for i,e in enumerate(events) if e[1]==name]
        require(len(matches)==1, 'soak-incomplete')
        return matches[0]
    initial, begin, end = map(one, ('initial', 'soakBegin', 'soaked'))
    require(one('start') < one('connected') < initial < begin < end and
            case.seconds > 0 and not any(e[1] in ('ended','stop','failure','exhausted') for e in events)
            and not any(e[1] in ('surface','decoder','metal','stationary') for e in events[:end]),
            'soak-interrupted')
    start, finish = events[begin], events[end]
    require(len(start)==4 and len(finish)==6 and start[2]==finish[2]==str(case.seconds),
            'soak-duration')
    target = case.seconds*1000
    duration = int(finish[3])
    require(target <= duration <= target+20000 and
            abs(int(finish[0])-int(start[0])-duration) <= 1000, 'soak-duration')
    ticks = [e for e in events[begin+1:end] if e[1]=='tick']
    require(ticks, 'soak-incomplete')
    elapsed, frames = 0, int(start[3])
    for index,row in enumerate(ticks,1):
        require(len(row)==6, 'soak-incomplete')
        number, count, sample, marker = map(int, row[2:])
        require(number==index and count>frames and elapsed < marker <= sample <= duration
                and sample-marker <= 5500 and sample-elapsed <= 45000
                and abs(int(row[0])-int(start[0])-sample)<=1000, 'soak-stale')
        elapsed, frames = sample, count
    baseline = one('endBaseline')
    row = events[baseline]
    require(begin < baseline < end and len(row)==5 and
            any(e[1]=='tick' for e in events[baseline+1:end]), 'soak-incomplete')
    captured, prior_frames, prior_clock = map(int,row[2:])
    clock = int(finish[5])
    require(target <= captured < marker and duration-marker<=5500 and
            abs(int(row[0])-int(start[0])-captured)<=1000 and
            int(start[3]) <= prior_frames < frames == int(finish[4]) and
            0 <= prior_clock < 4 and 0 <= clock < 4 and clock != prior_clock, 'soak-stale')
    if case.fault=='finalLoss' or case.seconds==3600:
        segments = [e for e in events[begin+1:end] if e[1]=='segment']
        require(case.seconds in (1800,3600) and len(segments)==2 and
                all(int(e[2])==i and 0<=int(e[3])-i*(target//3)<15000
                    and abs(int(e[0])-int(start[0])-int(e[3]))<=1000
                    for i,e in enumerate(segments,1)), 'missing-segment')
        quiet, active = (int(e[0]) for e in segments)
        require(not any(quiet<=int(e[0])<active and e[1]=='point' for e in events), 'segment-input')
        if case.seconds==3600:
            legs=[int(e[0]) for e in events[begin+1:end] if e[1]=='point']
            require(case.fault=='clean' and any(t<quiet for t in legs)
                    and any(t>=active for t in legs), 'missing-active-input')
            return
        require(case.seconds==1800,'wrong-loss-window')
        lines = radio.splitlines()
        windows = [int(line.split()[1]) for line in lines if line.startswith('final-window ')]
        drops = [int(line.split()[1]) for line in lines if line.startswith('final-drop ')]
        require(len(windows)==len(drops)==1 and -750 <= windows[0]-active <= 5000
                and windows[0] <= drops[0] < int(finish[0])
                and [line for line in lines if line.startswith('fault ')]==['fault finalLoss 0 11'],
                'wrong-loss-window')
        # The guest samples and relay share a host clock. Insist on a new
        # request after the burst, allowing for the phone's clock skew.
        points = [e for e in events[begin+1:end] if e[1]=='point']
        replies = [e for e in events[begin+1:end] if e[1]=='response']
        require(len(points)==len(replies) and any(
            drops[0]+750 < int(p[0]) <= int(r[0]) and p[2]==r[2]
            and any(ts>drops[0] and -750 < ts-int(p[0]) < max(1200,int(r[4])+750)
                    and (a,b,c,d)==tuple(map(int,p[3:])) for ts,a,b,c,d in samples)
            for p,r in zip(points,replies)), 'missing-post-loss-response')


def verify_redraw(events):
    lost=[i for i,e in enumerate(events) if e[1]=='withheld']
    fences=[i for i,e in enumerate(events) if e[1]=='renderFence']
    receipts=[i for i,e in enumerate(events) if e[1]=='renderReceipt']
    # Metal may skip a different callback naturally. The second deliberately
    # withheld callback can then belong to the first redraw, inside the fence.
    require(len(lost)==2 and fences and receipts and lost[0]<fences[0]<receipts[0]
            and lost[1]<receipts[0],
            'missing-render-recovery')
    newer=int(events[receipts[0]][2])
    require(newer>max(int(events[i][2]) for i in lost) and
            int(events[fences[0]][2])<newer and
            any(e[1]=='point' for e in events[receipts[0]+1:]) and
            not any(e[1] in ('point','motionWrite','refresh','start','connected')
                    for e in events[fences[0]:receipts[0]]) and
            sum(e[1]=='start' for e in events)==sum(e[1]=='connected' for e in events)==1,
            'invalid-render-recovery')


def verify_first_receipt(events, radio):
    """A late positive is evidence of the injection, never proof of a reveal."""
    submissions = [int(e[0]) for e in events if e[1:] == ['stamp', 'submitted']]
    ready = [i for i, e in enumerate(events) if e[1:] == ['connected', '1']]
    require(len(submissions) == len(ready) == 1 and control_sessions(radio) == 1
            and streams_closed(radio) and sum(e[1] == 'start' for e in events) == 1,
            'incorrect-first-session')
    before = events[:ready[0]]
    positive = [e for e in before if e[1] == 'firstReceipt' and e[4] == '1']
    require(len(positive) >= 2 and int(positive[0][0]) - submissions[0] >= 1200
            and all(int(e[2]) < int(e[3]) for e in positive[:-1])
            and positive[-1][2] == positive[-1][3]
            and int(positive[-1][2]) >= 3, 'missing-current-receipt')
    require(not any(e[1] in ('motionWrite', 'point', 'standard', 'refresh') for e in before),
            'unsafe-first-recovery')


def verify_switch_moves(case, events):
    """Each switched display must respond to the first write, without a replay."""
    owner = 'fresh' if case.mode == 'ssh' else 'reuse'
    expected = []
    for leg in range(case.count + 1):
        if leg:
            expected.append(('ready', str(leg), owner))
        expected.append(('fresh', str(leg)))
        for quadrant in ('0', '3'):
            expected.extend([('motionWrite', '1'), ('point', str(leg)),
                             ('response', str(leg), quadrant)])
    observed = []
    for event in events:
        if event[1] == 'ready':
            observed.append(('ready', event[2], event[4]))
        elif event[1] in ('fresh', 'motionWrite', 'point', 'response'):
            observed.append(tuple(event[1:4 if event[1] == 'response' else 3]))
    require(observed == expected, 'unverified-switch-move')


def verify(case, events, samples, radio):
    def get(kind):
        return [e for e in events if e[1]==kind]
    require(len(get('initial'))==1 and events[-1][1]=='done', 'incomplete')
    points=get('point')
    responses=get('response')
    fresh=get('fresh')
    require(len(fresh)*2==len(points) and all(p[2]==f[2] and int(f[0])<=int(p[0])
            for f,p in zip(fresh,points[::2])), 'missing-freshness')
    observed=defaultdict(list)
    for ts,a,b,c,d in samples:
        observed[(a,b,c,d)].append(ts)
    require(len(points)>=2 and len(points)==len(responses) and len(points)%2==0, 'unanswered-input')
    for i,(p, r) in enumerate(zip(points, responses)):
        t, _, leg, w, h, x, y=p
        require(leg==r[2] and int(r[0])>=int(t) and int(r[3])==3*(i%2), 'unmatched-response')
        # The phone and host have independent clocks. Anchor the comparison
        # to a short window and use the exact remote geometry and position.
        require(any(-750 < ts-int(t) < max(1200, int(r[4])+750)
                    for ts in observed[tuple(map(int,(w,h,x,y)))]), 'guest-input-mismatch')
    require(get('resources') and all(int(e[2])<2 for e in get('resources')), 'thermal')
    require(len(get('pass')) + len(get('standardPass')) + len(get('resized')) == (
        0 if case.mode in ('cold','coldMirror','address','cancel','soak','missMirror','missLive','lateFirst') else case.count), 'missing-leg')
    if case.mode == 'lateFirst':
        verify_first_receipt(events, radio)
    if case.mode=='mixed':
        require(len(get('transfer'))==case.count,'missing-transfer')
    if case.mode in ('modes', 'ssh'):
        verify_switch_moves(case, events)
    if case.mode.startswith('standard'):
        require(len(get('standardPass'))==1, 'missing-fallback')
    if case.mode=='cancel':
        require(get('cancelled'), 'cancel-not-verified')
    if case.mode in ('missMirror','missLive'):
        verify_redraw(events)
    if case.mode in ('soak','missLive'):
        verify_soak(case,events,radio,samples)
        require(len(get('surface'))==len(get('decoder'))==len(get('metal'))==1
                and int(get('surface')[0][3])>0 and int(get('decoder')[0][3])>0
                and 'open 22 ' in radio and streams_closed(radio) and control_sessions(radio)==1,
                'missing-soak-teardown')
    if case.mode in ('silentVirtual','silentMirror'):
        require(case.fault=='silent' and len(get('standardPass'))==len(get('standardReady'))==1
                and len(get('connected'))==len(get('start'))==1
                and [e[2:4] for e in get('metrics')]==[['standard','silent']]
                and not get('busy') and 'open 22 ' in radio and control_sessions(radio)==1
                and streams_closed(radio), 'missing-automatic-fallback')
    else:
        require(len(get('decoder'))>=1, 'missing-decoder-stop')
    if case.fault=='delay2200':
        windows=[line.split() for line in radio.splitlines() if line.startswith('opening ')]
        require(len(windows)==1 and windows[0][2]=='0' and 2200<=int(windows[0][1])<3000,
                'missing-startup-delay')
    stamps={e[2]:int(e[0]) for e in get('stamp') if int(e[0])<=int(get('initial')[0][0])}
    timing={k:stamps[k]-stamps['udpReady'] for k in ('coveredCapture','videoAccepted','fallback')
            if k in stamps and 'udpReady' in stamps}
    return dict(**asdict(case),points=len(points),opened=int(get('initial')[0][2]),udpMS=timing,
                affected=injection(case,radio),
                switches=len(get('pass')),sizes=len(get('resized')),fallbacks=len(get('standardPass')),
                transfers=len(get('transfer')),peakMiB=max(int(e[3]) for e in get('resources')),
                freshMS=[int(e[3]) for e in fresh],
                endMiB=int(get('resources')[-1][3]),cpuMS=int(get('resources')[-1][4]),
                displayed=[int(e[3]) for e in get('surface')],decoders=len(get('decoder')),
                responseMS=[int(e[4]) for e in responses],changeMS=[int(e[3]) for e in get('ready')+get('standardReady')]+[int(e[6]) for e in get('size')],
                fresh=sum(e[4]=='fresh' for e in get('ready')),maxGapMS=max((int(e[5]) for e in get('surface')),default=0),
                maxResponseMS=max(int(e[4]) for e in responses))


def run_workloads(run, output, names):
    try:
        # The standalone split workload owns all three phases, even if
        # the output name requests a quiet start for ordinary workloads.
        run.motion = (bool(names) and names[0]=='soak30') or not output.startswith('quiet')
        run.start()
        for i,name in enumerate(names):
            if name=='soak30':
                case=Case('soak',fault='finalLoss',seconds=1800)
            elif name=='missLive':
                case=Case('missLive',seconds=44)
            else:
                case=Case(name)
            result=run.run(output+str(i), case, permit=output=='access' and i==0)
            print(json.dumps(result),flush=True)
            run.restored()
            require(not result.get('failed'), 'workload-failed')
    finally:
        run.close()


if __name__=='__main__':
    lab=Lab(sys.argv[1])
    run_workloads(Driver(lab,lab.root/sys.argv[2]),sys.argv[2],sys.argv[3:])
