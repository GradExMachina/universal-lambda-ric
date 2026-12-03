from typing import assert_type

from aws_events import parse_event


def check(payload: bytes, context: bytes) -> None:
    msg = parse_event("sqs::SqsEvent", payload, context)["payload"]["Records"][0]
    assert_type(msg["body"], str | None)
    invocation = parse_event("durable::Invocation", payload, context)
    assert_type(invocation["payload"]["DurableExecutionArn"], str)
