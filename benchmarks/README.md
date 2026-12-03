# Durable SDK workflow benchmark

For the cross-runtime comparison of recorded events, use [the replay script](compare/README.md). For incremental responses, use [the streaming script](seven/README.md).

The SDK test runners provide the state, checkpoints and simulated time. These scripts forward the event and result over a loopback Runtime API so that the native clients see the actual bytes. They verify the output and check that completed steps run only once across replays.

## Read the saved samples

This repository includes four SDK workflow JSONL files under `results/`. Run this from the source directory to print medians for inline state in both languages and the small and paginated Python cases.

```sh
python3 benchmarks/report.py results
```

The timing sample is the sum of nine invocations. Each client ran in four alternating pairs of processes, with one warmup and three measured workflows per process and case. The replay memory sample is the peak resident set of a fresh client process, including the language VM and JSON handling. It excludes the separate mock server and the SDK runner. Each client ran six times. The recorded runs used Linux ARM64 CPUs 4–7.

The final inline state contains 32 step results of 176 KiB plus metadata. The paginated Python case carries 5,235,563 bytes of state on the final invocation and fetches more through the SDK. It took 101.0 → 55.5 ms for transport and JSON and 1,138.1 → 1,091.8 ms including the handler and SDK. The SDK fetches additional pages outside the Runtime API.

## Repeat the comparison

Build the two original C++ clients in separate directories for the same host architecture. The baselines here used [Node RIC 4.0.3](https://github.com/aws/aws-lambda-nodejs-runtime-interface-client/tree/e0ce832beceb697d2aba7a3783bb596c48154208) and [Python RIC 4.2.3](https://github.com/aws/aws-lambda-python-runtime-interface-client/tree/cd70edc8eea0d6f720ba3fe330d191935f288132). Point `CPP_NODE_CLIENT` at the absolute path to the C++ `rapid-client.node` and `CPP_PYTHON_DIR` at the directory containing the C++ `runtime_client` extension. Put the Python RIC package and its dependencies on the Python import path. The Python harness checks which native binary it loaded.

The runs used Node 26.13.1 with `@aws/durable-execution-sdk-js` 3.2.0 and `@aws/durable-execution-sdk-js-testing` 1.4.0. Node can load these from an external installation via `NODE_PATH`. The Python environment used CPython 3.12.10 with `aws-durable-execution-sdk-python` 3.1.0 and `aws-durable-execution-sdk-python-testing` 1.5.0.

From the root directory use the following commands. For the same CPU affinity on a suitable host, start the shell with `taskset -c 4-7 bash`. The output directory is separate from the archived samples.

```sh
set -eu
make node python
out=$(mktemp -d)
export CPP_NODE_CLIENT
export STEP_KIB=176 STEPS_PER_WAIT=4 RUNS=3

for client in cpp rust rust cpp cpp rust rust cpp
do
  node benchmarks/node/durable.mjs "$client"
done > "$out/node-durable.jsonl"
MEMORY_CASE=durable ROUNDS=6 node benchmarks/node/memory.mjs > "$out/node-rss.jsonl"

python3 benchmarks/python/compare.py --suite durable --rounds 4 \
  --cpp "$CPP_PYTHON_DIR" --rust dist > "$out/py-durable.jsonl"
python3 benchmarks/python/compare.py --suite replay-memory --rounds 6 \
  --cpp "$CPP_PYTHON_DIR" --rust dist > "$out/py-rss.jsonl"

python3 benchmarks/report.py "$out"
echo "$out"
```

The samples came from the original experiment harnesses with the shared native clients installed in temporary copies. The included harnesses use configurable paths to those same binaries. Timing includes parsing and serialization. Peak RSS includes the process's existing memory. Neither metric isolates the native library on its own.
