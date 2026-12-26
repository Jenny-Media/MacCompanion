"""Classify both sides of a generated-video trial. Never count a retry as a resume."""
import argparse
import csv
import re
import sys
from pathlib import Path

DURATIONS = (30, 60, 180, 300)


def check(ok, message):
    if not ok:
        raise ValueError(message)


def rows(lines, name):
    return [line.split()[1:] for line in lines if line.split()[1:2] == [name]]


def only(lines, name, prefix=None):
    entries = [r for r in rows(lines, name) if prefix is None or r[1:2] == [prefix]]
    check(len(entries) == 1, f'Expected one {name} {prefix or ""}, found {len(entries)}')
    return entries[0]


def values(row):
    return dict(field.split('=', 1) for field in row if '=' in field)


def trial(folder, name, behavior='pause'):
    check(re.fullmatch(r'[VM][ynr](30|60|180|300)', name), 'Unknown case')
    wanted = int(name[2:])
    pip = name[1] != 'n'
    check(behavior in ('pause', 'stream', 'drop') and (not pip or behavior == 'pause'),
          'Unexpected sender behavior')
    events = (folder / (name + '.log')).read_text().splitlines()
    peer = (folder / (name + '.stream')).read_text().splitlines()
    first = values(only(events, 'initial'))
    ready = values(only(events, 'ready'))
    back = values(only(events, 'return'))
    fresh = values(only(events, 'fresh'))
    before, after = [values(only(events, 'sample', k)) for k in ('leave', 'return')]
    initial, final = [values(only(events, 'render', k)) for k in ('leave', 'return')]
    delay = int(back['elapsed'])
    connections = int(fresh['connections'])
    frames = int(back['backgroundFrames'])
    check(delay >= wanted * 1000, 'Returned before the requested interval')
    check(first['mirror'] == str(name[0] == 'M').lower(), 'Wrong dimensions')
    check(ready['enabled'] == str(pip).lower(), 'Wrong preference')
    if name[1] == 'r':
        check(first['enabled'] == 'true' and not rows(events, 'preference'), 'Opt-in did not persist')
    check(len(rows(events, 'background')) == 1, 'Expected exactly one switch')
    check(not any(rows(events, x) for x in ('stopped', 'unsupported', 'pipFailed', 'audioSessionFailed')),
          'Playback failed or stopped')
    check(int(fresh['count']) > int(after['enqueued']), 'No fresh sample')
    check(int(fresh['ms']) <= 5000, 'Slow recovery')
    check(len(rows(peer, 'open')) == len(rows(events, 'connected')) == connections ==
          (2 if behavior == 'drop' else 1), 'Unexpected control connection count')
    check(len(rows(events, 'replace')) == connections - 1, 'Unexpected retry count')
    check(len(rows(events, 'freshGeneration')) == 2, 'Missing sender generation')
    check([x[2] for x in rows(peer, 'profile')] == [name[0]] * connections, 'Stream profile mismatch')
    epochs = rows(peer, 'resume')
    check(len(epochs) == 2 and epochs[0][1:3] == ['1', '1']
          and epochs[1][1:3] == [str(connections), '2'], 'Missing fresh stream after return')
    rendered = int(final['total']) - int(initial['total'])
    dropped = int(final['dropped']) - int(initial['dropped'])
    check(dropped >= 0, 'Renderer statistics reset')
    if pip:
        check(len(rows(events, 'pipStarted')) == 1 and back['starts'] == '1', 'No automatic PiP')
        check(not rows(peer, 'paused'), 'Unexpected pause during PiP')
        check(min(frames, rendered - dropped) >= wanted * 8 and int(back['maxGap']) <= 1500,
              'Live playback stalled')
        traffic = int(epochs[1][3]) - int(epochs[0][3])
        check(traffic > 0, 'No stream')
    else:
        check(not rows(events, 'pipStarted') and back['starts'] == '0', 'Unexpected PiP')
        check(frames == 0 and before['enqueued'] == after['enqueued'], 'Unexpected background samples')
        only(events, 'pauseRequested')
        marker = only(peer, {'pause': 'paused', 'stream': 'continuing', 'drop': 'disconnected'}[behavior])
        traffic = int(epochs[1][3]) - int(marker[2])
        check(traffic > 0 if behavior == 'stream' else traffic == 0, 'Unexpected UDP traffic')
    return dict(profile='640x480' if name[0] == 'M' else '640x400', pip=pip, sender=behavior,
                requested_s=wanted, observed_ms=delay, control_connections=connections,
                background_frames=frames, longest_gap_ms=int(back['maxGap']) if pip else '',
                renderer_delta=rendered, dropped_delta=dropped, first_new_sample_ms=int(fresh['ms']),
                process_cpu_ms=int(after['cpuMS']) - int(before['cpuMS']),
                udp_bytes_before_return=int(epochs[1][3]), udp_bytes_after_pause='' if pip else traffic)


def report(folder, behavior='pause'):
    cases = sorted(folder.glob('*.log'))
    results = [trial(folder, path.stem, behavior) for path in cases]
    actual = {(x['profile'], x['pip'], x['requested_s']) for x in results}
    required = {(size, pip, d) for size in ('640x400', '640x480')
                for pip in (True, False) for d in DURATIONS}
    check(len(actual) == len(results) and actual == required, 'Incomplete or duplicate time matrix')
    out = csv.DictWriter(sys.stdout, fieldnames=results[0].keys())
    out.writeheader()
    out.writerows(results)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder', type=Path)
    report(parser.parse_args().folder)
