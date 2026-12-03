# Node.js event models and validation

TypeScript declarations alone do no work at runtime. This experiment separates loading the optional decoder library from checking each payload. It uses the full catalog at `b61db3d` on Node.js 26.13.1 and Linux ARM64.

[Summary including p95](summary.csv) · [Raw process samples](samples.jsonl) · [Node probe](../../benchmarks/compare/node_events.cjs)

| Path | Nine durable events, ms | Final event, ms | Durable peak, MiB | One SQS event, µs |
|---|---:|---:|---:|---:|
| Fused receive and decode | 26.61 | 5.54 | 116.60 | 127.3 |
| Fused, catalog loaded | 26.76 | 5.75 | 117.71 | 126.6 |
| Receive then parse payload and context | 29.01 | 6.06 | 141.12 | 156.7 |
| Same, catalog loaded | 29.23 | 6.04 | 141.98 | 156.4 |
| Validate then call the preloaded parser | 39.27 | 8.25 | 146.58 | 172.6 |
| Model-aware parseEvent helper | 39.47 | 8.29 | 148.48 | 208.8 |

The catalog alone had little effect on warm timings. Comparing the fourth and sixth rows, the helper added 10.24 ms across nine durable requests and 6.50 MiB of peak process memory. The helper decodes the Rust model, discards it and then parses the original bytes into JavaScript values. The fifth row calls the same validator and avoids repeating the helper's module lookup. That distinction mattered more on the small SQS case.

The fused paths use `receiveJson()` and return the payload and headers. The other paths use `receive()` to return a Buffer and parse the same preloaded [context document](../../json/tests/context.json) with each payload. The extra Buffer and context work make the fused paths a separate baseline.

## Measurement

The [recorder](../../benchmarks/compare/node_events.py) replays the [nine durable fixtures](../all/fixtures) and checks the returned sum of operation count and result lengths. The final envelope contains 5.5 MiB of step results. These requests use the local `durable::Invocation` model. A separate sequence sends nine synthetic 1 KiB envelopes, each with a single message, against the upstream `sqs::SqsEvent` model and checks the returned body length.

For each model and path, 24 fresh processes run seven sequences. The first two warm up the process, leaving 120 measured sequences. Path order rotates within each block of six rounds. Time runs from sending an event to receiving the response body on loopback. Nine-event time sums those intervals and excludes acknowledgements, inter-invocation gaps and SDK or application work beyond the checks. All values in the table are medians. Peak is the client process VmHWM after seven sequences. Local launch to first poll is listed separately in the CSV and includes process startup. This experiment does not measure Lambda cold starts, service latency or billing.

## Repeat

Run from the root with the [event build prerequisites](../../events/README.md). Leave `RIC_EVENT_MODELS` unset for the full catalog. Adjust or omit CPU affinity for your machine. Set `NODE` to select an executable.

```sh
make events-node json
mkdir -p dist/node-events
CLIENT_CPUS=4-7 taskset -c 8 python3 -m benchmarks.compare.node_events > dist/node-events/samples.jsonl
python3 -m benchmarks.compare.report_node_events dist/node-events/samples.jsonl
```

## Comparison with the original C++ addon

A separate run included a clean build of [Node.js RIC 4.0.3](https://github.com/aws/aws-lambda-nodejs-runtime-interface-client/tree/e0ce832beceb697d2aba7a3783bb596c48154208), with bundled libcurl 7.83.1. All six paths below ran on the same fixtures, platform and schedule described above. Only the last two construct the normalized context. The existing addon and the Rust legacy path both call `next()`, parse the returned string with V8 and post the same checked value with `done()`.

[Summary including p95](native.csv) · [Raw process samples](native.jsonl)

| Path | Nine durable events, ms | Final event, ms | Durable peak, MiB | One SQS event, µs |
|---|---:|---:|---:|---:|
| Original C++ addon + JSON.parse | 115.72 | 24.08 | 204.01 | 218.1 |
| Rust addon + JSON.parse, same interface | 55.00 | 9.48 | 163.98 | 124.5 |
| Rust Buffer + UTF-8 conversion + JSON.parse | 50.39 | 10.80 | 183.30 | 138.2 |
| Rust fused receive and decode | 27.29 | 5.78 | 116.83 | 127.3 |
| Rust parse payload and context | 29.63 | 6.23 | 141.39 | 157.6 |
| Rust parse payload and context with model validation | 40.77 | 8.60 | 147.19 | 213.4 |

Holding the V8 parser and native interface constant, switching addons reduced median durable replay time by 52.5%. The model-aware helper took 64.8% less time and used 27.8% less peak process memory than the original path on this replay. For the small SQS case the two medians were close. These comparisons cover the native addon and parsing in a local probe. They exclude the full Node RIC bootstrap.

To reproduce, build the original addon with the [comparison script](../../benchmarks/reproduce.sh) or set `CPP_NODE_CLIENT` to an existing C++ build. Use a separate output directory to preserve earlier runs.

```sh
OUT=dist/node-pilot ./benchmarks/reproduce.sh --pilot --only Node
make events-node
mkdir -p dist/node-native
CLIENT_CPUS=4-7 taskset -c 8 python3 -m benchmarks.compare.node_events --native > dist/node-native/samples.jsonl
python3 -m benchmarks.compare.report_node_events dist/node-native/samples.jsonl
```
