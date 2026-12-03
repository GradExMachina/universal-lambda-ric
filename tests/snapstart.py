"""Verify hook ordering, error routing and fresh seeds against a local mock."""

import json
import os
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from conformance import BASE, ERROR, ROOT


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status):
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self.server.calls.append(("GET", self.path))
        self.reply(self.server.restore_status)

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.calls.append(
            ("POST", self.path, self.headers[ERROR], bool(body.get("errorMessage")))
        )
        self.reply(202)


def check(cmd, server):
    get = ("GET", BASE + "restore/next")
    init = ("POST", BASE + "init/error", "Runtime.BeforeSnapshotError", True)
    restore = ("POST", BASE + "restore/error", "Runtime.AfterRestoreError", True)
    tokens = set()
    for mode, calls, lines in [
        ("normal", [], ["ready"]),
        ("ok", [get], ["before", "after", "ready"]),
        ("ok", [get], ["before", "after", "ready"]),
        ("before", [init], ["before"]),
        ("after", [get, restore], ["before", "after"]),
        ("non200", [get], ["before"]),
    ]:
        server.calls = []
        server.restore_status = 202 if mode == "non200" else 200
        env = dict(
            os.environ,
            AWS_LAMBDA_RUNTIME_API=f"127.0.0.1:{server.server_port}",
            AWS_LAMBDA_INITIALIZATION_TYPE=(
                "on-demand" if mode == "normal" else "snap-start"
            ),
            SNAP_TEST=mode,
            PYTHONPATH="dist:bindings/python",
        )
        p = subprocess.run(
            cmd, env=env, cwd=ROOT, timeout=45, capture_output=True, text=True
        )
        detail = (cmd, mode, server.calls, p.returncode, p.stderr[-800:])
        assert server.calls == calls, detail
        assert (p.returncode == 0) == ("ready" in lines), detail
        output = [s.strip().split(" ", 1) for s in p.stdout.splitlines() if s.strip()]
        assert [s[0] for s in output] == lines, detail
        if mode == "ok":
            tokens.add(output[1][1])
    assert len(tokens) == 2, "repeated seed"
    print("SnapStart contract passed for", " ".join(cmd), flush=True)


def main():
    commands = [
        ["target/release/examples/protocol"],
        ["dist/cpp-probe"],
        [os.getenv("NODE", "node"), "tests/probes/node.cjs"],
        [sys.executable, "tests/probes/cpython.py"],
        ["dist/go-probe"],
        [os.getenv("RUBY", "ruby"), "tests/probes/ruby.rb"],
        [os.getenv("DOTNET", "dotnet"), "dist/dotnet/Probe.dll"],
        ["dist/swift-probe"],
        ["dist/dart-probe"],
        ["Rscript", "--vanilla", "tests/probes/r.R"],
        ["perl", "tests/probes/perl.pl"],
        [
            "julia",
            "--startup-file=no",
            "--project=bindings/julia",
            "tests/probes/julia.jl",
        ],
        [
            "pwsh",
            "-NoProfile",
            "-NonInteractive",
            "-File",
            "tests/probes/powershell.ps1",
        ],
        ["dist/zig-bootstrap", "snapshot-test"],
    ]
    if sys.argv[1:]:
        commands = [sys.argv[1:]]
    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for cmd in commands:
                check(cmd, server)
        finally:
            server.shutdown()
            thread.join()


if __name__ == "__main__":
    main()
