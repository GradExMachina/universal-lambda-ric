"""Replay identical simulated events in upstream and shared runtime clients."""

import argparse
import contextlib
import json
import os
from pathlib import Path
import random
import select
import socket
import subprocess
import sys
import tempfile
from time import perf_counter_ns as clock

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "json/bench/all"))
from run import CLIENTS, ACK, BASE, fixtures, resident, head

SHARED = dict(
    CLIENTS,
    Swift=["dist/swift-probe"],
    Dart=["dist/dart-probe"],
    PowerShell=[
        "pwsh",
        "-NoProfile",
        "-NonInteractive",
        "-File",
        "tests/probes/powershell.ps1",
    ],
    R=["Rscript", "--vanilla", "tests/probes/r.R"],
    Perl=["perl", "tests/probes/perl.pl"],
    Julia=[
        "julia",
        "--startup-file=no",
        "--project=bindings/julia",
        "tests/probes/julia.jl",
    ],
    Zig=["dist/zig-bootstrap"],
)
UPSTREAM = {
    **{k: SHARED[k] for k in ("Node", "Python", "Ruby", "R", "Perl", "PowerShell")},
    "Rust": ["target/up/release/upstream-replay"],
    "Dart": ["dist/up/dart"],
    "Swift": ["dist/up/swift/release/Upstream"],
    "Go": ["dist/up/go"],
    "C++": ["dist/up/cpp"],
    ".NET": [os.getenv("DOTNET", "dotnet"), "dist/up/dotnet/Upstream.dll"],
}


def read_body(s, f, h):
    if h.get(b"expect", b"").lower() == b"100-continue":
        s.sendall(b"HTTP/1.1 100 Continue\r\n\r\n")
    if h.get(b"transfer-encoding", b"").lower() != b"chunked":
        return f.read(int(h.get(b"content-length", b"0")))
    parts = []
    while True:
        n = int(f.readline().split(b";", 1)[0], 16)
        if not n:
            while True:
                trailer = f.readline()
                if not trailer:
                    raise EOFError
                if trailer == b"\r\n":
                    return b"".join(parts)
        parts.append(f.read(n))
        assert f.read(2) == b"\r\n"


class Server:
    """A serial poll may post on a different connection. Never force reuse."""

    def __init__(self, stack):
        self.stack = stack
        self.listener = stack.enter_context(socket.socket())
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen()
        self.address = "127.0.0.1:" + str(self.listener.getsockname()[1])
        self.clients = {}

    def request(self, p):
        until = clock() + 60_000_000_000
        while clock() < until:
            ready = select.select([self.listener, *self.clients], [], [], 1)[0]
            if not ready and p.poll() is not None:
                raise RuntimeError(f"client exited ({p.returncode})")
            for s in ready:
                if s is self.listener:
                    conn, _ = s.accept()
                    self.stack.enter_context(conn)
                    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    conn.settimeout(30)
                    self.clients[conn] = self.stack.enter_context(conn.makefile("rb"))
                    continue
                f = self.clients[s]
                if not f.peek(1):
                    f.close()
                    s.close()
                    del self.clients[s]
                    continue
                method, h = head(f)
                return s, method.split()[:2], read_body(s, f, h)
        raise TimeoutError("no poll or result")


def trial(name, path, records, n, *, command=None):
    upstream = path == "upstream"
    cmd = command or (UPSTREAM if upstream else SHARED)[name]
    env = dict(
        os.environ,
        PARSER="serde" if path == "serde" else "host",
        AWS_LAMBDA_FUNCTION_NAME="demo",
        AWS_LAMBDA_FUNCTION_MEMORY_SIZE="1024",
        AWS_LAMBDA_FUNCTION_VERSION="1",
        AWS_LAMBDA_LOG_STREAM_NAME="bench",
        AWS_LAMBDA_LOG_GROUP_NAME="bench",
        LAMBDA_TASK_ROOT=os.getcwd(),
        AWS_LAMBDA_INITIALIZATION_TYPE="on-demand",
        AWS_REGION="us-east-1",
        PYTHONPATH=str(Path("dist/json").resolve()),
        BENCH_COMPARE="1",
        NO_PROXY="127.0.0.1,localhost",
        no_proxy="127.0.0.1,localhost",
    )
    for k in (
        "BENCH_UPSTREAM",
        "BENCH_NODE_ADDON",
        "SNAP_TEST",
        "AWS_LAMBDA_MAX_CONCURRENCY",
        "_LAMBDA_SERVER_PORT",
    ):
        env.pop(k, None)
    if upstream:
        env["BENCH_UPSTREAM"] = "1"
        if name == "Python":
            env["PYTHONPATH"] = str(Path(env["CPP_PYTHON_DIR"]).resolve())
        if name == "Node":
            env["BENCH_NODE_ADDON"] = str(Path(env["CPP_NODE_CLIENT"]).resolve())
    pin = ["taskset", "-c", env["CLIENT_CPUS"]] if env.get("CLIENT_CPUS") else []
    infinite = upstream and name in ("Go", "Rust", "Swift")
    args = [] if infinite else ["replay", str(n * len(records))]
    with contextlib.ExitStack() as stack:
        server = Server(stack)
        env["AWS_LAMBDA_RUNTIME_API"] = server.address
        log = stack.enter_context(tempfile.TemporaryFile())
        start = clock()
        p = stack.enter_context(
            subprocess.Popen(pin + cmd + args, env=env, stdout=log, stderr=log)
        )
        result = dict(name=name, path=path, invocation_ns=[], replay_mib=[])
        try:
            for run in range(n):
                sample = []
                for i, (packet, expected) in enumerate(records):
                    s, req, _ = server.request(p)
                    assert req == [b"GET", BASE + b"next"], req
                    if run == 0 and i == 0:
                        result["launch_ns"] = clock() - start
                        result["initial_mib"] = resident(p.pid)
                    t = clock()
                    s.sendall(packet)
                    s, req, body = server.request(p)
                    elapsed = clock() - t
                    assert req == [b"POST", BASE + f"event-{i}/response".encode()], (
                        req,
                        body[:180],
                    )
                    assert body.strip() == expected, (req, body[:180], expected)
                    sample.append(elapsed)
                    if i == len(records) - 1:
                        result["replay_mib"].append(resident(p.pid))
                    s.sendall(ACK)
                result["invocation_ns"].append(sample)
            if not infinite and p.wait(timeout=20) != 0:
                raise RuntimeError("client failed")
        except Exception:
            log.seek(max(0, log.seek(0, 2) - 1000))
            print(name, path, log.read().decode(errors="replace"), file=sys.stderr)
            raise
        finally:
            if p.poll() is None:
                p.kill()
        return result


def durable_records():
    records = fixtures(Path("results/all/fixtures"))
    extra = (
        b"Lambda-Runtime-Invoked-Function-Arn: arn:aws:lambda:us-east-1:123456789012:function:demo\r\n"
        b"Lambda-Runtime-Trace-Id: Root=1-00000000-000000000000000000000001;Sampled=0\r\n"
    )
    records = [
        (p.replace(b"Content-Length:", extra + b"Content-Length:", 1), v)
        for p, v in records
    ]
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--pilot", action="store_true", help="Run one checked replay per configuration"
    )
    parser.add_argument("--only", nargs="+", choices=list(SHARED), default=list(SHARED))
    args = parser.parse_args()
    records = durable_records()
    rng = random.Random(44)
    for r in range(1 if args.pilot else 6):
        rng.shuffle(args.only)
        for name in args.only:
            paths = ["shared"] if name != "Zig" else ["standalone"]
            if name in UPSTREAM:
                paths.insert(0, "upstream")
            if name in ("Node", "Python"):
                paths.append("serde")
            paths = paths[r % len(paths) :] + paths[: r % len(paths)]
            for path in paths:
                print(f"{r+1} {name} {path}", file=sys.stderr, flush=True)
                result = trial(name, path, records, 1 if args.pilot else 7)
                result.update(round=r, warmup=0 if args.pilot else 2)
                print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
