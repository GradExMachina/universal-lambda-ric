"""Materialize deterministic ten-message fixtures for both payload-only timers."""

import json
from pathlib import Path
import platform
from statistics import median
from time import perf_counter_ns

from aws_events import validate
from sqs import SqsEvent


def run(size):
    records = [
        {"messageId": str(i), "body": "x" * size, "attributes": {"SenderId": "sample"}}
        for i in range(10)
    ]
    b = json.dumps({"Records": records}, separators=(",", ":")).encode()
    Path(f"dist/objects/sqs-{size}.json").write_bytes(b)

    def plain():
        return len(json.loads(b)["Records"][9]["body"])

    def checked():
        validate("sqs::SqsEvent", b)
        return plain()

    def typed():
        return len(SqsEvent.parse(b).records[9].body)

    tests = [plain, checked, typed]
    times = [[], [], []]
    reps = 5 if size > 512 else 500
    for round_ in range(12):
        for offset in range(3):
            i = (round_ + offset) % 3
            start = perf_counter_ns()
            for _ in range(reps):
                if tests[i]() != size:
                    raise ValueError("wrong result")
            if round_ >= 3:
                times[i].append((perf_counter_ns() - start) / 1000 / reps)
    print(
        "Python " + platform.python_version(),
        len(b),
        *(f"{median(t):.2f}" for t in times),
        sep=",",
    )


for n in [512, 512 * 1024]:
    run(n)
