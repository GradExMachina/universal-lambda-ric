# universal-lambda-ric

An independent experiment with the [AWS Lambda Runtime API](https://docs.aws.amazon.com/lambda/latest/dg/runtimes-api.html). Can one small, blocking client handle large events and incremental responses across languages? What does it cost to turn the same bytes into objects in each host?

Thirteen hosts share a Linux Rust transport built with `#![no_std]`, `alloc` and `libc`, without Tokio or libcurl. A separate [Zig bootstrap](experiments/zig/bootstrap.zig) uses only the Zig standard library. The project includes response streaming, before-snapshot and after-restore hooks, and [optional generated event types](json/README.md).

This is a research prototype with no AWS affiliation or endorsement. The host still owns handler loading, scheduling, credentials, application state and SDK integration. No AWS deployment or real snapshot was used.

## Keep your handler in a Lambda container

The [Docker guide](docker/README.md) lists the supported handler signatures, build commands and restore hooks for all 14 hosts. Node.js and CPython can swap a native module in an existing AWS image. Ruby, Perl, R, Julia and PowerShell have reusable script parents. Go, Rust, Swift, C++, Dart, .NET and Zig build the application from source. Several need a different startup call. Julia and Zig use conventions defined by this project.

All 14 container paths passed ordinary and simulated-restore tests on Linux ARM64. Six also passed an 8 MiB streaming test through their handler API. See the [streaming and restore table](docker/README.md#streaming-and-restore) for coverage. Run the suite with Docker and Python 3.

```sh
python3 docker/test.py
python3 docker/test.py --snapshot --skip-build
```

### Use the Node.js client in Docker

For an existing AWS Node.js 24 container, build the client locally for your function's architecture.

```sh
docker buildx build --platform linux/arm64 --provenance=false --load \
  -f docker/node/Dockerfile --target client -t universal-ric-client:local .
```

Add one line after `FROM public.ecr.aws/lambda/nodejs:24` in your Dockerfile. Keep the existing handler and `CMD`.

```dockerfile
RUN --mount=from=universal-ric-client:local,target=/ric node /ric/install.cjs /var/runtime
```

The default keeps the AWS JavaScript bootstrap unchanged. Append `receiveJson` to opt into direct decoding with the usual Lambda context. See the [Docker guide](docker/node/README.md) for Debian images, x86-64, streaming, optional restore hooks and a [benchmark against the stock AWS image](docker/node/README.md#durable-replay-in-docker).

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
python3 benchmarks/compare/report.py results/compare/samples.jsonl
python3 benchmarks/seven/report.py results/binary/samples.jsonl
```

## Large durable events

A local SDK simulator produced nine successive invocation envelopes. The last contains **5.5 MiB of step results** across 32 steps. With JSON and metadata it is 5,777,639 bytes. All nine envelopes together total 26,002,281 bytes. Each client decodes the event and returns a checked integer.

The table shows existing client → shared transport on Linux ARM64 loopback. Time is the median sum of nine request-to-response intervals over 30 warm sequences. Memory is the median peak resident size of the **whole client process** through seven sequences. The SDK, handler and time between invocations are outside this measurement.

| Host | Nine events, ms | Peak process memory, MiB |
|---|---:|---:|
| .NET | 188.47 → 119.73 | 179.95 → 123.53 |
| C++ | 218.09 → 208.03 | 35.40 → 16.00 |
| Dart | 268.85 → 233.34 | 161.30 → 190.90 |
| Go | 320.04 → 285.76 | 58.55 → 39.71 |
| Node.js | 107.86 → 51.79 | 185.78 → 155.05 |
| Perl (community) | 442.89 → 57.36 | 27.85 → 29.68 |
| PowerShell | 207.08 → 154.90 | 286.72 → 304.21 |
| Python | 68.20 → 46.95 | 43.23 → 31.26 |
| R (community) | 2,010.99 → 183.16 | 165.93 → 140.47 |
| Ruby | 118.31 → 100.56 | 91.25 → 87.39 |
| Rust | 18.82 → 17.59 | 17.90 → 13.89 |
| Swift | 94.97 → 91.52 | 73.75 → 36.68 |

**Tradeoffs.** Dart, Perl and PowerShell used more peak memory with the shared client after seven sequences. Swift's timing changed little. The existing clients vary in how much work their loops do, especially R's event classification. These numbers cannot isolate the cost of the transport, rank languages or predict performance on Lambda.

Two additional paths decode straight into host objects using a Serde visitor. On these same inputs, Node.js took **30.40 ms** and peaked at **116.55 MiB**, and Python took **19.19 ms** and peaked at **25.16 MiB**. A separate [small-object benchmark](json/README.md#local-measurements) found the Node visitor considerably slower than JSON.parse on an array of 10,000 objects.

Julia took **192.98 ms** and peaked at **299.76 MiB**. Standalone Zig took **135.17 ms** and peaked at **16.29 MiB**. Neither has a matched existing client in this experiment.

[All medians, p95s and first-sequence memory](results/compare/summary.csv) · [Raw samples](results/compare/samples.jsonl) · [Methods and limitations](benchmarks/compare/README.md)

### Node.js with and without event validation

Keeping `JSON.parse` and the `next()`/`done()` interface, switching from the Node.js RIC 4.0.3 C++ addon to Rust cut median replay time by **52.5%**. With event validation enabled, Rust took **64.8% less time** and used **27.8% less peak process memory** than the C++ baseline.

This separate run used Node.js 26.13.1 on Linux ARM64 loopback. Each path ran the same nine durable events in 24 fresh processes, yielding 120 warm replays. The SDK and handler were outside the timed interval.

| Node.js path | Nine events, ms | Peak process memory, MiB |
|---|---:|---:|
| C++ addon + `JSON.parse` | 115.72 | 204.0 |
| Rust addon + `JSON.parse` | 55.00 | 164.0 |
| Rust `receiveJson()` | 27.29 | 116.8 |
| Rust with normalized context | 29.63 | 141.4 |
| Rust with normalized context and validation | 40.77 | 147.2 |

Only the last two paths build the normalized context. Validation adds a second parse. TypeScript declarations alone do no work at runtime. On a synthetic 1 KiB SQS event, the validated path and the C++ baseline were nearly tied at **213 and 218 µs** per event.

[Reproduce the Node.js comparison](results/node-events/README.md#comparison-with-the-original-c-addon) · [Medians and p95s](results/node-events/native.csv) · [Raw samples](results/node-events/native.jsonl)

#### Try `receiveJson()`

When a handler needs only the payload and headers, `receiveJson()` builds JavaScript values directly from the native receive buffer in one pass. In the [replay probe](benchmarks/compare/node_events.cjs), this took **27.29 ms** for nine events, **33.1% less time** than the validated path and **76.4% less** than the C++ baseline. The final event alone took **5.78 ms**, down from **24.08 ms**. This path skips both model validation and normalized context construction.

Run the [one-invocation example](examples/receive-json.cjs) against a local test server with Rust, Make and Node.js. The server sends the final durable page and checks that the example counts 41 operations.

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

### Including the durable SDK and handler

An earlier [local SDK test](benchmarks/README.md) measured the time spent executing the nine invocations, including checkpointing and the handler. With host JSON decoding, median active time went from **1,008.5 to 977.3 ms** for Node.js and **1,137.8 to 1,092.2 ms** for Python. The gains were much smaller than in replay alone. Neither test measures service latency, cold starts or billing.

The Node.js RIC 4.0.3 and Python RIC 4.2.3 native baselines both bundled **libcurl 7.83.1**. The standalone AWS Labs C++ baseline used system libcurl 8.18.0. Several implementation details differ between paths, so the results do not identify a cause.

## Streaming responses

In a separate loopback test, each client returned 128 chunks of 64 KiB. Across the 14 clients, median time to receive the **first complete chunk** was **0.17–0.35 ms**. Median time to receive the **full 8 MiB** was **3.73–7.76 ms**. These measurements cover the experimental implementations only. [Per-host latency and memory](results/binary/summary.csv) · [Reproduction and raw data](benchmarks/seven/README.md)

The [wire test](tests/conformance.py) holds the sender until the receiver confirms the first chunk. It also checks empty writes and an error reported midstream through HTTP trailers. Streams cover one invocation. Integrations that require an HTTP metadata prelude must supply it. See [AWS streaming availability](https://docs.aws.amazon.com/lambda/latest/dg/configuration-response-streaming.html).

## Bindings and probes

Rust and Node call the crate directly. The other shared bindings use the [C ABI](include/fadews_ric.h). Each probe demonstrates buffered responses, streaming, errors and lifecycle hooks.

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

## Service event models

The [optional service models](events/README.md) reuse the Rust deserializers from `aws_lambda_events` 1.2.1. The registry covers 475 public types in 43 modules, including nested records and responses. A separate local durable model covers the simulator envelope. Rust can decode directly to the chosen type. Other hosts can validate raw bytes through a separate library, and TypeScript and Python can generate field hints.

This layer uses `std` and is disabled by default. The shared core and the generic JSON visitor retain their `no_std` builds. The visitor uses `serde_json` 1.0.154 with `alloc` and `float_roundtrip`. There is no `simd-json` backend. The earlier cross-runtime results exclude service-model validation. A separate [Node.js measurement](results/node-events/README.md) compares loading the catalog and calling its validators.

## SnapStart and reseeding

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

## Verification

```sh
make test check                     # Rust, C++, Node and Python
make test-all                       # also Go, .NET and Ruby
make test-expanded                  # all 14, including restore tests
make test-models test-extra-models  # generated models and native visitors
```

The model tests also require TypeScript and nlohmann/json. The Swift probe checks its generated model in `test-expanded`. [The restore test](tests/snapstart.py) checks ordinary initialization, two simulated restores with distinct seed prefixes, failures in both callbacks and rejection of an unexpected HTTP status. A separate [integration test](tests/check_python_restore.py) exercises the AWS Python bootstrap's own registry.

## Constraints

- Use separate sessions for concurrent polls. Long polls block without a read timeout. The shared core reuses idle connections and never automatically replays an exchange. Node polls through Node-API async work. Posts, restore and stream writes block on the calling thread.
- Rust and C++ expose borrowed event data. Stop using C or C++ views before polling again or releasing a session. Keep inputs unchanged during native calls. A stream owns its socket and waits for acknowledgement on finish. Finish it once or abort it.
- The shared parser allows 128 headers, 128 KiB of response headers and 32 MiB of incoming wire data. It uses plaintext HTTP to the configured local Runtime API endpoint. The Rust library needs an allocator. Native addons abort on panic.
- The C ABI is experimental. The runs used Linux ARM64. There has been no production validation, security audit or measurement of real snapshot restoration.

## License

The original repository uses [MIT](LICENSE). The client, bindings, benchmarks, tests and AWS-derived records use [Apache 2.0](LICENSE-APACHE). The upstream service payload definitions have their own [MIT notice](events/LICENSE-aws-lambda-events). See [NOTICE](NOTICE), [transport dependency licenses](THIRD-PARTY-LICENSES) and [codec dependency licenses](json/THIRD-PARTY-LICENSES).
