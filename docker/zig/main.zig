const std = @import("std");
const ric = @import("bootstrap.zig");

fn handler(a: std.mem.Allocator, event: ric.Invocation) ![]const u8 {
    const input = try std.json.parseFromSliceLeaky(struct { value: []const u8 }, a, event.body, .{});
    if (std.mem.eql(u8, input.value, "fail")) return error.FixtureFailure;
    return std.json.stringifyAlloc(a, .{ .id = event.id, .n = input.value.len }, .{});
}

pub fn main() !void {
    try ric.run(handler, before, after);
}

fn before() !void {}
fn after(_: [32]u8) !void {}
