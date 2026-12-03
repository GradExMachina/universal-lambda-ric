"""Summarize durable workflow and replay measurements from the JSONL files."""

import json
from pathlib import Path
from statistics import median
import sys


def rows(file):
    return [
        json.loads(line) for line in (Path(sys.argv[1]) / file).read_text().splitlines()
    ]


def report(label, trials, timing_keys, state_key, peaks=()):
    assert all(len(trial) == 9 for trial in trials)
    totals = [
        median(sum(sample[k] for sample in trial) for trial in trials)
        for k in timing_keys
    ]
    state = median(trial[-1][state_key] for trial in trials)
    memory = f"{median(peaks):.1f}" if peaks else "—"
    print(
        f"{label:21} {len(trials):>4} {state:>12,.0f} {totals[0]:>11.1f} {totals[1]:>11.1f} {memory:>10}"
    )


print("Binding & case        runs  final bytes  trans+JSON   active ms   peak MiB")
for name in ("cpp", "rust"):
    report(
        "Node inline " + name,
        [r["samples"] for r in rows("node-durable.jsonl") if r["name"] == name],
        ["transportMs", "activeMs"],
        "stateBytes",
        [r["peak"] for r in rows("node-rss.jsonl") if r["name"] == name],
    )
    for case in ("small", "inline", "paged"):
        report(
            "Python " + case + " " + name,
            [
                trial
                for r in rows("py-durable.jsonl")
                if r["case"] == case
                for trial in r[name]
            ],
            ["transport_ms", "active_ms"],
            "state",
            [r[name]["peak"] for r in rows("py-rss.jsonl")] if case == "inline" else [],
        )
