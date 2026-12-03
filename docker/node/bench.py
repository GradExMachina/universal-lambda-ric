"""Replay the durable fixtures with the actual AWS Node 24 bootstrap."""

import argparse
import itertools
import json
from pathlib import Path
import random
from statistics import median
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
MODES = ("stock", "legacy", "receiveJson")


def docker(*args):
    return subprocess.check_output(["docker", *args], cwd=ROOT, text=True).strip()


def measure(base):
    arch = docker("version", "--format", "{{.Server.Arch}}")
    platform = "linux/" + arch
    docker("pull", "--platform", platform, base)
    base = docker("image", "inspect", "--format", "{{index .RepoDigests 0}}", base)
    images = {"stock": base}
    for mode in MODES[1:]:
        images[mode] = "universal-ric-bench:" + mode + "-" + arch
        docker(
            "buildx", "build", "--platform", platform, "--provenance=false", "--load",
            "-f", "docker/node/Dockerfile", "--build-arg", "AWS_BASE=" + base,
            "--build-arg", "JSON_MODE=" + mode, "-t", images[mode], ".",
        )

    orders = list(itertools.permutations(MODES)) * 2
    random.Random(64).shuffle(orders)
    for i, order in enumerate(orders):
        for mode in order:
            row = json.loads(docker(
                "run", "--rm", "--platform", platform, "--network", "none",
                "--read-only", "--user", "10001:10001", "--tmpfs", "/tmp",
                "-v", f"{ROOT}/docker/node/bench.js:/var/task/bench.js:ro",
                "-v", f"{ROOT}/results/all/fixtures:/fixtures:ro",
                "--entrypoint", "node", images[mode], "/var/task/bench.js", mode,
            ))
            row.update(round=i, base=base)
            row["ms"] = [round(x, 6) for x in row["ms"]]
            print(json.dumps(row), flush=True)


def report(rows):
    assert len(rows) == 36
    assert len({(r["base"], r["arch"], r["node"]) for r in rows}) == 1
    print("| AWS Node 24 image | Nine events, ms | Final event, ms | Peak RSS, MiB |")
    print("|---|---:|---:|---:|")
    for mode in MODES:
        runs = [r for r in rows if r["mode"] == mode]
        assert sorted(r["round"] for r in runs) == list(range(12))
        assert all(len(r["ms"]) == 63 for r in runs)
        peak = median(r["peakKiB"] / 1024 for r in runs)
        warm = [r["ms"][i:i+9] for r in runs for i in range(18, 63, 9)]
        elapsed = median(sum(w) for w in warm)
        last = median(w[-1] for w in warm)
        print(f"| {mode} | {elapsed:.2f} | {last:.2f} | {peak:.1f} |")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="public.ecr.aws/lambda/nodejs:24")
    parser.add_argument("--report", action="store_true", help="Summarize JSON lines from stdin.")
    args = parser.parse_args()
    if args.report:
        report([json.loads(line) for line in sys.stdin])
    else:
        measure(args.base)
