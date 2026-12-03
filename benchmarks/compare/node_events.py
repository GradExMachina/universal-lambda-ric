"""Run from the root with python3 -m benchmarks.compare.node_events."""

import json
import os
import random

from .run import durable_records, trial

PATHS = ("fused", "fused-loaded", "plain", "loaded", "checked-direct", "validated")
ROUNDS = 24


def sqs_records(records):
    # Reuse the same Runtime API headers and request IDs for a 1 KiB message.
    result = []
    for i, (packet, _) in enumerate(records):
        data = {
            "Records": [{"messageId": str(i), "eventSource": "aws:sqs", "body": ""}]
        }
        n = 1024 - len(json.dumps(data))
        data["Records"][0]["body"] = "x" * n
        raw = json.dumps(data).encode()
        assert len(raw) == 1024
        headers = packet[: packet.index(b"Content-Length:")]
        result.append(
            (headers + b"Content-Length: 1024\r\n\r\n" + raw, str(n).encode())
        )
    return result


def main():
    records = durable_records()
    cases = {"durable::Invocation": records, "sqs::SqsEvent": sqs_records(records)}
    node = os.getenv("NODE", "node")
    rng = random.Random(64)
    for r in range(ROUNDS):
        # Balance each path's position in blocks of six rounds.
        offset = r % len(PATHS)
        if not offset:
            paths = rng.sample(PATHS, len(PATHS))
        for model in rng.sample(list(cases), len(cases)):
            for path in paths[offset:] + paths[:offset]:
                cmd = [node, "benchmarks/compare/node_events.cjs", model, path]
                record = trial("Node", path, cases[model], 7, command=cmd)
                record.update(round=r, warmup=2, model=model)
                print(json.dumps(record), flush=True)


if __name__ == "__main__":
    main()
