from typing import assert_type

from sqs import SqsEvent, SqsMessage, SqsMessageAttribute

event = SqsEvent.parse(b'{"Records":[{}]}')
msg = assert_type(event.records[0], SqsMessage)
assert_type(msg.body, str | None)
assert_type(msg.message_attributes, dict[str, SqsMessageAttribute])
assert_type(msg.message_attributes["probe"].binary_value, bytes | None)
