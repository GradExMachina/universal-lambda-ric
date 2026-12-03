# Native SQS objects

Call `SqsEvent.parse` on raw payload bytes to get a typed event with typed messages and attributes. Rust runs the selected AWS deserializer once. A missing required field or malformed base64 fails during that decode. There is no separate validation step.

This opt-in experiment covers **five SQS types on all 14 hosts**. It generates `SqsEvent`, `SqsMessage`, `SqsMessageAttribute`, `SqsBatchResponse` and `BatchItemFailure`. Rust uses the upstream records directly. Other hosts get new record definitions in their own language. PowerShell uses the generated .NET classes. The [475-model catalog](../README.md) has broader decoder coverage.

## Try it

Run from the repository root on Linux. Use the same [build prerequisites](../README.md#other-hosts) as the event library. The bindings are generated into `dist/objects`.

```sh
make event-objects       # Rust shared library and host source files
make event-objects-node  # also build the Node-API addon
make event-objects-r     # also build the R addon
```

For Node.js, the generated module includes TypeScript declarations.

```js
const { SqsEvent, SqsMessage } = require("./dist/objects/sqs.cjs");
const event = SqsEvent.parse(Buffer.from('{"Records":[{"body":"hello"}]}'));
console.log(event.records[0] instanceof SqsMessage); // true
console.log(event.records[0].body);                  // hello
```

For Python 3.10+, set `PYTHONPATH=dist/objects`. Each record is a dataclass.

```python
from sqs import SqsEvent

raw = b'{"Records":[{"messageAttributes":{"file":{"binaryValue":"AP8="}}}]}'
message = SqsEvent.parse(raw).records[0]
assert message.message_attributes["file"].binary_value == b"\x00\xff"
```

Use the [cross-language test](tests/run.sh) for compiler flags, imports and library search paths. Compile the generated sources with your app and ship the matching shared library and [upstream license](../LICENSE-aws-lambda-events). Rust needs only the [event crate](../README.md#rust).

| Host | Payload-only call |
|---|---|
| Rust | `SqsEvent::parse(bytes)?` with `universal_ric_events::Parse` in scope |
| Node.js / TypeScript | `SqsEvent.parse(buffer)` |
| Python | `SqsEvent.parse(payload_bytes)` |
| Ruby | `Sqs::SqsEvent.parse(payload)` |
| C++ | `sqs::SqsEvent::parse(payload)` |
| Go | `sqs.ParseSqsEvent(payload)` |
| C# | `Sqs.SqsEvent.Parse(bytes)` |
| PowerShell | `[Sqs.SqsEvent]::Parse($bytes)` |
| Swift | `try SqsEvent.parse(data)` |
| Dart | `SqsEvent.parse(bytes)` |
| R | `SqsEvent$parse(raw_bytes)` |
| Perl | `Sqs::SqsEvent->parse($bytes)` |
| Julia | `parse(Sqs.SqsEvent, payload)` |
| Zig | `try sqs.SqsEvent.parse(allocator, payload)` followed by `defer parsed.deinit()` |

## What changes in the result

- Unknown fields are dropped. Missing optional fields become the host's null or optional value. Null or missing SQS attribute maps become empty maps. `body` remains a string even when it contains JSON.
- Binary attributes become bytes. Field names follow host conventions. For example, `Records` becomes `records` in Node and Python, and `messageAttributes` becomes `message_attributes` in Python. Node uses `Map` for both attribute maps.
- The parser creates fresh records. It does not populate existing SDK class instances. Host representation limits apply. R rejects strings containing an embedded NUL.
- The call accepts the payload alone. Existing Docker entrypoints, handler arguments, `receiveJson()` and the wire-preserving `parseEvent()` / `parse_event()` helpers are unchanged. Use this parser where you have the raw input. Re-encoding an already parsed handler argument adds work.

## Local measurements

Linux ARM64, median time per decode. Each synthetic batch holds ten messages with ASCII bodies and one string attribute per message. The large batch has 5 MiB of body text. The timer checks the last body length. These measurements exclude the Runtime API, context, SDK and handler.

| Host | Payload | Plain JSON | Rust validation + plain JSON | Generated objects |
|---|---:|---:|---:|---:|
| Node.js 26.13.1 | 5,763 B | 10.31 µs | 21.61 µs | 25.89 µs |
| Node.js 26.13.1 | 5,243,523 B | 5.95 ms | 6.79 ms | 3.66 ms |
| Python 3.12.10 | 5,763 B | 17.81 µs | 29.58 µs | 87.01 µs |
| Python 3.12.10 | 5,243,523 B | 3.28 ms | 5.06 ms | 3.22 ms |

On the large batch, generated objects took about 46% less time in Node and 36% less in Python than validation followed by plain JSON. Both hosts were slower on small batches. Python's large-batch time was close to plain JSON. Attribute-heavy, escaped or binary data can change these results. The methods do different work and return different types. These runs do not measure memory or predict Lambda latency.

```sh
make test-event-objects       # needs the toolchains for all 14 hosts
make test-event-object-types  # TypeScript, @types/node and mypy
make bench-event-objects      # Node.js and Python only
```

[Per-process medians](../../results/sqs-objects.csv) are in microseconds. The [driver](tests/compare.py) runs five fresh processes per host. Each rotates the order of the three methods, discards three warmup rounds and takes the median of nine batch means. Each small round repeats 500 times and each large round repeats five times. The table shows medians across processes. Plain JSON uses `JSON.parse(buffer.toString("utf8"))` or `json.loads(bytes)`. The middle column adds `validate("sqs::SqsEvent", bytes)`. It does not time the generic context and payload helpers.

## How generation works

The [generator](../native.py) reads the [pinned Rust field definitions](../examples/fields.rs) and checks the [Rust projection](src/records.rs) against them. After reviewing a change to the pinned source, run `python3 events/native.py --update` and the tests above. This generator has a fixed selection independent of `RIC_EVENT_MODELS`.

The [optional Rust library](src/lib.rs) uses `std`. It counts field sizes, reserves a buffer and writes fields in declaration order. Counts, byte lengths and presence flags are little-endian 32-bit integers. The entry point includes a version and a hash of the ordered layouts. Keep input bytes immutable during the call. The host reads the buffer to build native values and releases it, directly or through a finalizer. This costs temporary memory and field copies. It avoids crossing the language boundary for each field or parsing the JSON a second time.

The five selected models use strings, binary data, options, lists and string-keyed maps. Supporting the rest of the catalog requires additional representations for numeric types, timestamps, tagged unions, generic payloads and custom field decoders. This experiment leaves the transport and standalone Zig bootstrap independent of the model library.
