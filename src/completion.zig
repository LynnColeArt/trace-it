//! Hidden sample proposals only. The scene must validate every addition
//! against the selected order before constructing drawable pixel boundaries.
const std = @import("std");
const hull = @import("hull.zig");
const Allocator = std.mem.Allocator;

pub const Method = enum { visible, convex, straight, tangent, regularized };

pub const View = struct {
    width: usize,
    height: usize,
    /// Sorted unique linear offsets of the visible object.
    pixels: []const usize,
};

pub const Proposal = union(enum) {
    added: []const usize,
    unsupported,
    invalid,
};

pub fn propose(tmp: Allocator, view: View, method: Method) !Proposal {
    if (method == .visible) return .unsupported;
    if (method == .convex) return convex(tmp, view);
    const horizontal = try bridge(tmp, view, method, false);
    if (horizontal == .unsupported) return bridge(tmp, view, method, true);
    return horizontal;
}

fn convex(tmp: Allocator, v: View) !Proposal {
    const points = try tmp.alloc(hull.Point, v.pixels.len);
    var xmin = v.width;
    var xmax: usize = 0;
    for (v.pixels, points) |i, *p| {
        const x = i % v.width;
        p.* = hull.Point.center(x, i / v.width);
        xmin = @min(xmin, x);
        xmax = @max(xmax, x);
    }
    const boundary = hull.build(points, try tmp.alloc(hull.Point, points.len + 1));
    var added: std.ArrayList(usize) = .empty;
    var cursor: usize = 0;
    for (v.pixels[0] / v.width..v.pixels[v.pixels.len - 1] / v.width + 1) |y| for (xmin..xmax + 1) |x| {
        const i = y * v.width + x;
        if (cursor < v.pixels.len and v.pixels[cursor] == i) {
            cursor += 1;
        } else if (hull.covers(boundary, hull.Point.center(x, y))) try added.append(tmp, i);
    };
    return .{ .added = added.items };
}

const Range = struct {
    low: usize = std.math.maxInt(usize),
    high: usize = 0,
    count: usize = 0,

    fn add(r: *Range, x: usize) void {
        r.low = @min(r.low, x);
        r.high = @max(r.high, x + 1);
        r.count += 1;
    }
};

// Endpoints are pixel boundaries. Derivatives are measured over one
// normalized gap, with six fractional bits. Use signed nearest rounding.
const scale = 64;
fn nearest(num: i128, den: i128) i128 {
    return @divFloor(num + @divFloor(den, 2), den);
}

const Profile = struct {
    start: i128,
    end: i128,
    left: i128,
    right: i128,

    fn init(method: Method, n: i128, l: i128, r: i128, p: i128, q: i128, prev: i128, next: i128) Profile {
        const delta = (q - p) * scale;
        var a = delta;
        var b = delta;
        if (method != .straight) {
            a = nearest((p - prev) * scale * n, l);
            b = nearest((next - q) * scale * n, r);
            if (method == .regularized) {
                // Integral of squared second derivative plus four times
                // the squared endpoint slope residuals on [0,1].
                // [8 2; 2 8] [u v]' = [6d+4a 6d+4b]'.
                const u = 6 * delta + 4 * a;
                const v = 6 * delta + 4 * b;
                a = nearest(8 * u - 2 * v, 60);
                b = nearest(8 * v - 2 * u, 60);
            }
        }
        return .{ .start = p, .end = q, .left = a, .right = b };
    }

    fn at(p: Profile, t: i128, n: i128) i128 {
        const s = n - t;
        const line = p.start * s * s * (n + 2 * t) + p.end * t * t * (n + 2 * s);
        return nearest(scale * line + s * t * (s * p.left - t * p.right), scale * n * n * n);
    }
};

/// Interpolate across complete missing scanlines bracketed by two observed
/// runs. Refuse multiple intervals on a scanline rather than pairing holes.
fn bridge(tmp: Allocator, v: View, method: Method, swap: bool) !Proposal {
    const length = if (swap) v.height else v.width;
    const extent = if (swap) v.width else v.height;
    const runs = try tmp.alloc(Range, length);
    @memset(runs, .{});
    var begin = length;
    var end: usize = 0;
    for (v.pixels) |i| {
        const x = i % v.width;
        const y = i / v.width;
        const u = if (swap) y else x;
        runs[u].add(if (swap) x else y);
        begin = @min(begin, u);
        end = @max(end, u);
    }
    for (runs[begin .. end + 1]) |run| {
        if (run.count != 0 and run.high - run.low != run.count) return .unsupported;
    }
    var added: std.ArrayList(usize) = .empty;
    var i = begin + 1;
    while (i < end) {
        if (runs[i].count != 0) {
            i += 1;
            continue;
        }
        const left = i - 1;
        while (runs[i].count == 0) i += 1;
        const right = i;
        const n = right - left;
        var l: usize = 0;
        var r: usize = 0;
        while (l < n / 2 and left > begin + l and runs[left - l - 1].count != 0) l += 1;
        while (r < n / 2 and right + r < end and runs[right + r + 1].count != 0) r += 1;
        if (method != .straight and (l == 0 or r == 0)) return .unsupported;
        const a = runs[left];
        const b = runs[right];
        const prev = runs[left - l];
        const next = runs[right + r];
        const low = Profile.init(method, n, l, r, a.low, b.low, prev.low, next.low);
        const high = Profile.init(method, n, l, r, a.high, b.high, prev.high, next.high);
        var prior_low: i128 = a.low;
        var prior_high: i128 = a.high;
        for (left + 1..right) |u| {
            const lo = low.at(u - left, n);
            const hi = high.at(u - left, n);
            if (lo < 0 or hi > extent or lo >= hi or hi <= prior_low or lo >= prior_high) return .invalid;
            prior_low = lo;
            prior_high = hi;
            for (@as(usize, @intCast(lo))..@as(usize, @intCast(hi))) |z| {
                try added.append(tmp, if (swap) u * v.width + z else z * v.width + u);
            }
        }
        if (prior_low >= b.high or prior_high <= b.low) return .invalid;
    }
    if (added.items.len == 0) return .unsupported;
    return .{ .added = added.items };
}

test "normalized tangent and bending penalty have different midpoint bulges" {
    const tangent = Profile.init(.tangent, 8, 4, 4, 10, 10, 14, 14);
    const smooth = Profile.init(.regularized, 8, 4, 4, 10, 10, 14, 14);
    try std.testing.expectEqual(8, tangent.at(4, 8));
    try std.testing.expectEqual(9, smooth.at(4, 8));
    try std.testing.expectEqual(10, smooth.at(0, 8));
    try std.testing.expectEqual(10, smooth.at(8, 8));
}

test "point and segment hulls preserve zero-area sample geometry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try propose(a, .{ .width = 5, .height = 1, .pixels = &.{0} }, .convex);
    try std.testing.expectEqual(0, p.added.len);
    const line = View{ .width = 5, .height = 1, .pixels = &.{ 0, 4 } };
    for ([_]Method{ .straight, .convex }) |method| {
        const result = try propose(a, line, method);
        try std.testing.expectEqualSlices(usize, &.{ 1, 2, 3 }, result.added);
    }
    try std.testing.expect((try propose(a, line, .tangent)) == .unsupported);
}
