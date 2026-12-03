"""Exercise the compiled event models on the pinned crate's own fixtures."""

import gzip
import json
from pathlib import Path
from catalog import source

from aws_events import parse_event, validate

fixtures = source() / "fixtures"
pairs = dict(
    line.split() for line in Path("events/tests/fixtures.tsv").read_text().splitlines()
)
assert set(pairs) == {p.name for p in fixtures.glob("*.json")}
context = Path("json/tests/context.json").read_bytes()
for filename, model in pairs.items():
    raw = (fixtures / filename).read_bytes()
    event = parse_event(model, raw, context)
    assert event["payload"] == json.loads(raw), filename
    assert event["context"]["identity"]["identityPoolId"] == "pool"

extra = {
    "chime_bot::ChimeBotEvent": {
        "Sender": {},
        "Discussion": {},
        "EventTimestamp": "2024-01-01T00:00:00Z",
    },
    "iam::IamPolicyDocument": {
        "Statement": [{"Effect": "Allow", "Resource": "x", "Action": "test"}]
    },
    "iot_deprecated::IoTCustomAuthorizerRequest": {"token": "test"},
    "lambda_function_urls::LambdaFunctionUrlRequest": {
        "requestContext": {"timeEpoch": 0, "http": {"method": "GET"}},
        "isBase64Encoded": False,
    },
    "streams::SqsEventResponse": {"batchItemFailures": []},
}
for model, data in extra.items():
    validate(model, json.dumps(data).encode())
models = Path("events/models.txt").read_text().splitlines()


def families(names):
    return {n.split("::")[0] for n in names}


assert families(models) == families(pairs.values()) | families(extra)

# All registry entries must route to a decoder, even those without a fixture.
for name in models:
    try:
        validate(name, b"")
    except ValueError:
        pass
    else:
        raise AssertionError(name)
for name, data, failure in [
    ("sqs::SqsEvent", b"{}", ValueError),
    ("sqs::SqsEvent", b'{"Records":"bad"}', ValueError),
    ("sqs::SqsEvent", b'{"Records":[]}{}', ValueError),
    ("sqs::Unknown", b"{}", KeyError),
    ("durable::Invocation", b'{"CheckpointToken":42}', ValueError),
]:
    try:
        validate(name, data)
    except failure:
        pass
    else:
        raise AssertionError(name)
for i in range(9):
    raw = gzip.decompress(Path(f"results/all/fixtures/{i}.in.gz").read_bytes())
    payload = parse_event("durable::Invocation", raw, context)["payload"]
    assert payload == json.loads(raw)
    assert len(payload["InitialExecutionState"]["Operations"]) == 5 * i + 1
validate(
    "durable::Invocation",
    b'{"DurableExecutionArn":"test","CheckpointToken":"X","InitialExecutionState":{"NextMarker":"next"}}',
)
print(
    f"{len(models)} models, {len(families(models))} modules, {len(pairs)} upstream fixtures, 9 durable invocations"
)
