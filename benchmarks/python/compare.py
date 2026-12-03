"""Compare two native builds in fresh Python processes on Linux loopback."""

import argparse
from contextlib import contextmanager
import gc
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import multiprocessing
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import threading
from time import perf_counter_ns as clock

MIB = 1024**2
BASE = "/2018-06-01/runtime/invocation/"
CASES = {128: (300, 1800), 65536: (100, 600), MIB: (25, 150), 6 * MIB: (10, 60)}
HERE = Path(__file__).resolve().parent


def serve(control):
    # The server is a separate process, excluded from client RSS. The default
    # C++ POST holds the GIL, which rules out an in-process server.
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        disable_nagle_algorithm = True

        def log_message(self, *args):
            pass

        def do_GET(self):
            assert self.path == BASE + "next"
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Lambda-Runtime-Aws-Request-Id", "test")
            self.send_header("Lambda-Runtime-Deadline-Ms", "1900000000000")
            self.send_header(
                "Lambda-Runtime-Invoked-Function-Arn", "arn:aws:lambda:::test"
            )
            self.send_header("Lambda-Runtime-Invocation-Id", "invoke")
            self.send_header("Content-Length", len(server.payload))
            self.end_headers()
            self.wfile.write(server.payload)

        def do_POST(self):
            assert self.path == BASE + "test/response"
            assert self.headers["Lambda-Runtime-Invocation-Id"] == "invoke"
            n = int(self.headers["Content-Length"])
            if server.echo:
                assert n == len(server.payload)
                while n:
                    data = self.rfile.read(min(n, 65536))
                    assert data
                    n -= len(data)
            else:
                server.reply = self.rfile.read(n)
            server.count += 1
            self.send_response(202)
            self.send_header("Content-Length", "0")
            self.end_headers()

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.count = 0
    threading.Thread(target=server.serve_forever, daemon=True).start()
    control.send("%s:%s" % server.server_address)
    while True:
        command = control.recv()
        if command == "count":
            control.send(server.count)
        elif command == "reply":
            control.send(server.reply)
        else:
            server.echo = isinstance(command, int)
            if server.echo:
                server.payload = b'"' + b"a" * (command - 2) + b'"'
            elif isinstance(command, Path):
                server.payload = command.read_bytes()
            else:
                server.payload = command
            control.send(len(server.payload))


@contextmanager
def mock():
    ctx = multiprocessing.get_context("spawn")
    local, remote = ctx.Pipe()
    worker = ctx.Process(target=serve, args=(remote,), daemon=True)
    worker.start()
    remote.close()

    def control(value):
        local.send(value)
        return local.recv()

    try:
        os.environ["AWS_LAMBDA_RUNTIME_API"] = local.recv()
        yield control
    finally:
        worker.terminate()
        worker.join()
        local.close()


def rss(field="VmRSS"):
    gc.collect()
    for line in Path("/proc/self/status").read_text().splitlines():
        if line.startswith(field + ":"):
            return int(line.split()[1]) / 1024
    raise RuntimeError(field)


def echo(client, size):
    body, headers = client.next()
    client.post_invocation_result(
        headers["Lambda-Runtime-Aws-Request-Id"],
        body,
        "application/json",
        headers["Lambda-Runtime-Invocation-Id"],
    )
    assert len(body) == size


def trial(path, case, fixtures):
    sys.path[:0] = [str(path), str(HERE.parent)]
    with mock() as control:
        initial = rss()
        start = clock()
        import runtime_client as client

        client.initialize_client("benchmark")
        load_ms = (clock() - start) / 1e6
        assert Path(client.__file__).resolve().parent == path
        if case.isdigit():
            size = int(case)
            warm, count = CASES[size]
            control(size)
            samples = []
            for i in range(-warm, count):
                start = clock()
                echo(client, size)
                if i >= 0:
                    samples.append((clock() - start) / 1e6)
            assert control("count") == warm + count
            return dict(
                p50=statistics.median(samples),
                p95=statistics.quantiles(samples, n=100, method="inclusive")[94],
                mean=statistics.mean(samples),
            )

        if case not in ("memory", "replay-memory"):
            from durable import workflow

            return workflow(control, case, fixtures)

        if case == "replay-memory":
            from awslambdaric.lambda_runtime_marshaller import LambdaMarshaller

            marshaller = LambdaMarshaller()

        def run(size, count):
            control(size)
            for _ in range(count):
                echo(client, size)
            return rss()

        stats = dict(initial=initial, load_ms=load_ms, warm=run(128, 100))
        if case == "memory":
            stats["large"] = run(6 * MIB, 32)
        else:
            for i in range(9):
                size = control(fixtures / f"{i}.in")
                body, headers = client.next()
                assert len(body) == size
                parsed = (
                    client.parse_json(body)
                    if os.environ.get("FADEWS_DECODER") == "serde"
                    else marshaller.unmarshal_request(body)
                )
                assert "InitialExecutionState" in parsed
                output = (fixtures / f"{i}.out").read_bytes()
                client.post_invocation_result(
                    "test", output, "application/json", "invoke"
                )
                assert control("reply") == output
                del body, parsed
            stats["large"] = rss()
        stats["retained"] = run(128, 100)
        stats["peak"] = rss("VmHWM")
        return stats


def compare(args):
    with tempfile.TemporaryDirectory() as fixtures:

        def execute(name, case):
            path = getattr(args, name).resolve()
            data = subprocess.check_output(
                [sys.executable, __file__, "--trial", str(path), case, fixtures],
                timeout=180,
                text=True,
            )
            return json.loads(data)

        cases = {
            "echo": list(map(str, CASES)),
            "memory": ["memory"],
            "durable": ["small", "inline", "paged"],
            "replay-memory": ["replay-memory"],
        }[args.suite]
        if args.suite == "replay-memory":
            execute("rust", "capture")
        for case in cases:
            for i in range(args.rounds):
                names = ["cpp", "rust"] if i % 2 == 0 else ["rust", "cpp"]
                pair = {name: execute(name, case) for name in names}
                print(json.dumps(dict(case=case, round=i + 1, **pair)), flush=True)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--trial"]:
        print(json.dumps(trial(Path(sys.argv[2]), sys.argv[3], Path(sys.argv[4]))))
    else:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument(
            "--cpp",
            type=Path,
            required=True,
            help="Directory holding the C++ extension",
        )
        parser.add_argument("--rust", type=Path, default=HERE.parents[1] / "dist")
        parser.add_argument(
            "--suite",
            choices=["echo", "memory", "durable", "replay-memory"],
            default="echo",
        )
        parser.add_argument("--rounds", type=int, default=6)
        args = parser.parse_args()
        if args.cpp.resolve() == args.rust.resolve() or args.rounds < 1:
            parser.error("Use two distinct build directories and at least one round")
        compare(args)
