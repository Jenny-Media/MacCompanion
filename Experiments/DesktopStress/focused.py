"""Repeat the three affected workloads or run a separate timed mixed check."""
import argparse
import json
from pathlib import Path
import time

from driver import Case, Driver
from lab import Lab, require


def targeted():
    # Match the original batch shapes, including the eighth switch in
    # 0149, second replacement in 0699 and initial open in 0727.
    return (Case('modes', 10), Case('ssh', 2), Case('mixed', 4))


def mixed():
    return (*targeted(), Case('resize', 5), Case('standardMirror'),
            Case('standardVirtual', 2), Case('address'), Case('cancel'),
            Case('soak', fault='rate20', seconds=15), Case('coldMirror'))


def run(driver, timed, rounds=1, clock=time.monotonic):
    cases = mixed() if timed else targeted()
    try:
        driver.start()
        start = clock()
        index = 0
        with (driver.output / 'results.jsonl').open('x') as rows:
            while True:
                case = cases[index % len(cases)]
                tag = f'{index + 1:04d}-{case.mode}'
                row = driver.run(tag, case)
                driver.restored()
                index += 1
                elapsed = clock() - start
                rows.write(json.dumps(dict(row, tag=tag, elapsed=elapsed, restored=True)) + '\n')
                rows.flush()
                require(not row.get('failed'), 'workload-failed')
                if (elapsed >= 1800 if timed else index == rounds * len(cases)):
                    break
        require(index >= len(cases), 'incomplete-workload-coverage')
        print(f'Complete: {index} launches, {elapsed:.1f} seconds', flush=True)
    finally:
        driver.close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lab', type=Path)
    parser.add_argument('name')
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--mixed30', action='store_true')
    group.add_argument('--rounds', type=int, choices=range(1, 31), default=1)
    args = parser.parse_args()
    require(args.name.isascii() and args.name.replace('-', '').isalnum(), 'invalid-run-name')
    lab = Lab(args.lab)
    run(Driver(lab, lab.root / args.name), args.mixed30, args.rounds)
