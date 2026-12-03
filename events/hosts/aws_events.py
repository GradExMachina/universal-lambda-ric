"""Opt-in AWS event validation. Wire keys and extra fields survive parsing."""

from ctypes import CDLL, c_char_p, c_int32, c_size_t
from pathlib import Path

_lib = CDLL(
    str(Path(__file__).resolve().parents[2] / "dist/events/libuniversal_ric_events.so")
)
_check = _lib.ric_event_check
_check.argtypes = [c_char_p, c_size_t, c_char_p, c_size_t]
_check.restype = c_int32


def validate(model: str, payload: bytes) -> None:
    if not isinstance(payload, bytes):
        raise TypeError("expected payload bytes")
    name = model.encode("utf-8")
    status = _check(name, len(name), payload, len(payload))
    if status == 1:
        raise KeyError("unknown or unbuilt event model")
    if status == 2:
        raise ValueError("invalid event payload")
    if status:
        raise RuntimeError("event model check failed")


def parse_event(model: str, payload: bytes, context: bytes):
    import runtime_client

    validate(model, payload)
    return runtime_client.parse_event(payload, context)
