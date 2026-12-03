"""Run from the root of the repo. Emits one JSON record per process."""

import gzip
import json
import os
from pathlib import Path
import random
import socket
import subprocess
import sys
from time import perf_counter_ns as clock

FIX = Path("dist/replay")
CLIENTS = {
    "Rust": ["target/release/examples/replay"],
    "C++": ["dist/cpp-replay"],
    "Go": ["dist/go-replay"],
    ".NET": [os.getenv("DOTNET", "dotnet"), "dist/csharp-replay/Replay.dll"],
    "Ruby": ["ruby", "json/bench/all/ruby.rb"],
    "Node": [os.getenv("NODE", "node"), "json/bench/all/node.cjs"],
    "Python": [sys.executable, "json/bench/all/python_client.py"],
}
BASE = b"/2018-06-01/runtime/invocation/"
ACK = b"HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\n\r\n"


def compact(value):
    return json.dumps(value, separators=(",", ":")).encode()


def fixtures(folder):
    FIX.mkdir(exist_ok=True)
    records = []
    for i in range(9):
        file = folder / f"{i}.in"
        raw = (
            file.read_bytes()
            if file.exists()
            else gzip.decompress((folder / f"{i}.in.gz").read_bytes())
        )
        d = json.loads(raw)
        d["CheckpointToken"] = "X" * len(d["CheckpointToken"])
        data = compact(d)
        (FIX / f"{i}.in").write_bytes(data)
        ops = d["InitialExecutionState"]["Operations"]
        steps = [o["StepDetails"]["Result"] for o in ops if "StepDetails" in o]
        assert len(ops) == 1 + i * 5 and len(steps) == i * 4
        assert all(len(s) == 180226 for s in steps)
        total = len(ops) + sum(len(s) for s in steps)
        packet = (
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
            f"Lambda-Runtime-Aws-Request-Id: event-{i}\r\n"
            "Lambda-Runtime-Deadline-Ms: 1900000000000\r\n"
            f"Content-Length: {len(data)}\r\n\r\n"
        ).encode() + data
        records.append((packet, str(total).encode()))
    (FIX / "objects").write_bytes(
        compact(
            [
                {"id": i, "key": "item", "ok": bool(i % 2), "value": i / 8}
                for i in range(10000)
            ]
        )
    )
    (FIX / "context").write_bytes(
        compact(json.loads(Path("json/tests/event.json").read_bytes())["context"])
    )
    return records


def head(file):
    start = file.readline()
    h = {}
    while True:
        line = file.readline()
        if line == b"\r\n":
            return start, h
        if not line:
            raise EOFError(start)
        k, v = line.split(b":", 1)
        h[k.lower()] = v.strip()


def resident(pid):
    fields = dict(
        x.split(":", 1) for x in Path(f"/proc/{pid}/status").read_text().splitlines()
    )
    return {f: int(fields[f].split()[0]) / 1024 for f in ("VmHWM", "VmRSS")}


def replay(cmd, env, records, n):
    times = []
    rss = []
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(15)
        env["AWS_LAMBDA_RUNTIME_API"] = "127.0.0.1:" + str(listener.getsockname()[1])
        cmd = [*cmd, "replay", str(n * len(records))]
        start = clock()
        with subprocess.Popen(cmd, env=env) as proc:
            try:
                sock, _ = listener.accept()
                with sock, sock.makefile("rb") as file:
                    sock.settimeout(15)
                    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    for run in range(n):
                        sample = []
                        for i, (packet, expected) in enumerate(records):
                            poll, _ = head(file)
                            assert poll == b"GET " + BASE + b"next HTTP/1.1\r\n"
                            if run == 0 and i == 0:
                                launch = clock() - start
                                initial = resident(proc.pid)
                            t = clock()
                            sock.sendall(packet)
                            method, headers = head(file)
                            data = file.read(int(headers[b"content-length"]))
                            elapsed = clock() - t
                            assert (
                                method
                                == b"POST "
                                + BASE
                                + f"event-{i}/response HTTP/1.1\r\n".encode()
                            )
                            assert (
                                data == expected
                                and headers[b"content-type"] == b"application/json"
                            )
                            sample.append(elapsed)
                            if i == len(records) - 1:
                                rss.append(resident(proc.pid))
                            sock.sendall(ACK)
                        times.append(sample)
                assert proc.wait(timeout=10) == 0
            finally:
                if proc.poll() is None:
                    proc.kill()
    return dict(
        launch_ns=launch, initial_mib=initial, replay_mib=rss, invocation_ns=times
    )


def main():
    pilot = "--pilot" in sys.argv
    rounds = 1 if pilot else 6
    pin = (
        ["taskset", "-c", os.environ["CLIENT_CPUS"]]
        if "CLIENT_CPUS" in os.environ
        else []
    )
    records = fixtures(Path(sys.argv[1]))
    plan = []
    for name in CLIENTS:
        parsers = (
            ["serde", "host"]
            if name in ("Node", "Python")
            else ["serde" if name == "Rust" else "host"]
        )
        for parser in parsers:
            for case in ("replay", "context", "objects", "final"):
                if case == "context" and parser == "host" and len(parsers) > 1:
                    continue
                plan.append((name, parser, case))
    rng = random.Random(129)
    for r in range(rounds):
        rng.shuffle(plan)
        for name, parser, case in plan:
            env = dict(
                os.environ,
                AWS_LAMBDA_RUNTIME_API="127.0.0.1:9001",
                PARSER=parser,
                PYTHONPATH=str(Path("dist/json").resolve()),
            )
            cmd = pin + CLIENTS[name]
            warm, n = {
                "replay": (2, 5),
                "context": (100, 300),
                "objects": (5, 20),
                "final": (5, 20),
            }[case]
            if pilot:
                warm, n = 0, 1
            result = dict(client=name, parser=parser, case=case, round=r, warmup=warm)
            try:
                if case == "replay":
                    result.update(replay(cmd, env, records, warm + n))
                else:
                    path = FIX / ("8.in" if case == "final" else case)
                    times = json.loads(
                        subprocess.check_output(
                            [*cmd, case, str(warm + n), path], env=env, timeout=45
                        )
                    )
                    assert len(times) == warm + n and all(x > 0 for x in times)
                    result.update(ns=times, size=path.stat().st_size)
                print(json.dumps(result), flush=True)
            except Exception:
                print(name, parser, case, r, file=sys.stderr)
                raise


if __name__ == "__main__":
    main()
