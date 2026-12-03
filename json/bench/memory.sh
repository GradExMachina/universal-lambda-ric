#!/bin/sh
set -eu
mkdir -p dist/fixtures
export STEP_KIB=176 STEPS_PER_WAIT=4 MEMORY_CASE=durable ROUNDS=6 FADEWS_COMPARE_PARSERS=1
"${NODE:-node}" benchmarks/node/memory.mjs > dist/node-memory.jsonl
py=${PYTHON:-python3}
"$py" benchmarks/python/compare.py --trial "$PWD/dist/json" capture "$PWD/dist/fixtures" >/dev/null
for parser in host serde serde host host serde serde host host serde serde host; do
    FADEWS_DECODER="$parser" "$py" benchmarks/python/compare.py --trial "$PWD/dist/json" replay-memory "$PWD/dist/fixtures" > dist/sample-memory.json
    python3 -c 'import json,sys; print(json.dumps(dict(name=sys.argv[1], **json.load(open("dist/sample-memory.json")))))' "$parser"
done > dist/python-memory.jsonl
