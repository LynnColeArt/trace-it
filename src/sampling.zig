//! Known-palette antialias recovery. Snapped face topology is immutable.
//! Each undirected side carries one signed displacement in millipixels.
const std = @import("std");
const sub = @import("subdivision.zig");
const Point = @import("fit.zig").Point;
const Allocator = std.mem.Allocator;
const RGB = sub.RGB;

pub const Encoding = enum { linear, srgb };
pub const Mode = enum { midpoint, coverage };
pub const Crossing = struct {
    offset: i16 = 0,
    status: enum { recovered, frame, truncated, mixed, nonmonotone, unsupported },
};

pub const Result = struct {
    subdivision: sub.Subdivision,
    crossings: []const Crossing,
    allocator: Allocator,
    encoding: Encoding,

    pub fn deinit(self: *Result) void {
        self.allocator.free(self.crossings);
        self.subdivision.deinit();
        self.* = undefined;
    }

    /// Crossings lie on center-to-center links, not along the source side.
    pub fn point(self: *const Result, e: u32, mode: Mode) Point {
        const s = &self.subdivision;
        const p = s.vertices[s.edges[e].origin];
        const q = s.vertices[s.edges[sub.twin(e)].origin];
        const d = if (mode == .coverage) self.crossings[e / 2].offset else 0;
        return .{
            .x = (@as(i64, p.x) + q.x) * 500 + if (p.x == q.x) @as(i64, d) else 0,
            .y = (@as(i64, p.y) + q.y) * 500 + if (p.y == q.y) @as(i64, d) else 0,
        };
    }

    /// At a frame point or junction, terminate all rays at the same corner.
    /// Otherwise the next link is a chord inside one dual cell.
    pub fn anchor(self: *const Result, e: u32) ?Point {
        const s = &self.subdivision;
        const next = s.edges[e].next;
        const p = s.vertices[s.edges[next].origin];
        if (p.x == 0 or p.y == 0 or p.x == s.width or p.y == s.height or
            s.edges[sub.twin(next)].next != sub.twin(e)) return Point.from(p);
        return null;
    }
};

const Linear = [3]i64;
const srgb = blk: {
    @setEvalBranchQuota(200000);
    var lut: [256]u16 = undefined;
    for (&lut, 0..) |*v, i| {
        const u = @as(f64, @floatFromInt(i)) / 255;
        const l = if (u <= 0.04045) u / 12.92 else std.math.pow(f64, (u + 0.055) / 1.055, 2.4);
        v.* = @intFromFloat(@round(65535 * l));
    }
    break :blk lut;
};

fn decode(rgb: RGB, encoding: Encoding) Linear {
    var out: Linear = undefined;
    for (&out, rgb) |*c, u| c.* = if (encoding == .linear) @as(i64, u) * 257 else srgb[u];
    return out;
}

fn minus(a: Linear, b: Linear) Linear {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}
fn dot(a: Linear, b: Linear) i64 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
fn distance(a: Linear, b: Linear) i64 {
    const d = minus(a, b);
    return dot(d, d);
}

fn pixel(im: sub.Image, i: usize) RGB {
    return im.data[i / im.width * im.stride + (i % im.width) * 3 ..][0..3].*;
}

fn estimate(im: sub.Image, encoding: Encoding, snapped: []const RGB, p: sub.Vertex, q: sub.Vertex) Crossing {
    const vertical = p.x == q.x;
    const side = if (vertical) p.x else p.y;
    const size = if (vertical) im.width else im.height;
    if (side == 0 or side == size) return .{ .status = .frame };
    if (side < 3 or side + 3 > size) return .{ .status = .truncated };
    const step = if (vertical) @as(usize, 1) else im.width;
    const start = if (vertical) @min(p.y, q.y) * im.width + side - 3 else (side - 3) * im.width + @min(p.x, q.x);
    const left = snapped[start + 2 * step];
    const right = snapped[start + 3 * step];
    const a = decode(left, encoding);
    const b = decode(right, encoding);
    const axis = minus(b, a);
    const den = dot(axis, axis);
    std.debug.assert(den > 0);
    var sum: i64 = 0;
    var prior: i64 = 0;
    for (0..6) |k| {
        const i = start + k * step;
        const expected = if (k < 3) left else right;
        if (!std.mem.eql(u8, &snapped[i], &expected)) return .{ .status = .mixed };
        const rgb = pixel(im, i);
        if ((k == 0 or k == 5) and !std.mem.eql(u8, &rgb, &expected)) return .{ .status = .unsupported };
        const v = minus(decode(rgb, encoding), a);
        const weight = std.math.clamp(dot(v, axis), 0, den);
        if (weight < prior) return .{ .status = .nonmonotone };
        prior = weight;
        // Allow quantization residuals but decline off-axis colors.
        const epsilon: i64 = if (encoding == .linear) 257 else 600;
        for (v, axis) |channel, d| {
            if (@abs(channel * den - d * weight) > epsilon * den) return .{ .status = .mixed };
        }
        sum += weight;
    }
    // Integrated coverage of the right ink equals 3 - displacement.
    // Keep each hit strictly inside its link, including exact half ties.
    const numer = 3 * den - sum;
    if (@abs(numer) * 2 > den) return .{ .status = .unsupported };
    const mag = @min(499, @divFloor(@as(i64, @intCast(@abs(numer))) * 1000 + @divFloor(den, 2), den));
    return .{ .status = .recovered, .offset = @intCast(if (numer < 0) -mag else mag) };
}

/// Input and palette share a transfer function. Ties use palette order.
/// The returned subdivision owns its labels and remains valid until deinit.
pub fn recover(a: Allocator, tmp: Allocator, im: sub.Image, palette: []const RGB, encoding: Encoding) !Result {
    try im.validate();
    if (palette.len == 0 or palette.len > 256) return error.InvalidPalette;
    var inks: [256]Linear = undefined;
    for (palette, 0..) |color, i| {
        inks[i] = decode(color, encoding);
        for (inks[0..i]) |prior| if (std.mem.eql(i64, &prior, &inks[i])) return error.InvalidPalette;
    }
    const snapped = try tmp.alloc(RGB, im.width * im.height);
    defer tmp.free(snapped);
    for (snapped, 0..) |*out, i| {
        const value = decode(pixel(im, i), encoding);
        var best: i64 = std.math.maxInt(i64);
        for (inks[0..palette.len], 0..) |ink, j| {
            const d = distance(value, ink);
            if (d < best) {
                best = d;
                out.* = palette[j];
                if (d == 0) break;
            }
        }
    }
    var s = try sub.trace(a, tmp, .{ .data = std.mem.sliceAsBytes(snapped), .width = im.width, .height = im.height, .stride = im.width * 3 });
    errdefer s.deinit();
    const hits = try a.alloc(Crossing, s.edges.len / 2);
    for (hits, 0..) |*h, i| {
        h.* = estimate(im, encoding, snapped, s.vertices[s.edges[2 * i].origin], s.vertices[s.edges[2 * i + 1].origin]);
    }
    return .{ .subdivision = s, .allocator = a, .crossings = hits, .encoding = encoding };
}

test "subpixel shifts, symmetry, blur and linearization" {
    const black = RGB{ 0, 0, 0 };
    const white = RGB{ 255, 255, 255 };
    const line = [_]RGB{ black, black, @splat(64), white, white, white };
    const im = sub.Image{ .width = 6, .stride = 18, .height = 1, .data = std.mem.asBytes(&line) };
    const snapped = [_]RGB{ black, black, black, white, white, white };
    const p = sub.Vertex{ .x = 3, .y = 0 };
    const q = sub.Vertex{ .x = 3, .y = 1 };
    try std.testing.expectEqual(-251, estimate(im, .linear, &snapped, p, q).offset);
    const blurred = [_]RGB{ black, @splat(16), @splat(96), @splat(207), white, white };
    var test_im = im;
    test_im.data = std.mem.asBytes(&blurred);
    try std.testing.expectEqual(-251, estimate(test_im, .linear, &snapped, q, p).offset);
    const reversed = [_]RGB{ black, black, black, @splat(191), white, white };
    test_im.data = std.mem.asBytes(&reversed);
    try std.testing.expectEqual(251, estimate(test_im, .linear, &snapped, p, q).offset);
    try std.testing.expectEqual(14146, srgb[128]);
    try std.testing.expectEqual(65535, srgb[255]);
}

/// SVG colors use sRGB, including when the original bytes were linear.
pub fn display(color: RGB, encoding: Encoding) RGB {
    if (encoding == .srgb) return color;
    var result: RGB = undefined;
    for (color, &result) |v, *out| {
        const target = @as(u32, v) * 257;
        var index: usize = 0;
        while (index < 255 and 2 * target > @as(u32, srgb[index]) + srgb[index + 1]) index += 1;
        out.* = @intCast(index);
    }
    return result;
}

test "reject nonmonotone profiles, third ink and truncated support" {
    const black = RGB{ 0, 0, 0 };
    const white = RGB{ 255, 255, 255 };
    var line = [_]RGB{ black, @splat(60), @splat(20), white, white, white };
    const im = sub.Image{ .width = 6, .stride = 18, .height = 1, .data = std.mem.asBytes(&line) };
    const snapped = [_]RGB{ black, black, black, white, white, white };
    const p = sub.Vertex{ .x = 3, .y = 0 };
    const q = sub.Vertex{ .x = 3, .y = 1 };
    try std.testing.expect(estimate(im, .linear, &snapped, p, q).status == .nonmonotone);
    line[1] = .{ 100, 0, 0 };
    try std.testing.expect(estimate(im, .linear, &snapped, p, q).status == .mixed);
    try std.testing.expect(estimate(im, .linear, &snapped, .{ .x = 1, .y = 0 }, .{ .x = 1, .y = 1 }).status == .truncated);
    try std.testing.expectEqual(RGB{ 0, 188, 255 }, display(.{ 0, 128, 255 }, .linear));
}

fn allocationTrial(a: Allocator) !void {
    const data = [_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 225, 225, 225, 255, 255, 255, 255, 255, 255 };
    const im = sub.Image{ .data = &data, .width = 6, .height = 1, .stride = 20 };
    var r = try recover(a, a, im, &.{ @splat(0), @splat(255) }, .srgb);
    defer r.deinit();
    var hits: usize = 0;
    for (r.crossings, 0..) |c, i| {
        if (c.status == .frame) continue;
        hits += 1;
        try std.testing.expectEqual(247, c.offset);
        const e: u32 = @intCast(i * 2);
        try std.testing.expectEqual(r.point(e, .coverage), r.point(e + 1, .coverage));
    }
    try std.testing.expectEqual(1, hits);
}

test "sRGB inversion, ownership and partial allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
    const a = std.testing.allocator;
    const im = sub.Image{ .data = &.{ 0, 0, 0 }, .width = 1, .height = 1, .stride = 3 };
    try std.testing.expectError(error.InvalidPalette, recover(a, a, im, &.{}, .srgb));
    try std.testing.expectError(error.InvalidPalette, recover(a, a, im, &.{ @splat(1), @splat(1) }, .srgb));
}
