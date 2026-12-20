"""One real hour of supervised QA, optionally followed by a gated overnight run."""
import argparse
import collections
import dataclasses
import hashlib
import json
import math
from pathlib import Path
import random
import re
import signal
import subprocess
import time

from driver import Case, Driver, stopped_case, streams_closed
from lab import Lab, require

DELAYS = (1, 5, 15, 16, 17)
FAULTS = ('late63','late64','late65','late100','burst')
QUOTAS = dict(modes=250, resize=200, recovery=150, video=150, startup=150, mixed=100)
STARTS = dict(virtual=20, mirror=20, wake=10, delayed=20, blocked=10, ssh=10, reopen=10)


def starts():
    for i in range(10):
        yield 'virtual', Case('cold')
        yield 'mirror', Case('coldMirror')
        yield 'delayed', Case('cold',fault='delay2200')
        yield 'delayed', Case('coldMirror',fault='delay2200')
        yield 'blocked', Case('silentVirtual' if i%2 else 'silentMirror',fault='silent')
        yield 'wake', Case('coldMirror' if i%2 else 'cold')
        yield 'ssh', Case('ssh')
        yield 'mirror', Case('coldMirror')
        yield 'virtual', Case('cold')
        yield 'reopen', Case('cold')


def wake_guest(lab):
    # Measure the guest display, not host power state or just pmset's exit.
    command = """set -eu
test "$(stat -f%Su /dev/console)" = resizeqa
asleep() { /usr/bin/osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); $.CGDisplayIsAsleep($.CGMainDisplayID())'; }
trap '/usr/bin/caffeinate -u -t 1' EXIT
pmset displaysleepnow >/dev/null
sleep 1
test "$(asleep)" = 1
/usr/bin/caffeinate -u -t 1
test "$(asleep)" = 0
trap - EXIT"""
    subprocess.run(lab.guest_command(command),check=True,timeout=12,stdout=subprocess.DEVNULL)


def phases():
    # Each tuple is an indivisible group. A relaunch follows its own Standard
    # session immediately, with no wait for the guest's 16-second restoration.
    return [
        ('baseline',600,[(Case('modes',4),),(Case('standardMirror'),),(Case('resize',8),),
                         (Case('soak',seconds=40),),(Case('standardVirtual',2),)]),
        ('packets',1500,[(Case('soak',fault=f,seconds=10),) for f in FAULTS]+[(Case('cold'),)]),
        ('relaunch',2400,[(Case('standardVirtual',2), Case('cold',delay=d,other=other))
                          for other in (False,True) for d in DELAYS]),
        ('mixed',3300,[(Case('mixed',4),),(Case('ssh',2),),(Case('address'),),
                       (Case('cancel'),),(Case('resize',8),),(Case('modes',4),)]),
        ('cooldown',3600,[(Case('cold'),),(Case('soak',seconds=60),)])]


def overnight(seed):
    rng = random.Random(seed)
    def batches(category, options):
        rng.shuffle(options)
        return [(category,case.count,(case,)) for case in options]
    jobs = batches('modes',[Case('modes',10)]*25)
    jobs += batches('resize',[Case('resize',8)]*25)
    jobs += batches('recovery',[Case('cancel'),Case('cold')]*25)
    jobs += [('recovery',1,(Case('standardVirtual',2),Case('cold',delay=d,other=other)))
             for _ in range(10) for other in (False,True) for d in DELAYS]
    patterns = (*FAULTS,'loss12','pause','rate5','rate20','rate50')
    jobs += batches('video',[Case('soak',fault=f,seconds=10) for f in patterns]*15)
    jobs += batches('startup',[Case('ssh',2),Case('address'),Case('standardMirror'),Case('address',other=True)]*30)
    jobs += batches('mixed',[Case('mixed',4)]*25)
    totals=collections.Counter()
    for category,count,_ in jobs:
        totals[category]+=count
    require(totals==QUOTAS, 'plan-does-not-balance')
    return jobs


def pending(seed, completed):
    skip=completed.copy()
    for phase,count,cases in overnight(seed):
        if skip[phase]>=count:
            skip[phase]-=count
            continue
        if skip[phase]:
            require(len(cases)==1, 'split-relaunch')
            count-=skip[phase]
            cases=(dataclasses.replace(cases[0],count=count),)
            skip[phase]=0
        yield phase,count,cases
    require(not any(skip.values()),'invalid-quota')


def confirmed_freeze(events):
    delays=[e for e in events if e[1]=='delayed']
    return (len(delays)>=3 and int(delays[-1][5])>0
            and len({e[5] for e in delays[-3:]})==1
            and any(e[1]=='stale' and int(e[4])>=0 for e in events)
            and any(e[1]=='surface' and int(e[-1])>=7000 for e in events))


def stats(values):
    if not values:
        return {}
    values=sorted(values)
    def at(fraction):
        return values[math.ceil(fraction*len(values))-1]
    return dict(n=len(values),median=at(.5),p95=at(.95),worst=values[-1])


def split_pilot(records):
    # Both pilot and matrix have mixed-use phases. The first scheduled
    # mode batch is the durable boundary, including across restarts.
    index=next((i for i,r in enumerate(records) if r['phase']=='modes'),len(records))
    return records[:index],records[index:]


def write(path,data):
    tmp = path.with_suffix('.new')
    tmp.write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')
    tmp.replace(path)


def summary(rows):
    buckets = collections.defaultdict(list)
    for r in rows:
        buckets[(r['phase'],r['mode'],r['fault'])].append(r)
    groups = []
    for (phase,mode,fault),members in sorted(buckets.items()):
        ok=[r for r in members if not r.get('failed')]
        groups.append(dict(phase=phase,mode=mode,fault=fault,
            runs=len(members),failures=len(members)-len(ok),
            points=sum(r['points'] for r in ok),
            responseMS=stats([t for r in ok for t in r['responseMS']]),
            changesMS=stats([t for r in ok for t in r['changeMS']]),
            openMS=stats([r['opened'] for r in ok]),peakMiB=max([r['peakMiB'] for r in ok],default=None)))
    return groups


def gate(rows,elapsed):
    require(math.isfinite(elapsed) and elapsed>=3600,'short-pilot')
    for phase,_,groups in phases():
        got=[r for r in rows if r['phase']==phase]
        for group in groups:
            for case in group:
                require(any((not r.get('failed') or case.fault!='clean' or r.get('aliasConflict'))
                            and all(r[k]==v for k,v in dataclasses.asdict(case).items()) for r in got),
                        'pilot-missing-'+phase)
    for r in rows:
        if r.get('failed'):
            # A measured fault outcome is not a test infrastructure error.
            # Count it as a product failure, never as a passing case.
            if r.get('aliasConflict'):
                require(r['phase']=='relaunch' and r['other'] and r['stage']==149 and
                        r['sshOpenMS'] < 16500 and not r['points'], 'unsafe-alias-rejection')
            elif r['fault']=='clean':
                require(r.get('beforeInput') and r['phase']!='cooldown', 'baseline-failure')
            else:
                require(r['phase']=='packets' and r['affected']>0, 'unverified-injection')
    require(rows[-1]['phase']=='cooldown' and not rows[-1].get('failed'),'pilot-no-clean-finish')


def check_build(prior, current):
    identity = prior.get('build', {})
    for key in ('binarySHA256', 'transportPackageSHA256'):
        require(re.fullmatch('[0-9a-f]{64}', identity.get(key) or '') and
                identity[key] == current.get('build', {}).get(key), 'changed-qa-build')


def check_resume_inputs(prior, current):
    check_build(prior, current)
    for source in ('Phone.swift','Marker.m','build.py','Target.swift','lab.py','relay.py'):
        digest = prior.get('sources', {}).get(source)
        require(digest and digest==current.get('sources', {}).get(source),'changed-qa-inputs')


def restored_after_close(samples, radio):
    # Both timestamps are recorded on the host. Don't credit a previous
    # Mirror leg when the end of the guest log has been lost.
    closed = [int(line.split()[2]) for line in radio.splitlines()
              if line.startswith(('closed 22 ', 'closed 5900 '))]
    return (closed and streams_closed(radio) and len(samples)>=2
            and all(p[0] > max(closed) and p[1:3]==(1024,768) for p in samples[-2:]))


def checked_pilot(rows, evidence, elapsed):
    # The last case can finish before a deliberate wait at the phase boundary.
    require(isinstance(evidence, dict) and summary(rows)==evidence.get('summary'), 'missing-pilot-evidence')
    verified = evidence.get('elapsed', 0)
    require(rows[-1]['end'] <= verified + .01 and verified <= elapsed + .1, 'invalid-pilot-time')
    gate(rows, verified)


class Suite:
    def __init__(self,driver,seed):
        self.run=driver
        self.out=driver.output
        self.seed=seed
        self.rows=[]
        self.started=time.monotonic()
        self.totals=collections.Counter()
        self.phase='preflight'
        self.current=None
        self.reliable=False
        self.previous_clean_failure=False
        self.strict=False
        self.startup_only=False
        self.endurance_seconds=28800

    def elapsed(self):
        return time.monotonic()-self.started

    def status(self,state,reason=None):
        write(self.out/'status.json',dict(state=state,phase=self.phase,tag=self.current,
              elapsed=round(self.elapsed(),1),seed=self.seed,completed=len(self.rows),
              failed=sum(bool(r.get('failed')) for r in self.rows),reason=reason,
              pilotVerified=self.reliable,overnightScenarios=dict(self.totals),
              startupOnly=self.startup_only,enduranceSeconds=self.endurance_seconds))

    def startup(self):
        self.startup_only=True
        self.strict=True
        plan=list(starts())
        require(collections.Counter(k for k,_ in plan)==STARTS,'startup-plan')
        for pos,(phase,case) in enumerate(plan):
            self.phase=phase
            if phase=='wake':
                self.status('waking')
                wake_guest(self.run.lab)
            paired=pos+1<len(plan) and plan[pos+1][0]=='reopen'
            self.group(phase,(case,),restore=not paired)
        require(len(self.rows)==100 and not any(r.get('failed') for r in self.rows),'startup-failed')

    def group(self, phase, cases, restore=True):
        self.phase=phase
        for i,case in enumerate(cases):
            self.current=f'{len(self.rows)+1:04d}-{phase}'
            self.status('running')
            start=self.elapsed()
            record=self.run.run(self.current,case)
            if (restore and i==len(cases)-1) or record.get('failed'):
                self.run.restored()
            if record.get('failed')=='response' and self.reliable:
                events=[r.split()[1:] for r in (self.out/(self.current+'.events')).read_text().splitlines()]
                record['frozenAfterInput']=confirmed_freeze(events)
            setup_failure = phase=='recovery' and i==0 and len(cases)>1 and record.get('failed')
            record.update(tag=self.current,phase='setup-failure' if setup_failure else phase,
                          started=round(start,2),end=round(self.elapsed(),2))
            with (self.out/'results.jsonl').open('a') as f:
                print(json.dumps(record),file=f)
            self.rows.append(record)
            self.status('running')
            write(self.out/'summary.json',summary(self.rows))
            if self.strict and record.get('failed'):
                raise RuntimeError('product-failure')
            if case.fault=='clean' and not record.get('aliasConflict'):
                if record.get('failed'):
                    # Never retry the failed action or perform its dependent
                    # steps. Only a corroborated app failure on the right
                    # desktop may be isolated to one clean viewer.
                    verified=self.reliable and (record.get('stationaryOrigin') or record.get('frozenAfterInput'))
                    require((record.get('beforeInput') or verified)
                            and not self.previous_clean_failure
                            and phase not in ('cooldown','endurance'), 'clean-control-failed')
                    if (phase=='mixed' and not self.reliable and case==Case('ssh',2)
                            and record.get('failed')=='silent-replacement' and record['finished']==1):
                        # The evidence and failed row are durable. Stop before
                        # the next group so resume can recheck this exact leg.
                        raise RuntimeError('mixed-ssh-interrupted')
                    self.previous_clean_failure=True
                    return
                self.previous_clean_failure=False

    def resume_mixed(self, prior):
        """Retain completed phases only after validating the interrupted SSH case."""
        require(re.fullmatch('[a-zA-Z0-9_-]{1,35}',prior),'invalid-checkpoint')
        root=self.run.lab.root/prior
        require(not root.is_symlink(), 'invalid-checkpoint')
        meta=json.loads((root/'manifest.json').read_bytes())
        current=json.loads((self.out/'manifest.json').read_bytes())
        check_resume_inputs(meta, current)
        status=json.loads((root/'status.json').read_bytes())
        require(meta['seed']==self.seed and status['state']=='stopped' and status['phase']=='mixed'
                and status['reason']=='mixed-ssh-interrupted' and not status['pilotVerified'],
                'unsafe-checkpoint')
        records=[json.loads(r) for r in (root/'results.jsonl').read_text().splitlines()]
        require(len(records)==status['completed'] and len(records)>=2 and
                records[-2]['phase']==records[-1]['phase']=='mixed' and
                not records[-2].get('failed') and records[-2]['end']>=2400 and
                records[-2]['end']<=records[-1]['started']<=records[-1]['end']<=status['elapsed']+.1,
                'incomplete-checkpoint')
        history=[]
        for i,r in enumerate(records):
            require(re.fullmatch('[a-z-]+', r['phase']) and r['tag']==f"{i+1:04d}-{r['phase']}", 'missing-history')
            path=root/(r['tag']+'.events')
            require(path.is_file() and not path.is_symlink() and path.stat().st_size>0, 'missing-history')
            history.append(path)
        tag=records[-1]['tag']
        require(status['tag']==tag,'unexpected-tag')
        events=[r.split()[1:] for r in (root/(tag+'.events')).read_text().splitlines()]
        require(events and events[0][1:]==['waiting',meta['build']['binarySHA256']] and
                events[-1][1:]==['failure','replace-2'],'unconfirmed-stop')
        positions=[tuple(map(int,r.split())) for r in (root/'positions').read_text().splitlines()]
        radio='\n'.join(r for r in (root/'relay.log').read_text().splitlines()
                        if r.startswith(('open ','closed ')) and int(r.split()[2])>=int(events[0][0]))
        require(streams_closed(radio),'unexpected-stop')
        require(restored_after_close(positions,radio),'previous-layout-not-restored')
        failed=stopped_case(Case('ssh',2),events,positions,radio)
        require(failed.get('stage')==144 and failed.get('finished')==1 and
                all(records[-1].get(k)==v for k,v in failed.items()),'unknown-interruption')
        # Keep each accepted event file next to its row. A second
        # interruption can then resume without following ancestor paths.
        for path in history:
            with (self.out/path.name).open('xb') as target:
                target.write(path.read_bytes())
        self.rows=records
        with (self.out/'results.jsonl').open('x') as results:
            for r in self.rows:
                print(json.dumps(r),file=results)
        write(self.out/'checkpoint.json',dict(prior=prior,previousSeconds=status['elapsed'],
                                             restartPhase='mixed',creditedSeconds=2400))
        return status['elapsed']

    def pilot(self, prior=None):
        previous=self.resume_mixed(prior) if prior else 0
        self.started=time.monotonic()-previous
        for phase,end,groups in phases():
            if prior and end<=2400:
                continue
            if prior:
                end+=previous-2400
            n=0
            while n<len(groups) or self.elapsed()<end-32:
                self.group(phase,groups[n%len(groups)])
                n+=1
                if self.elapsed()>end+180:
                    raise RuntimeError('pilot-overrun-'+phase)
            if end>self.elapsed():
                self.run.delay(end-self.elapsed())
        self.run.restored()
        verified = self.elapsed()
        gate(self.rows,verified)
        write(self.out/'pilot.json',dict(elapsed=verified,summary=summary(self.rows)))
        self.reliable=True
        self.status('pilot-complete')
        print('One-hour automation checks passed. Product failures:',sum(bool(r.get('failed')) for r in self.rows),flush=True)

    def resume_matrix(self, prior):
        """Replay the last unconfirmed batch, never credit its partial work."""
        require(re.fullmatch('[a-zA-Z0-9_-]{1,35}',prior),'invalid-checkpoint')
        root=self.run.lab.root/prior
        meta=json.loads((root/'manifest.json').read_bytes())
        now=json.loads((self.out/'manifest.json').read_bytes())
        check_resume_inputs(meta, now)
        state=json.loads((root/'status.json').read_bytes())
        require(state['state']=='stopped' and state['pilotVerified'] and
                state['reason'] in ('guest-input-mismatch','clean-control-failed','no-decoder-on-stop',
                                    'unclassified-stop','missing-fault')
                and meta['planned']==now['planned'] and meta['seed']==self.seed,'unsafe-checkpoint')
        records=[json.loads(r) for r in (root/'results.jsonl').read_text().splitlines()]
        require(len(records)==state['completed'],'incomplete-checkpoint')
        pilot,remaining=split_pilot(records)
        require(records[:len(pilot)]==pilot and pilot,'missing-pilot-evidence')
        evidence = json.loads((root/'pilot.json').read_bytes())
        checked_pilot(pilot, evidence, state['elapsed'])
        matrix=[r for r in remaining if r['phase'] in QUOTAS]
        interrupted=root/(state['tag']+'.events')
        cursor=0
        while cursor<len(matrix):
            phase,count,steps=next(pending(self.seed,self.totals))
            for step in steps:
                if cursor==len(matrix):
                    # A timed reopen can finish before there is a decoder.
                    # Count that failure against its scheduled pair only
                    # after reconciling the previous close and the new SSH.
                    require(state['reason']=='no-decoder-on-stop' and state['phase']==phase=='recovery'
                            and dict(self.totals)==state['overnightScenarios'] and step.delay
                            and matrix[-1]['mode']=='standardVirtual' and not matrix[-1].get('failed'),
                            'incomplete-group')
                    events=[line.split()[1:] for line in interrupted.read_text().splitlines()]
                    previous=(root/(matrix[-1]['tag']+'.events')).read_text().splitlines()[-1].split()
                    require(previous[2]=='done' and events[-1][1:]==['failure','open'],'invalid-timing')
                    samples=[tuple(map(int,line.split())) for line in (root/'positions').read_text().splitlines()]
                    radio='\n'.join(line for line in (root/'relay.log').read_text().splitlines()
                                    if line.startswith(('open ','closed ')) and int(line.split()[2])>=int(events[0][0]))
                    require(restored_after_close(samples,radio),
                            'previous-layout-not-restored')
                    stop=stopped_case(step,events,samples,radio)
                    require(stop.get('failed')=='video-startup','unverified-interruption')
                    stop.update(tag=state['tag'],phase=phase,started=matrix[-1]['end'],end=state['elapsed'],
                                requestMS=int(next(e[0] for e in events if e[1]=='start'))-int(previous[1]),
                                sshOpenMS=int(next(l.split()[2] for l in radio.splitlines() if l.startswith('open 22 ')))-int(previous[1]))
                    records.append(stop)
                    matrix.append(stop)
                    self.previous_clean_failure=True
                r=matrix[cursor]
                require(phase==r['phase'] and all(r[k]==v for k,v in dataclasses.asdict(step).items()),
                        'changed-matrix')
                cursor+=1
                if r.get('failed'):
                    break
            if r.get('failed') and count>1:
                count=min(count,r['finished']+1)
            if state['reason']=='clean-control-failed' and cursor==len(matrix):
                require(dict(self.totals)==state['overnightScenarios'] and r.get('failed')=='response'
                        and r['tag']==state['tag'] and count>1,'unverified-progress')
                events=[line.split()[1:] for line in interrupted.read_text().splitlines()]
                samples=[tuple(map(int,line.split())) for line in (root/'positions').read_text().splitlines()]
                radio=(root/'relay.log').read_text()
                require(restored_after_close(samples,radio),
                        'previous-layout-not-restored')
                check=stopped_case(step,events,samples,radio)
                require(confirmed_freeze(events) and check['finished']==r['finished'],'unconfirmed-freeze')
                self.previous_clean_failure=True
            self.totals[phase]+=count
        if state['reason']=='guest-input-mismatch':
            require(dict(self.totals)==state['overnightScenarios'],'unverified-progress')
            require(interrupted.is_file() and interrupted.read_text().rstrip().endswith(' done'),
                    'unconfirmed-teardown')
        if state['reason']=='missing-fault':
            phase,_,steps=next(pending(self.seed,self.totals))
            require(phase=='video' and dict(self.totals)==state['overnightScenarios'],
                    'unexpected-missing-fault')
            lines=interrupted.read_text().splitlines()
            radio=(root/'relay.log').read_text()
            require(streams_closed(radio) and lines[-1].endswith(' failure open')
                    and not any(' point ' in line for line in lines)
                    and any(' metrics protectedSetup ' in line for line in lines)
                    and ('fault '+steps[0].fault+' 0 0') in radio.splitlines()[-4:]
                    and any(' stage 130' in line for line in lines),'unconfirmed-teardown')
            records.append(dict(**dataclasses.asdict(steps[0]),phase='inconclusive',tag=state['tag'],
                                failed='unconfirmed-injection',stage=130,points=0,
                                started=records[-1]['end'],end=state['elapsed']))
            self.previous_clean_failure=True
        if state['reason']=='unclassified-stop':
            phase,_,steps=next(pending(self.seed,self.totals))
            require(phase=='recovery' and len(steps)==2 and steps[0].mode=='standardVirtual'
                    and dict(self.totals)==state['overnightScenarios'],'incomplete-relaunch')
            events=[line.split()[1:] for line in interrupted.read_text().splitlines()]
            samples=[tuple(map(int,line.split())) for line in (root/'positions').read_text().splitlines()]
            radio='\n'.join(line for line in (root/'relay.log').read_text().splitlines()
                            if line.startswith(('open ','closed ')) and int(line.split()[2])>=int(events[0][0]))
            require(restored_after_close(samples,radio),
                    'previous-layout-not-restored')
            stop=stopped_case(steps[0],events,samples,radio)
            require(stop['failed']=='interrupted-standard','unverified-interruption')
            records.append(dict(**stop,phase='setup-failure',tag=state['tag'],
                                started=records[-1]['end'],end=state['elapsed']))
            self.previous_clean_failure=True
        self.rows=records
        with (self.out/'results.jsonl').open('x') as results:
            for r in records:
                print(json.dumps(r),file=results)
        write(self.out/'pilot.json',evidence)
        write(self.out/'checkpoint.json',dict(prior=prior,interruption=state['tag'],
                                             completed=dict(self.totals)))
        self.started=time.monotonic()-state['elapsed']
        self.reliable=True

    def overnight(self):
        require(self.reliable, 'pilot-required')
        for phase,count,cases in pending(self.seed,self.totals):
            while count:
                if self.previous_clean_failure:
                    # Confirm a usable fresh, independently owned desktop
                    # before the next group. Do not count this as a retry.
                    self.group('health',(Case('cold'),))
                try:
                    self.group(phase,cases)
                except RuntimeError as exc:
                    if str(exc)!='missing-fault' or phase!='video':
                        raise
                    # Never count a delayed packet that the relay could
                    # not release before teardown. Keep the first trace.
                    self.run.restored()
                    log=self.out/(self.current+'.events')
                    log.rename(self.out/(self.current+'-unconfirmed.events'))
                    self.group('health',(Case('cold'),))
                    self.group(phase,cases)
                outcome=self.rows[-1]
                if len(cases)>1 and outcome['mode']==cases[0].mode:
                    # A failed prerequisite cannot count as a timed reopen.
                    require(outcome.get('failed'),'incomplete-relaunch')
                    self.group('health',(Case('cold'),))
                    self.group(phase,cases)
                    outcome=self.rows[-1]
                    require(outcome['mode']==cases[-1].mode,'repeated-setup-failure')
                observed=count
                if outcome.get('failed') and count>1:
                    observed=min(count,outcome['finished']+1)
                self.totals[phase]+=observed
                count-=observed
                if count:
                    cases=(dataclasses.replace(cases[0],count=count),)
        require(self.totals==QUOTAS, 'incomplete-matrix')
        self.group('endurance',(Case('soak',seconds=self.endurance_seconds),))
        self.run.restored()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lab',type=Path)
    parser.add_argument('name')
    parser.add_argument('--seed',type=int,default=255)
    parser.add_argument('--then-overnight',action='store_true')
    parser.add_argument('--startup-only',action='store_true')
    parser.add_argument('--stop-on-failure',action='store_true')
    parser.add_argument('--endurance-hours',type=int,choices=(1,8),default=8)
    parser.add_argument('--resume-mixed',help='Validated prior pilot interrupted by silent SSH replacement')
    parser.add_argument('--resume-matrix',help='Replay a completed but unconfirmed input batch')
    args=parser.parse_args()
    require(not args.startup_only or not (args.then_overnight or args.resume_mixed or args.resume_matrix),
            'incompatible-startup')
    require(re.fullmatch('[a-zA-Z0-9_-]{1,35}',args.name),'invalid-run')
    lab=Lab(args.lab)
    driver=Driver(lab,lab.root/args.name)
    suite=Suite(driver,args.seed)
    suite.startup_only=args.startup_only
    suite.strict=args.stop_on_failure
    suite.endurance_seconds=args.endurance_hours*3600
    src=Path(__file__).parent
    write(driver.output/'manifest.json',dict(seed=args.seed,overnight=args.then_overnight,build=driver.build,
        startupOnly=args.startup_only,strict=suite.strict or args.startup_only,enduranceSeconds=suite.endurance_seconds,
        sources={p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in src.iterdir() if p.is_file()},
        planned=([(phase,1,[dataclasses.asdict(case)]) for phase,case in starts()] if args.startup_only else
                 [(phase,count,list(map(dataclasses.asdict,cases))) for phase,count,cases in overnight(args.seed)])))
    def stop(*_):
        raise RuntimeError('operator-stop')
    signal.signal(signal.SIGTERM,stop)
    try:
        suite.status('starting')
        driver.start()
        if args.startup_only:
            suite.startup()
        elif args.resume_matrix:
            require(args.then_overnight and not args.resume_mixed,'incompatible-resume')
            suite.resume_matrix(args.resume_matrix)
        else:
            suite.pilot(args.resume_mixed)
        if args.then_overnight:
            suite.overnight()
    except BaseException as e:
        reason=str(e) if isinstance(e,RuntimeError) else type(e).__name__
        suite.status('stopped',reason)
        raise
    finally:
        driver.close()
    suite.status('complete')


if __name__=='__main__':
    main()
