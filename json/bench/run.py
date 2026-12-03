"""Input is the final replay envelope from benchmarks/python/compare.py --trial ... capture."""

import json
import os
from pathlib import Path
import random
import subprocess
import sys

out = Path("dist/fixtures")
out.mkdir(parents=True, exist_ok=True)
durable = json.loads(Path(sys.argv[1]).read_bytes())
durable["CheckpointToken"] = "X" * len(durable["CheckpointToken"])
objects = [
    {"id": i, "key": "item", "ok": bool(i % 2), "value": i / 8} for i in range(10_000)
]
for case, data in [("durable", durable), ("objects", objects)]:
    (out / case).write_text(json.dumps(data, separators=(",", ":")))

env = dict(
    os.environ,
    AWS_LAMBDA_RUNTIME_API="127.0.0.1:9001",
    PYTHONPATH=str(Path("dist/json").resolve()),
)
clients = {
    "Node": [os.getenv("NODE", "node"), "json/bench/node.cjs"],
    "Python": [sys.executable, "json/bench/python_client.py"],
}
plan = [
    (name, mode, case)
    for name in clients
    for mode in ("serde", "builtin", "stdlib" if name == "Python" else "predecoded")
    for case in ("durable", "objects")
]
rng = random.Random(42)
for r in range(5):
    rng.shuffle(plan)
    for name, mode, case in plan:
        file = out / case
        ns = json.loads(subprocess.check_output([*clients[name], file, mode], env=env))
        print(
            json.dumps(
                dict(
                    name=name,
                    mode=mode,
                    case=case,
                    size=file.stat().st_size,
                    round=r,
                    ns=ns,
                )
            ),
            flush=True,
        )
