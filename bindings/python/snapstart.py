"""Call once from a custom bootstrap, after init and before the first poll."""

import os

import runtime_client


def snapstart(before, after):
    if os.getenv("AWS_LAMBDA_INITIALIZATION_TYPE") != "snap-start":
        return
    try:
        before()
    except Exception:
        runtime_client.init_error(
            "Runtime.BeforeSnapshotError", '{"errorMessage":"Before snapshot failed"}'
        )
        raise
    runtime_client.restore_next()
    try:
        after(os.urandom(32))
    except Exception:
        runtime_client.restore_error(
            "Runtime.AfterRestoreError", '{"errorMessage":"After restore failed"}'
        )
        raise
