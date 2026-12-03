"""One wire contract for every binding. No cloud account or SDK required."""

from base64 import b64decode
from http.client import parse_headers
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import sys
import threading

ROOT = Path(__file__).resolve().parents[1]
BASE = "/2018-06-01/runtime/"
BODY = bytes(range(256)) * 8192
KIND = "application/octet-stream"
ERROR = "Lambda-Runtime-Function-Error-Type"
ATTEMPT = "Lambda-Runtime-Invocation-Id"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    disable_nagle_algorithm = True

    def log_message(self, *args):
        pass

    def ack(self, status=202):
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self.server.calls.append(self.path)
        if self.path == BASE + "restore/next":
            self.ack(200)
            return
        assert self.path == BASE + "invocation/next"
        self.server.attempt += 1
        self.send_response(200)
        for k, v in {
            "Lambda-Runtime-Aws-Request-Id": "same-event",
            ATTEMPT: str(self.server.attempt),
            "Lambda-Runtime-Deadline-Ms": "1900000000000",
            "Lambda-Runtime-Aws-Tenant-Id": "tenant",
            "Lambda-Runtime-Trace-Id": "trace-123",
            "Lambda-Runtime-Invoked-Function-Arn": "arn:example",
            "Lambda-Runtime-Client-Context": "context",
            "Lambda-Runtime-Cognito-Identity": "identity",
            "Content-Type": KIND,
            "Content-Length": str(len(BODY)),
        }.items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(BODY)

    def chunk(self):
        length = int(self.rfile.readline(), 16)
        body = self.rfile.read(length)
        assert self.rfile.read(2) == b"\r\n"
        return body

    def streamed(self, failed):
        h = self.headers
        assert h["Content-Type"] == KIND
        assert h["Lambda-Runtime-Function-Response-Mode"] == "streaming"
        assert h["Transfer-Encoding"] == "chunked" and "Content-Length" not in h
        assert ERROR in h["Trailer"]
        assert "Lambda-Runtime-Function-Error-Body" in h["Trailer"]
        assert self.chunk() == b"first"
        # A buffered writer deadlocks here. The next write is allowed only
        # after the receiver acknowledges the first chunk through stdin.
        self.server.process.stdin.write(b"y")
        self.server.process.stdin.flush()
        if not failed:
            for _ in range(4):
                assert self.chunk() == BODY
        assert self.rfile.readline() == b"0\r\n"
        trailers = parse_headers(self.rfile)
        if failed:
            assert trailers[ERROR] == "Midstream"
            assert (
                b64decode(trailers["Lambda-Runtime-Function-Error-Body"], validate=True)
                == b"{}"
            )
        else:
            assert not list(trailers)

    def do_POST(self):
        self.server.calls.append(self.path)
        h = self.headers
        if self.path in [BASE + "init/error", BASE + "restore/error"]:
            assert h[ERROR] == ("Init" if "/init/" in self.path else "Restore")
            assert self.rfile.read(int(h["Content-Length"])) == b"{}"
            assert h["Content-Type"] == "application/json"
        else:
            i = self.server.attempt
            assert h.get_all(ATTEMPT) == [str(i)]
            if i == 1:
                assert h["Content-Type"] == KIND
                assert self.rfile.read(int(h["Content-Length"])) == BODY
            elif i == 2:
                assert h[ERROR] == "Handler"
                assert h["Lambda-Runtime-Function-XRay-Error-Cause"] == "trace"
                assert self.rfile.read(int(h["Content-Length"])) == b"{}"
            else:
                self.streamed(i == 4)
        self.ack()


def run(argv):
    expected = ["init/error", "restore/next", "restore/error"]
    for end in ["response", "error", "response", "response"]:
        expected.extend(["invocation/next", "invocation/same-event/" + end])
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.calls = []
        server.attempt = 0
        env = dict(
            os.environ,
            AWS_LAMBDA_RUNTIME_API="%s:%s" % server.server_address,
            PYTHONPATH=str(ROOT / "dist"),
        )
        with subprocess.Popen(argv, cwd=ROOT, env=env, stdin=subprocess.PIPE) as proc:
            server.process = proc
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                assert proc.wait(timeout=20) == 0, argv
                assert server.calls == [BASE + p for p in expected]
            finally:
                if proc.poll() is None:
                    proc.kill()
                server.shutdown()
                thread.join()
    print("PASS", argv[0], flush=True)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        run(sys.argv[1:])
    else:
        run(["target/release/examples/protocol"])
        run(["dist/cpp-probe"])
        run([os.getenv("NODE", "node"), "tests/probes/node.cjs"])
        run([sys.executable, "tests/probes/cpython.py"])
