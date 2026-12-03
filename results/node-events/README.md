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
