# Comparing existing clients with the shared transport

[Saved measurements](../../results/compare/summary.csv) · [Raw process samples](../../results/compare/samples.jsonl) · [Runner](../reproduce.sh)

This independent experiment asks how long it takes each client to receive nine increasingly large simulated durable events, decode them, and return a small result. It also measures the client process's peak resident memory. None of the runs contact Lambda.

## Run locally

Run from the root of the repository on Linux. Start with one host. The script downloads and builds dependencies under `dist/`, `target/` and the usual package caches. It uses Git, Bash, Make, curl, a recent stable Rust toolchain, a C compiler and Python 3. For each selected host, install its compiler or interpreter and the dependencies listed below. No AWS credentials are needed.

```sh
# One checked sequence per path. This smoke test has no warm samples.
./benchmarks/reproduce.sh --pilot --only Rust

# Full comparisons for selected hosts.
./benchmarks/reproduce.sh --only Rust Node Python

# All hosts. Choose CPU IDs available on your machine, or omit both variables.
CLIENT_CPUS=4-7 SERVER_CPU=8 ./benchmarks/reproduce.sh

# Summarize the published measurements without installing any language SDKs.
python3 benchmarks/compare/report.py results/compare/samples.jsonl
```

The runner writes `samples.jsonl` and `summary.csv` in `dist/comparison/`. Set `OUT` to preserve results from separate runs. Use `SKIP_BUILD=1` to reuse previously built clients. For the interpreter running the recorder, set `PYTHON`. Use `NODE` or `DOTNET` for alternative executable paths. Use `--help` for exact host names.

## Clients and build requirements

The recorded machine ran Ubuntu 26.04 on ARM64 (Neoverse N1). The recorder ran on CPU 8 and clients on CPUs 4–7. Some builds and correctness tests ran concurrently on other CPUs. The host was not isolated from background load. Builds used release optimizations. The script pins upstream versions or revisions. Package managers can resolve different transitive dependencies on other machines.

| Host | Existing client used | Additional requirements and differences |
|---|---|---|
| Rust 1.100.1 | [lambda_runtime 1.5.0](https://crates.io/crates/lambda_runtime/1.5.0) | Upstream uses its handler loop and current-thread Tokio. Both decode serde_json values. |
| Node 26.13.1 | [Node.js RIC 4.0.3](https://github.com/aws/aws-lambda-nodejs-runtime-interface-client/tree/e0ce832beceb697d2aba7a3783bb596c48154208) | npm, C++, CMake, autoconf, automake, libtool and unzip. Both native addons use the legacy next/done interface and JSON.parse. A third path builds JS values through Serde. |
| CPython 3.12.10 | [Python RIC 4.2.3](https://github.com/aws/aws-lambda-python-runtime-interface-client/tree/cd70edc8eea0d6f720ba3fe330d191935f288132) | Python development headers, pip, `simplejson==4.3.0` and the C++ build tools above. Both native extensions use simplejson. A third path constructs Python values with Serde. |
| C++17 | [AWS Labs C++ 1.0.1](https://github.com/awslabs/aws-lambda-cpp/tree/v1.0.1) | GCC, CMake and system libcurl development files. Both decode nlohmann/json 3.11.3. |
| Go 1.26.11 | [aws-lambda-go 1.55.1](https://github.com/aws/aws-lambda-go/tree/v1.55.1) | cgo. Upstream runs StartHandler with the lambda.norpc build tag. Both use encoding/json. |
| .NET 10 | [Amazon.Lambda.RuntimeSupport 2.3.1](https://www.nuget.org/packages/Amazon.Lambda.RuntimeSupport/2.3.1) | .NET 10 SDK. Upstream calls RuntimeApiClient. Both eagerly build strings, lists and dictionaries with Utf8JsonReader. |
| Ruby 3.3.8 | [aws_lambda_ric 3.2.1](https://rubygems.org/gems/aws_lambda_ric/versions/3.2.1) | RubyGems, Fiddle, JSON and Ruby development headers. Both use JSON.parse. |
| Swift 6.2.3 | [Swift AWS Lambda Runtime 3.0.3](https://github.com/awslabs/swift-aws-lambda-runtime/tree/3.0.3) | SwiftPM. The existing async handler loop and the shared blocking probe decode the same Codable record. |
| Dart 2.19.6 | [AWS Labs Dart](https://github.com/awslabs/aws-lambda-dart-runtime/tree/bf47059d53b74bc6f227aafc29872ba16703f3eb) | Set `DART_LEGACY` to Dart 2.19.6. Both compile with that SDK. The upstream client source needs legacy Dart language mode. The shared binding also passed on Dart 3.14.2. |
| PowerShell 7.7 | [AWS Labs PowerShell](https://github.com/awslabs/aws-lambda-powershell-runtime/tree/55c81159a55712c5984a84cfc26ae051ad1e28e2) | pwsh and .NET 10 SDK. Upstream uses the private invocation and response functions with HttpClient. Both use ConvertFrom-Json. |
| R 4.5.2 | [lambdr 1.2.5](https://cran.r-project.org/package=lambdr) | R headers, httr, logger, jsonlite 2.0.0. The community client's wait_for_event includes event classification before the common JSON calculation. |
| Perl 5.40.1 | [AWS-Lambda 0.11.0](https://metacpan.org/release/SHOGO/AWS-Lambda-0.11.0) | FFI::Platypus 2.11, Try::Tiny, HTTP::Tiny and JSON::XS 4.04. Upstream uses the community bootstrap's lambda_next and lambda_response. |
| Julia 1.11.7 | Unpaired | JSON.jl 0.21.4. The project includes a manifest. |
| Zig 0.13.0 | Unpaired | Independent Zig standard-library client, built with ReleaseFast. |

For a prebuilt C++ Node addon set `CPP_NODE_CLIENT` to its absolute path. For a prebuilt C++ Python extension set `CPP_PYTHON_DIR` to its directory. Match the interpreter, architecture and pinned versions above. The published run used these overrides. A clean build of both upstream clients also passed the pilot. After the paired run we extended the probes with binary echo and streaming modes and reran the checked replay pilot on the final source. Both bundled builds used libcurl 7.83.1. The separate AWS Labs C++ build used the system library. For older CMake projects with CMake 4, set `CMAKE_POLICY_VERSION_MINIMUM=3.5`.

## What is timed

The [Python SDK simulator](../python/durable.py) produced [nine fixture envelopes](../../results/all/fixtures). Local checkpoint tokens are replaced with equal-length placeholders. The JSON totals 26,002,281 bytes across the nine requests. The last envelope is 5,777,639 bytes, including 32 step results of 176 KiB each, their JSON quoting and state metadata.

For every invocation, the recorder times sending the event through receiving the response body. It checks the request ID and the sum of operation count and step result lengths. It then acknowledges the POST. Summing the nine intervals excludes the time between requests, acknowledgements, checkpoints, SDK execution and application work beyond the small calculation. The clients can use separate poll and response connections.

Six rounds shuffle the hosts and rotate the paths within each host. Each path starts a fresh process in each round and runs seven sequences. The first two warm up the process. The median and nearest-rank p95 pool the remaining 30 measurements. The samples from one process are correlated. Launch time covers local process launch to first poll. Peak memory is the median Linux process VmHWM after the first or seventh sequence. It includes the language runtime, parser, imports, garbage collector and retained allocations. It excludes the separate recorder.

These are comparisons of particular code paths. The upstream loops differ in scheduling, decoding and context construction. Dart, R and Perl in particular include higher-level bootstrap behavior. Rankings across languages and attribution of differences to one library would be misleading. Small differences may reflect system load. See the [SDK workflow](../README.md) for active time including the handler and the [streaming benchmark](../seven/README.md) for first-chunk latency.
