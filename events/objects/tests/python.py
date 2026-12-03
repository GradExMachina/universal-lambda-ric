import os
from catalog import source
from sqs import (
    SqsEvent,
    SqsMessage,
    SqsMessageAttribute,
    SqsBatchResponse,
    BatchItemFailure,
)

sample = SqsEvent.parse(os.environ["SAMPLE"].encode())
msg, empty = sample.records
assert isinstance(msg, SqsMessage) and msg.message_id == "" and msg.body == "café"
assert msg.attributes["__proto__"] == "42" and msg.event_source_arn == "arn:example"
assert not hasattr(msg, "extra")
assert empty.body is None and empty.attributes == {} and empty.message_attributes == {}
attr = msg.message_attributes["probe"]
assert isinstance(attr, SqsMessageAttribute) and attr.binary_value == b"\x00\xff"
assert attr.binary_list_values == [b"\x00"] and attr.string_list_values == ["a", "b"]
assert SqsMessage.parse(b'{"body":"a\\u0000b"}').body == "a\x00b"
assert BatchItemFailure.parse(b'{"itemIdentifier":"r"}').item_identifier == "r"
for cls, data in [
    (SqsEvent, b""),
    (SqsEvent, b"{}"),
    (SqsEvent, b'{"Records":[1]}'),
    (SqsEvent, b'{"Records":[]} trailing'),
    (SqsMessageAttribute, b'{"binaryValue":"?"}'),
    (SqsMessage, b'{"body":"\xff"}'),
]:
    try:
        cls.parse(data)
    except ValueError:
        continue
    raise AssertionError("invalid input accepted")

fixtures = source() / "fixtures"
assert SqsEvent.parse((fixtures / "example-sqs-event.json").read_bytes()).records
assert SqsBatchResponse.parse(
    (fixtures / "example-sqs-batch-response.json").read_bytes()
).batch_item_failures
