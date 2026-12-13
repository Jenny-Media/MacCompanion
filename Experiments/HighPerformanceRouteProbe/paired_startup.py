"""Summarize de-identified paired launch measurements outside the application."""
import argparse
import csv
import json
from pathlib import Path
from statistics import median

COLUMNS = ("scenario", "first", "standard_ms", "automatic_ms", "restored")
SCENARIOS = ("unsupported", "udp_unavailable")


def summarize(rows):
    groups = {name: [] for name in SCENARIOS}
    for n, row in enumerate(rows, start=2):
        if len(row) != len(COLUMNS):
            raise ValueError(f"Wrong column count on line {n}")
        scenario, first, standard, automatic, restored = row
        if (scenario not in groups or first not in ("standard", "automatic")
                or restored not in ("yes", "no", "unknown")):
            raise ValueError(f"Unrecognized category on line {n}")
        for value in (standard, automatic):
            if value != "failed" and not (value.isascii() and value.isdecimal() and int(value) > 0):
                raise ValueError(f"Invalid duration on line {n}")
        groups[scenario].append((first, standard, automatic, restored))

    results = {}
    for scenario, pairs in groups.items():
        # Subtract within each pair before sorting. Failed launches stay in
        # the counts and disqualify the series regardless of observed p95.
        differences = sorted(int(a) - int(s) for _, s, a, _ in pairs if "failed" not in (s, a))
        p95 = differences[(95 * len(differences) - 1) // 100] if differences else None
        alternating = all(a[0] != b[0] for a, b in zip(pairs, pairs[1:]))
        unconfirmed = sum(restored != "yes" for _, _, _, restored in pairs)
        results[scenario] = {
            "pairs": len(pairs), "complete": len(differences),
            "standardFailures": sum(s == "failed" for _, s, _, _ in pairs),
            "automaticFailures": sum(a == "failed" for _, _, a, _ in pairs),
            "restorationFailedOrUnknown": unconfirmed,
            "alternatingOrder": alternating if len(pairs) >= 2 else None,
            "medianAddedMS": median(differences) if differences else None,
            "p95AddedMS": p95,
            "meetsTimingAndRecoveryTarget": (
                len(pairs) == len(differences) >= 20 and not unconfirmed and alternating and p95 < 2000
            ),
        }
    return results


def read(path):
    with path.open(encoding="utf-8", newline="") as stream:
        rows = csv.reader(stream, strict=True)
        if tuple(next(rows, [])) != COLUMNS:
            raise ValueError("Expected " + ",".join(COLUMNS))
        return summarize(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv_path", type=Path)
    try:
        report = read(parser.parse_args().csv_path)
    except (csv.Error, OSError, ValueError) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2))
    if not all(row["meetsTimingAndRecoveryTarget"] for row in report.values()):
        raise SystemExit(1)
