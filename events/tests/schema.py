"""Confirm the generated wire hints accept the upstream and durable fixtures."""

import gzip
import json
from pathlib import Path

from jsonschema import Draft202012Validator
from catalog import source

fixtures = source() / "fixtures"
schema = json.loads(Path("dist/events/wire.schema.json").read_text())
Draft202012Validator.check_schema(schema)


def check(name, data):
    Draft202012Validator({"$ref": "#/$defs/" + name, **schema}).validate(
        json.loads(data)
    )


for line in Path("events/tests/fixtures.tsv").read_text().splitlines():
    file, name = line.split()
    check(name, (fixtures / file).read_bytes())
for i in range(9):
    check(
        "durable::Invocation",
        gzip.decompress(Path(f"results/all/fixtures/{i}.in.gz").read_bytes()),
    )
print("PASS generated wire hints")
