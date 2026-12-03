const std = @import("std");
const model = @import("model");

test "normalized event" {
    const event = try std.json.parseFromSlice(model.LambdaEvent([]i32), std.testing.allocator, @embedFile("event.json"), .{});
    defer event.deinit();
    const ctx = event.value.context;
    try std.testing.expectEqualStrings("pool", ctx.identity.?.identityPoolId);
    try std.testing.expect(ctx.deadline == 1900000000000);
    try std.testing.expect(ctx.xray_trace_id == null);
    try std.testing.expect(event.value.payload[2] == 3);
}
