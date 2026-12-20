"""Render aggregate campaign evidence. Do not copy logs, identifiers or routes."""
import argparse
import collections
import json
from pathlib import Path
import re
import time

from suite import QUOTAS, STARTS, split_pilot, stats, summary


def matrix_results(records,counts):
    # One timed reopen consumes two launches. Size / mode batches contain
    # multiple actions. Do not combine launch and scenario denominators.
    table=[]
    _,records=split_pilot(records)
    labels=dict(modes='Mirror ↔ Virtual',resize='Desktop size',recovery='Relaunch and cancellation',
                video='Impaired video',startup='SSH, address and fallback',mixed='Size change during transfer')
    for phase,quota in QUOTAS.items():
        completed=counts.get(phase,0)
        failed=sum(1 for row in records if row['phase']==phase and row.get('failed'))
        table.append((labels[phase],completed,quota,max(0,completed-failed),failed))
    return table


def render(path):
    status=json.loads((path/'status.json').read_bytes())
    items=path/'results.jsonl'
    records=[]
    if items.is_file():
        for line in items.read_bytes().splitlines(keepends=True):
            if line.endswith(b'\n'):
                records.append(json.loads(line))
    reason=status.get('reason')
    reason=reason if reason and re.fullmatch(r'[\w -]{1,65}',reason) else None
    rows=['# Mac Companion · Physical desktop stress test','',
          f'**{status["state"].capitalize()}** · {status["phase"]} · seed {status["seed"]} · '
          f'{status["elapsed"]/60:.1f} minutes at last checkpoint','',
          'USB-controlled iPhone 17 Pro Max with an isolated QA viewer and a macOS guest. '
          'The phone streams over a restricted Wi-Fi relay. Measurements use synthetic content.','']
    if reason:
        rows.extend([f'Stopped at {status["tag"]} ({reason}). The interrupted batch is incomplete.',''])
    good=[r for r in records if not r.get('failed')]
    failed=len(records)-len(good)
    quota=sum(status['overnightScenarios'].values())
    if status.get('startupOnly'):
        rows += [f'**{len(good)} passed · {failed} failed · {len(records)} of 100 startup cases recorded**','',
                 '| Start | Passed | Planned | Desktop ready ms, median / p95 / max |',
                 '| --- | ---: | ---: | --- |']
        for phase, count in STARTS.items():
            times=stats([r['opened'] for r in good if r['phase']==phase])
            metric=' / '.join(str(times[k]) for k in ('median','p95','worst')) if times else '—'
            rows.append(f'| {phase} | {times.get("n",0)} | {count} | {metric} |')
        rows.append('')
    else:
        rows += [f'**{len(good)} successful launches · {failed} failed launches · {quota} of 1,000 scheduled matrix cases recorded**','',
                 f'Pilot gate {"passed" if status["pilotVerified"] else "pending"}. '
                 'This gate checks the automation. Any failed recovery remains a product failure.','']
    if quota:
        rows+=['## Overnight scenarios','',
               '| Workload | Completed | Scheduled | Passed | Failed |','| --- | ---: | ---: | ---: | ---: |']
        for name,n,goal,passed,bad in matrix_results(records,status['overnightScenarios']):
            rows.append(f'| {name} | {n} | {goal} | {passed} | {bad} |')
        rows+=['','The matrix excludes pilot launches, extra health checks, interrupted prerequisites and '
               'unconfirmed injections. Each of those is recorded separately. One timed reopen includes '
               'both the setup session and the relaunch.','']
    rows+=['| Verified in successful launches | Count |','| --- | ---: |']
    for label,key in [('High Performance switches','switches'),('Size changes','sizes'),
                      ('Forced Standard fallbacks','fallbacks'),('Fresh SSH recoveries','fresh'),
                      ('Checked downloads and remote commands','transfers'),('Pointer and picture responses','points')]:
        rows.append(f'| {label} | {sum(r[key] for r in good)} |')
    rows += ['','## Workloads','',
             'Each row counts launches, which can include multiple operations. Response times measure the phone’s software observation of updated pixels after pointer input. Failed cases are excluded from latency percentiles.','',
             '| Phase | Workload | Fault | Attempts | Failures | Response ms, median / p95 / max | Peak MiB |',
             '| --- | --- | --- | ---: | ---: | ---: | ---: |']
    for row in summary(records):
        s=row['responseMS']
        metric=' / '.join(str(s[k]) for k in ('median','p95','worst')) if s else '—'
        rows.append(f'| {row["phase"]} | {row["mode"]} | {row["fault"]} | {row["runs"]} | {row["failures"]} | {metric} | {row["peakMiB"] or "—"} |')
    restarts=collections.defaultdict(list)
    for r in records:
        if r.get('delay'):
            restarts[r['other'],r['delay']].append(r)
    if restarts:
        rows += ['','## Relaunch timing','',
                 'Times run from observed close. A one-second target can be exceeded by USB launch overhead.',
                 '', '| Record | Target s | Count | Stage 149 | Median request ms | Median first SSH ms |',
                 '| --- | ---: | ---: | ---: | ---: | ---: |']
        for (other,d),group in sorted(restarts.items()):
            median=lambda key: stats([r[key] for r in group])['median']
            conflicts=sum(r.get('stage')==149 for r in group)
            rows.append(f'| {"Other" if other else "Same"} | {d} | {len(group)} | {conflicts} | {median("requestMS")} | {median("sshOpenMS")} |')
    classified=collections.Counter((r['phase'],r['failed'],r.get('stage',-1)) for r in records if r.get('failed'))
    if classified:
        rows+=['','## Interrupted launches','','| Phase | Reason | Stage | Count |','| --- | --- | --- | ---: |']
        for (phase,reason,stage),count in sorted(classified.items()):
            rows.append(f'| {phase} | {reason} | {stage if stage>0 else "—"} | {count} |')
    if status['phase']=='endurance':
        log=path/(status['tag']+'.events')
        if log.exists():
            samples=[line.split() for line in log.read_text().splitlines() if ' resources ' in line]
            if samples:
                rows += ['','## Endurance','',f'Target {status.get("enduranceSeconds",28800)//3600} h. {len(samples)} resource samples collected. '
                         f'Peak memory {max(int(s[4]) for s in samples)} MiB. Highest thermal state {max(int(s[3]) for s in samples)}.']
    rows += ['','The device exercises the viewer’s display handlers. Physical rotation, folding, audio, real monitors and optical latency need independent verification.','']
    return '\n'.join(rows)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('campaign',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--watch',action='store_true')
    args=parser.parse_args()
    while True:
        state=json.loads((args.campaign/'status.json').read_bytes())['state']
        tmp=args.output.with_suffix('.tmp')
        tmp.write_text(render(args.campaign))
        tmp.replace(args.output)
        if not args.watch or state in ('complete','stopped'):
            break
        time.sleep(20)


if __name__=='__main__':
    main()
