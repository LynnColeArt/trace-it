//! Linear RGB8 source-over on a known opaque background. Independent of
//! opaque paint fitting. Each opacity admits a box of foreground colors.
const std = @import("std");
const RGB = @import("raster.zig").RGB;

pub const Range = struct { min: RGB, max: RGB };

pub fn over(foreground: RGB, background: RGB, alpha: u8) RGB {
    var out: RGB = undefined;
    for (&out, foreground, background) |*o, f, b| o.* = @intCast((@as(u32, alpha) * f + @as(u32, 255 - alpha) * b + 127) / 255);
    return out;
}

/// Exact inclusive per-channel bounds. Null means no such foreground exists.
pub fn foregrounds(observed: RGB, background: RGB, alpha: u8) ?Range {
    if (alpha == 0) return if (std.mem.eql(u8, &observed, &background))
        .{ .min = @splat(0), .max = @splat(255) }
    else
        null;
    var result: Range = undefined;
    for (observed, background, &result.min, &result.max) |o, b, *lo, *hi| {
        const d = @as(i32, 255) * o - @as(i32, 255 - alpha) * b;
        const lower = @max(0, -@divFloor(127 - d, @as(i32, alpha)));
        const upper = @min(255, @divFloor(d + 127, @as(i32, alpha)));
        if (lower > upper) return null;
        lo.* = @intCast(lower);
        hi.* = @intCast(upper);
    }
    return result;
}

test "inverse boxes equal exhaustive rounded compositing including transparent and opaque endpoints" {
    for ([_]u8{ 0, 33, 128, 255 }) |b| for (0..256) |a| {
        var expected = [_]?Range{null} ** 256;
        const alpha: u8 = @intCast(a);
        for (0..256) |f| {
            const color: RGB = @splat(@intCast(f));
            const o = over(color, @splat(b), alpha)[0];
            if (expected[o]) |*r| r.max = color else expected[o] = .{ .min = color, .max = color };
        }
        for (expected, 0..) |range, i| try std.testing.expectEqual(range, foregrounds(@splat(@intCast(i)), @splat(b), alpha));
    };
    try std.testing.expect(foregrounds(.{ 255, 0, 0 }, .{ 0, 0, 0 }, 254) == null);
}
