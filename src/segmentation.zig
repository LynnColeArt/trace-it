//! Appearance-aware segmentation. A paint boundary is not a depth claim.
const std = @import("std");
const sub = @import("subdivision.zig");
const aa = @import("sampling.zig");
const color = @import("color.zig");
const palette = @import("palette.zig");
const appearance = @import("appearance.zig");
const RGB = sub.RGB;
const Fill = appearance.Fill;
const Allocator = std.mem.Allocator;
const unset = std.math.maxInt(u16);
const max_regions = 128;

pub const Options = struct {
    palette_options: palette.Options = .{ .source = .interior },
    /// Maximum per-channel difference across a smooth link in linear RGB8.
    link_delta: u8 = 8,
    /// Minimum number of interior pixels for a fitted region.
    min_support: usize = 12,
    /// Maximum absolute channel residual on the interior.
    tolerance: u8 = 2,
};

pub const Result = struct {
    geometry: aa.Result,
    palette: palette.Palette,
    /// Linear RGB8 models. Face zero is exterior and has no paint.
    paints: []const Fill,
    face_paint: []const u16,
    gradients: usize,
    budget_exhausted: bool,
    allocator: Allocator,

    pub fn fill(r: *const Result, face: usize) ?Fill {
        if (face == 0 or face >= r.face_paint.len) return null;
        return r.paints[r.face_paint[face]];
    }

    pub fn deinit(r: *Result) void {
        r.allocator.free(r.face_paint);
        r.allocator.free(r.paints);
        r.geometry.deinit();
        r.* = undefined;
    }
};

fn linear(c: RGB, encoding: aa.Encoding) RGB {
    var v: RGB = undefined;
    for (&v, color.decode(c, encoding)) |*out, x| out.* = @intCast(@divFloor(x + 128, 257));
    return v;
}
fn flat(c: RGB) Fill {
    return .{ .constant = .{ @floatFromInt(c[0]), @floatFromInt(c[1]), @floatFromInt(c[2]) } };
}
fn close(a: RGB, b: RGB, limit: u8) bool {
    for (a, b) |x, y| if (@abs(@as(i16, x) - y) > limit) return false;
    return true;
}

const Grid = struct {
    pixels: []const RGB,
    w: usize,
    h: usize,

    fn image(g: Grid) sub.Image {
        return .{ .data = std.mem.sliceAsBytes(g.pixels), .width = g.w, .height = g.h, .stride = g.w * 3 };
    }
    fn neighbors(g: Grid, i: usize) [4]usize {
        return .{ if (i % g.w > 0) i - 1 else i, if (i % g.w + 1 < g.w) i + 1 else i, if (i >= g.w) i - g.w else i, if (i + g.w < g.pixels.len) i + g.w else i };
    }
    fn predict(g: Grid, f: Fill, i: usize) RGB {
        return f.pixel(i % g.w, i / g.w);
    }
};

const Models = struct {
    paints: [256 + max_regions]Fill = undefined,
    colors: [256 + max_regions]RGB = undefined,
    len: usize = 0,
    gradients: usize = 0,
    exhausted: bool = false,

    fn append(m: *Models, f: Fill, c: RGB) u16 {
        const id = m.len;
        m.paints[id] = f;
        m.colors[id] = c;
        m.len += 1;
        return @intCast(id);
    }
};

// Flood only locally smooth links. Exclude the outer ring before testing
// the global model so a mixture sample cannot set the boundary colors.
fn regions(tmp: Allocator, g: Grid, opts: Options, labels: []u16, m: *Models) !void {
    const queue = try tmp.alloc(usize, labels.len);
    const core = try tmp.alloc(usize, labels.len);
    const seen = try tmp.alloc(bool, labels.len);
    @memset(seen, false);
    var attempts: usize = 0;
    for (0..labels.len) |start| {
        if (seen[start]) continue;
        queue[0] = start;
        seen[start] = true;
        var n: usize = 1;
        var count: usize = 0;
        var first: usize = 0;
        while (first < n) : (first += 1) {
            const i = queue[first];
            var inside = true;
            for (g.neighbors(i)) |j| {
                if (!close(g.pixels[i], g.pixels[j], opts.link_delta)) {
                    inside = false;
                    continue;
                }
                if (seen[j]) continue;
                seen[j] = true;
                queue[n] = j;
                n += 1;
            }
            if (inside) {
                core[count] = i;
                count += 1;
            }
        }
        if (count < opts.min_support) continue;
        if (attempts == max_regions) {
            m.exhausted = true;
            break;
        }
        attempts += 1;
        const support = core[0..count];
        var f = flat(g.pixels[core[0]]);
        for (support) |i| {
            if (close(g.pixels[i], g.pixels[core[0]], 0)) continue;
            std.mem.sortUnstable(usize, support, {}, std.sort.asc(usize));
            const report = try appearance.fit(g.image(), .{ .pixels = support });
            f = report.selected().fill;
            break;
        }
        if (f == .band) continue;
        for (support) |i| {
            if (!close(g.pixels[i], g.predict(f, i), opts.tolerance)) break;
        } else {
            const id = if (f == .constant) blk: {
                const c = g.predict(f, core[0]);
                // Reuse a palette label for identical flat paint.
                for (m.paints[0..m.len], 0..) |other, k| {
                    if (other == .constant and close(g.predict(other, 0), c, 0)) break :blk @as(u16, @intCast(k));
                }
                break :blk m.append(f, if (opts.palette_options.encoding == .linear) c else aa.display(c, .linear));
            } else blk: {
                m.gradients += 1;
                const c = g.predict(f, core[count / 2]);
                break :blk m.append(f, if (opts.palette_options.encoding == .linear) c else aa.display(c, .linear));
            };
            for (queue[0..n]) |i| {
                if (close(g.pixels[i], g.predict(f, i), opts.tolerance)) labels[i] = id;
            }
        }
    }
}

fn difference(a: RGB, b: RGB) [3]i64 {
    return .{ @as(i64, a[0]) - b[0], @as(i64, a[1]) - b[1], @as(i64, a[2]) - b[2] };
}

// Project the sample onto the two spatially varying paints at this site.
// Fixed-point weights keep the sum independent of floating-point reduction.
const unit = 1000000;
fn mixture(sample: RGB, left: RGB, right: RGB, tolerance: u8) ?i64 {
    const d = difference(right, left);
    const v = difference(sample, left);
    const den = color.dot(d, d);
    if (den == 0) return null;
    // The least-squares projection may miss a channel bound even though
    // another mixture satisfies all three. Clip the rational weight to
    // each admissible interval, then verify their common intersection.
    var num = std.math.clamp(color.dot(d, v), 0, den);
    var divisor = den;
    for (d, v) |axis, c| {
        if (axis == 0) {
            if (@abs(c) > tolerance) return null;
            continue;
        }
        const value = if (axis < 0) -c else c;
        const span = if (axis < 0) -axis else axis;
        const lo = value - tolerance;
        const hi = value + tolerance;
        if (num * span < lo * divisor) {
            num = lo;
            divisor = span;
        } else if (num * span > hi * divisor) {
            num = hi;
            divisor = span;
        }
    }
    if (num < 0 or num > divisor) return null;
    for (d, v) |axis, c| if (@abs(c * divisor - axis * num) > divisor * tolerance) return null;
    return @divFloor(num * unit + @divFloor(divisor, 2), divisor);
}

// Only consult original support, never propagate earlier assignments.
fn classify(g: Grid, i: usize, seeds: []const u16, paints: []const Fill, tolerance: u8) ?u16 {
    if (seeds[i] != unset) return seeds[i];
    const x = i % g.w;
    const y = i / g.w;
    var pair = [_]u16{ unset, unset };
    for (y -| 3..@min(g.h, y + 4)) |row| for (x -| 3..@min(g.w, x + 4)) |col| {
        const id = seeds[row * g.w + col];
        if (id == unset or id == pair[0] or id == pair[1]) continue;
        if (pair[0] == unset) pair[0] = id else if (pair[1] == unset) pair[1] = id else return null;
    };
    if (pair[1] == unset) return null;
    const t = mixture(g.pixels[i], g.predict(paints[pair[0]], i), g.predict(paints[pair[1]], i), tolerance) orelse return null;
    return if (t <= unit / 2) pair[0] else pair[1];
}

fn crossing(g: Grid, ids: []const u16, paints: []const Fill, p: sub.Vertex, q: sub.Vertex, tolerance: u8) aa.Crossing {
    const vertical = p.x == q.x;
    const side = if (vertical) p.x else p.y;
    const size = if (vertical) g.w else g.h;
    if (side == 0 or side == size) return .{ .status = .frame };
    if (side < 3 or side + 3 > size) return .{ .status = .truncated };
    const step = if (vertical) @as(usize, 1) else g.w;
    const start = if (vertical) @min(p.y, q.y) * g.w + side - 3 else (side - 3) * g.w + @min(p.x, q.x);
    const l = ids[start + 2 * step];
    const r = ids[start + 3 * step];
    var prior: i64 = 0;
    var sum: i64 = 0;
    for (0..6) |k| {
        const i = start + k * step;
        if (ids[i] != if (k < 3) l else r) return .{ .status = .mixed };
        const a = g.predict(paints[l], i);
        const b = g.predict(paints[r], i);
        var t = mixture(g.pixels[i], a, b, tolerance) orelse return .{ .status = .mixed };
        if (close(g.pixels[i], a, tolerance)) t = 0 else if (close(g.pixels[i], b, tolerance)) t = unit;
        if ((k == 0 and t != 0) or (k == 5 and t != unit)) return .{ .status = .unsupported };
        if (t < prior) return .{ .status = .nonmonotone };
        prior = t;
        sum += t;
    }
    const shift = 3 * unit - sum;
    if (@abs(shift) > unit / 2) return .{ .status = .unsupported };
    const mag: i16 = @intCast(@min(499, (@abs(shift) + 500) / 1000));
    return .{ .status = .recovered, .offset = if (shift < 0) -mag else mag };
}

fn modeled(a: Allocator, tmp: Allocator, g: Grid, im: sub.Image, p: *const palette.Palette, m: *Models, seeds: []const u16, ids: []u16, tolerance: u8) !aa.Result {
    const keys = try tmp.alloc(RGB, ids.len);
    const table = try color.Table.init(p.colors(), p.encoding);
    const paints = m.paints[0..m.len];
    for (ids, keys, 0..) |*id, *key, i| {
        id.* = classify(g, i, seeds, paints, tolerance) orelse @intCast(table.nearest(color.pixel(im, i)).index);
        std.mem.writeInt(u24, key, id.*, .big);
    }
    var s = try sub.traceIndexed(a, tmp, .{ .width = g.w, .height = g.h, .stride = g.w * 3, .data = std.mem.sliceAsBytes(keys) }, m.colors[0..m.len]);
    errdefer s.deinit();
    const hits = try a.alloc(aa.Crossing, s.edges.len / 2);
    for (hits, 0..) |*hit, i| {
        hit.* = crossing(g, ids, paints, s.vertices[s.edges[2 * i].origin], s.vertices[s.edges[2 * i + 1].origin], tolerance);
    }
    return .{ .subdivision = s, .allocator = a, .crossings = hits, .encoding = p.encoding };
}

/// Fit to borrowed RGB8. The result retains no input or scratch storage.
pub fn segment(a: Allocator, scratch: Allocator, im: sub.Image, options: Options) !Result {
    if (options.min_support == 0) return error.InvalidSupport;
    var arena = std.heap.ArenaAllocator.init(scratch);
    defer arena.deinit();
    const tmp = arena.allocator();
    const p = try palette.discover(scratch, im, options.palette_options);
    var models = Models{};
    for (p.colors()) |c| _ = models.append(flat(linear(c, p.encoding)), c);
    const n = im.width * im.height;
    const pixels = try tmp.alloc(RGB, n);
    for (pixels, 0..) |*c, i| c.* = linear(color.pixel(im, i), p.encoding);
    const g = Grid{ .w = im.width, .h = im.height, .pixels = pixels };
    const seeds = try tmp.alloc(u16, n);
    @memset(seeds, unset);
    {
        var work = std.heap.ArenaAllocator.init(scratch);
        defer work.deinit();
        try regions(work.allocator(), g, options, seeds, &models);
    }
    if (models.exhausted or models.gradients == 0) {
        models.gradients = 0;
        models.len = p.len;
    }
    const ids = try tmp.alloc(u16, if (models.gradients == 0) 0 else n);
    var geometry = if (models.gradients == 0)
        try aa.recover(a, tmp, im, p.colors(), p.encoding)
    else
        try modeled(a, tmp, g, im, &p, &models, seeds, ids, options.tolerance);
    errdefer geometry.deinit();
    const s = &geometry.subdivision;
    const lookup = try a.alloc(u16, s.faces.len);
    errdefer a.free(lookup);
    lookup[0] = unset;
    if (models.gradients == 0) {
        const table = try color.Table.init(p.colors(), p.encoding);
        for (s.faces[1..], 1..) |face, i| lookup[i] = @intCast(table.nearest(face.color.?).index);
    } else {
        const faces = try s.faceMap(tmp);
        for (faces, ids) |face, id| lookup[face] = id;
    }
    return .{
        .geometry = geometry,
        .palette = p,
        .paints = try a.dupe(Fill, models.paints[0..models.len]),
        .face_paint = lookup,
        .gradients = models.gradients,
        .budget_exhausted = models.exhausted,
        .allocator = a,
    };
}

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn ramp(data: []RGB) sub.Image {
    for (data, 0..) |*c, i| {
        const x = i % 24;
        const v: u8 = @intCast(32 + 4 * x);
        c.* = @splat(if (x < 11) v else if (x == 11) 113 else 224);
    }
    return .{ .data = std.mem.sliceAsBytes(data), .width = 24, .height = data.len / 24, .stride = 72 };
}

test "a variable endpoint moves the crossing without fragmenting the ramp" {
    const a = std.testing.allocator;
    var data: [24 * 8]RGB = undefined;
    var r = try segment(a, a, ramp(&data), .{ .palette_options = .{ .encoding = .linear } });
    defer r.deinit();
    try expectEqual(1, r.gradients);
    try expectEqual(3, r.geometry.subdivision.faces.len);
    try expect(r.fill(0) == null);
    try expect(r.fill(1).? == .affine);
    try expect(r.fill(2).? == .constant);
    var count: usize = 0;
    for (r.geometry.crossings) |hit| {
        if (hit.status == .frame) continue;
        try expect(hit.status == .recovered);
        try expectEqual(-250, hit.offset);
        count += 1;
    }
    try expectEqual(8, count);
}

test "flat palette uses original R1 coverage and SVG colors" {
    const a = std.testing.allocator;
    const data = [_]RGB{ @splat(0), @splat(0), @splat(64), @splat(255), @splat(255), @splat(255) } ** 4;
    const im = sub.Image{ .data = std.mem.asBytes(&data), .width = 6, .height = 4, .stride = 18 };
    var r = try segment(a, a, im, .{ .palette_options = .{ .encoding = .linear, .source = .interior } });
    defer r.deinit();
    var baseline = try aa.recover(a, a, im, &.{ @splat(0), @splat(255) }, .linear);
    defer baseline.deinit();
    try expectEqual(0, r.gradients);
    try std.testing.expectEqualSlices(aa.Crossing, baseline.crossings, r.geometry.crossings);
}

fn allocTrial(a: Allocator) !void {
    var data: [24 * 4]RGB = undefined;
    var r = try segment(a, a, ramp(&data), .{ .palette_options = .{ .encoding = .linear } });
    defer r.deinit();
    try expectEqual(1, r.gradients);
}

test "partial allocations are released" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocTrial, .{});
}

test "identical preview swatches retain separate indexed faces" {
    const a = std.testing.allocator;
    const im = sub.Image{ .data = &.{ 0, 0, 0, 0, 0, 1 }, .width = 2, .height = 1, .stride = 6 };
    var s = try sub.traceIndexed(a, a, im, &.{ @splat(42), @splat(42) });
    defer s.deinit();
    try expectEqual(3, s.faces.len);
    try expectEqual(s.faces[1].color, s.faces[2].color);
    try std.testing.expectError(error.InvalidIndex, sub.traceIndexed(a, a, im, &.{@splat(42)}));
    try std.testing.expectError(error.InvalidSupport, segment(a, a, im, .{ .min_support = 0 }));
}

test "radial surface remains one face and retains its paint after input expires" {
    const a = std.testing.allocator;
    var data: [32 * 32]RGB = undefined;
    for (&data, 0..) |*c, i| {
        const x = @as(f64, @floatFromInt(i % 32)) - 12;
        const y = @as(f64, @floatFromInt(i / 32)) - 18;
        c.* = @splat(@intFromFloat(@round(180 - 4 * @sqrt(x * x + y * y))));
    }
    const im = sub.Image{ .data = std.mem.asBytes(&data), .width = 32, .height = 32, .stride = 96 };
    var r = try segment(a, a, im, .{ .palette_options = .{ .encoding = .linear } });
    defer r.deinit();
    @memset(&data, @splat(0));
    try expectEqual(2, r.geometry.subdivision.faces.len);
    try expect(r.fill(1).? == .radial);
    try expectEqual(@as(RGB, @splat(180)), r.fill(1).?.pixel(12, 18));
}

test "large numbers of separate regions revert to palette recovery" {
    const a = std.testing.allocator;
    var data: [129 * 6 * 4]RGB = undefined;
    for (&data, 0..) |*c, i| c.* = if (i / 6 % 129 % 2 == 0) @splat(0) else @splat(255);
    const im = sub.Image{ .data = std.mem.asBytes(&data), .width = 129 * 6, .height = 4, .stride = 129 * 6 * 3 };
    var r = try segment(a, a, im, .{});
    defer r.deinit();
    try expect(r.budget_exhausted);
    try expectEqual(0, r.gradients);
    try expectEqual(130, r.geometry.subdivision.faces.len);
}

test "channel intervals can meet away from the least-squares projection" {
    const a = RGB{ 0, 0, 100 };
    const b = RGB{ 100, 100, 0 };
    // The first two channels require t <= .50, the last t >= .50.
    const c = RGB{ 48, 48, 48 };
    try expectEqual(@as(?i64, unit / 2), mixture(c, a, b, 2));
    try expectEqual(@as(?i64, unit / 2), mixture(c, b, a, 2));
    try expect(mixture(c, a, b, 1) == null);
    try expect(mixture(.{ 50, 50, 75 }, a, b, 2) == null);
}

test "diagonal junction of two ramps preserves ownership on a padded image" {
    const a = std.testing.allocator;
    const n = 32;
    const stride = 3 * n + 5;
    var bytes = [_]u8{0xee} ** (stride * n);
    for (0..n) |y| for (0..n) |x| {
        const lo = 20 + 2 * x + y;
        const hi = 220 - x - y;
        const v = if (x < y) lo else if (x > y) hi else (3 * lo + hi + 2) / 4;
        bytes[y * stride + 3 * x ..][0..3].* = @splat(@intCast(v));
    };
    const im = sub.Image{ .data = &bytes, .width = n, .height = n, .stride = stride };
    var r = try segment(a, a, im, .{ .palette_options = .{ .encoding = .linear } });
    defer r.deinit();
    try expectEqual(2, r.gradients);
    try expectEqual(3, r.geometry.subdivision.faces.len);
    const faces = try r.geometry.subdivision.faceMap(a);
    defer a.free(faces);
    for (faces, 0..) |face, i| try expectEqual(i % n <= i / n, face == faces[0]);
}
