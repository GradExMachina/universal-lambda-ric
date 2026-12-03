"""Paired diagnostic for .NET startup and replay with and without tiering."""

import json
import os
from pathlib import Path
import sys
from run import CLIENTS, fixtures, replay

records = fixtures(Path(sys.argv[1]))
pin = (
    ["taskset", "-c", os.environ["CLIENT_CPUS"]] if "CLIENT_CPUS" in os.environ else []
)
for r in range(6):
    for tiered in ([0, 1] if r % 2 else [1, 0]):
        result = replay(
            pin + CLIENTS[".NET"],
            dict(os.environ, DOTNET_TieredCompilation=str(tiered)),
            records,
            7,
        )
        print(json.dumps(dict(round=r, tiered=tiered, **result)), flush=True)
