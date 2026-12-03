"""Rotate methods inside each process and summarize five fresh processes."""

import csv
from collections import defaultdict
import io
import os
from pathlib import Path
from statistics import median
import subprocess
import sys

results = defaultdict(list)
root = Path(__file__).parent
out = Path("dist/objects/timings.csv")
header = [
    "runtime",
    "payload_bytes",
    "plain_json_us",
    "validate_then_plain_us",
    "typed_us",
]
with out.open("w") as f:
    rows = csv.writer(f, lineterminator="\n")
    rows.writerow(["trial", *header])
    for trial in range(1, 6):
        for cmd in (
            [sys.executable, root / "time.py"],
            [os.environ["NODE"], root / "time.cjs"],
        ):
            raw = subprocess.check_output(cmd, text=True)
            for runtime, size, plain, checked, typed in csv.reader(io.StringIO(raw)):
                rows.writerow([trial, runtime, size, plain, checked, typed])
                results[runtime, int(size)].append(
                    [float(plain), float(checked), float(typed)]
                )

print("Per-process results saved to", out)
print(",".join(header))
for (runtime, size), times in sorted(results.items()):
    print(runtime, size, *(f"{median(t):.2f}" for t in zip(*times)), sep=",")
