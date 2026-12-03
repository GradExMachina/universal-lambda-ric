import sys
import runtime_client as c

c.initialize_client("python")
n, chunks = map(int, sys.argv[1:])
for _ in range(n):
    body, headers = c.next()
    request = headers["Lambda-Runtime-Aws-Request-Id"]
    inv = headers["Lambda-Runtime-Invocation-Id"]
    kind = headers["Content-Type"]
    if not chunks:
        c.post_invocation_result(request, body, kind, inv)
    else:
        s = c.open_stream(request, kind, inv)
        for _ in range(chunks):
            c.write_stream(s, body)
        c.finish_stream(s)
