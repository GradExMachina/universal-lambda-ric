#!/bin/sh
set -eu
export STEP_KIB=176 STEPS_PER_WAIT=4 RUNS=3
for parser in host serde serde host host serde serde host; do
    "${NODE:-node}" benchmarks/node/durable.mjs "$parser"
done > dist/node-workflow.jsonl
for parser in host serde serde host host serde serde host; do
    FADEWS_DECODER="$parser" "${PYTHON:-python3}" benchmarks/python/compare.py --trial "$PWD/dist/json" inline "$PWD/dist/fixtures" > dist/sample.json
    python3 -c 'import json,sys; print(json.dumps({sys.argv[1]: json.load(open("dist/sample.json"))}))' "$parser"
done > dist/python-workflow.jsonl
