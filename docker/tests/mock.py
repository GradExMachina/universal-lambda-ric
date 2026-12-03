"""Run in an isolated container sharing only loopback with the handler."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import time
import sys

values = ["abc", "x" * (11 * 512 * 1024), "fail", ""]
snapshot = sys.argv[2] == "1"
if sys.argv[1] in ("go", "perl", "rust", "dotnet"):
    values.extend(["stream", "again"])
if sys.argv[1] == "swift-stream":
    values = ["stream", "fail", "stream"]
base = "/2018-06-01/runtime/invocation/"


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/2018-06-01/runtime/restore/next":
            assert snapshot and not self.server.restored
            self.server.restored = True
            self.send_response(200)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        assert snapshot == self.server.restored
        assert self.path == base + "next" and not self.server.pending
        self.server.pending = True
        i = self.server.count
        b = json.dumps({"value": values[i]}).encode()
        self.send_response(200)
        for k, v in {
            "Content-Length": len(b), "Content-Type": "application/json",
            "Lambda-Runtime-Aws-Request-Id": "request",
            "Lambda-Runtime-Invoked-Function-Arn": "arn:aws:lambda:us-east-1:123456789012:function:demo",
            "Lambda-Runtime-Deadline-Ms": int(time.time() * 1000) + 60000,
            "Lambda-Runtime-Trace-Id": "Root=1-00000000-000000000000000000000001;Sampled=0",
        }.items():
            self.send_header(k, str(v))
        if i != 3:
            self.send_header("Lambda-Runtime-Invocation-Id", "attempt-" + str(i))
        self.end_headers()
        self.wfile.write(b)

    def do_POST(self):
        i = self.server.count
        data = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        assert self.server.pending, (self.path, data[:500])
        attempt = "attempt-" + str(i) if i != 3 else None
        assert self.headers.get("Lambda-Runtime-Invocation-Id") == attempt
        if values[i] == "stream":
            assert self.path == base + "request/response"
            assert self.headers["Lambda-Runtime-Function-Response-Mode"] == "streaming"
            assert self.headers["Transfer-Encoding"] == "chunked"
            if sys.argv[1] == "rust":
                assert self.headers["Content-Type"] == "application/vnd.awslambda.http-integration-response"
                meta = json.loads(self.rfile.read(int(self.rfile.readline(), 16)))
                assert meta["statusCode"] == 200 and self.rfile.read(2) == b"\r\n"
                assert int(self.rfile.readline(), 16) == 8
                assert self.rfile.read(10) == bytes(8) + b"\r\n"
            size = chunks = 0
            while n := int(self.rfile.readline(), 16):
                assert self.rfile.read(n) == b"a" * n
                assert self.rfile.read(2) == b"\r\n"
                size += n
                chunks += 1
            assert self.rfile.readline() == b"\r\n"
            assert chunks > 1 and size == 8 * 1024 * 1024
        elif values[i] == "fail":
            assert self.path == base + "request/error" and json.loads(data)["errorMessage"]
        else:
            assert self.path == base + "request/response", (self.path, data[:500])
            assert json.loads(data) == {"id": "request", "n": len(values[i])}, data[:500]
        self.send_response(202)
        self.send_header("Content-Length", "0")
        self.end_headers()
        self.server.pending = False
        self.server.count += 1


class Server(HTTPServer):
    count = 0
    pending = False
    restored = False

    def handle_error(self, *_):
        raise


with Server(("127.0.0.1", 9001), Mock) as server:
    print("ready", flush=True)
    while server.count < len(values):
        server.handle_request()
