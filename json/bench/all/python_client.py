import json
import os
from pathlib import Path
import sys
import time
import runtime_client as c

if os.environ["PARSER"] == "serde":
    decode = c.parse_json
else:
    from simplejson import loads as decode


def total(d):
    ops = d["InitialExecutionState"]["Operations"]
    return len(ops) + sum(
        len(op["StepDetails"]["Result"]) for op in ops if "StepDetails" in op
    )


mode, count = sys.argv[1:3]
if mode == "replay":
    c.initialize_client("python")
    for _ in range(int(count)):
        body, h = c.next()
        result = str(total(decode(body))).encode()
        c.post_invocation_result(
            h["Lambda-Runtime-Aws-Request-Id"], result, "application/json", None
        )
        del body
else:
    data = Path(sys.argv[3]).read_bytes()
    samples = []
    for _ in range(int(count)):
        t = time.perf_counter_ns()
        if mode == "context":
            d = c.parse_event(b"null", data)
            samples.append(time.perf_counter_ns() - t)
            assert (
                d["context"]["identity"]["identityPoolId"] == "pool"
                and d["payload"] is None
            )
        else:
            d = decode(data)
            samples.append(time.perf_counter_ns() - t)
            if mode == "objects":
                assert d[9999]["id"] == 9999
            else:
                assert total(d) == 41 + 32 * 180226
        del d
    print(json.dumps(samples))
