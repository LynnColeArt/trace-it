//! Shared fixed-point metric for palette discovery, mapping and recovery.
const std = @import("std");
const sub = @import("subdivision.zig");
const RGB = sub.RGB;
pub const Encoding = enum { linear, srgb };
pub const Linear = [3]i64;
pub const srgb = blk: {
    @setEvalBranchQuota(200000);
    var lut: [256]u16 = undefined;
    for (&lut, 0..) |*v, i| {
        const u = @as(f64, @floatFromInt(i)) / 255;
        const l = if (u <= 0.04045) u / 12.92 else std.math.pow(f64, (u + 0.055) / 1.055, 2.4);
        v.* = @intFromFloat(@round(65535 * l));
    }
    break :blk lut;
};

pub fn decode(rgb: RGB, encoding: Encoding) Linear {
    var out: Linear = undefined;
    for (&out, rgb) |*c, u| c.* = if (encoding == .linear) @as(i64, u) * 257 else srgb[u];
    return out;
}

pub fn minus(a: Linear, b: Linear) Linear {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}
pub fn dot(a: Linear, b: Linear) i64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
pub fn distance(a: Linear, b: Linear) i64 {
    const d = minus(a, b);
    return dot(d, d);
}

pub fn pixel(im: sub.Image, i: usize) RGB {
    return im.data[i / im.width * im.stride + (i % im.width) * 3 ..][0..3].*;
}

pub const Match = struct { index: usize, squared: u64 };
pub const Table = struct {
    inks: [256]Linear = undefined,
    len: usize,
    encoding: Encoding,

    pub fn init(palette: []const RGB, encoding: Encoding) !Table {
        if (palette.len == 0 or palette.len > 256) return error.InvalidPalette;
        var table = Table{ .len = palette.len, .encoding = encoding };
        for (palette, 0..) |ink, i| {
            const v = decode(ink, encoding);
            for (table.inks[0..i]) |prior| if (std.mem.eql(i64, &prior, &v)) return error.InvalidPalette;
            table.inks[i] = v;
        }
        return table;
    }
    pub fn nearest(t: *const Table, rgb: RGB) Match {
        const v = decode(rgb, t.encoding);
        var best = Match{ .index = 0, .squared = std.math.maxInt(u64) };
        for (t.inks[0..t.len], 0..) |ink, i| {
            const d: u64 = @intCast(distance(v, ink));
            if (d < best.squared) {
                best = .{ .index = i, .squared = d };
                if (d == 0) break;
            }
        }
        return best;
    }
};
