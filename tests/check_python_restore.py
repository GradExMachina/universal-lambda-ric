"""Test AWS's Python bootstrap with the Rust extension and a simulated restore."""

from http.client import parse_headers
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HANDLER = """
import os
from pathlib import Path
from snapshot_restore_py import register_before_snapshot, register_after_restore
import runtime_client

assert Path(runtime_client.__file__).resolve().parent == Path(os.environ["ADDON"])
steps = []
def mark(s):
    steps.append(s)
    Path("steps").write_text(",".join(steps))
    if os.environ["FAIL"] == s:
        raise RuntimeError(s + " failed")

@register_before_snapshot
def before():
    mark("before")

@register_after_restore
def after():
    mark("after")

def handler(event, context):
    mark("invoke")
    return [steps, event]
"""


def call(listener, expected, reply=b"", code=200, inspect=None):
    s, _ = listener.accept()
    with s, s.makefile("rb") as file:
        s.settimeout(8)
        start = file.readline().decode().split()
        assert start[:2] == [expected[0], "/2018-06-01/runtime/" + expected[1]], start
        h = parse_headers(file)
        data = file.read(int(h.get("Content-Length", "0")))
        if inspect:
            inspect()
        head = (
            f"HTTP/1.1 {code} OK\r\nConnection: close\r\nContent-Type: application/json\r\n"
            "Lambda-Runtime-Aws-Request-Id: test\r\nLambda-Runtime-Deadline-Ms: 1900000000000\r\n"
            f"Content-Length: {len(reply)}\r\n\r\n"
        ).encode()
        s.sendall(head + reply)
        return h, data


def trial(init, fail):
    with socket.socket() as listener, tempfile.TemporaryDirectory() as work:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(10)
        Path(work, "demo.py").write_text(HANDLER)
        addon = str(ROOT / "dist/json")
        env = dict(
            os.environ,
            ADDON=addon,
            FAIL=fail,
            AWS_LAMBDA_INITIALIZATION_TYPE=init,
            AWS_LAMBDA_RUNTIME_API="127.0.0.1:" + str(listener.getsockname()[1]),
            AWS_EXECUTION_ENV="AWS_Lambda_python3.12",
            LAMBDA_TASK_ROOT=work,
            PYTHONPATH=os.pathsep.join([addon, os.environ.get("PYTHONPATH", "")]),
        )
        with subprocess.Popen(
            [sys.executable, "-m", "awslambdaric", "demo.handler"],
            env=env,
            cwd=work,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        ) as p:
            try:
                steps = [] if init != "snap-start" else ["before", "after"]
                if steps and fail != "before":

                    def inspect():
                        assert Path(work, "steps").read_text() == "before"

                    call(listener, ("GET", "restore/next"), inspect=inspect)
                if fail:
                    path, kind, rc = (
                        ("init/error", "BeforeSnapshot", 64)
                        if fail == "before"
                        else ("restore/error", "AfterRestore", 65)
                    )
                    h, data = call(listener, ("POST", path), code=202)
                    assert (
                        h["Lambda-Runtime-Function-Error-Type"]
                        == f"Runtime.{kind}Error"
                    )
                    assert json.loads(data)["errorMessage"] == fail + " failed"
                    assert p.wait(8) == rc
                else:
                    call(listener, ("GET", "invocation/next"), reply=b"42")
                    _, data = call(
                        listener, ("POST", "invocation/test/response"), code=202
                    )
                    assert json.loads(data) == [steps + ["invoke"], 42]
            except BaseException:
                if p.poll() is None:
                    p.kill()
                print(
                    p.communicate()[0].decode(errors="replace")[-500:], file=sys.stderr
                )
                raise
            finally:
                if p.poll() is None:
                    p.kill()
    print("PASS Python bootstrap", init, fail or "success")


if __name__ == "__main__":
    for init, fail in [
        ("on-demand", ""),
        ("snap-start", ""),
        ("snap-start", "before"),
        ("snap-start", "after"),
    ]:
        trial(init, fail)
