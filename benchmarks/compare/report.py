"""Summarize checked replay records from benchmarks/compare/run.py."""

import csv
from collections import defaultdict
import json
import math
from statistics import median
import sys


def report(rows, out):
    groups = defaultdict(list)
    for row in rows:
        groups[row["name"], row["path"]].append(row)
    if not groups:
        raise ValueError("empty input")
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(
        [
            "host",
            "path",
            "processes",
            "warm_replays",
            "median_ms",
            "p95_ms",
            "launch_ms",
            "first_peak_mib",
            "last_peak_mib",
        ]
    )
    for key, group in sorted(groups.items()):
        warm = group[0]["warmup"]
        rounds = 6 if warm == 2 else 1
        if sorted(r["round"] for r in group) != list(range(rounds)):
            raise ValueError(f"incomplete rounds for {key}")
        times = []
        for r in group:
            assert r["warmup"] == warm
            assert len(r["invocation_ns"]) == len(r["replay_mib"]) == (7 if warm else 1)
            assert all(len(v) == 9 for v in r["invocation_ns"])
            times.extend(sum(v) / 1e6 for v in r["invocation_ns"][warm:])
        stats = [
            median(times),
            sorted(times)[math.ceil(len(times) * 0.95) - 1],
            median(r["launch_ns"] for r in group) / 1e6,
            median(r["replay_mib"][0]["VmHWM"] for r in group),
            median(r["replay_mib"][-1]["VmHWM"] for r in group),
        ]
        writer.writerow(
            [*key, rounds, len(times) if warm else 0, *(f"{v:.2f}" for v in stats)]
        )


if __name__ == "__main__":
    with open(sys.argv[1]) as f:
        report(map(json.loads, f), sys.stdout)
