# AWS service payloads

The optional `universal-ric-events` crate uses [AWS's Rust event definitions](https://github.com/aws/aws-lambda-rust-runtime/tree/7f89224ce954a0ad3998cc095e80539c3d110ab9/lambda-events) and their Serde implementations. It is a separate Cargo workspace with `std`. The transport and generic JSON addons retain their `no_std` builds. The [Node.js event benchmark](../results/node-events/README.md) measures its overhead. The earlier cross-runtime benchmarks leave it disabled.

## Coverage

[models.txt](models.txt) lists the 475 public structs, enums and type aliases under `aws_lambda_events::event` in version 1.2.1, with its default features enabled. They span 43 top-level modules. This includes nested records, response types and deprecated models. It is a versioned catalog, with no claim to cover every AWS service, every event version or application-specific EventBridge detail.

Two envelopes need special care.

- The shared `LambdaEvent<T>` pairs an arbitrary payload with a normalized [invocation context](../json/src/types.rs). Headers and process configuration still have to be collected by the caller.
- The [Rust durable SDK](https://github.com/aws/aws-durable-execution-sdk-rust/blob/bacae02282797d29527e1a14f340c8a5cc4a2bf8/src/lib.rs) reads the durable envelope from JSON. The service catalog has no durable invocation type. We add a separate [local model](src/durable.rs), `durable::Invocation`, for the execution ARN, checkpoint token, updated IDs and initial page. Operation objects stay open and a page can consist of just a pagination marker. This layer does not implement checkpointing or fetch further pages.

## Rust

Add `universal-ric-events = { path = "events" }` to an application manifest, adjusting the path as needed. The crate re-exports all AWS event modules and the original crate as `aws`. An explicit type selects the deserializer.

```rust
use universal_ric_events::{Context, decode, sqs::SqsEvent};

let bytes = br#"{"Records":[{"body":"hello"}]}"#;
let event = decode::<SqsEvent>(bytes, Context::default()).unwrap();
assert_eq!(event.payload.records[0].body.as_deref(), Some("hello"));
```

Typed decoding reads the payload once. Use [SqsEventObj<T>](tests/typed.rs) to decode a nested JSON body into an application record. Rust values follow the upstream defaults, transformations and rules for unknown fields.

## Native SQS objects

[Generate typed records with a payload-only parser](objects/README.md) for all 14 hosts. This separate experiment covers five SQS types, including nested messages and attributes. It reads JSON once and applies the upstream defaults. Unknown fields are discarded. The full catalog and wire-preserving helpers below remain available.

## Other hosts

Build from the repository root with recent stable Rust. To add Node or Python, also install the build prerequisites for [the JSON addons](../json/README.md). Set `NODE_INCLUDE` to the directory containing `node_api.h` if it is outside `/usr/include/node`.

```sh
make events                  # standalone decoder library
make events-node json event-models
```

To reduce the number of compiled decoders and generated declarations, set the same selection for every build step.

```sh
RIC_EVENT_MODELS=sqs::SqsEvent,s3::S3Event make events-node json event-models
```

On Linux ARM64 the stripped decoder shared library was 4.50 MiB for all models and 453 KiB for `sqs::SqsEvent` alone. These are file sizes. The subset setting governs the named decoder registry and hint generation. It does not remove Rust re-exports or disable upstream Cargo features.

### Node and Python

Provide the raw event and a separately assembled context JSON document. Node needs `AWS_LAMBDA_RUNTIME_API` set when loading the generic JSON addon. For Python, include `dist/events` and `dist/json` on the module search path.

```js
const { parseEvent } = require("./dist/events/events.cjs");
const event = parseEvent("sqs::SqsEvent", payloadBuffer, contextBuffer);
const body = event.payload.Records[0].body;
```

```python
from aws_events import parse_event

event = parse_event("sqs::SqsEvent", payload_bytes, context_bytes)
body = event["payload"]["Records"][0].get("body")
```

Both bindings also expose `validate(model, payload)`. The validator decodes the selected Rust type and drops it. The parse helpers then pass the original bytes to the generic Serde visitor. This **second parse** preserves wire names, encoded strings and extra fields in the host payload. It costs time and temporary allocations. An SQS body stays a string in the host payload even when the Rust validator checks its embedded JSON. The host decoder's existing numeric and nesting limits still apply.

### ABI and model hints

The [optional C ABI](../include/ric_events.h) takes an explicit model path and immutable JSON bytes. Choose a model from the expected trigger. Overlapping shapes make automatic detection unreliable. Generic parameters use the upstream defaults or `serde_json::Value` when no default exists. Check the returned status before using the payload. Success means the upstream deserializer accepted it. This does not establish the identity of the source or validate application logic.

[Examples](tests/hosts.sh) cover C++, [Go](../bindings/go/events.go) with the `ric_events` build tag, [Dart](../bindings/dart/events.dart), [Swift, Ruby, Perl, R, Julia, .NET, PowerShell and Zig](hosts). These hosts can call the validator and use their usual JSON decoder. The Zig-only bootstrap remains independent of the Rust library.

`make event-models` reads Serde attributes from the pinned AWS sources. It emits `events.d.cts` for TypeScript, `aws_events.pyi` for Python 3.11+ and `wire.schema.json` with reusable JSON Schema definitions. A definition such as `#/$defs/sqs::SqsEvent` describes the input as it appears on the wire. The other hosts do not get per-field native classes for the full catalog.

These are editor hints. Custom decoders, tagged unions, ambiguous references, generic details and unsupported field types can have open shapes. Aliased fields may be optional. Serde itself handles validation. The schema alone cannot represent all its rules.

## Check the coverage

Run with `RIC_EVENT_MODELS` unset for the full suite.

```sh
make test-events
make test-event-models
make test-event-hosts
```

The first target refreshes the inventory in a clean rustdoc directory, compares it with the checked-in list, and tests Rust, Node and Python. [The fixture mapping](tests/fixtures.tsv) covers all 173 upstream JSON fixtures. Five additional samples exercise modules without a mapped fixture. Tests check each model name resolves, preserve additional fields, reject malformed input, and replay nine sanitized durable events. They do not cover every field or possible variant.

The second target needs TypeScript, `@types/node`, mypy and Python's `jsonschema`. The third needs the other [host toolchains](../benchmarks/compare/README.md). To update the catalog, change the pinned dependency and lockfile, run `python3 events/catalog.py`, review the diff and new fixtures, and rerun the tests.

The upstream event definitions are [MIT licensed](LICENSE-aws-lambda-events). Generated declarations derived from those definitions should accompany that notice when redistributed.
