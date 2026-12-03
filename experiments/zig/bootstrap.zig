// Standalone custom runtime. Zig 0.13, standard library only.
const std = @import("std");
const bytes = []const u8;
const eq = std.mem.eql;
const alloc = std.heap.page_allocator;
const json_header = std.http.Header{ .name = "Content-Type", .value = "application/json" };

pub const Runtime = struct {
    http: std.http.Client,
    base: bytes,

    fn post(self: *Runtime, path: bytes, body: bytes, extra: []const std.http.Header) !void {
        const url = try std.mem.concat(alloc, u8, &.{ self.base, path });
        defer alloc.free(url);
        const res = try self.http.fetch(.{ .location = .{ .url = url }, .method = .POST, .payload = body, .extra_headers = extra, .redirect_behavior = .not_allowed });
        if (res.status != .accepted) return error.PostFailed;
    }
    fn report(self: *Runtime, restore: bool) !void {
        try self.post(if (restore) "restore/error" else "init/error", "{\"errorMessage\":\"Snapshot hook failed\"}", &.{ json_header, .{ .name = "Lambda-Runtime-Function-Error-Type", .value = if (restore) "Runtime.AfterRestoreError" else "Runtime.BeforeSnapshotError" } });
    }
    fn restoreNext(self: *Runtime) !void {
        const url = try std.mem.concat(alloc, u8, &.{ self.base, "restore/next" });
        defer alloc.free(url);
        const res = try self.http.fetch(.{ .location = .{ .url = url }, .keep_alive = false, .redirect_behavior = .not_allowed });
        if (res.status != .ok) return error.RestoreFailed;
    }
    pub fn snapstart(self: *Runtime, before: anytype, after: anytype) !void {
        if (!eq(u8, std.posix.getenv("AWS_LAMBDA_INITIALIZATION_TYPE") orelse "", "snap-start")) return;
        before() catch |err| {
            try self.report(false);
            return err;
        };
        try self.restoreNext();
        var seed: [32]u8 = undefined;
        std.posix.getrandom(&seed) catch |err| {
            try self.report(true);
            return err;
        };
        after(seed) catch |err| {
            try self.report(true);
            return err;
        };
    }

    pub const StreamError = struct { kind: bytes, body: bytes };
    pub const Stream = struct {
        request: *std.http.Client.Request,
        pub fn write(self: Stream, data: bytes) !void {
            if (data.len == 0) return;
            try self.request.writeAll(data);
            try self.request.connection.?.flush();
        }
    };
    // A producer can send chunks as they become available. Return a
    // StreamError for an application failure, or propagate a transport error.
    pub fn stream(self: *Runtime, path: bytes, kind: bytes, attempt: bytes, producer: anytype) !void {
        const url = try std.mem.concat(alloc, u8, &.{ self.base, path });
        defer alloc.free(url);
        var buffer: [32768]u8 = undefined;
        const extra = [_]std.http.Header{
            .{ .name = "Content-Type", .value = kind },
            .{ .name = "Lambda-Runtime-Function-Response-Mode", .value = "streaming" },
            .{ .name = "Trailer", .value = "Lambda-Runtime-Function-Error-Type, Lambda-Runtime-Function-Error-Body" },
            .{ .name = "Lambda-Runtime-Invocation-Id", .value = attempt },
        };
        var req = try self.http.open(.POST, try std.Uri.parse(url), .{
            .keep_alive = false,
            .server_header_buffer = &buffer,
            .redirect_behavior = .not_allowed,
            .extra_headers = if (attempt.len > 0) &extra else extra[0..3],
        });
        defer req.deinit();
        req.transfer_encoding = .chunked;
        try req.send();
        const result: ?StreamError = try producer.run(Stream{ .request = &req });
        if (result) |e| {
            if (std.mem.indexOfAny(u8, e.kind, "\r\n") != null) return error.InvalidKind;
            const enc = std.base64.standard.Encoder;
            const tmp = try alloc.alloc(u8, enc.calcSize(e.body.len));
            defer alloc.free(tmp);
            try req.connection.?.writer().print("0\r\nLambda-Runtime-Function-Error-Type: {s}\r\nLambda-Runtime-Function-Error-Body: {s}\r\n\r\n", .{ e.kind, enc.encode(tmp, e.body) });
            try req.connection.?.flush();
        } else try req.finish();
        try req.wait();
        if (req.response.status != .accepted) return error.PostFailed;
    }

    const Echo = struct {
        body: bytes,
        chunks: usize,
        probe: usize,
        fn run(self: Echo, writer: Stream) !?StreamError {
            if (self.probe != 0) {
                try writer.write("first");
                if (try std.io.getStdIn().reader().readByte() != 'y') return error.NoAck;
                if (self.probe == 4) return StreamError{ .kind = "Midstream", .body = "{}" };
                try writer.write("");
            }
            if (self.chunks > 0) {
                for (0..self.chunks) |_| try writer.write(self.body);
            } else {
                var off: usize = 0;
                while (off < self.body.len) {
                    const end = @min(off + 65536, self.body.len);
                    try writer.write(self.body[off..end]);
                    off = end;
                }
            }
            return null;
        }
    };

    fn poll(self: *Runtime, uri: std.Uri, a: std.mem.Allocator, replay: bool) !Invocation {
        var id: bytes = "";
        var attempt: bytes = "";
        var kind = json_header.value;
        const body = blk: {
            var headers: [32768]u8 = undefined;
            var req = try self.http.open(.GET, uri, .{ .server_header_buffer = &headers, .redirect_behavior = .not_allowed });
            defer req.deinit();
            try std.posix.setsockopt(req.connection.?.stream.handle, std.posix.IPPROTO.TCP, std.posix.TCP.NODELAY, std.mem.asBytes(&@as(c_int, 1)));
            try req.send();
            try req.finish();
            try req.wait();
            if (req.response.status != .ok) return error.PollFailed;
            if (!replay) {
                if (req.response.content_type) |ct| kind = try a.dupe(u8, ct);
            }
            var iter = req.response.iterateHeaders();
            while (iter.next()) |h| {
                if (std.ascii.eqlIgnoreCase(h.name, "Lambda-Runtime-Aws-Request-Id")) id = try a.dupe(u8, h.value);
                if (std.ascii.eqlIgnoreCase(h.name, "Lambda-Runtime-Invocation-Id")) attempt = try a.dupe(u8, h.value);
            }
            break :blk try req.reader().readAllAlloc(a, 32 * 1024 * 1024);
        };
        if (id.len == 0) return error.MissingId;
        for (id) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return error.InvalidId;
        return .{ .body = body, .id = id, .attempt = attempt, .kind = kind };
    }

    fn invoke(self: *Runtime, uri: std.Uri, replay: bool, streaming: bool, chunks: usize, probe: usize) !void {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const a = arena.allocator();
        const event = try self.poll(uri, a, replay);
        const id = event.id;
        const attempt = event.attempt;
        const kind = event.kind;
        const body = event.body;
        var reply: bytes = body;
        if (replay) {
            const d = try std.json.parseFromSliceLeaky(std.json.Value, a, body, .{});
            const ops = d.object.get("InitialExecutionState").?.object.get("Operations").?.array.items;
            var n = ops.len;
            for (ops) |op| {
                if (op.object.get("StepDetails")) |step| n += step.object.get("Result").?.string.len;
            }
            reply = try std.fmt.allocPrint(a, "{d}", .{n});
        }
        const path = try std.mem.concat(a, u8, &.{ "invocation/", id, "/response" });
        if (probe == 2) {
            const errpath = try std.mem.concat(a, u8, &.{ "invocation/", id, "/error" });
            return self.post(errpath, "{}", &.{ json_header, .{ .name = "Lambda-Runtime-Function-Error-Type", .value = "Handler" }, .{ .name = "Lambda-Runtime-Function-XRay-Error-Cause", .value = "trace" }, .{ .name = "Lambda-Runtime-Invocation-Id", .value = attempt } });
        }
        if (streaming or probe >= 3)
            return self.stream(path, kind, attempt, Echo{ .body = reply, .chunks = if (probe == 3) 4 else chunks, .probe = probe });
        const headers = [_]std.http.Header{ .{ .name = "Content-Type", .value = kind }, .{ .name = "Lambda-Runtime-Invocation-Id", .value = attempt } };
        try self.post(path, reply, if (attempt.len > 0) &headers else headers[0..1]);
    }
};

// Each slice is valid until the invocation completes. Allocate results from
// the supplied arena, or return static bytes.
pub const Invocation = struct { body: bytes, id: bytes, attempt: bytes, kind: bytes };

pub fn run(handler: anytype, before: anytype, after: anytype) !void {
    const addr = std.posix.getenv("AWS_LAMBDA_RUNTIME_API") orelse return error.MissingEndpoint;
    const base = try std.mem.concat(alloc, u8, &.{ "http://", addr, "/2018-06-01/runtime/" });
    defer alloc.free(base);
    var c = Runtime{ .base = base, .http = .{ .allocator = alloc } };
    defer c.http.deinit();
    try c.snapstart(before, after);
    const url = try std.mem.concat(alloc, u8, &.{ base, "invocation/next" });
    defer alloc.free(url);
    const uri = try std.Uri.parse(url);
    while (true) {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const a = arena.allocator();
        const e = try c.poll(uri, a, false);
        const headers = [_]std.http.Header{ json_header, .{ .name = "Lambda-Runtime-Invocation-Id", .value = e.attempt } };
        const extra = headers[0..if (e.attempt.len == 0) @as(usize, 1) else 2];
        const reply = handler(a, e) catch |err| {
            const path = try std.mem.concat(a, u8, &.{ "invocation/", e.id, "/error" });
            const body = try std.json.stringifyAlloc(a, .{ .errorType = "Zig.Error", .errorMessage = @errorName(err) }, .{});
            try c.post(path, body, extra);
            continue;
        };
        const path = try std.mem.concat(a, u8, &.{ "invocation/", e.id, "/response" });
        try c.post(path, reply, extra);
    }
}

fn beforeSnapshot() !void {}
fn afterRestore(_: [32]u8) !void {}

pub fn main() !void {
    const addr = std.posix.getenv("AWS_LAMBDA_RUNTIME_API") orelse return error.MissingEndpoint;
    const base = try std.mem.concat(alloc, u8, &.{ "http://", addr, "/2018-06-01/runtime/" });
    defer alloc.free(base);
    var c = Runtime{ .base = base, .http = .{ .allocator = alloc } };
    defer c.http.deinit();
    var args = std.process.args();
    _ = args.next();
    const mode = args.next() orelse "echo";
    if (eq(u8, mode, "snapshot-test")) {
        try c.snapstart(testBefore, testAfter);
        try std.io.getStdOut().writer().writeAll("ready\n");
        return;
    }
    try c.snapstart(beforeSnapshot, afterRestore);
    const replay = eq(u8, mode, "replay");
    const binary = eq(u8, mode, "binary");
    const probe = eq(u8, mode, "protocol-test");
    if (probe) {
        try c.post("init/error", "{}", &.{ json_header, .{ .name = "Lambda-Runtime-Function-Error-Type", .value = "Init" } });
        try c.restoreNext();
        try c.post("restore/error", "{}", &.{ json_header, .{ .name = "Lambda-Runtime-Function-Error-Type", .value = "Restore" } });
    }
    const count: usize = if (probe) 4 else if (replay or binary) try std.fmt.parseInt(usize, args.next() orelse return error.MissingCount, 10) else std.math.maxInt(usize);
    const url = try std.mem.concat(alloc, u8, &.{ base, "invocation/next" });
    defer alloc.free(url);
    const uri = try std.Uri.parse(url);
    const chunks = if (binary) try std.fmt.parseInt(usize, args.next() orelse return error.MissingCount, 10) else 0;
    const streaming = eq(u8, mode, "stream") or chunks > 0;
    for (0..count) |i| try c.invoke(uri, replay, streaming, chunks, if (probe) i + 1 else 0);
}

fn testBefore() !void {
    try std.io.getStdOut().writer().writeAll("before\n");
    if (eq(u8, std.posix.getenv("SNAP_TEST") orelse "", "before")) return error.BeforeFailed;
}
fn testAfter(seed: [32]u8) !void {
    try std.io.getStdOut().writer().print("after {s}\n", .{std.fmt.fmtSliceHexLower(seed[0..8])});
    if (eq(u8, std.posix.getenv("SNAP_TEST") orelse "", "after")) return error.AfterFailed;
}
