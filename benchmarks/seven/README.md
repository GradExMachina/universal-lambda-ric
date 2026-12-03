# Binary echo and streaming

[Measurements for 14 clients](../../results/binary/summary.csv) · [Raw samples](../../results/binary/samples.jsonl) · [Script](../stream.sh)

Run from the root of the repository on Linux with the [host toolchains](../compare/README.md). The binary tests need the bindings and host libraries. They do not download or benchmark any existing Lambda clients.

```sh
# One checked sample per client and case.
OUT=dist/binary-pilot ./benchmarks/stream.sh 1 1 0

# Five rounds with forty measured responses and ten warmups per process.
CLIENT_CPUS=4-7 SERVER_CPU=8 ./benchmarks/stream.sh

# Summarize the published samples.
python3 benchmarks/seven/report.py results/binary/samples.jsonl
```

Set `OUT` to change the default output directory `dist/binary/`. Use `SKIP_BUILD=1` after building the probes. Adapt the CPU lists to your system or omit both affinities.

Each client receives binary data over loopback. Buffered cases echo 1 KiB or 6 MiB. The streaming case sends back a 64 KiB event 128 times. The server times sending the input through receiving the final response byte, then verifies every byte and acknowledges the POST. The first chunk time includes all 64 KiB and its chunk framing. The separate [protocol test](../../tests/conformance.py) checks incremental delivery and midstream error trailers. There is no JSON decoding, SDK work or service network in these timings.

For each host and case, five fresh processes each have ten warmups and forty measured iterations. Order is shuffled for each round. The timing columns pool 200 observations per case. The first chunk column applies only to streaming. Memory columns report median Linux process VmHWM at the final response and median change from first poll. A zero change means the previous high-water mark was never exceeded. Launch is median local process creation to first poll including taskset. Small differences can reflect scheduling and the Python server.

## Earlier seven-host run

[Samples](../../results/seven.jsonl) and [summary](../../results/seven.csv) from the earlier experiment used Rust 1.100.1, GCC 15.2, Node 26.13.1, CPython 3.12.10, Go 1.24.10, Ruby 3.3.8 and .NET 10.0.15. To run just these hosts with the current source, use

```sh
sh benchmarks/seven/build.sh
python3 benchmarks/seven/run.py > dist/seven.jsonl
python3 benchmarks/seven/report.py dist/seven.jsonl
```
