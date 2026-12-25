//! End-to-end solver costs with controlled hull overlap.
const std = @import("std");
const order = @import("trace_it").order;
const Shape = enum { uniform, checker, nested, stripes };

fn measure(io: std.Io, side: usize, shape: Shape) !void {
    const a = std.heap.page_allocator;
    const data = try a.alloc(u32, side * side);
    defer a.free(data);
    const n: usize = switch (shape) {
        .uniform => 1,
        .checker => 2,
        .nested, .stripes => 32,
    };
    for (data, 0..) |*v, i| {
        const x = i % side;
        const y = i / side;
        v.* = @intCast(1 + switch (shape) {
            .uniform => 0,
            .checker => (x + y) % 2,
            .nested => @min(x, y, side - 1 - x, side - 1 - y, n - 1),
            .stripes => x % n,
        });
    }
    const im = order.Image{ .data = data, .width = side, .height = side, .stride = side, .objects = n };
    var temp = std.testing.FailingAllocator.init(a, .{});
    var kept = std.testing.FailingAllocator.init(a, .{});
    var warm = try order.solve(kept.allocator(), temp.allocator(), im);
    const visited = warm.visited;
    const retained = kept.allocated_bytes - kept.freed_bytes;
    const tag = std.meta.activeTag(warm.outcome);
    warm.deinit();
    if (tag != (switch (shape) {
        .uniform, .nested => @as(std.meta.Tag(@TypeOf(warm.outcome)), .dag),
        .checker, .stripes => .cycle,
    })) return error.InvalidFixture;

    var ns: [30]u64 = undefined;
    const clock = std.Io.Clock.awake;
    for (&ns) |*sample| {
        const start = clock.now(io);
        var result = try order.solve(a, a, im);
        defer result.deinit();
        sample.* = @intCast(start.durationTo(clock.now(io)).toNanoseconds());
        if (result.visited != visited or std.meta.activeTag(result.outcome) != tag) return error.UnstableResult;
    }
    std.mem.sort(u64, &ns, {}, std.sort.asc(u64));
    std.debug.print("{d},{s},{s},{d},{d},{d},{d},{d},{d}\n", .{
        side,                                @tagName(shape),          @tagName(tag), visited, temp.allocated_bytes, retained,
        temp.allocations + kept.allocations, (ns[14] + ns[15]) / 2000, ns[28] / 1000,
    });
}

pub fn main(init: std.process.Init) !void {
    std.debug.print("side,shape,result,visited,scratch_bytes,retained_bytes,allocations,median_us,p95_us\n", .{});
    for ([_]usize{ 128, 512 }) |side| {
        for (std.enums.values(Shape)) |shape| try measure(init.io, side, shape);
    }
}
