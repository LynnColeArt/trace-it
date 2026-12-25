//! Run with zig build example > layers.svg.
const std = @import("std");
const trace_it = @import("trace_it");

pub fn main(init: std.process.Init) !void {
    const side = 128;
    const paper = trace_it.subdivision.RGB{ 251, 238, 211 };
    var pixels: [side * side]trace_it.subdivision.RGB = undefined;
    for (&pixels, 0..) |*pixel, i| {
        const x = @as(i32, @intCast(i % side)) - 64;
        const y = @as(i32, @intCast(i / side)) - 64;
        pixel.* = if (@abs(x) < 12 and @abs(y) < 46)
            .{ 22, 64, 78 }
        else if (x * x + y * y < 36 * 36)
            .{ 224, 86, 50 }
        else
            paper;
    }

    const a = std.heap.page_allocator;
    var model = try trace_it.trace(a, a, .{
        .data = std.mem.asBytes(&pixels),
        .width = side,
        .height = side,
        .stride = 3 * side,
    }, .{ .background = paper, .identity = .by_color, .completion = .convex });
    defer model.deinit();

    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try trace_it.svg.writeLayers(&out.interface, model, .{ .labels = &.{ "Bar", "Disk" } });
    try out.interface.flush();
}
