# Replay and JSON conversion in seven runtimes

Run from the root of the source tree. These benchmarks use the shared Rust transport for every client, including C++. They compare specific host bindings and parsers, so the results do not isolate language performance.

## Inputs and measurements

The [Python durable workflow simulator](../../../benchmarks/python/durable.py) produced nine successive invocation envelopes. The harness replaces each local checkpoint token with an equal-length placeholder. The nine JSON documents sum to 26,002,281 bytes. The last envelope is 5,777,639 bytes, including 32 step results of 176 KiB each plus serialized metadata. Each process receives the same byte sequences.

- During replay, one mock Runtime API server sends a document and waits for the response. The client decodes all fields, sums the lengths of step results and the number of operations, then posts that integer back as JSON. The mock checks the result and request ID on each invocation. The clock runs from sending the event until the server has received the POST body. It excludes the POST acknowledgement, the gap before the next poll and SDK work. This is a replay of recorded events, with no simulation of Lambda scheduling, checkpoints, restore or handler work.
- Each fresh process replays the sequence seven times. The wall times of the nine invocations are summed for each replay. Six processes per configuration contribute five warm samples each, following two warmups. The reported p95 is the nearest-rank empirical p95 of 30 samples.
- Memory is the median Linux client process VmHWM at first poll and after one and seven replays. The mock server is a separate process. VM, imports, allocator retention and garbage collection affect these numbers. Launch time covers local process launch including taskset through the first poll. It does not measure Lambda cold starts.
- Isolated parses use a fresh process for each configuration, case and round. The clock runs from preloaded UTF-8 bytes to a materialized value. It excludes file reads, result checks and explicit destruction. Six processes each do five warmups and twenty measured parses for the last event and a 507,511-byte array of ten thousand four-field records. Timing includes GC when it occurs during decoding.
- Context conversion is measured separately using the same normalized 477-byte nested context and a null payload. Each process builds a typed event, checking the Cognito identity and payload. Six processes each do 100 warmups and 300 measured conversions. Context is already serialized. Runtime headers and environment variables are outside this measurement.

## Decoders

Rust uses serde_json::Value. Node uses the fused Serde receive path or the legacy JSON string plus JSON.parse. In the isolated byte test, V8's path includes UTF-8 conversion. Python uses the direct Serde visitor or simplejson. Context conversion in these two languages uses the generated projection. There is only one measurement of that path per host.

C++ uses nlohmann/json. Go uses encoding/json with a dynamic payload. Ruby uses JSON.parse. C# uses System.Text.Json with a benchmark-specific Utf8JsonReader loop that constructs strings, dictionaries, lists and scalar values eagerly. The context test uses JsonSerializer with the generated records. The four host decoders consume normalized field names. They do not gain a direct Serde visitor by generating a model.

## Reproduce

The measured host used Linux ARM64, Rust 1.100.1, GCC 15.2, nlohmann/json 3.11.3, Node 26.13.1, CPython 3.12.10, simplejson 4.3.0, Go 1.24.10, Ruby 3.3.8 with JSON 2.7.2, and .NET 10.0.15. Install the [build dependencies](../../README.md), including the C++ JSON header. Select the Python environment with simplejson. Set NODE and DOTNET to binary paths if needed.

The results archive has the nine sanitized inputs under `results/all/fixtures`. To regenerate them with the local SDK instead, follow the [replay instructions](../../README.md) and substitute `dist/fixtures` for that input path. No Lambda account is required. Adapt the CPU lists to your system or omit both affinities.

```sh
sh json/bench/all/build.sh
export CLIENT_CPUS=4-7
taskset -c 8 python3 json/bench/all/run.py results/all/fixtures --pilot
taskset -c 8 python3 json/bench/all/run.py results/all/fixtures > dist/all.jsonl
python3 json/bench/all/report.py dist/all.jsonl > dist/all.csv
taskset -c 8 python3 json/bench/all/check_dotnet.py results/all/fixtures > dist/dotnet.jsonl
```

A separate .NET diagnostic alternated six pairs of fresh processes. With tiered compilation enabled and disabled respectively, median replay was 118.8 and 120.2 ms, p95 was 257.2 and 122.2 ms, and median launch to first poll was 43.5 and 52.8 ms. The main table uses the defaults.

## Response streaming and SnapStart

`make test-all` exercises the [custom runtime streaming protocol](https://docs.aws.amazon.com/lambda/latest/dg/runtimes-custom.html) for every host, including midstream errors. The test also checks the restore endpoints. It has no snapshot engine.

For an additional bootstrap integration test, build `make json` and run `python3 tests/check_python_restore.py` with the Python RIC package and its dependencies on the import path. With Python RIC 4.2.3 and snapshot-restore-py 1.0.0, the test verifies the Rust extension is loaded, the before-snapshot hook precedes the restore poll, and the after-restore hook precedes invocation. It also checks on-demand startup and error paths for both hooks. AWS's [Python bootstrap](https://github.com/aws/aws-lambda-python-runtime-interface-client/blob/cd70edc8eea0d6f720ba3fe330d191935f288132/awslambdaric/bootstrap.py) owns the lifecycle and its Python HTTP client handles the restore calls.

[Managed SnapStart eligibility](https://docs.aws.amazon.com/lambda/latest/dg/snapstart.html) and the [custom container lifecycle](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks-custom.html) depend on deployment format. The shared addon leaves hook invocation to the host. A deployed image would also need state uniqueness and connection handling validated after restore. Neither an AWS snapshot nor a continuous stream spanning durable invocations was tested.
