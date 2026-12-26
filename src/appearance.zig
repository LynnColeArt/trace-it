//! Penalized opaque paint fits in linear RGB8. Coordinates are pixel indices.
//! A change of paint carries no implication about layer order.
const std = @import("std");
const sub = @import("subdivision.zig");
const RGB = sub.RGB;
const V = @Vector(3, f64);
pub const Kind = enum { constant, affine, radial, band };
pub const Axis = enum { x, y };
pub const Point = struct {
    x: f64,
    y: f64,
    fn radius(p: Point, center: Point) f64 {
        const x = p.x - center.x;
        const y = p.y - center.y;
        return @sqrt(x * x + y * y);
    }
};

fn real(i: anytype) f64 {
    return @floatFromInt(i);
}
fn scale(v: V, k: f64) V {
    return v * @as(V, @splat(k));
}
fn dot(a: V, b: V) f64 {
    return @reduce(.Add, a * b);
}
const zero: V = @splat(0);

pub const Fill = union(Kind) {
    constant: V,
    affine: struct { origin: Point, base: V, dx: V, dy: V },
    radial: struct { center: Point, base: V, slope: V },
    band: struct { axis: Axis, begin: usize, end: usize, inside: V, outside: V },

    /// Unclipped linear RGB in byte units, used to compute residuals.
    pub fn predict(f: Fill, x: usize, y: usize) V {
        const p = Point{ .x = real(x), .y = real(y) };
        return switch (f) {
            .constant => |v| v,
            .affine => |m| m.base + scale(m.dx, p.x - m.origin.x) + scale(m.dy, p.y - m.origin.y),
            .radial => |m| m.base + scale(m.slope, p.radius(m.center)),
            .band => |m| blk: {
                const i = if (m.axis == .x) x else y;
                break :blk if (i >= m.begin and i < m.end) m.inside else m.outside;
            },
        };
    }
    /// Clamp and round only for display or raster export.
    pub fn pixel(f: Fill, x: usize, y: usize) RGB {
        var rgb: RGB = undefined;
        for (&rgb, @as([3]f64, f.predict(x, y))) |*c, v| c.* = @intFromFloat(@round(std.math.clamp(v, 0, 255)));
        return rgb;
    }
};

pub const Candidate = struct {
    fill: Fill,
    sse: f64,
    parameters: u8,
    cost: f64,
};

pub const Report = struct {
    count: usize,
    candidates: std.EnumArray(Kind, ?Candidate) = .initFill(null),
    best: Kind = .constant,

    pub fn selected(r: *const Report) Candidate {
        return r.candidates.get(r.best).?;
    }

    fn add(r: *Report, s: Samples, f: Fill, k: u8, penalty: f64) void {
        var sum: f64 = 0;
        for (0..s.n) |i| {
            const sample = s.at(i);
            const d = sample.color - f.predict(sample.x, sample.y);
            sum += dot(d, d);
        }
        const c = Candidate{ .fill = f, .parameters = k, .sse = sum, .cost = sum + penalty * real(k) };
        const kind = std.meta.activeTag(f);
        r.candidates.set(kind, c);
        const b = r.selected();
        if (c.cost < b.cost or (c.cost == b.cost and k < b.parameters)) r.best = kind;
    }
};

const Sample = struct {
    x: usize,
    y: usize,
    color: V,
    fn point(s: Sample) Point {
        return .{ .x = real(s.x), .y = real(s.y) };
    }
};
const Samples = struct {
    im: sub.Image,
    indices: ?[]const usize,
    n: usize,
    fn at(s: Samples, i: usize) Sample {
        const j = if (s.indices) |ids| ids[i] else i;
        const x = j % s.im.width;
        const y = j / s.im.width;
        const c = s.im.data[y * s.im.stride + x * 3 ..][0..3];
        return .{ .x = x, .y = y, .color = .{ real(c[0]), real(c[1]), real(c[2]) } };
    }
};

const MaxCuts = 512;
const Bin = struct {
    count: usize = 0,
    sum: V = zero,
    // Splitting changes only the explained sum of squares, ||sum||² / n.
    fn gain(b: Bin) f64 {
        return dot(b.sum, b.sum) / real(b.count);
    }
};

// Prefix statistics make the two-color split exact at the tested cuts.
// Bound work for wide images by grouping consecutive pixels into bins.
fn band(s: Samples, total: Bin) ?Fill {
    var best: ?Fill = null;
    var gain: f64 = -1;
    for (std.enums.values(Axis)) |axis| {
        const size = if (axis == .x) s.im.width else s.im.height;
        if (size < 2) continue;
        const step = (size + MaxCuts - 1) / MaxCuts;
        const n = (size + step - 1) / step;
        var bins = [_]Bin{.{}} ** MaxCuts;
        for (0..s.n) |i| {
            const p = s.at(i);
            const b = &bins[(if (axis == .x) p.x else p.y) / step];
            b.count += 1;
            b.sum += p.color;
        }
        for (0..n) |lo| {
            if (bins[lo].count == 0) continue;
            var a = Bin{};
            for (lo..n) |hi| {
                if (bins[hi].count == 0) continue;
                a.count += bins[hi].count;
                a.sum += bins[hi].sum;
                if (a.count == total.count) break;
                const b = Bin{ .count = total.count - a.count, .sum = total.sum - a.sum };
                const g = a.gain() + b.gain();
                if (g > gain) {
                    gain = g;
                    best = .{ .band = .{
                        .axis = axis,
                        .begin = lo * step,
                        .end = @min(size, (hi + 1) * step),
                        .inside = scale(a.sum, 1 / real(a.count)),
                        .outside = scale(b.sum, 1 / real(b.count)),
                    } };
                }
            }
        }
    }
    return best;
}

const RadialFit = struct { fill: Fill, gain: f64 };
fn radialAt(s: Samples, center: Point, limit: usize) ?RadialFit {
    const n = @min(s.n, limit);
    var sum: V = zero;
    var weighted: V = zero;
    var tr: f64 = 0;
    var rr: f64 = 0;
    for (0..n) |j| {
        // Vary the position within each stratum to avoid repeatedly
        // sampling the same columns on power-of-two row strides.
        const i = if (n == s.n) j else blk: {
            const start = j * (s.n / n) + j * (s.n % n) / n;
            const stop = (j + 1) * (s.n / n) + (j + 1) * (s.n % n) / n;
            const phase = (j * 633) % n;
            break :blk start + (stop - start) / n * phase + (stop - start) % n * phase / n;
        };
        const p = s.at(i);
        const r = p.point().radius(center);
        sum += p.color;
        weighted += scale(p.color, r);
        tr += r;
        rr += r * r;
    }
    const mean = scale(sum, 1 / real(n));
    // At a fixed center, regress each channel on radius. The extra
    // explained sum of squares over the constant fit is cov² / variance.
    const variance = rr - tr * tr / real(n);
    if (variance <= 1e-12 * rr) return null;
    const cov = weighted - scale(mean, tr);
    const slope = scale(cov, 1 / variance);
    return .{ .gain = dot(slope, cov), .fill = .{ .radial = .{ .center = center, .base = mean - scale(slope, tr / real(n)), .slope = slope } } };
}

fn radial(s: Samples) ?Fill {
    const w = real(s.im.width - 1);
    const h = real(s.im.height - 1);
    var center = Point{ .x = w / 2, .y = h / 2 };
    var best: f64 = -1;
    var step: f64 = 0.25;
    for (0..9) |_| {
        const origin = center;
        for (0..5) |iy| for (0..5) |ix| {
            const p = Point{ .x = origin.x + (real(ix) - 2) * step * w, .y = origin.y + (real(iy) - 2) * step * h };
            if (p.x < 0 or p.x > w or p.y < 0 or p.y > h) continue;
            const f = radialAt(s, p, 1024) orelse continue;
            if (f.gain > best) {
                best = f.gain;
                center = p;
            }
        };
        step *= 0.5;
    }
    if (best < 0) return null;
    return (radialAt(s, center, s.n) orelse return null).fill;
}

pub const Options = struct {
    /// Row-major indices, e.g. scene.Object.visible. Null uses every pixel.
    pixels: ?[]const usize = null,
    /// Added squared error per scalar parameter, finite and nonnegative.
    penalty: f64 = 16,
};

/// No allocations or retained input. Missing candidates lack spatial support.
pub fn fit(im: sub.Image, options: Options) !Report {
    try im.validate();
    if (!std.math.isFinite(options.penalty) or options.penalty < 0 or options.penalty > std.math.floatMax(f64) / 10) return error.InvalidPenalty;
    const count = im.width * im.height;
    if (options.pixels) |ids| {
        if (ids.len == 0) return error.EmptyRegion;
        for (ids) |p| if (p >= count) return error.InvalidPixel;
    }
    const s = Samples{ .im = im, .indices = options.pixels, .n = if (options.pixels) |ids| ids.len else count };
    var report = Report{ .count = s.n };
    var total = Bin{ .count = s.n };
    var origin = Point{ .x = 0, .y = 0 };
    for (0..s.n) |i| {
        const p = s.at(i);
        total.sum += p.color;
        origin.x += real(p.x);
        origin.y += real(p.y);
    }
    origin.x /= real(s.n);
    origin.y /= real(s.n);
    const mean = total.sum / @as(V, @splat(real(s.n)));
    report.add(s, .{ .constant = mean }, 3, options.penalty);
    var xx: f64 = 0;
    var xy: f64 = 0;
    var yy: f64 = 0;
    var xc: V = zero;
    var yc: V = zero;
    for (0..s.n) |i| {
        const p = s.at(i);
        const x = real(p.x) - origin.x;
        const y = real(p.y) - origin.y;
        xx += x * x;
        xy += x * y;
        yy += y * y;
        xc += scale(p.color - mean, x);
        yc += scale(p.color - mean, y);
    }
    // Centering eliminates the intercept. For rank-one support, use the
    // larger coordinate spread and charge for one observable slope per ink channel.
    const det = xx * yy - xy * xy;
    if (det > 1e-12 * xx * yy) {
        const dx = scale(scale(xc, yy) - scale(yc, xy), 1 / det);
        const dy = scale(scale(yc, xx) - scale(xc, xy), 1 / det);
        report.add(s, .{ .affine = .{ .base = mean, .origin = origin, .dx = dx, .dy = dy } }, 9, options.penalty);
    } else if (@max(xx, yy) > 0) {
        report.add(s, .{ .affine = .{ .base = mean, .origin = origin, .dx = if (xx >= yy) scale(xc, 1 / xx) else zero, .dy = if (yy > xx) scale(yc, 1 / yy) else zero } }, 6, options.penalty);
    }
    if (radial(s)) |f| report.add(s, f, 8, options.penalty);
    if (band(s, total)) |f| report.add(s, f, 9, options.penalty);
    return report;
}

test "constant and exact multichannel ramp on strided pixels" {
    var data = [_]u8{42} ** (8 * 26);
    const im = sub.Image{ .width = 8, .height = 8, .stride = 26, .data = &data };
    const flat = try fit(im, .{});
    try std.testing.expectEqual(Kind.constant, flat.best);
    try std.testing.expectEqual(0, flat.selected().sse);
    for (0..8) |y| for (0..8) |x| {
        data[y * 26 + x * 3 ..][0..3].* = .{ @intCast(5 * x), @intCast(30 - 2 * y), @intCast(10 + x + y) };
    };
    const ramp = try fit(im, .{});
    try std.testing.expectEqual(Kind.affine, ramp.best);
    try std.testing.expectEqual(0, ramp.selected().sse);
    try std.testing.expectEqual(RGB{ 25, 26, 17 }, ramp.selected().fill.pixel(5, 2));
    try std.testing.expectEqual(Kind.constant, (try fit(im, .{ .penalty = 1e6 })).best);
}

test "visible subset, degenerate coordinates and invalid options" {
    const data = [_]RGB{ @splat(0), @splat(99), @splat(99), @splat(50), @splat(99), @splat(99), @splat(100), @splat(99), @splat(99) };
    const im = sub.Image{ .width = 3, .height = 3, .stride = 9, .data = std.mem.asBytes(&data) };
    const line = try fit(im, .{ .pixels = &.{ 0, 3, 6 } });
    try std.testing.expectEqual(Kind.affine, line.best);
    try std.testing.expectEqual(6, line.selected().parameters);
    const one = try fit(im, .{ .pixels = &.{2} });
    try std.testing.expectEqual(Kind.constant, one.best);
    try std.testing.expect(one.candidates.get(.radial) == null and one.candidates.get(.band) == null);
    try std.testing.expectError(error.InvalidPixel, fit(im, .{ .pixels = &.{9} }));
    try std.testing.expectError(error.EmptyRegion, fit(im, .{ .pixels = &.{} }));
    try std.testing.expectError(error.InvalidPenalty, fit(im, .{ .penalty = std.math.nan(f64) }));
}

test "off-center radial paint and a vertical band" {
    var data: [32 * 32]RGB = undefined;
    const im = sub.Image{ .width = 32, .height = 32, .stride = 96, .data = std.mem.asBytes(&data) };
    const source = Fill{ .radial = .{ .base = .{ 12, 240, 124 }, .center = .{ .x = 8, .y = 20 }, .slope = .{ 4, -4, 0 } } };
    for (&data, 0..) |*c, i| c.* = source.pixel(i % 32, i / 32);
    const r = try fit(im, .{});
    try std.testing.expectEqual(Kind.radial, r.best);
    try std.testing.expect(r.selected().sse < 200);
    for (&data, 0..) |*c, i| c.* = if (i % 32 >= 7 and i % 32 < 13) @splat(10) else @splat(230);
    const b = try fit(im, .{});
    try std.testing.expectEqual(Kind.band, b.best);
    try std.testing.expectEqual(7, b.selected().fill.band.begin);
    try std.testing.expectEqual(13, b.selected().fill.band.end);
}

test "two distinct pixels can favor one paint under a parameter penalty" {
    const im = sub.Image{ .data = &.{ 0, 0, 0, 1, 1, 1 }, .width = 2, .height = 1, .stride = 6 };
    const regularized = try fit(im, .{});
    try std.testing.expectEqual(Kind.constant, regularized.best);
    try std.testing.expectEqual(1.5, regularized.selected().sse);
    const raw = try fit(im, .{ .penalty = 0 });
    try std.testing.expectEqual(Kind.affine, raw.best);
    try std.testing.expectEqual(0, raw.selected().sse);
}
