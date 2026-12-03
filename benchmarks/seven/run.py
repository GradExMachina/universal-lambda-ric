"""Run from the root of the source tree. Output is one JSON record per process."""

import json
import os
import random
import socket
import subprocess
import sys
from pathlib import Path
from time import perf_counter_ns as clock

CLIENTS = {
    "Rust": ["target/release/examples/bench"],
    "C++": ["dist/cpp-bench"],
    "Node.js": [os.getenv("NODE", "node"), "benchmarks/seven/node.cjs"],
    "Python": [sys.executable, "benchmarks/seven/python_client.py"],
    "Go": ["dist/go-bench"],
    "Ruby": ["ruby", "benchmarks/seven/ruby.rb"],
    ".NET": [os.getenv("DOTNET", "dotnet"), "dist/bench/Bench.dll"],
}
if os.getenv("EXPANDED") == "1":
    CLIENTS.update(
        {
            "Swift": ["dist/swift-probe", "binary"],
            "Dart": ["dist/dart-probe", "binary"],
            "R": ["Rscript", "--vanilla", "tests/probes/r.R", "binary"],
            "Perl": ["perl", "tests/probes/perl.pl", "binary"],
            "Julia": [
                "julia",
                "--startup-file=no",
                "--project=bindings/julia",
                "tests/probes/julia.jl",
                "binary",
            ],
            "PowerShell": [
                "pwsh",
                "-NoProfile",
                "-NonInteractive",
                "-File",
                "tests/probes/powershell.ps1",
                "binary",
            ],
            "Zig": ["dist/zig-bootstrap", "binary"],
        }
    )
CASES = {"small": (1024, 0), "buffered": (6 * 1024**2, 0), "stream": (65536, 128)}
ACCEPTED = b"HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\n\r\n"


def head(file):
    start = file.readline()
    lines = []
    while True:
        line = file.readline()
        if line == b"\r\n":
            return start, b"".join(lines)
        if not line:
            raise EOFError(start)
        lines.append(line)


def resident(pid):
    fields = dict(
        line.split(":", 1)
        for line in Path(f"/proc/{pid}/status").read_text().splitlines()
    )
    return {f: int(fields[f].split()[0]) / 1024 for f in ("VmRSS", "VmHWM")}


def trial(name, case, round_id, n, warmup):
    size, chunks = CASES[case]
    body = bytes(range(256)) * (size // 256)
    first = f"{size:x}\r\n".encode() + body + b"\r\n" if chunks else body
    expected = first * chunks + b"0\r\n\r\n" if chunks else body
    buf = bytearray(len(expected))
    prefix, tail = memoryview(buf)[: len(first)], memoryview(buf)[len(first) :]
    packet = (
        "HTTP/1.1 200 OK\r\nLambda-Runtime-Aws-Request-Id: bench\r\n"
        "Lambda-Runtime-Deadline-Ms: 1900000000000\r\n"
        "Lambda-Runtime-Invocation-Id: 1\r\nContent-Type: application/octet-stream\r\n"
        f"Content-Length: {size}\r\n\r\n"
    ).encode() + body
    result = dict(
        name=name,
        case=case,
        round=round_id,
        warmup=warmup,
        total_ns=[],
        first_chunk_ns=[],
    )
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(45)
        address = "127.0.0.1:" + str(listener.getsockname()[1])
        env = dict(
            os.environ,
            AWS_LAMBDA_INITIALIZATION_TYPE="on-demand",
            AWS_LAMBDA_RUNTIME_API=address,
            PYTHONPATH=str(Path("dist").resolve()),
        )
        pin = (
            ["taskset", "-c", os.environ["CLIENT_CPUS"]]
            if "CLIENT_CPUS" in os.environ
            else []
        )
        cmd = pin + CLIENTS[name] + [str(n + warmup), str(chunks)]
        started = clock()
        with subprocess.Popen(cmd, env=env) as proc:
            sock = file = None
            try:
                for i in range(n + warmup):
                    if sock is None:
                        sock, _ = listener.accept()
                        sock.settimeout(10)
                        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                        file = sock.makefile("rb")
                    method, _ = head(file)
                    assert (
                        method
                        == b"GET /2018-06-01/runtime/invocation/next HTTP/1.1\r\n"
                    )
                    if i == 0:
                        result["launch_ns"] = clock() - started
                        result["before_mib"] = resident(proc.pid)
                    t0 = clock()
                    sock.sendall(packet)
                    method, headers = head(file)
                    got = file.readinto(prefix)
                    t1 = clock()
                    if chunks:
                        got += file.readinto(tail)
                        t2 = clock()
                    else:
                        t2 = t1
                    assert (
                        method
                        == b"POST /2018-06-01/runtime/invocation/bench/response HTTP/1.1\r\n"
                    )
                    assert b"Lambda-Runtime-Invocation-Id: 1\r\n" in headers
                    assert b"Content-Type: application/octet-stream\r\n" in headers
                    if chunks:
                        assert b"transfer-encoding: chunked\r\n" in headers.lower()
                    else:
                        assert f"content-length: {size}\r\n".encode() in headers.lower()
                    assert got == len(buf) and buf == expected
                    if i >= warmup:
                        result["total_ns"].append(t2 - t0)
                        if chunks:
                            result["first_chunk_ns"].append(t1 - t0)
                    if i == n + warmup - 1:
                        result["end_mib"] = resident(proc.pid)
                    sock.sendall(ACCEPTED)
                    if chunks:
                        file.close()
                        sock.close()
                        file = sock = None
                assert proc.wait(timeout=10) == 0
            finally:
                if file is not None:
                    file.close()
                    sock.close()
                if proc.poll() is None:
                    proc.kill()
    return result


if __name__ == "__main__":
    rounds, n, warmup = map(int, sys.argv[1:]) if len(sys.argv) > 1 else (5, 40, 10)
    rng = random.Random(1601)
    for r in range(rounds):
        combinations = [(name, case) for case in CASES for name in CLIENTS]
        rng.shuffle(combinations)
        for name, case in combinations:
            try:
                print(json.dumps(trial(name, case, r, n, warmup)), flush=True)
            except Exception:
                print(name, case, r, file=sys.stderr)
                raise
