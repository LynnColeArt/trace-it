//! Thin visible ink on a declared paper. Component offsets always address
//! the original packed pixel grid, including after skeletonization.
const std = @import("std");
const color = @import("color.zig");
const sub = @import("subdivision.zig");
const RGB = sub.RGB;
const Allocator = std.mem.Allocator;
const full = 65535;

pub const Options = struct {
    max_width: f64 = 3,
    min_length: f64 = 3,
};
pub const Ink = struct {
    paper: RGB,
    foreground: RGB,
    encoding: color.Encoding = .srgb,
    mode: enum { coverage, snapped } = .coverage,
};
pub const Point = struct {
    x: f64,
    y: f64,
    pub fn distance(p: Point, q: Point) f64 {
        const dx = p.x - q.x;
        const dy = p.y - q.y;
        return @sqrt(dx * dx + dy * dy);
    }
};
pub const Path = struct {
    points: []const Point,
    closed: bool,
    pub fn length(path: Path) f64 {
        var sum: f64 = 0;
        for (path.points[1..], path.points[0 .. path.points.len - 1]) |u, v| sum += u.distance(v);
        if (path.closed) sum += path.points[0].distance(path.points[path.points.len - 1]);
        return sum;
    }
};
pub const Component = struct {
    pixels: []const usize,
    paths: []const Path = &.{},
    width: f64 = 0,
    method: enum { declined, straight, skeleton } = .declined,
};
pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    width: usize,
    height: usize,
    components: []const Component,
    pub fn deinit(r: *Result) void {
        r.arena.deinit();
        r.* = undefined;
    }
};

fn real(i: anytype) f64 {
    return @floatFromInt(i);
}

// Round the projection once. Off-axis colors are excluded before the
// connectivity pass. The binary control uses the same color test.
fn coverage(c: RGB, ink: Ink, base: color.Linear, axis: color.Linear, den: i64) u16 {
    const v = color.minus(color.decode(c, ink.encoding), base);
    const t = std.math.clamp(color.dot(v, axis), 0, den);
    if (t * 32 < den) return 0;
    const tolerance: i64 = if (ink.encoding == .linear) 257 else 600;
    for (v, axis) |value, d| if (@abs(value * den - d * t) > tolerance * den) return 0;
    if (ink.mode == .snapped) return if (2 * t > den) full else 0;
    return @intCast(@divFloor(t * full + @divFloor(den, 2), den));
}

/// The two ink colors and pixels share one encoding. No input is retained.
pub fn recover(a: Allocator, tmp: Allocator, im: sub.Image, ink: Ink, options: Options) !Result {
    try im.validate();
    const base = color.decode(ink.paper, ink.encoding);
    const axis = color.minus(color.decode(ink.foreground, ink.encoding), base);
    const den = color.dot(axis, axis);
    if (den == 0) return error.IdenticalInks;
    const weights = try tmp.alloc(u16, im.width * im.height);
    defer tmp.free(weights);
    for (weights, 0..) |*w, i| w.* = coverage(color.pixel(im, i), ink, base, axis, den);
    return extract(a, tmp, im.width, im.height, weights, options);
}

/// Trace one selected face or object ID in an existing packed label map.
pub fn fromLabels(a: Allocator, tmp: Allocator, width: usize, height: usize, labels: []const u32, id: u32, options: Options) !Result {
    if (width == 0 or height == 0 or width > (std.math.maxInt(u32) / 8) / height) return error.InvalidDimensions;
    if (labels.len != width * height) return error.InvalidLength;
    const weights = try tmp.alloc(u16, labels.len);
    defer tmp.free(weights);
    for (weights, labels) |*w, v| w.* = if (v == id) full else 0;
    return extract(a, tmp, width, height, weights, options);
}

// Clockwise from east. A one-pixel empty border makes every ring readable.
const Grid = struct {
    stride: usize,
    mask: []u8,
    used: []u8,

    fn pos(g: Grid, i: usize) usize {
        const w = g.stride - 2;
        return (i / w + 1) * g.stride + 1 + i % w;
    }
    fn index(g: Grid, i: usize) usize {
        return (i / g.stride - 1) * (g.stride - 2) + i % g.stride - 1;
    }
    fn point(g: Grid, i: usize) Point {
        return .{ .x = real(i % g.stride) - 0.5, .y = real(i / g.stride) - 0.5 };
    }
    fn next(g: Grid, i: usize, d: u3) usize {
        return switch (d) {
            0 => i + 1,
            1 => i + g.stride + 1,
            2 => i + g.stride,
            3 => i + g.stride - 1,
            4 => i - 1,
            5 => i - g.stride - 1,
            6 => i - g.stride,
            7 => i - g.stride + 1,
        };
    }
    fn ring(g: Grid, i: usize) u8 {
        var bits: u8 = 0;
        inline for (0..8) |d| if (g.mask[g.next(i, d)] != 0) {
            bits |= 1 << d;
        };
        return bits;
    }
    // A diagonal is redundant when either orthogonal route exists.
    fn links(g: Grid, i: usize) u8 {
        const bits = g.ring(i);
        const adjacent = std.math.rotl(u8, bits, 1) | std.math.rotr(u8, bits, 1);
        return bits & ~(adjacent & 0xaa);
    }
};

const Mass = struct {
    area: f64,
    center: Point,
    fn measure(pixels: []const usize, weights: []const u16, w: usize) Mass {
        var area: f64 = 0;
        var x: f64 = 0;
        var y: f64 = 0;
        for (pixels) |i| {
            const mass = real(weights[i]) / full;
            area += mass;
            x += mass * (real(i % w) + 0.5);
            y += mass * (real(i / w) + 0.5);
        }
        return .{ .area = area, .center = .{ .x = x / area, .y = y / area } };
    }
};

// A uniform rectangular stroke has longitudinal variance L²/12 and area
// L times width. Add 1/12 for the pixel footprint along the principal axis.
fn straight(a: Allocator, g: Grid, pixels: []const usize, weights: []const u16, m: Mass, opts: Options) !?Component {
    const c = m.center;
    var xx: f64 = 0;
    var xy: f64 = 0;
    var yy: f64 = 0;
    for (pixels) |i| {
        const p = g.point(g.pos(i));
        const dx = p.x - c.x;
        const dy = p.y - c.y;
        const w = real(weights[i]) / full;
        xx += w * dx * dx;
        xy += w * dx * dy;
        yy += w * dy * dy;
    }
    const gap = @sqrt((xx - yy) * (xx - yy) + 4 * xy * xy);
    const major = (xx + yy + gap) / (2 * m.area);
    const minor = (xx + yy - gap) / (2 * m.area);
    const length = @sqrt(12 * major + 1);
    const width = m.area / length;
    if (length < opts.min_length or width > opts.max_width or length < 3 * width or
        minor > width * width / 12 + 0.75 or gap == 0) return null;
    var dx = if (xx >= yy) gap + (xx - yy) else 2 * xy;
    var dy = if (xx >= yy) 2 * xy else gap + (yy - xx);
    const norm = @sqrt(dx * dx + dy * dy);
    dx /= norm;
    dy /= norm;
    // Require contiguous transverse sections and reject off-axis branches.
    const across: u3 = if (xx >= yy) 2 else 0;
    var sections: usize = 0;
    var lo: usize = std.math.maxInt(usize);
    var hi: usize = 0;
    for (pixels) |i| {
        const j = g.pos(i);
        const p = g.point(j);
        const normal = @abs((p.x - c.x) * dy - (p.y - c.y) * dx);
        const allowance: f64 = if (weights[i] == full) 0.55 else 2.25;
        if (normal > width / 2 + allowance) return null;
        const u = if (xx >= yy) j % g.stride else j / g.stride;
        lo = @min(lo, u);
        hi = @max(hi, u);
        if (g.mask[g.next(j, across + 4)] == 0) sections += 1;
    }
    if (sections != hi - lo + 1) return null;
    const points = try a.alloc(Point, 2);
    points[0] = .{ .x = c.x - dx * length / 2, .y = c.y - dy * length / 2 };
    points[1] = .{ .x = c.x + dx * length / 2, .y = c.y + dy * length / 2 };
    const paths = try a.alloc(Path, 1);
    paths[0] = .{ .points = points, .closed = false };
    return .{ .pixels = pixels, .paths = paths, .width = width, .method = .straight };
}

fn removable(bits: u8, d: u3) bool {
    if (bits & (@as(u8, 1) << d) != 0 or @popCount(bits) < 2) return false;
    // One foreground arc on the ring. Recheck after every deletion.
    return @popCount(bits & ~std.math.rotl(u8, bits, 1)) == 1;
}
fn hasBlock(g: Grid, pixels: []const usize) bool {
    for (pixels) |p| {
        const i = g.pos(p);
        if (g.mask[i] != 0 and g.mask[i + 1] != 0 and g.mask[i + g.stride] != 0 and g.mask[i + g.stride + 1] != 0) return true;
    }
    return false;
}

// When the support is already a pixel graph, require a simple open chain
// before replacing it with a line. Even a one-pixel spur has a junction.
fn openChain(g: Grid, pixels: []const usize) bool {
    var ends: usize = 0;
    for (pixels) |p| switch (@popCount(g.links(g.pos(p)))) {
        1 => ends += 1,
        2 => {},
        else => return false,
    };
    return ends == 2;
}

fn thin(g: Grid, pixels: []const usize, candidates: []usize) bool {
    for (0..4) |_| {
        var changed = false;
        for ([_]u3{ 6, 2, 4, 0 }) |d| {
            var n: usize = 0;
            for (pixels) |p| {
                const i = g.pos(p);
                if (g.mask[i] != 0 and removable(g.ring(i), d)) {
                    candidates[n] = i;
                    n += 1;
                }
            }
            for (candidates[0..n]) |i| {
                if (removable(g.ring(i), d)) {
                    g.mask[i] = 0;
                    changed = true;
                }
            }
        }
        if (!changed) break;
    }
    return !hasBlock(g, pixels);
}

// Maximal degree-two chains. Start at endpoints/junctions first and
// sweep the remaining degree-two cycles afterwards.
fn walk(g: Grid, start: usize, dir: u3, points: *std.ArrayList(Point), tmp: Allocator) !bool {
    var i = start;
    var d = dir;
    try points.append(tmp, g.point(i));
    while (true) {
        const j = g.next(i, d);
        g.used[i] |= @as(u8, 1) << d;
        g.used[j] |= @as(u8, 1) << (d +% 4);
        if (j == start) return true;
        try points.append(tmp, g.point(j));
        const links = g.links(j);
        if (@popCount(links) != 2) return false;
        const remaining = links & ~g.used[j];
        if (remaining == 0) return false;
        i = j;
        d = @intCast(@ctz(remaining));
    }
}

fn skeleton(a: Allocator, tmp: Allocator, g: Grid, pixels: []const usize, m: Mass, opts: Options) !Component {
    const declined = Component{ .pixels = pixels };

    var paths: std.ArrayList(Path) = .empty;
    var length: f64 = 0;
    var ends: usize = 0;
    for ([_]bool{ false, true }) |cycles| for (pixels) |p| {
        const i = g.pos(p);
        if (g.mask[i] == 0) continue;
        const links = g.links(i);
        const degree = @popCount(links);
        if ((degree == 2) != cycles) continue;
        if (degree == 1) ends += 1;
        while (links & ~g.used[i] != 0) {
            var points: std.ArrayList(Point) = .empty;
            const closed = try walk(g, i, @intCast(@ctz(links & ~g.used[i])), &points, tmp);
            const path = Path{ .points = points.items, .closed = closed };
            length += path.length();
            try paths.append(tmp, path);
        }
    };
    if (length < opts.min_length) return declined;
    const width = m.area / (length + real(ends) / 2);
    if (width > opts.max_width) return declined;
    const saved = try a.alloc(Path, paths.items.len);
    for (saved, paths.items) |*dst, src| dst.* = .{ .closed = src.closed, .points = try a.dupe(Point, src.points) };
    return .{ .pixels = pixels, .paths = saved, .width = width, .method = .skeleton };
}

fn extract(a: Allocator, scratch: Allocator, w: usize, h: usize, weights: []const u16, options: Options) !Result {
    if (!std.math.isFinite(options.max_width) or options.max_width <= 0 or
        !std.math.isFinite(options.min_length) or options.min_length <= 0) return error.InvalidOptions;
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    const keep = arena.allocator();
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    const n = try std.math.mul(usize, w + 2, h + 2);
    const g = Grid{ .stride = w + 2, .mask = try tmp.alloc(u8, n), .used = try tmp.alloc(u8, n) };
    @memset(g.mask, 0);
    @memset(g.used, 0);
    for (weights, 0..) |v, i| if (v != 0) {
        g.mask[g.pos(i)] = 1;
    };
    var components: std.ArrayList(Component) = .empty;
    var queue: std.ArrayList(usize) = .empty;
    for (weights, 0..) |v, seed| {
        const start = g.pos(seed);
        if (v == 0 or g.mask[start] != 1) continue;
        queue.clearRetainingCapacity();
        try queue.append(tmp, seed);
        g.mask[start] = 2;
        var front: usize = 0;
        while (front < queue.items.len) : (front += 1) {
            const i = g.pos(queue.items[front]);
            for (0..8) |d| {
                const j = g.next(i, @intCast(d));
                if (g.mask[j] != 1) continue;
                g.mask[j] = 2;
                try queue.append(tmp, g.index(j));
            }
        }
        const pixels = try keep.dupe(usize, queue.items);
        var component = Component{ .pixels = pixels };
        if (pixels.len >= 3) {
            const m = Mass.measure(pixels, weights, w);
            var local = std.heap.ArenaAllocator.init(scratch);
            defer local.deinit();
            const thick = hasBlock(g, pixels);
            const line = if (thick or openChain(g, pixels))
                try straight(keep, g, pixels, weights, m, options)
            else
                null;
            if (line) |fit| {
                component = fit;
            } else if (!thick or thin(g, pixels, queue.items)) {
                component = try skeleton(keep, local.allocator(), g, pixels, m, options);
            }
        }
        try components.append(tmp, component);
    }
    return .{ .arena = arena, .width = w, .height = h, .components = try keep.dupe(Component, components.items) };
}

const testing = std.testing;
fn fixture(comptime rows: []const []const u8) !Result {
    const w = rows[0].len;
    var ids: [rows.len * w]u32 = undefined;
    for (rows, 0..) |row, y| {
        try testing.expectEqual(w, row.len);
        for (row, 0..) |v, x| ids[y * w + x] = @intFromBool(v == '#');
    }
    return fromLabels(testing.allocator, testing.allocator, w, rows.len, &ids, 1, .{});
}

test "line mass gives exact width and extent, preserving gaps and dots" {
    var r = try fixture(&.{ "######..####..#", "######........." });
    defer r.deinit();
    try testing.expectEqual(3, r.components.len);
    const c = r.components[0];
    try testing.expectEqual(2, c.width);
    try testing.expectEqual(6, c.paths[0].length());
    try testing.expectEqual(Point{ .x = 0, .y = 1 }, c.paths[0].points[0]);
    try testing.expectEqual(1, r.components[1].width);
    try testing.expect(r.components[2].method == .declined);
    try testing.expectEqual(14, r.components[2].pixels[0]);
}

test "four arms share the same junction, each graph link used once" {
    var r = try fixture(&.{ "...#...", "...#...", "...#...", "#######", "...#...", "...#...", "...#..." });
    defer r.deinit();
    const c = r.components[0];
    try testing.expectEqual(4, c.paths.len);
    for (c.paths) |path| {
        try testing.expectEqual(3, path.length());
        const center = Point{ .x = 3.5, .y = 3.5 };
        try testing.expect(center.distance(path.points[0]) == 0 or center.distance(path.points[3]) == 0);
    }
}

test "closed ring stays closed, filled square is declined" {
    var r = try fixture(&.{ "#####..#####", "#...#..#####", "#...#..#####", "#...#..#####", "#####..#####" });
    defer r.deinit();
    const loop = r.components[0];
    try testing.expectEqual(1, loop.paths.len);
    try testing.expect(loop.paths[0].closed);
    try testing.expectEqual(16, loop.paths[0].length());
    try testing.expectEqual(1, loop.width);
    try testing.expect(r.components[1].method == .declined);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try @import("svg.zig").writeStrokes(&out.writer, &r, .{ 12, 34, 56 });
    try testing.expectEqual(1, std.mem.count(u8, out.written(), "<path"));
    try testing.expect(std.mem.indexOf(u8, out.written(), "#0c2238") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "Z\"/>") != null);
}

test "diagonal adjacency, corner without shortcut, and nonbranching bend" {
    var r = try fixture(&.{ "#......", ".#.....", "..#....", "...#...", "....#..", ".....#." });
    defer r.deinit();
    try testing.expectEqual(1, r.components.len);
    try testing.expect(r.components[0].method == .straight);
    var bend = try fixture(&.{ "#......", "#......", "#......", "#......", "#......", "#######" });
    defer bend.deinit();
    const c = bend.components[0];
    try testing.expectEqual(1, c.paths.len);
    try testing.expectEqual(11, c.paths[0].length());
}

fn allocationTrial(a: Allocator) !void {
    const ids = [_]u32{ 1, 1, 1, 1, 1, 1, 0, 0, 0, 1, 1, 0, 0, 0, 1, 1, 0, 0, 0, 1, 1, 1, 1, 1, 1 };
    var r = try fromLabels(a, a, 5, 5, &ids, 1, .{});
    defer r.deinit();
}
test "validation and allocation failures" {
    const a = testing.allocator;
    try testing.checkAllAllocationFailures(a, allocationTrial, .{});
    try testing.expectError(error.InvalidDimensions, fromLabels(a, a, 0, 1, &.{}, 0, .{}));
    try testing.expectError(error.InvalidLength, fromLabels(a, a, 2, 2, &.{1}, 1, .{}));
    try testing.expectError(error.InvalidOptions, fromLabels(a, a, 1, 1, &.{1}, 1, .{ .max_width = 0 }));
    const im = sub.Image{ .width = 1, .height = 1, .stride = 3, .data = &.{ 1, 2, 3 } };
    try testing.expectError(error.IdenticalInks, recover(a, a, im, .{ .paper = @splat(0), .foreground = @splat(0) }, .{}));
}

test "low-coverage sRGB stroke survives when nearest ink erases it, unrelated color is excluded" {
    const line = [_]RGB{@splat(188)} ** 8;
    const bytes = std.mem.asBytes(&line).* ++ [_]u8{ 29, 77 } ++ std.mem.asBytes(&([_]RGB{.{ 255, 0, 0 }} ** 8)).*;
    const im = sub.Image{ .width = 8, .height = 2, .stride = 26, .data = &bytes };
    const a = testing.allocator;
    var ink = Ink{ .paper = @splat(255), .foreground = @splat(0) };
    var r = try recover(a, a, im, ink, .{});
    defer r.deinit();
    try testing.expectEqual(1, r.components.len);
    try testing.expectEqual(8, r.components[0].pixels.len);
    try testing.expectApproxEqAbs(0.497, r.components[0].width, 0.001);
    ink.mode = .snapped;
    var base = try recover(a, a, im, ink, .{});
    defer base.deinit();
    try testing.expectEqual(0, base.components.len);
}

test "a one-pixel arm survives on a long one-pixel bar" {
    var r = try fixture(&.{ "......#......", "#############" });
    defer r.deinit();
    const c = r.components[0];
    try testing.expectEqual(3, c.paths.len);
    var length: f64 = 0;
    for (c.paths) |p| length += p.length();
    try testing.expectEqual(13, length);
}

test "a thick loop reduces to one cycle" {
    var r = try fixture(&.{
        "#########", "#########", "##.....##", "##.....##", "##.....##", "##.....##", "##.....##", "#########", "#########",
    });
    defer r.deinit();
    const c = r.components[0];
    try testing.expectEqual(1, c.paths.len);
    try testing.expect(c.paths[0].closed);
}
