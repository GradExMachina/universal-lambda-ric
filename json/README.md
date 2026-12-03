# Serde and generated Lambda records

This opt-in experiment has two parts. A Serde visitor builds host values from arbitrary JSON payloads. A proc macro generates field assignments and a schema from Rust records. The schema renderer runs separately, so normal builds leave generated files alone.

The default codec uses `serde_json` 1.0.154 and the six invocation records in [types.rs](src/types.rs). For service-specific payloads, see the [optional AWS Rust event models](../events/README.md). They leave the default parser and the measurements below unchanged.

## Try it

Run `make test-json` at the repository root. The optional addons live under `dist/json`. The usual builds and entry points keep their original behavior. The optional Rust libraries use `no_std` with `alloc`. Derives, the schema example and the test runners use the build host's standard library. The Linux addon links libgcc_s for references in prebuilt Rust allocation routines. Its panic policy is abort.

- In Node, call `parseJson(buffer)` or `parseEvent(payloadBuffer, contextBuffer)` on the optional addon. Set `AWS_LAMBDA_RUNTIME_API` before loading the module. For a live poll, `await receiveJson()` constructs a JS payload directly from the native receive buffer on the JS thread. It returns `{headers, payload}` for JSON or `{headers, body}` for other content types and parse failures. The body in the second case is a Buffer. Test for the presence of the property, since a valid payload may be null.
- In Python, set `PYTHONPATH=dist/json` and import `runtime_client`. Use `parse_json(body_bytes)` or `parse_event(body_bytes, context_bytes)`. Conversion holds the GIL. It constructs ordinary dicts, lists and scalars. The replay harness passes the bytes supplied by the existing poll.
- The typed event helpers accept a separately supplied [context document](tests/context.json) and return a [normalized event](tests/event.json). The Runtime API supplies headers, so a real bootstrap is responsible for gathering those values and the process configuration. Only context is schema-validated. The payload is arbitrary JSON. Existing handlers, serializers and SDK bootstrap behavior are unchanged.

The visitor skips an intermediate Rust JSON value tree. Host strings and containers still allocate. The context helpers deserialize the small context into an owned Rust struct before projection. JS payload numbers use Number semantics. Typed unsigned context fields must fit the JS safe integer range. Python falls back to its standard JSON decoder after validating ambiguous negative zero or large floating-point tokens to preserve integer types. Serde enforces its UTF-8, numeric range, surrogate and nesting limits. The standalone functions raise on parse errors. This is a prototype with no production compatibility guarantees.

## Generate the bindings

The model in [types.rs](src/types.rs) adapts the [AWS Rust runtime records](https://github.com/aws/aws-lambda-rust-runtime/blob/main/lambda-runtime/src/types.rs) and [Config](https://github.com/aws/aws-lambda-rust-runtime/blob/main/lambda-runtime/src/lib.rs). Source Git blob IDs are `edd93240228db9e1d23da8f5e3031c9e57fab137` and `ce6688baac1c6ea1ca978acf3dc649fa752b0b62`. The local version uses BTreeMap, owns Config, adds an optional invocation ID and omits the upstream runtime methods. Upstream field aliases and defaults apply during Serde deserialization. The context representation is independent of Node's and Python's handler context APIs. See [NOTICE](../NOTICE) and [dependency licenses](THIRD-PARTY-LICENSES).

`#[derive(Bind)]` produces a record descriptor and a constructor for each implementation of the Host trait. Add a named struct with supported field types to the model, register its descriptor in `RECORDS` in dependency order, then run `python3 json/generate.py`. Use `--check` to detect stale generated files. The supported shapes cover these six records, one generic payload, strings, i32, u64, string maps, optional and nested records. The macro handles camelCase, field renames, input aliases and bare defaults.

The [generated bindings](generated) include TypeScript interfaces, Python TypedDicts, Go and C# records with JSON names, Ruby Data classes with constructors and C++17 structs with optional nlohmann JSON conversion. Go, C#, Ruby and C++ consume normalized JSON using their host libraries. Native Serde visitor backends exist for Node and Python. Rust can deserialize `LambdaEvent<T>` directly. The same schema also emits Swift Codable structs, Dart classes, Julia structs, R S3 lists, Perl blessed hashes and Zig structs. PowerShell loads the generated C# records. These projections expect normalized keys. R and Perl keep their native scalar types and do not enforce field types. Host numeric limits still apply. The generic Dart constructor accepts a payload decoder. Run `make test-extra-models` for these mappings and `make test-expanded` for Swift. See the [fixture tests](tests).

Run `make test-models` with TypeScript, Go, Ruby, .NET and C++ installed. For C++ conversion, provide [nlohmann/json 3.11.3](https://github.com/nlohmann/json/tree/v3.11.3) on the compiler include path or put its single header at `dist/include/nlohmann/json.hpp`. The C++ structs can be used without the header by omitting `FADEWS_NLOHMANN_MODEL`. The test uses one event fixture across languages, including defaulted, aliased, optional and nested fields.

## Local measurements

Linux ARM64 loopback, CPUs 4–7, Node.js 26.13.1 and CPython 3.12.10. Both paths use the shared Rust transport. The host path uses the RIC's JSON string plus JSON.parse in Node and simplejson 4.3.0 in Python. The Serde path uses fused receive in Node and parses the received bytes in Python. The workflow tests exercise payload parsing. They do not measure context generation or conversion.

Each cell compares host → Serde medians. Active time sums nine invocations including the SDK and handler, excluding gaps. Peak replay memory is client process RSS, excluding the mock server and SDK runner. The last event contains 5.5 MiB of step results.

| Host | Transport + JSON | Active | Peak replay RSS |
|---|---:|---:|---:|
| Node.js | 74.3 → 38.7 ms | 963.3 → 934.8 ms | 105.6 → 90.8 MiB |
| Python | 56.3 → 29.7 ms | 1,093.5 → 1,065.3 ms | 39.7 → 35.2 MiB |

Isolated byte-to-object medians show how much the result depends on shape. Both hosts decoded the same Python simulator envelope of 5,777,639 bytes with the checkpoint token replaced. The second fixture is 507,511 bytes of small four-field objects. Node's baseline includes UTF-8 conversion.

| Host | Last replay event | 10,000 objects |
|---|---:|---:|
| Node.js | 10.43 → 4.55 ms | 4.44 → 18.56 ms |
| Python | 8.51 → 2.57 ms | 12.42 → 9.06 ms |

For reference, the predecoded V8 string took 8.26 ms and 4.38 ms respectively. Python's standard JSON decoder took 3.72 ms and 11.04 ms. Per-property Node-API calls are a possible explanation for the slowdown on dense objects. It has not been profiled.

## Repeat the measurements

Use the SDK and testing packages in the [benchmark setup](../benchmarks/README.md). Provide the Python RIC package and its dependencies on the import path. The Python interpreter also needs simplejson. From the repository root, run

```sh
make json
sh json/bench/workflow.sh
sh json/bench/memory.sh
python3 json/bench/run.py dist/fixtures/8.in > dist/parse.jsonl
python3 json/bench/report.py dist/parse.jsonl
python3 json/bench/report_workflow.py dist
```

The timing harness runs four alternating pairs of processes per language, with a warmup and three measured workflows per process. Memory uses six pairs of fresh processes. The parser-only harness shuffles five rounds with five warmups and twenty measured parses per case per round. It checks the final object against the host decoder. The result archive stores timing and memory files under `results/serde/`. No Lambda deployment or service cold start was measured.

See the [seven-runtime replay benchmark](bench/all/README.md) for a separate comparison using identical envelopes, typed context conversion, process memory and a Python bootstrap restore test.
