import csv
import json
import sys
from statistics import median
from math import ceil

rows = [json.loads(s) for s in open(sys.argv[1])]
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(
    [
        "host",
        "case",
        "n",
        "p50_ms",
        "p95_ms",
        "first_ms",
        "peak_MiB",
        "peak_rise_MiB",
        "launch_ms",
    ]
)
for host in sorted(set(r["name"] for r in rows)):
    for case in ("small", "buffered", "stream"):
        procs = [r for r in rows if r["name"] == host and r["case"] == case]
        times = sorted(x / 1e6 for r in procs for x in r["total_ns"])
        first = [x / 1e6 for r in procs for x in r["first_chunk_ns"]]
        values = [
            median(times),
            times[ceil(0.95 * len(times)) - 1],
            median(first) if first else 0,
            median(r["end_mib"]["VmHWM"] for r in procs),
            median(r["end_mib"]["VmHWM"] - r["before_mib"]["VmHWM"] for r in procs),
            median(r["launch_ns"] for r in procs) / 1e6,
        ]
        writer.writerow([host, case, len(times), *(round(x, 4) for x in values)])
