"""Report medians over workflows, summing the timings of all nine invocations."""

import csv
import json
from pathlib import Path
from statistics import median
import sys

folder = Path(sys.argv[1])
writer = csv.writer(sys.stdout)
writer.writerow(
    ["host", "parser", "workflows", "transport_json_ms", "active_ms", "peak_replay_MiB"]
)
for name in ("node", "python"):
    data = [
        json.loads(s)
        for s in (folder / (name + "-workflow.jsonl")).read_text().splitlines()
    ]
    memory = [
        json.loads(s)
        for s in (folder / (name + "-memory.jsonl")).read_text().splitlines()
    ]
    for parser in ("host", "serde"):
        if name == "node":
            workflows = [p["samples"] for p in data if p["name"] == parser]
            keys = ["transportMs", "activeMs"]
        else:
            workflows = [w for p in data for w in p.get(parser, [])]
            keys = ["transport_ms", "active_ms"]
        assert all(len(w) == 9 for w in workflows)
        writer.writerow(
            [
                name,
                parser,
                len(workflows),
                *(
                    round(median(sum(i[k] for i in w) for w in workflows), 1)
                    for k in keys
                ),
                round(median(s["peak"] for s in memory if s["name"] == parser), 1),
            ]
        )
