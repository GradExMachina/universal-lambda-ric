import json
from statistics import median
from collections import defaultdict
import sys
import csv
from math import ceil

groups = defaultdict(list)
for s in open(sys.argv[1]):
    r = json.loads(s)
    groups[r["name"], r["case"], r["mode"], r["size"]].extend(r["ns"])
w = csv.writer(sys.stdout)
w.writerow(["host", "case", "parser", "bytes", "samples", "median_ms", "p95_ms"])
for key, times in sorted(groups.items()):
    w.writerow(
        [
            *key,
            len(times),
            round(median(times) / 1e6, 3),
            round(sorted(times)[ceil(0.95 * len(times)) - 1] / 1e6, 3),
        ]
    )
