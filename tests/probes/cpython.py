import os
import sys
import runtime_client as ric

ric.initialize_client("python")
if mode := os.getenv("SNAP_TEST"):
    from snapstart import snapstart

    def before():
        print("before")
        if mode == "before":
            raise ValueError(mode)

    def after(seed):
        assert len(seed) == 32
        print("after", seed[:8].hex())
        if mode == "after":
            raise ValueError(mode)

    snapstart(before, after)
    print("ready")
    sys.exit(0)

ric.init_error("Init", "{}")
ric.restore_next()
ric.restore_error("Restore", "{}")
for attempt in range(1, 5):
    body, headers = ric.next()
    assert headers["Lambda-Runtime-Aws-Tenant-Id"] == "tenant"
    assert headers["Lambda-Runtime-Deadline-Ms"] == 1900000000000
    assert headers["Lambda-Runtime-Trace-Id"] == "trace-123"
    assert headers["Lambda-Runtime-Invoked-Function-Arn"] == "arn:example"
    assert headers["Lambda-Runtime-Client-Context"] == "context"
    assert headers["Lambda-Runtime-Cognito-Identity"] == "identity"
    request = headers["Lambda-Runtime-Aws-Request-Id"]
    inv = headers["Lambda-Runtime-Invocation-Id"]
    kind = headers["Content-Type"]
    if attempt == 1:
        ric.post_invocation_result(request, body, kind, inv)
    elif attempt == 2:
        ric.post_error(request, "{}", "trace", inv, "Handler")
    else:
        stream = ric.open_stream(request, kind, inv)
        ric.write_stream(stream, b"first")
        assert sys.stdin.buffer.read(1)
        if attempt == 3:
            ric.write_stream(stream, b"")
            for _ in range(4):
                ric.write_stream(stream, body)
            ric.finish_stream(stream)
        else:
            ric.finish_stream(stream, "Midstream", "{}")
        try:
            ric.write_stream(stream, b"later")
        except RuntimeError:
            pass
        else:
            raise AssertionError("closed stream accepted data")
