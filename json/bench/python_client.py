import json
from pathlib import Path
import sys
import time

import simplejson
import runtime_client

path, mode = sys.argv[1:]
body = Path(path).read_bytes()
decode = {
    "serde": runtime_client.parse_json,
    "builtin": simplejson.loads,
    "stdlib": json.loads,
}[mode]
ns = []
for i in range(-5, 20):
    t = time.perf_counter_ns()
    obj = decode(body)
    elapsed = time.perf_counter_ns() - t
    if i >= 0:
        ns.append(elapsed)
    if i == 19:
        assert obj == simplejson.loads(body)
    del obj
print(json.dumps(ns))
