"""Summarize warm timings and whole-process memory from the Node event comparison."""

import csv
import json
from collections import defaultdict
from statistics import median
import math
import sys

from .node_events import NATIVE_PATHS, PATHS, ROUNDS


def report(rows, out):
    groups = defaultdict(list)
    for r in rows:
        groups[r["model"], r["path"]].append(r)
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(
        [
            "model",
            "path",
            "processes",
            "warm_sequences",
            "nine_ms",
            "nine_p95_ms",
            "final_event_ms",
            "per_event_us",
            "launch_ms",
            "first_peak_mib",
            "last_peak_mib",
        ]
    )
    variants = NATIVE_PATHS if any(path == "upstream" for _, path in groups) else PATHS
    for model in ["durable::Invocation", "sqs::SqsEvent"]:
        for path in variants:
            group = groups.pop((model, path))
            assert sorted(r["round"] for r in group) == list(range(ROUNDS))
            for r in group:
                assert r["warmup"] == 2 and r["name"] == "Node"
                assert len(r["invocation_ns"]) == len(r["replay_mib"]) == 7
                assert all(len(seq) == 9 for seq in r["invocation_ns"])
            seqs = [seq for r in group for seq in r["invocation_ns"][2:]]
            summed = sorted(sum(seq) / 1e6 for seq in seqs)
            stats = [
                median(summed),
                summed[math.ceil(0.95 * len(summed)) - 1],
                median(seq[-1] for seq in seqs) / 1e6,
                median(t for seq in seqs for t in seq) / 1e3,
                median(r["launch_ns"] for r in group) / 1e6,
                median(r["replay_mib"][0]["VmHWM"] for r in group),
                median(r["replay_mib"][-1]["VmHWM"] for r in group),
            ]
            writer.writerow(
                [model, path, len(group), len(seqs), *(f"{v:.3f}" for v in stats)]
            )
    assert not groups


if __name__ == "__main__":
    with open(sys.argv[1]) as f:
        report(map(json.loads, f), sys.stdout)
