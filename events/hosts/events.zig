// Optional Rust decoders. This module is separate from the Zig-only bootstrap.
extern fn ric_event_check(model: [*]const u8, name_len: usize, payload: [*]const u8, size: usize) i32;

pub fn check(model: []const u8, payload: []const u8) i32 {
    return ric_event_check(model.ptr, model.len, payload.ptr, payload.len);
}
