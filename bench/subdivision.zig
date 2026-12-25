//! Fixed-input measurements for the exact RGB tracer.
const std = @import("std");
const sub = @import("trace_it").subdivision;
const Pattern = enum { uniform, nested, stripes, checker };

fn measure(io: std.Io, side: usize, pattern: Pattern) !void {
    const a = std.heap.page_allocator;
    const pixels = try a.alloc(sub.RGB, side * side);
    defer a.free(pixels);
    for (pixels, 0..) |*p, i| {
        const x = i % side;
        const y = i / side;
        const ink = switch (pattern) {
            .uniform => false,
            .nested => @min(x, y, side - 1 - x, side - 1 - y) % 2 == 1,
            .stripes => x % 2 == 1,
            .checker => (x + y) % 2 == 1,
        };
        p.* = if (ink) .{ 255, 127, 0 } else .{ 0, 0, 0 };
    }
    const im = sub.Image{ .data = std.mem.sliceAsBytes(pixels), .width = side, .height = side, .stride = 3 * side };
    var scratch = std.testing.FailingAllocator.init(a, .{});
    var owned = std.testing.FailingAllocator.init(a, .{});
    var warm = try sub.trace(owned.allocator(), scratch.allocator(), im);
    const faces = warm.faces.len - 1;
    const sides = warm.edges.len / 2;
    const retained = owned.allocated_bytes - owned.freed_bytes;
    warm.deinit();
    const expected: usize = switch (pattern) {
        .uniform => 1,
        .nested => side / 2,
        .stripes => side,
        .checker => side * side,
    };
    if (faces != expected) return error.IncorrectFaceCount;
    var ns: [30]u64 = undefined;
    const clock = std.Io.Clock.awake;
    for (&ns) |*sample| {
        const start = clock.now(io);
        var s = try sub.trace(a, a, im);
        defer s.deinit();
        sample.* = @intCast(start.durationTo(clock.now(io)).toNanoseconds());
        if (s.faces.len != faces + 1 or s.edges.len != 2 * sides) return error.UnstableResult;
    }
    std.mem.sort(u64, &ns, {}, std.sort.asc(u64));
    std.debug.print("{d},{s},{d},{d},{d},{d},{d},{d},{d}\n", .{
        side,                                    @tagName(pattern),        faces,         sides, scratch.allocated_bytes, retained,
        scratch.allocations + owned.allocations, (ns[14] + ns[15]) / 2000, ns[28] / 1000,
    });
}

pub fn main(init: std.process.Init) !void {
    std.debug.print("side,pattern,faces,sides,scratch_bytes,retained_bytes,allocations,median_us,p95_us\n", .{});
    for ([_]usize{ 128, 512 }) |side| {
        for (std.enums.values(Pattern)) |pattern| try measure(init.io, side, pattern);
    }
}
