# universal-lambda-ric

**12 language bindings, 1 Rust core, plus [standalone Zig](experiments/zig/bootstrap.zig).**

Keep your AWS Lambda handler and choose a [Linux container recipe](docker/README.md). Rust apps use the `no_std` core directly, bringing the total to **14 runtimes**. The optional [event catalog](#service-event-models) is in sync with all **475 public event model types** in the pinned `aws_lambda_events` 1.2.1 release.

[Docker setup](#keep-your-handler-in-a-lambda-container) · [Streaming](#streaming-responses) · [SnapStart](#snapstart-and-reseeding) · [Bindings](#bindings-and-probes) · [Reproduce the benchmarks](#run-a-comparison)

## Local benchmarks

### Large durable events

All **14 runtimes** replayed nine simulated events on Linux ARM64 loopback, outside Docker. The last event carried **5.5 MiB of step results**. Each client decoded the payload and returned a checked integer. Timing excludes the durable SDK and application handler.

The table compares each existing client with this repo’s implementation. Time is the median for all nine events. Peak memory covers the **whole client process**. A dash means no matching baseline was measured.

| Runtime | Existing time (ms) | This repo (ms) | Existing peak (MiB) | This repo (MiB) |
|---|---:|---:|---:|---:|
| .NET | 188.47 | 119.73 | 179.95 | 123.53 |
| C++ | 218.09 | 208.03 | 35.40 | 16.00 |
| Dart | 268.85 | 233.34 | 161.30 | 190.90 |
| Go | 320.04 | 285.76 | 58.55 | 39.71 |
| Julia | — | 192.98 | — | 299.76 |
| Node.js | 107.86 | 51.79 | 185.78 | 155.05 |
| Perl (community) | 442.89 | 57.36 | 27.85 | 29.68 |
| PowerShell | 207.08 | 154.90 | 286.72 | 304.21 |
| Python | 68.20 | 46.95 | 43.23 | 31.26 |
| R (community) | 2,010.99 | 183.16 | 165.93 | 140.47 |
| Ruby | 118.31 | 100.56 | 91.25 | 87.39 |
| Rust | 18.82 | 17.59 | 17.90 | 13.89 |
| Swift | 94.97 | 91.52 | 73.75 | 36.68 |
| Zig (standalone) | — | 135.17 | — | 16.29 |

Peak memory rose for Dart, Perl and PowerShell. Swift’s time changed little. The clients do different work, especially R’s event classification, so these results cannot isolate transport costs or predict performance on Lambda.

[All medians, p95s and first-sequence memory](results/compare/summary.csv) · [Raw samples](results/compare/samples.jsonl) · [Methods and limitations](benchmarks/compare/README.md)

<details>
<summary>Replay method, client versions and direct JSON decoding</summary>

The final event contains 32 step results and totals 5,777,639 bytes with JSON and metadata. All nine events together total 26,002,281 bytes. Each client ran in six fresh processes for seven sequences each. We timed 30 warm sequences, summing the nine request-to-response intervals and excluding gaps between invocations. Memory is the median peak resident size through all seven sequences.

Two additional paths decode straight into host objects using a Serde visitor. On these same inputs, Node.js took **30.40 ms** and peaked at **116.55 MiB**, and Python took **19.19 ms** and peaked at **25.16 MiB**. A separate [small-object benchmark](json/README.md#local-measurements) found the Node visitor considerably slower than JSON.parse on an array of 10,000 objects.

The Node.js RIC 4.0.3 and Python RIC 4.2.3 native baselines both bundled **libcurl 7.83.1**. The standalone AWS Labs C++ baseline used system libcurl 8.18.0. Several implementation details differ between paths, so the results do not identify a cause.

</details>

### Node.js 24 in Docker

Compared with the stock AWS image, median warm replay time on Linux ARM64 fell **48%** with the Rust client and **69%** with direct JSON decoding. All three images ran the same handler and built the usual AWS context. The last of the nine durable events carried **5.5 MiB of step results**.

| Client in the AWS image | Nine events, ms | Last event, ms | Peak process memory, MiB |
|---|---:|---:|---:|
| Stock C++ + `JSON.parse` | 164.22 | 32.80 | 144.8 |
| Rust + `JSON.parse` (default) | 84.73 | 18.90 | 101.5 |
| Rust + `receiveJson()` | 51.18 | 9.56 | 99.6 |

These are medians from 12 fresh containers per mode. Memory covers the whole handler process. Timing excludes cold starts, the durable SDK and Lambda service overhead. [Method and reproduction](docker/node/README.md#durable-replay-in-docker) · [Raw samples](results/docker-node.jsonl)

### Including the durable SDK and handler

The gains were smaller in a [separate local workflow](benchmarks/README.md) with inline state, SDK checkpointing and the handler. With host JSON decoding, median active time across nine invocations fell from **1,008.5 to 977.3 ms** for Node.js and **1,137.8 to 1,092.2 ms** for Python.

<details>
<summary>Node.js 26 addon replay with and without payload validation</summary>

### Node.js with and without event validation

Keeping `JSON.parse` and the `next()`/`done()` interface, switching from the Node.js RIC 4.0.3 C++ addon to Rust cut median replay time by **52.5%**. With event validation enabled, Rust took **64.8% less time** and used **27.8% less peak process memory** than the C++ baseline.

This run used Node.js 26.13.1 on Linux ARM64 loopback. Each path ran the same nine durable events in 24 fresh processes, yielding 120 warm replays. The SDK and handler were outside the timed interval.

| Node.js path | Nine events, ms | Peak process memory, MiB |
|---|---:|---:|
| C++ addon + `JSON.parse` | 115.72 | 204.0 |
| Rust addon + `JSON.parse` | 55.00 | 164.0 |
| Rust `receiveJson()` | 27.29 | 116.8 |
| Rust `parseEvent()` | 29.63 | 141.4 |
| Rust `parseEvent()` + payload validation | 40.77 | 147.2 |

The last two paths use `receive()` to get a Buffer, then `parseEvent()` to decode the payload and a [fixed JSON metadata fixture](json/tests/context.json). The helper applies field aliases and defaults from the Rust schema. For example, `identity_pool_id` becomes `identityPoolId`. We call this [plain data object](json/tests/event.json) the **normalized context**. It has no handler methods. In Docker, AWS builds its own context with methods such as `getRemainingTimeInMillis()` in both modes.

The [`receiveJson()` probe](benchmarks/compare/node_events.cjs) took **27.29 ms** for nine events, **33.1% less time** than the validated path and **76.4% less** than the C++ baseline. The last event took **5.78 ms**, down from **24.08 ms**. This probe skips both payload validation and the context fixture.

The validation step parses the payload a second time. TypeScript declarations alone do no work at runtime. On a synthetic 1 KiB SQS event, the validated path and the C++ baseline were nearly tied at **213 and 218 µs** per event.

[Try the direct decoding example](#try-receivejson) · [Reproduce the Node.js comparison](results/node-events/README.md#comparison-with-the-original-c-addon) · [Medians and p95s](results/node-events/native.csv) · [Raw samples](results/node-events/native.jsonl)

</details>

## Keep your handler in a Lambda container

Choose the build path that matches your handler. The [Docker guide](docker/README.md) lists the supported signatures, SDK versions and commands. Build the images locally.

| Runtimes | What changes |
|---|---|
| [Node.js 24](docker/node/README.md), [Python 3.13](docker/README.md#keep-the-original-python-base-image) | Swap the native module in your existing AWS image. Keep the handler and `CMD`. |
| [Ruby, Perl, R, Julia, PowerShell](docker/README.md#script-handlers) | Use a parent image that loads your script. |
| [Go](docker/README.md#compiled-handlers) | Rebuild with `lambda.Start(handler)` unchanged. |
| [Rust, Swift, C++, Dart, .NET, Zig](docker/README.md#compiled-handlers) | Change the startup call and rebuild the application. |

Julia and Zig use project-specific handler signatures. The Dart adapter requires the legacy 2.19.6 SDK.

### Use the Node.js client in Docker

From the repo root, build the client for your function’s architecture. Use `linux/amd64` for x86-64.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/node/Dockerfile --target client -t universal-ric-client:local .
```

Add one line after `FROM public.ecr.aws/lambda/nodejs:24` in your Dockerfile. Keep the existing handler and `CMD`.

```dockerfile
RUN --mount=from=universal-ric-client:local,target=/ric node /ric/install.cjs /var/runtime
```

The default keeps the AWS JavaScript bootstrap unchanged. Append `receiveJson` to opt into direct decoding with the usual Lambda context. See the [Node.js guide](docker/node/README.md) for Debian images and restore hooks.

## Streaming responses

The [container tests](docker/README.md#streaming-and-restore) verified 8 MiB responses through the **Node.js, .NET, Go, Perl, Rust and Swift** handler APIs. The other eight Docker adapters are buffered.

In a separate test of the lower-level bindings, each client returned 128 chunks of 64 KiB. Across the 14 clients, median time to receive the **first complete chunk** was **0.17–0.35 ms**. Median time to receive the **full 8 MiB** was **3.73–7.76 ms**. These measurements cover the experimental implementations only. [Per-host latency and memory](results/binary/summary.csv) · [Reproduction and raw data](benchmarks/seven/README.md)

The [wire test](tests/conformance.py) holds the sender until the receiver confirms the first chunk. It also checks empty writes and an error reported midstream through HTTP trailers. Streams cover one invocation. Integrations that require an HTTP metadata prelude must supply it. See [AWS streaming availability](https://docs.aws.amazon.com/lambda/latest/dg/configuration-response-streaming.html).

## SnapStart and reseeding

SnapStart is **opt-in** for eligible container images. Configure the [runtime hooks](docker/README.md#streaming-and-restore), enable SnapStart for published versions and [verify the new version is active](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-activate.html). For custom images that need no hooks, AWS documents an [alternative image label](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks-custom.html).

All 14 hosts passed a simulated restore locally. Python and .NET use AWS’s hook registries. The custom helpers pass fresh entropy to application code after restore.

<details>
<summary>Hook order, failure handling and a custom Python bootstrap</summary>

In a custom container bootstrap, invoke the binding's lifecycle helper once after initialization and before polling. It skips both callbacks unless `AWS_LAMBDA_INITIALIZATION_TYPE` is `snap-start`.

1. Run the before-snapshot callback. Close connections or discard state that must not be copied.
2. Block on `GET /2018-06-01/runtime/restore/next`. Require HTTP 200 and discard the restore connection.
3. Read 32 fresh bytes from the operating system and pass them to the after-restore callback. Reseed application-owned generators, refresh cached IDs and credentials, and reconnect as needed.
4. Only enter the invocation loop on success. A failing hook reports to `init/error` or `restore/error` and propagates the failure. The bootstrap must exit.

For example, a custom Python bootstrap can reseed an application-owned simulation generator. Include `dist` and `bindings/python` on the Python import path.

```python
import random
import runtime_client
from snapstart import snapstart

simulation_rng = random.Random()
runtime_client.initialize_client("python")
snapstart(before=lambda: None, after=simulation_rng.seed)
# Start the invocation loop here.
```

Each helper takes one callback per phase. Applications can compose multiple actions inside it. The helpers do not automatically refresh cached state or enable SnapStart. The sample echo runtimes have no application state to reseed. If a managed bootstrap already coordinates restore, use its hook registry and avoid a second restore poll. See the [AWS container hook contract](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-runtime-hooks-custom.html), [uniqueness guidance](https://docs.aws.amazon.com/lambda/latest/dg/snapstart-uniqueness.html) and [deployment eligibility](https://docs.aws.amazon.com/lambda/latest/dg/snapstart.html).

</details>

## Bindings and probes

The blocking [AWS Lambda Runtime API](https://docs.aws.amazon.com/lambda/latest/dg/runtimes-api.html) client uses `no_std`, `alloc` and `libc`, without Tokio or libcurl. Rust and Node call the crate directly. The other shared bindings use the [C ABI](include/fadews_ric.h). Each probe demonstrates buffered responses, streaming, errors and lifecycle hooks.

<details>
<summary>Build commands and example invocation loops for all 14 runtimes</summary>

| Host | Build and binding | Probe |
|---|---|---|
| Rust | `make rust` · [crate](src/lib.rs) | [Rust](tests/probes/protocol.rs) |
| Node.js | `make node` · [Node-API](bindings/node) | [JavaScript](tests/probes/node.cjs) |
| CPython | `make python` · [extension](bindings/python) | [Python](tests/probes/cpython.py) |
| C++17 | `make ffi` · [C++ header](include/fadews_ric.hpp) | [C++](tests/probes/cpp.cpp) |
| Go | `make go` · [cgo](bindings/go) | [Go](bindings/go/probe/main.go) |
| Ruby | `make ffi` · [Fiddle](bindings/ruby/ric.rb) | [Ruby](tests/probes/ruby.rb) |
| .NET | `make dotnet` · [C#](bindings/dotnet) | [C#](tests/probes/dotnet/Program.cs) |
| Swift | `make swift` · [Swift](bindings/swift) | [Swift](tests/probes/swift.swift) |
| Dart | `make dart` · [Dart FFI](bindings/dart/ric.dart) | [Dart](bindings/dart/probe.dart) |
| PowerShell | `make dotnet` · [PowerShell module](bindings/powershell) | [PowerShell](tests/probes/powershell.ps1) |
| R | `make r` · [R and C](bindings/r) | [R](tests/probes/r.R) |
| Perl | `make ffi` · [FFI::Platypus](bindings/perl) | [Perl](tests/probes/perl.pl) |
| Julia | `make ffi` · [Julia](bindings/julia) | [Julia](tests/probes/julia.jl) |
| Zig | `make zig` · standalone, no shared library | [Zig](experiments/zig/bootstrap.zig) |

For a minimal echo runtime, set `AWS_LAMBDA_RUNTIME_API` to the Runtime API host and port and run `dist/bootstrap` or `dist/zig-bootstrap`. Zig also accepts `stream` to echo in chunks. Its probe handles the request ID, invocation ID and content type. The 13 shared clients expose nine metadata fields. Java and LLRT are out of scope.

Node and CPython retain the existing RIC native entry points. Node's `receive()` returns a Buffer and all metadata. Legacy `next()` returns a JSON string and includes the invocation ID when present. `done()` and `error()` forward that ID if the bootstrap passes it. Use `respond()` and `reportError()` to surface POST failures. Replacing an addon alone does not wire new features into an existing bootstrap.

</details>

### Try `receiveJson()`

In a custom Node.js loop, `receiveJson()` returns the payload and Runtime API headers in one pass. See the [runnable example](examples/receive-json.cjs) or expand the code below.

<details>
<summary>Run the example and handle non-JSON input</summary>

Run the example against a local test server with Rust, Make and Node.js. The server sends the final durable page and checks that the example counts 41 operations.

```sh
make node-json
node --test json/tests/receive-json.cjs
```

In a custom bootstrap, set `AWS_LAMBDA_RUNTIME_API` before loading `dist/json/rapid-client.node`. Inside the async invocation loop, read the decoded value without calling `JSON.parse`.

```js
const event = await ric.receiveJson();
const id = event.headers["lambda-runtime-aws-request-id"];
const attempt = event.headers["lambda-runtime-invocation-id"] ?? "";
if (Object.hasOwn(event, "payload")) {
  const ops = event.payload?.InitialExecutionState?.Operations;
  const count = Array.isArray(ops) ? ops.length : 0;
  ric.respond(id, Buffer.from(String(count)), "application/json", attempt);
} else {
  const type = "Runtime.InvalidEvent";
  const error = JSON.stringify({ errorType: type, errorMessage: "Expected a JSON event" });
  ric.reportError(id, error, "", attempt, type);
}
```

Check for the property because JSON `null`, `false` and `0` are valid. If decoding fails or the media type is unsupported, the addon returns a Buffer in `event.body`. The complete example reports an invocation error for that case. Its page counter illustrates the API. The timed probe also summed step result lengths and posted through `done()` to match the original addon.

</details>

### Service event models

The [catalog](events/models.txt) includes every public struct, enum and type alias under `aws_lambda_events::event` 1.2.1 with default features enabled. Its 43 modules include nested records and responses. Run `python3 events/catalog.py --check` to compare the catalog with that release. [Upgrading to a newer release](events/README.md#check-the-coverage) is a manual step.

All bindings can use the same Rust deserializers. Rust apps decode directly to the chosen type. Other hosts can validate raw bytes through the [optional library](events/README.md), and TypeScript and Python can generate field hints. A separate local durable model covers the simulator envelope.

**Try [native SQS objects](events/objects/README.md)** for five models across all 14 hosts. `SqsEvent.parse(bytes)` in Node and Python returns typed messages and decoded binary attributes after one Rust JSON decode. The guide includes other host APIs, sample code, and timings for small and large inputs. Existing handlers keep their current event shape.

This layer uses `std` and is disabled by default. The shared core and the [generic JSON visitor](json/README.md) retain their `no_std` builds. The visitor uses `serde_json` 1.0.154 with `alloc` and `float_roundtrip`. There is no `simd-json` backend. The earlier cross-runtime results exclude service-model validation. A separate [Node.js measurement](results/node-events/README.md) compares loading the catalog and calling its validators.

## Run a comparison

On Linux with a recent stable Rust compiler, a C toolchain, Make, Git and Python 3, start with the Rust pair. The [build guide](benchmarks/compare/README.md) lists the dependencies and exact baseline for each host.

```sh
./benchmarks/reproduce.sh --pilot --only Rust
./benchmarks/reproduce.sh --only Node Python Swift
./benchmarks/reproduce.sh             # all durable replay clients
./benchmarks/stream.sh                # binary echo and 8 MiB responses
```

The scripts download public dependencies and use a local mock Runtime API. No AWS account is required. To check the saved results with Python alone, run

```sh
python3 docker/node/bench.py --report < results/docker-node.jsonl
python3 benchmarks/report.py results
python3 benchmarks/compare/report.py results/compare/samples.jsonl
python3 benchmarks/seven/report.py results/binary/samples.jsonl
```

## Verification

Run the container tests with Docker and Python 3. The second command simulates restore before the first invocation.

```sh
python3 docker/test.py
python3 docker/test.py --snapshot --skip-build
```

<details>
<summary>Test the native bindings and generated models</summary>

```sh
make test check                     # Rust, C++, Node and Python
make test-all                       # also Go, .NET and Ruby
make test-expanded                  # all 14, including restore tests
make test-models test-extra-models  # generated models and native visitors
```

The model tests also require TypeScript and nlohmann/json. The Swift probe checks its generated model in `test-expanded`. [The restore test](tests/snapstart.py) checks ordinary initialization, two simulated restores with distinct seed prefixes, failures in both callbacks and rejection of an unexpected HTTP status. A separate [integration test](tests/check_python_restore.py) exercises the AWS Python bootstrap's own registry.

</details>

## Constraints

This is an independent research prototype with no AWS affiliation or endorsement. The replay and streaming measurements used a local mock Runtime API. No function was deployed to AWS. Handler loading, scheduling, credentials, application state and SDK integration remain the host’s responsibility.

- Use separate sessions for concurrent polls. Long polls block without a read timeout. The shared core reuses idle connections and never automatically replays an exchange. Node polls through Node-API async work. Posts, restore and stream writes block on the calling thread.
- Rust and C++ expose borrowed event data. Stop using C or C++ views before polling again or releasing a session. Keep inputs unchanged during native calls. A stream owns its socket and waits for acknowledgement on finish. Finish it once or abort it.
- The shared parser allows 128 headers, 128 KiB of response headers and 32 MiB of incoming wire data. It uses plaintext HTTP to the configured local Runtime API endpoint. The Rust library needs an allocator. Native addons abort on panic.
- The C ABI is experimental. The runs used Linux ARM64. There has been no production validation, security audit or measurement of real snapshot restoration.

## License

The original repository uses [MIT](LICENSE). The client, bindings, benchmarks, tests and AWS-derived records use [Apache 2.0](LICENSE-APACHE). The upstream service payload definitions have their own [MIT notice](events/LICENSE-aws-lambda-events). See [NOTICE](NOTICE), [transport dependency licenses](THIRD-PARTY-LICENSES) and [codec dependency licenses](json/THIRD-PARTY-LICENSES).
