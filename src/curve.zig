//! Integer certificates for cubic segments on unit lattice walks.
//! Coordinates are millipixels, including the controls written to SVG.
const std = @import("std");
const sub = @import("subdivision.zig");
pub const Point = struct {
    x: i64,
    y: i64,

    pub fn from(v: sub.Vertex) Point {
        return .{ .x = @as(i64, v.x) * 1000, .y = @as(i64, v.y) * 1000 };
    }

    pub fn minus(p: Point, q: Point) Point {
        return .{ .x = p.x - q.x, .y = p.y - q.y };
    }
};

pub const Cubic = struct {
    a: Point,
    b: Point,

    pub fn reverse(c: Cubic) Cubic {
        return .{ .a = c.b, .b = c.a };
    }
};

/// Limit the size of curved trials to bound arithmetic and fitting work.
/// Arbitrarily long straight runs bypass the cubic machinery.
pub const limit = 256;

const Wide = struct {
    x: i128,
    y: i128,

    fn scaled(p: Point, k: i128) Wide {
        return .{ .x = p.x * k, .y = p.y * k };
    }

    fn add(p: Wide, q: Wide) Wide {
        return .{ .x = p.x + q.x, .y = p.y + q.y };
    }

    fn mul(p: Wide, k: i128) Wide {
        return .{ .x = p.x * k, .y = p.y * k };
    }

    fn norm2(p: Wide) i128 {
        return p.x * p.x + p.y * p.y;
    }
};

// Blossom at three rational parameters with common denominator n. A piece
// [i/n,(i+1)/n] uses k copies of i+1 and 3-k copies of i for control k.
fn blossom(ctrl: [4]Point, n: i128, i: i128, k: usize) Wide {
    var p: [4]Wide = undefined;
    for (&p, ctrl) |*w, v| w.* = Wide.scaled(v, 1);
    for (0..3) |level| {
        const t = i + @as(i128, @intFromBool(level < k));
        for (0..3 - level) |j| p[j] = p[j].mul(n - t).add(p[j + 1].mul(t));
    }
    return p[0];
}

fn wedge(v: Wide, axis: Point) bool {
    const along = v.x * axis.x + v.y * axis.y;
    const cross = v.x * axis.y - v.y * axis.x;
    return along > 0 and along > @abs(cross);
}

// Convexity bounds the norm over an entire difference curve. Bisect only
// when the control hull is inconclusive. A depth limit can only reject.
fn bound(d: [4]Wide, den: i128, tol: u16, depth: u8) ?u16 {
    const max2 = @max(d[0].norm2(), d[1].norm2(), d[2].norm2(), d[3].norm2());
    const radius = den * tol;
    if (max2 <= radius * radius) {
        var lo: u16 = 0;
        var hi = tol;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (max2 <= (den * mid) * (den * mid)) hi = mid else lo = mid + 1;
        }
        return hi;
    }
    if (depth == 3 or d[0].norm2() > radius * radius or d[3].norm2() > radius * radius) return null;
    const ab = d[0].add(d[1]);
    const bc = d[1].add(d[2]);
    const cd = d[2].add(d[3]);
    const left = ab.add(bc);
    const right = bc.add(cd);
    const center = left.add(right);
    const l = bound(.{ d[0].mul(8), ab.mul(4), left.mul(2), center }, den * 8, tol, depth + 1) orelse return null;
    const r = bound(.{ center, right.mul(2), cd.mul(4), d[3].mul(8) }, den * 8, tol, depth + 1) orelse return null;
    return @max(l, r);
}

fn ordered(a: i64, b: i64, c: i64, d: i64) bool {
    return (a < d and a <= b and b <= c and c <= d) or (a > d and a >= b and b >= c and c >= d);
}

/// A common parametrization bounds both directed distances. The first and
/// last unit intervals must lie inside their open endpoint wedges.
pub fn certify(points: []const Point, c: Cubic, tol: u16) ?u16 {
    const len = points.len - 1;
    if (len > limit or tol >= 500) return null;
    const n: i128 = @intCast(len);
    const den = n * n * n;
    const p = points[0];
    const q = points[len];
    const ctrl = [4]Point{ p, c.a, c.b, q };
    if (!ordered(p.x, c.a.x, c.b.x, q.x) and !ordered(p.y, c.a.y, c.b.y, q.y)) return null;
    for (ctrl) |v| {
        const local = v.minus(p);
        if (@abs(local.x) > 2 * limit * 1000 or @abs(local.y) > 2 * limit * 1000) return null;
    }
    var max: u16 = 0;
    for (0..len) |i| {
        const a = points[i];
        const b = points[i + 1];
        var diff: [4]Wide = undefined;
        for (&diff, 0..) |*d, k| {
            const v = blossom(ctrl, n, @intCast(i), k);
            if (i == 0 and k != 0 and !wedge(v.add(Wide.scaled(p, -den)), b.minus(a))) return null;
            if (i + 1 == len and k != 3 and !wedge(v.add(Wide.scaled(q, -den)), a.minus(b))) return null;
            const j: i128 = @intCast(k);
            d.* = v.mul(3).add(Wide.scaled(a, (j - 3) * den)).add(Wide.scaled(b, -j * den));
        }
        max = @max(max, bound(diff, 3 * den, tol, 0) orelse return null);
    }
    return max;
}

pub const Trial = struct { cubic: Cubic, split: usize };

fn unit(d: Point) Point {
    return .{ .x = @divExact(d.x, 1000), .y = @divExact(d.y, 1000) };
}

fn dot(a: Point, b: Point) i128 {
    return a.x * b.x + a.y * b.y;
}

fn handle(p: Point, axis: Point, numerator: i128, det: i128) Point {
    const length: i64 = @intCast(@divFloor(numerator + @divFloor(det, 2), det));
    return .{ .x = p.x + axis.x * length, .y = p.y + axis.y * length };
}

/// Two tangent lengths solve a 2x2 least-squares system. Clear the common
/// denominator n^3 before accumulating. Each Bernstein weight is < n^3/2
/// and its sum is <= n^4/4. Thus Gram entries are <= n^7/8 and RHS entries
/// <= 1000*n^8/4. Even a Cramer numerator fits i128 for n <= 256.
pub fn propose(points: []const Point) Trial {
    const n = points.len - 1;
    std.debug.assert(n >= 2 and n <= limit);
    const count: i128 = @intCast(n);
    const p = points[0];
    const q = points[n];
    const u = unit(points[1].minus(p));
    const v = unit(points[n - 1].minus(q));
    var aa: i128 = 0;
    var ab: i128 = 0;
    var bb: i128 = 0;
    var ap: i128 = 0;
    var bp: i128 = 0;
    for (1..n) |i| {
        const t: i128 = @intCast(i);
        const s = count - t;
        const a = 3 * s * s * t;
        const b = 3 * s * t * t;
        const r = points[i].minus(p);
        const d = q.minus(p);
        const den = count * count * count;
        const blend = t * t * (3 * count - 2 * t);
        aa += a * a;
        ab += a * b * dot(u, v);
        bb += b * b;
        ap += a * (dot(r, u) * den - dot(d, u) * blend);
        bp += b * (dot(r, v) * den - dot(d, v) * blend);
    }
    const det = aa * bb - ab * ab;
    // A one-step elbow uses a quarter-circle handle.
    var c = if (n == 2) Cubic{
        .a = handle(p, u, 552, 1),
        .b = handle(q, v, 552, 1),
    } else Cubic{
        .a = handle(p, u, ap * bb - bp * ab, det),
        .b = handle(q, v, bp * aa - ap * ab, det),
    };
    // Avoid introducing new extrema beside a stair.
    inline for (.{ "x", "y" }) |axis| {
        const start = @field(p, axis);
        const end = @field(q, axis);
        inline for (.{ "a", "b" }) |name| {
            const value = &@field(@field(c, name), axis);
            value.* = std.math.clamp(value.*, @min(start, end), @max(start, end));
        }
    }
    var split: usize = 1;
    // Compare lattice-knot residuals exactly. Ties go to the first knot.
    var largest: i128 = -1;
    const ctrl = [4]Point{ points[0], c.a, c.b, points[n] };
    for (1..n) |i| {
        const value = blossom(ctrl, count, @intCast(i), 0);
        const d = value.add(Wide.scaled(points[i], -count * count * count)).norm2();
        if (d > largest) {
            largest = d;
            split = i;
        }
    }
    return .{ .cubic = c, .split = split };
}

/// Project the walk onto its chord. Monotone projection covers the whole
/// chord, so the largest vertex-to-line distance bounds both directions.
pub fn chord(points: []const Point, tol: u16) ?u16 {
    const p = points[0];
    const q = points[points.len - 1];
    if (points.len - 1 > limit or tol >= 500) return null;
    const d = q.minus(p);
    if (!wedge(Wide.scaled(d, 1), points[1].minus(p)) or
        !wedge(Wide.scaled(p.minus(q), 1), points[points.len - 2].minus(q))) return null;
    const len2 = Wide.scaled(d, 1).norm2();
    var max2: i128 = 0;
    var last: i64 = 0;
    for (points[1..]) |v| {
        const r = v.minus(p);
        const along = d.x * r.x + d.y * r.y;
        if (along <= last) return null;
        last = along;
        const cross: i128 = d.x * r.y - d.y * r.x;
        max2 = @max(max2, cross * cross);
        if (max2 > len2 * tol * tol) return null;
    }
    var lo: u16 = 0;
    var hi = tol;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (max2 <= len2 * mid * mid) hi = mid else lo = mid + 1;
    }
    return hi;
}

test "largest trial near the coordinate limit is translation invariant" {
    var p: [limit + 1]Point = undefined;
    for (&p, 0..) |*v, i| v.* = .{ .x = @intCast(1000 * ((i + 1) / 2)), .y = @intCast(1000 * (i / 2)) };
    const original = propose(&p);
    const shift = Point{ .x = 500_000_000_000, .y = 300_000_000_000 };
    for (&p) |*v| v.* = v.minus(shift);
    const moved = propose(&p);
    try std.testing.expectEqual(original.split, moved.split);
    try std.testing.expectEqual(original.cubic.a.minus(shift), moved.cubic.a);
    try std.testing.expectEqual(original.cubic.b.minus(shift), moved.cubic.b);
}
