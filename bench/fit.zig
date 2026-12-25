//! Reproducible T4 fixtures. The tracer sees only the sampled RGB image.
const std = @import("std");
const trace = @import("trace_it");
const sub = trace.subdivision;
const fit = trace.fit;
const svg = trace.svg;

fn rgb(color: u24) sub.RGB {
    return .{ @truncate(color >> 16), @truncate(color >> 8), @truncate(color) };
}

const w = 192;
const h = 128;
const navy = 0x162b42;
const ivory = 0xffedc1;

fn scene(x: i32, y: i32) u24 {
    var c: u24 = if (y < 79) 0xf4ad79 else 0x266b7e;
    const dx = x - 126;
    const dy = y - 46;
    if (dx * dx + dy * dy <= 31 * 31) c = 0xffdd88;
    if (y < 79) {
        if (y >= 46 + @divTrunc(@as(i32, @intCast(@abs(x - 24))), 2) or
            y >= 54 + @divTrunc(@as(i32, @intCast(@abs(x - 155))), 2)) c = 0xb75c53;
        if (y >= 62 + @divTrunc(x, 5) or y >= 57 + @divTrunc(192 - x, 3)) c = 0x633c50;
        if (y >= 72 + @divTrunc(x, 7) or y >= 68 + @divTrunc(192 - x, 4)) c = navy;
    } else {
        for ([_]i32{ 83, 88, 94, 101, 110, 121 }, 0..) |row, i| {
            const half: i32 = 26 - @as(i32, @intCast(i)) * 3;
            if (y >= row and y < row + 2 and @abs(dx + @mod(row, 9) - 4) < half) c = 0xf9bd76;
        }
        if (y > 105 + @divTrunc(x, 5) or y > 104 + @divTrunc(192 - x, 4)) c = 0x18465e;
        if (y > 115 + @divTrunc(x, 7) or y > 111 + @divTrunc(192 - x, 5)) c = navy;
    }
    // Lateen sails, mast, pennant and hull.
    if (y >= 23 and y < 92 and x >= 76 and x < 78) c = navy;
    if (y >= 23 and y <= 29 and x >= 78 and x < 96 - 3 * (y - 23)) c = 0xd84c36;
    if (y >= 29 and y <= 86 and x <= 73 and 3 * (73 - x) <= 2 * (y - 29)) c = ivory;
    if (x >= 80 and y <= 86 and 5 * (x - 80) <= 3 * (y - 35)) c = 0xf47446;
    if (x >= 80 and y <= 86 and 5 * (x - 80) <= 3 * (y - 35) and y > 77) c = 0xd84c36;
    if (y >= 89 and y < 99 and x >= 28 + 2 * (y - 89) and x < 119 - 2 * (y - 89)) c = navy;
    if (y == 91 and x >= 35 and x < 111) c = ivory;
    if ((x - 46) * (x - 46) + (y - 94) * (y - 94) <= 2) c = 0xf47446;
    return c;
}

pub fn main(init: std.process.Init) !void {
    const a = std.heap.page_allocator;
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(init.io, "zig-out/fit");
    var pixels: [w * h]sub.RGB = undefined;
    for (&pixels, 0..) |*p, i| p.* = rgb(scene(@intCast(i % w), @intCast(i / w)));
    try dir.writeFile(init.io, .{ .sub_path = "zig-out/fit/input.rgb", .data = std.mem.asBytes(&pixels) });
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&pixels), .width = w, .height = h, .stride = w * 3 });
    defer s.deinit();
    std.debug.print("tolerance_mpx,lines,cubics,bound_mpx,bytes\n", .{});
    for ([_]u16{ 0, 200, 350, 450, 499 }) |tol| {
        var paths = try fit.build(a, a, s, tol);
        defer paths.deinit();
        var cubics: usize = 0;
        var max: u16 = 0;
        for (paths.segments) |seg| {
            if (seg.cubic != null) cubics += 1;
            max = @max(max, seg.bound);
        }
        const bytes = try svg.encode(a, a, s, paths);
        defer a.free(bytes);
        var buf: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&buf, "zig-out/fit/boat-{d}.svg", .{tol});
        try dir.writeFile(init.io, .{ .sub_path = name, .data = bytes });
        std.debug.print("{d},{d},{d},{d},{d}\n", .{ tol, paths.segments.len - cubics, cubics, max, bytes.len });
    }
}

test "all ternary 3x3 subdivisions survive serialized fitting" {
    var buf: [65536]u8 = undefined;
    for (0..19683) |id| {
        errdefer std.debug.print("ternary ID {d}\n", .{id});
        var fixed = std.heap.FixedBufferAllocator.init(&buf);
        const a = fixed.allocator();
        var pixels: [9]sub.RGB = undefined;
        var code = id;
        for (&pixels) |*p| {
            p.* = rgb(@intCast(code % 3));
            code /= 3;
        }
        var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&pixels), .width = 3, .height = 3, .stride = 9 });
        defer s.deinit();
        var paths = try fit.build(a, a, s, 499);
        defer paths.deinit();
        const stream = try svg.encode(a, a, s, paths);
        defer a.free(stream);
    }
}

fn allocationTrial(a: std.mem.Allocator) !void {
    var data: [64]sub.RGB = undefined;
    for (&data, 0..) |*p, i| p.* = rgb(@intFromBool(i % 8 > i / 8));
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&data), .width = 8, .height = 8, .stride = 24 });
    defer s.deinit();
    var paths = try fit.build(a, a, s, 480);
    defer paths.deinit();
    const bytes = svg.encode(a, a, s, paths) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    defer a.free(bytes);
}
test "fitting and serialization release partial allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
}
