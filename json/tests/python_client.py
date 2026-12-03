import json
import math
from pathlib import Path
import runtime_client as c
from model import Context, LambdaEvent

p = Path(__file__).parent
e: LambdaEvent[list[int]] = c.parse_event(b"[1,2,3]", (p / "context.json").read_bytes())
assert e == json.loads((p / "event.json").read_bytes())
assert e["context"].keys() == Context.__annotations__.keys()
for data in [
    b"null",
    b"-0",
    b"-0.0",
    b"1.2345678901234567",
    b"18446744073709551616",
    b"-9223372036854775809",
    b'{"a":1,"a":2}',
    '["a\\u0000🪿",false,true]'.encode(),
]:
    value, expected = c.parse_json(data), json.loads(data)
    assert type(value) is type(expected) and value == expected
assert math.copysign(1, c.parse_json(b"-0.0")) == -1
for data in [b"", b"false true", b"{", b"[1,]", b"NaN", b"[-0,NaN]"]:
    try:
        c.parse_json(data)
    except ValueError:
        pass
    else:
        raise AssertionError(data)
try:
    c.parse_event(b"0", b"{}")
except ValueError:
    pass
else:
    raise AssertionError("invalid context")
print("PASS Python visitor and typed event")
