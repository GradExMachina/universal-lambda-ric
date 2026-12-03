"""Summarize warm medians and empirical p95. Memory is process VmHWM in MiB."""

import csv
import json
from math import ceil
from pathlib import Path
from statistics import median
import sys

rows = [json.loads(s) for s in Path(sys.argv[1]).read_text().splitlines()]
assert len(rows) == 6 * 34
writer = csv.writer(sys.stdout)
writer.writerow(
    [
        "runtime",
        "parser",
        "replay_ms",
        "replay_p95_ms",
        "peak_first_MiB",
        "peak_seven_MiB",
        "initial_MiB",
        "launch_ms",
        "final_ms",
        "final_p95_ms",
        "objects_ms",
        "objects_p95_ms",
        "context_us",
        "context_p95_us",
    ]
)


def values(ns, divisor=1e6):
    return [
        round(v / divisor, 3)
        for v in (median(ns), sorted(ns)[ceil(len(ns) * 0.95) - 1])
    ]


for name, parser in sorted({(r["client"], r["parser"]) for r in rows}):
    subset = [r for r in rows if (r["client"], r["parser"]) == (name, parser)]
    runs = [r for r in subset if r["case"] == "replay"]
    assert len(runs) == 6 and all(len(r["invocation_ns"]) == 7 for r in runs)
    times = [sum(w) for r in runs for w in r["invocation_ns"][r["warmup"] :]]
    assert len(times) == 30
    row = [name, parser, *values(times)]
    for i in (0, -1):
        row.append(round(median(r["replay_mib"][i]["VmHWM"] for r in runs), 2))
    row.extend(
        [
            round(median(r["initial_mib"]["VmHWM"] for r in runs), 2),
            round(median(r["launch_ns"] for r in runs) / 1e6, 2),
        ]
    )
    for case in ("final", "objects", "context"):
        if name in ("Node", "Python") and parser == "host" and case == "context":
            row.extend(["", ""])
            continue
        ns = [v for r in subset if r["case"] == case for v in r["ns"][r["warmup"] :]]
        assert len(ns) == (1800 if case == "context" else 120)
        row.extend(values(ns, 1e3 if case == "context" else 1e6))
    writer.writerow(row)
