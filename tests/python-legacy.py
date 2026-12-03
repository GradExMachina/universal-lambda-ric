"""Wire tests. The client runs in a subprocess so both native builds work."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import sys
import threading
import unittest

BASE = "/2018-06-01/runtime/invocation/"
RUST = os.getenv("RIC_NATIVE_CLIENT") == "rust"
BODY = bytes(range(256)) * 8192
HEADERS = {
    "Lambda-Runtime-Aws-Request-Id": "request",
    "Lambda-Runtime-Trace-Id": "trace",
    "Lambda-Runtime-Invoked-Function-Arn": "arn",
    "Lambda-Runtime-Deadline-Ms": 1930000000012,
    "Lambda-Runtime-Client-Context": '{"client":true}',
    "Content-Type": "application/octet-stream",
    "Lambda-Runtime-Cognito-Identity": '{"identity":1}',
    "Lambda-Runtime-Aws-Tenant-Id": "tenant",
    "Lambda-Runtime-Invocation-Id": "invoke",
}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    disable_nagle_algorithm = True

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path in ("/wait", "/release"):
            assert self.server.pending.wait(5)
            if self.path == "/release":
                self.server.release.set()
            self.send_response(204)
            self.end_headers()
            return
        assert self.path == BASE + "next"
        assert self.headers["User-Agent"] == "probe/1"
        mode = next(self.server.replies)
        self.send_response(503 if mode == "fail" else 200)
        for key, value in HEADERS.items():
            if mode != "missing" or key != "Lambda-Runtime-Aws-Request-Id":
                self.send_header(key, value)
        if mode == "chunked":
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for chunk in (BODY[:17], BODY[17:]):
                self.wfile.write(f"{len(chunk):x}\r\n".encode() + chunk + b"\r\n")
            self.wfile.write(b"0\r\nX-End: yes\r\n\r\n")
            return
        if mode == "long":
            self.server.pending.set()
            assert self.server.release.wait(5)
            self.server.release.clear()
            self.server.pending.clear()
        body = b"" if mode in ("missing", "fail") else BODY
        self.send_header("Content-Length", len(body))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.posts.append((self.path, self.headers, data))
        if self.path == BASE + "hold/response":
            self.server.pending.set()
            assert self.server.release.wait(5)
        self.send_response(500 if "/fail/" in self.path else 202)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")


def probe():
    from concurrent.futures import ThreadPoolExecutor
    import http.client
    import runtime_client as c

    check = unittest.TestCase()
    c.initialize_client("probe/1")

    def unblock(reset=False):
        conn = http.client.HTTPConnection(os.environ["AWS_LAMBDA_RUNTIME_API"])
        # /wait returns only after native I/O starts. Another Python thread
        # must acquire the GIL to send /release and finish the native call.
        for path in ("/wait", "/release"):
            conn.request("GET", path)
            reply = conn.getresponse()
            assert reply.status == 204
            reply.read()
            if reset and path == "/wait":
                c.initialize_client("probe/1")
        conn.close()

    with ThreadPoolExecutor(1) as threads:
        pending = threads.submit(c.next)
        unblock()
        assert pending.result() == (BODY, HEADERS)
    assert c.next() == (BODY, HEADERS)
    for _ in range(2):
        with check.assertRaisesRegex(RuntimeError, "^Failed to get next$"):
            c.next()
    assert c.next() == (BODY, HEADERS)
    assert (
        c.post_invocation_result("request", BODY, "application/unknown", "invoke")
        is None
    )
    assert c.post_error("request", '{"message":"é"}', '{"cause":1}', None) is None
    with check.assertRaisesRegex(RuntimeError, "Failed to post invocation response"):
        c.post_invocation_result("fail", b"{}", "application/json", None)
    with check.assertRaisesRegex(RuntimeError, "Failed to post invocation error"):
        c.post_error("fail", "{}", "", None)
    with check.assertRaisesRegex(RuntimeError, "Wrong arguments"):
        c.post_invocation_result("request", "not bytes", "application/json", None)
    with check.assertRaisesRegex(RuntimeError, "Wrong arguments"):
        c.post_error("request", "{}", "{}")

    if RUST:
        with ThreadPoolExecutor(1) as threads:
            pending = threads.submit(
                c.post_invocation_result, "hold", b"{}", "application/json", None
            )
            unblock(reset=True)
            assert pending.result() is None
            assert c.next() == (BODY, HEADERS)


def test_contract():
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.replies = iter(["long", "chunked", "fail", "missing", "full", "full"])
        server.posts = []
        server.pending = threading.Event()
        server.release = threading.Event()
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        try:
            subprocess.run(
                [sys.executable, __file__],
                env=dict(
                    os.environ,
                    AWS_LAMBDA_RUNTIME_API="%s:%s" % server.server_address,
                    PYTHONPATH=os.environ.get(
                        "NATIVE_DIR", str(Path(__file__).resolve().parents[1])
                    ),
                ),
                check=True,
                timeout=15,
            )
        finally:
            server.shutdown()
            thread.join()
    assert len(server.posts) == (5 if RUST else 4)
    path, headers, body = server.posts[0]
    assert path == BASE + "request/response"
    assert headers["Content-Type"] == "application/unknown"
    assert headers["User-Agent"] == "probe/1"
    assert headers["Lambda-Runtime-Invocation-Id"] == "invoke"
    assert body == BODY
    path, headers, body = server.posts[1]
    assert path == BASE + "request/error"
    assert headers["Content-Type"] == "application/json"
    assert headers["Lambda-Runtime-Function-XRay-Error-Cause"] == '{"cause":1}'
    assert "Lambda-Runtime-Invocation-Id" not in headers
    assert body == '{"message":"é"}'.encode()


if __name__ == "__main__":
    probe()
