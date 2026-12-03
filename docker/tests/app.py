from snapshot_restore_py import register_after_restore, register_before_snapshot


def handler(event, context):
    if event["value"] == "fail":
        raise ValueError("fixture failure")
    return {"id": context.aws_request_id, "n": len(event["value"])}


@register_before_snapshot
def before():
    global paused
    paused = True


@register_after_restore
def after():
    assert paused
