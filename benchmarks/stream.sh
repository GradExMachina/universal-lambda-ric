#!/usr/bin/env bash
# Binary echo and incremental response timing on the shared clients and Zig.
set -euo pipefail
cd "$(dirname "$0")/.."
py=${PYTHON:-python3}
out=${OUT:-dist/binary}
mkdir -p "$out"
if [[ ${SKIP_BUILD:-0} != 1 ]]; then
    bash benchmarks/seven/build.sh
    make swift r dart dotnet zig
    julia --startup-file=no --project=bindings/julia -e 'using Pkg; Pkg.instantiate()'
fi
pin=()
if [[ -n ${SERVER_CPU:-} ]]; then pin=(taskset -c "$SERVER_CPU"); fi
EXPANDED=1 "${pin[@]}" "$py" benchmarks/seven/run.py "$@" > "$out/samples.jsonl.tmp"
"$py" benchmarks/seven/report.py "$out/samples.jsonl.tmp" > "$out/summary.csv.tmp"
mv "$out/samples.jsonl.tmp" "$out/samples.jsonl"
mv "$out/summary.csv.tmp" "$out/summary.csv"
cat "$out/summary.csv"
