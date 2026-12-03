"""Run AWS's real durable SDK through the Python RIC and a loopback bridge."""

import json
import os
import sys
from time import perf_counter_ns as clock

from aws_durable_execution_sdk_python import durable_execution
from aws_durable_execution_sdk_python.config import Duration
from aws_durable_execution_sdk_python.execution import (
    DurableExecutionInvocationInput,
    DurableExecutionInvocationInputWithClient,
)
from aws_durable_execution_sdk_python_testing import DurableFunctionTestRunner


def workflow(control, case, fixtures):
    os.environ["AWS_EXECUTION_ENV"] = (
        f"AWS_Lambda_python{sys.version_info.major}.{sys.version_info.minor}"
    )
    from awslambdaric.lambda_config import LambdaConfigProvider
    from awslambdaric.lambda_runtime_client import LambdaRuntimeClient

    import runtime_client

    use_serde = os.getenv("FADEWS_DECODER") == "serde"

    config = LambdaConfigProvider(["ric", "demo.handler"])
    client = LambdaRuntimeClient(config.api_address, config.use_thread_polling)
    per_wait, size = (1, 128 * 1024) if case == "small" else (4, 176 * 1024)
    count = 8 * per_wait
    page_limit = None if case == "paged" else 6 * 1024**2
    calls = 0

    @durable_execution
    def handler(event, context):
        assert event == {"test": True}
        total = 0
        for i in range(count):

            def step(_):
                nonlocal calls
                calls += 1
                return str(i % 10) * size

            value = context.step(step, name=f"page-{i}")
            assert len(value) == size and value[0] == str(i % 10)
            total += len(value)
            if (i + 1) % per_wait == 0:
                context.wait(Duration.from_hours(1))
        return total

    def bridge(event, context):
        obj = event.to_json_dict()
        encode = lambda x: json.dumps(x, separators=(",", ":")).encode()
        raw = encode(obj)
        state_bytes = len(raw) - len(encode(dict(obj, InitialExecutionState={}))) + 2
        control(raw)
        t0 = clock()
        request = client.wait_next_invocation()
        if use_serde:
            data = runtime_client.parse_json(request.event_body)
        else:
            data = client.marshaller.unmarshal_request(
                request.event_body, request.content_type
            )
        t1 = clock()
        # Restore the simulator's out-of-band service client. The SDK handles
        # checkpoints and fetches additional pages outside the Runtime API.
        event_with_client = DurableExecutionInvocationInputWithClient.from_durable_execution_invocation_input(
            DurableExecutionInvocationInput.from_json_dict(data), event.service_client
        )
        result = handler(event_with_client, context)
        t2 = clock()
        message, kind = client.marshaller.marshal_response(result)
        client.post_invocation_result(
            request.invoke_id, message, kind, request.invocation_id
        )
        t3 = clock()
        reply = control("reply")
        assert request.event_body == raw and reply == message.encode()
        if case == "capture":
            (fixtures / f"{len(samples)}.in").write_bytes(raw)
            (fixtures / f"{len(samples)}.out").write_bytes(reply)
        samples.append(
            dict(
                state=state_bytes,
                received=len(raw),
                sent=len(reply),
                paged=bool(data["InitialExecutionState"]["NextMarker"]),
                transport_ms=(t1 - t0 + t3 - t2) / 1e6,
                active_ms=(t3 - t0) / 1e6,
            )
        )
        return json.loads(reply)

    measured = []
    runs = 0 if case == "capture" else int(os.environ.get("RUNS", "5"))
    for run in range(-1, runs):
        calls = 0
        samples = []
        with DurableFunctionTestRunner(
            handler=bridge,
            skip_time=True,
            max_invocation_page_bytes=page_limit,
            poll_interval=0.01,
        ) as runner:
            result = runner.run(input='{"test":true}', timeout=30)
        assert not result.error, result.error
        assert int(result.result) == count * size
        assert calls == count and len(samples) == 9
        assert any(s["paged"] for s in samples) == (case == "paged")
        if run >= 0:
            measured.append(samples)
    return measured
