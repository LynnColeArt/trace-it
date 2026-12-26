//! R1 paired trial. The generator supplies RGB bytes and a palette only.
const std = @import("std");
const trace = @import("trace_it");
const aa = trace.sampling;
const sub = trace.subdivision;
const RGB = sub.RGB;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const Family = enum { rectangle, triangle, divided, strip };
const cases = 384;
pub const total = cases * std.enums.values(Family).len;
const Vec = @Vector(2, f64);
const Line = struct { a: Vec, b: Vec };
const Corner = struct {
    x: i64,
    y: i64,
    fn vec(c: Corner) Vec {
        return .{ real(c.x) / 256, real(c.y) / 256 };
    }
};

fn real(x: anytype) f64 {
    return @floatFromInt(x);
}
fn times(v: Vec, k: f64) Vec {
    return v * @as(Vec, @splat(k));
}
fn norm2(v: Vec) f64 {
    return @reduce(.Add, v * v);
}
fn distance2(p: Vec, line: Line) f64 {
    const d = line.b - line.a;
    const r = p - line.a;
    const t = std.math.clamp(@reduce(.Add, r * d) / norm2(d), 0, 1);
    return norm2(r - times(d, t));
}

const Trial = struct {
    family: Family,
    size: usize,
    angle: usize,
    phase: usize,
    contrast: u8,
    blur: bool,
    density: usize,

    fn init(id: usize) Trial {
        return .{
            .family = @enumFromInt(id / cases),
            .size = ([_]usize{ 32, 128, 512 })[id / 128 % 3],
            .angle = id / 32 % 4,
            .phase = id / 8 % 4,
            .contrast = if (id / 4 % 2 == 0) 16 else 192,
            .blur = id / 2 % 2 != 0,
            .density = if (id % 2 == 0) 8 else 16,
        };
    }

    fn corner(t: Trial, x: f64, y: f64) Corner {
        const cos = [_]f64{ 1, 0.9659258262890683, 0.7071067811865476, 0 };
        const sin = [_]f64{ 0, 0.25881904510252074, 0.7071067811865476, 1 };
        const c = cos[t.angle];
        const s = sin[t.angle];
        const scale = real(t.size) * 256;
        const center = scale / 2 + real(t.phase) * 64;
        return .{ .x = @intFromFloat(@round(center + scale * (x * c - y * s))), .y = @intFromFloat(@round(center + scale * (y * c + x * s))) };
    }
};

const Shape = struct {
    // Clockwise in image coordinates. The two divided halves share vertices.
    corners: [6]Corner = undefined,
    count: usize,
    split: bool = false,

    fn init(t: Trial) Shape {
        var shape = Shape{ .count = 4 };
        const p = &shape.corners;
        switch (t.family) {
            .triangle => {
                shape.count = 3;
                p[0] = t.corner(-0.31, 0.21);
                p[1] = t.corner(-0.09, -0.30);
                p[2] = t.corner(0.29, 0.14);
            },
            .divided => {
                shape.split = true;
                shape.count = 6;
                p.* = .{ t.corner(-0.28, -0.18), t.corner(0, -0.18), t.corner(0.28, -0.18), t.corner(0.28, 0.18), t.corner(0, 0.18), t.corner(-0.28, 0.18) };
            },
            .rectangle, .strip => {
                const w: f64 = if (t.family == .strip) 0.31 else 0.30;
                const h: f64 = if (t.family == .strip) 0.625 / real(t.size) else 0.19;
                p[0] = t.corner(-w, -h);
                p[1] = t.corner(w, -h);
                p[2] = t.corner(w, h);
                p[3] = t.corner(-w, h);
            },
        }
        return shape;
    }

    fn lines(shape: *const Shape, out: *[7]Line) []const Line {
        const p = shape.corners;
        for (0..shape.count) |i| out[i] = .{ .a = p[i].vec(), .b = p[(i + 1) % shape.count].vec() };
        if (shape.split) out[6] = .{ .a = p[1].vec(), .b = p[4].vec() };
        return out[0 .. shape.count + @as(usize, @intFromBool(shape.split))];
    }
};

const Edge = struct {
    a: Corner,
    dx: i64,
    dy: i64,
    fn at(e: Edge, x: i64, y: i64) i64 {
        return e.dx * (y - e.a.y) - e.dy * (x - e.a.x);
    }
};

const Polygon = struct {
    sides: [4]Edge = undefined,
    count: usize,
    fn init(p: []const Corner) Polygon {
        var poly = Polygon{ .count = p.len };
        for (p, 0..) |v, i| {
            const u = p[(i + 1) % p.len];
            poly.sides[i] = .{ .a = v, .dx = u.x - v.x, .dy = u.y - v.y };
        }
        return poly;
    }

    // If the entire pixel lies in one half-plane region, all subsamples
    // agree. Test individual centers only in the boundary strip.
    fn classify(poly: *const Polygon, x: i64, y: i64, radius: i64) enum { inside, outside, partial } {
        var inside = true;
        for (poly.sides[0..poly.count]) |e| {
            const d = e.at(x, y);
            const span = radius * @as(i64, @intCast(@abs(e.dx) + @abs(e.dy)));
            if (d < -span) return .outside;
            if (d < span) inside = false;
        }
        return if (inside) .inside else .partial;
    }
};

const Counts = [3]u32;
fn sample(polys: []const Polygon, x: i64, y: i64, density: usize) Counts {
    var result: Counts = @splat(0);
    for (polys, 1..) |*p, ink| {
        if (p.classify(x, y, 128) == .partial) break;
        if (p.classify(x, y, 0) == .inside) {
            result[ink] = @intCast(density * density);
            return result;
        }
    } else {
        result[0] = @intCast(density * density);
        return result;
    }
    const step: i64 = @intCast(256 / density);
    for (0..density) |j| for (0..density) |i| {
        const xx = x - 128 + @divExact(step, 2) + @as(i64, @intCast(i)) * step;
        const yy = y - 128 + @divExact(step, 2) + @as(i64, @intCast(j)) * step;
        var ink: usize = 0;
        for (polys, 1..) |*p, k| if (p.classify(xx, yy, 0) == .inside) {
            ink = k;
        };
        result[ink] += 1;
    };
    return result;
}

fn render(a: Allocator, t: Trial, shape: Shape) ![]RGB {
    const n = t.size;
    const p = shape.corners;
    var polys: [2]Polygon = undefined;
    if (shape.split) {
        polys[0] = Polygon.init(&.{ p[0], p[1], p[4], p[5] });
        polys[1] = Polygon.init(p[1..5]);
    } else polys[0] = Polygon.init(p[0..shape.count]);
    const raw = try a.alloc(Counts, n * n);
    defer a.free(raw);
    for (raw, 0..) |*c, i| {
        c.* = sample(polys[0..if (shape.split) @as(usize, 2) else 1], @intCast((i % n) * 256 + 128), @intCast((i / n) * 256 + 128), t.density);
    }
    const pixels = try a.alloc(RGB, n * n);
    const weights = [_]u32{ 1, 2, 1 };
    for (pixels, 0..) |*pixel, i| {
        const x = i % n;
        const y = i / n;
        var sum = raw[i];
        var den: u32 = @intCast(t.density * t.density);
        if (t.blur and x > 0 and x + 1 < n and y > 0 and y + 1 < n) {
            sum = @splat(0);
            den *= 16;
            for (weights, 0..) |wy, j| for (weights, 0..) |wx, k| {
                const v = raw[(y + j - 1) * n + x + k - 1];
                for (&sum, v) |*z, value| z.* += value * wx * wy;
            };
        }
        for (pixel, sum) |*v, c| v.* = @intCast(32 + (t.contrast * c + den / 2) / den);
    }
    return pixels;
}

fn vec(p: anytype, scale: f64) Vec {
    return .{ real(p.x) / scale, real(p.y) / scale };
}

fn geometry(a: Allocator, r: *const aa.Result, mode: ?aa.Mode) ![]const Line {
    const s = &r.subdivision;
    var lines: std.ArrayList(Line) = .empty;
    for (s.edges, 0..) |edge, i| {
        if (r.crossings[i / 2].status == .frame) continue;
        const e: u32 = @intCast(i);
        if (mode) |m| {
            const next = edge.next;
            const end = if (r.anchor(e)) |p| p else if (e / 2 < next / 2) r.point(next, m) else continue;
            try lines.append(a, .{ .a = vec(r.point(e, m), 1000), .b = vec(end, 1000) });
        } else if (i % 2 == 0) {
            try lines.append(a, .{ .a = vec(s.vertices[edge.origin], 1), .b = vec(s.vertices[s.edges[i + 1].origin], 1) });
        }
    }
    return lines.items;
}

fn junctionFailure(a: Allocator, s: *const sub.Subdivision, shape: Shape) !bool {
    const degrees = try a.alloc(u8, s.vertices.len);
    @memset(degrees, 0);
    for (s.edges) |e| degrees[e.origin] += 1;
    var matched = [_]bool{ false, false };
    for (s.vertices, degrees) |p, d| {
        if (d < 3 or p.x == 0 or p.y == 0 or p.x == s.width or p.y == s.height) continue;
        if (!shape.split or d != 3) return true;
        for ([_]usize{ 1, 4 }, 0..) |j, i| {
            if (!matched[i] and norm2(vec(p, 1) - shape.corners[j].vec()) <= 1) {
                matched[i] = true;
                break;
            }
        } else return true;
    }
    return shape.split and !(matched[0] and matched[1]);
}

// Hash short segments by midpoint. Each lies in a unit cell, so a segment
// outside the 5x5 neighborhood is farther than 2 - sqrt(2)/2 pixels.
const Target = struct {
    lines: []const Line,
    size: usize,
    heads: []usize = &.{},
    next: []usize = &.{},
    const end = std.math.maxInt(usize);
    fn cell(x: f64) usize {
        return @intFromFloat(x);
    }

    fn index(a: Allocator, lines: []const Line, n: usize) !Target {
        const heads = try a.alloc(usize, n * n);
        @memset(heads, end);
        const next = try a.alloc(usize, lines.len);
        for (lines, 0..) |l, i| {
            std.debug.assert(norm2(l.b - l.a) <= 2);
            const mid = times(l.a + l.b, 0.5);
            const k = cell(mid[1]) * n + cell(mid[0]);
            next[i] = heads[k];
            heads[k] = i;
        }
        return .{ .lines = lines, .size = n, .heads = heads, .next = next };
    }

    fn nearest(t: Target, p: Vec) f64 {
        var best = 2 * real(t.size * t.size);
        if (t.heads.len != 0) {
            const x = cell(p[0]);
            const y = cell(p[1]);
            for (y -| 2..@min(y + 3, t.size)) |j| for (x -| 2..@min(x + 3, t.size)) |i| {
                var k = t.heads[j * t.size + i];
                while (k != end) : (k = t.next[k]) best = @min(best, distance2(p, t.lines[k]));
            };
            if (best <= 1) return @sqrt(best);
        }
        for (t.lines) |l| best = @min(best, distance2(p, l));
        return @sqrt(best);
    }
};

const Score = struct { mean: f64, peak: f64 };
fn directed(lines: []const Line, target: Target) Score {
    var sum: f64 = 0;
    var length: f64 = 0;
    var peak: f64 = 0;
    for (lines) |l| {
        const d = l.b - l.a;
        const len = @sqrt(norm2(d));
        const samples: usize = @intFromFloat(@ceil(4 * len));
        length += len;
        for (0..samples) |i| {
            const dist = target.nearest(l.a + times(d, (real(i) + 0.5) / real(samples)));
            sum += dist * len / real(samples);
            peak = @max(peak, dist);
        }
    }
    return .{ .mean = if (length == 0) @sqrt(2 * real(target.size * target.size)) else sum / length, .peak = peak };
}

fn score(a: Allocator, n: usize, truth: []const Line, lines: []const Line) !Score {
    const f = directed(truth, try Target.index(a, lines, n));
    const b = directed(lines, .{ .lines = truth, .size = n });
    return .{ .mean = (f.mean + b.mean) / 2, .peak = @max(f.peak, b.peak) };
}

fn replay(io: std.Io, a: Allocator, id: usize, pixels: []RGB, r: *const aa.Result) !void {
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(io, "zig-out/sampling");
    var buf: Writer.Allocating = .init(a);
    const shape = Shape.init(Trial.init(id));
    var lines: [7]Line = undefined;
    try buf.writer.writeAll("x1,y1,x2,y2\n");
    for (shape.lines(&lines)) |l| try buf.writer.print("{d},{d},{d},{d}\n", .{ l.a[0], l.a[1], l.b[0], l.b[1] });
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/sampling/{d}-truth.csv", .{id}), .data = buf.written() });
    for (std.enums.values(aa.Mode)) |m| {
        buf.clearRetainingCapacity();
        try trace.svg.writeSampled(&buf.writer, r, m);
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/sampling/{d}-{s}.svg", .{ id, @tagName(m) }), .data = buf.written() });
    }
    buf.clearRetainingCapacity();
    try buf.writer.print("P6\n{d} {d}\n255\n", .{ r.subdivision.width, r.subdivision.height });
    for (pixels) |rgb| try buf.writer.writeAll(&aa.display(rgb, .linear));
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/sampling/{d}.ppm", .{id}), .data = buf.written() });
}

pub const Fixture = struct {
    trial: Trial,
    shape: Shape,
    pixels: []RGB,
    palette: [3]RGB,
    colors: usize,
};

pub fn generate(a: Allocator, id: usize) !Fixture {
    if (id >= total) return error.InvalidCase;
    const t = Trial.init(id);
    const shape = Shape.init(t);
    const pixels = try render(a, t, shape);
    var palette = [_]RGB{.{ 32, 32, 32 }} ** 3;
    for (&palette, 0..) |*rgb, j| rgb[j] += t.contrast;
    const colors: usize = if (shape.split) 3 else 2;
    return .{ .trial = t, .shape = shape, .pixels = pixels, .palette = palette, .colors = colors };
}

fn run(w: *Writer, id: usize, io: ?std.Io) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fixture = try generate(a, id);
    const t = fixture.trial;
    const n = t.size;
    const shape = fixture.shape;
    const pixels = fixture.pixels;
    const palette = fixture.palette;
    const colors = fixture.colors;
    const r = try aa.recover(a, a, .{ .data = std.mem.sliceAsBytes(pixels), .width = n, .height = n, .stride = 3 * n }, palette[0..colors], .linear);
    if (io) |stream| try replay(stream, a, id, pixels, &r);
    var recovered: usize = 0;
    var sides: usize = 0;
    for (r.crossings) |hit| {
        if (hit.status != .frame) sides += 1;
        if (hit.status == .recovered) recovered += 1;
    }
    var buf: [7]Line = undefined;
    const truth = shape.lines(&buf);
    const pixel = try score(a, n, truth, try geometry(a, &r, null));
    const mid = try score(a, n, truth, try geometry(a, &r, .midpoint));
    const cov = try score(a, n, truth, try geometry(a, &r, .coverage));
    const failed = try junctionFailure(a, &r.subdivision, shape);
    try w.print("{d},{s},{d},{d},{d:.2},{d},{d},{d},{d},{d},{d},{d}", .{ id, @tagName(t.family), n, ([_]usize{ 0, 15, 45, 90 })[t.angle], real(t.phase) / 4, t.contrast, @intFromBool(t.blur), t.density, recovered, sides, @intFromBool(failed), @intFromBool(r.subdivision.faces.len != colors + 1) });
    try w.print(",{d:.8},{d:.8},{d:.8},{d:.8},{d:.8},{d:.8}\n", .{ pixel.mean, mid.mean, cov.mean, pixel.peak, mid.peak, cov.peak });
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) return error.ExpectedDevOrCaseId;
    const dev = args.len == 2 and std.mem.eql(u8, args[1], "dev");
    const single = args.len == 2 and !dev;
    const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else 0;
    if (first >= total) return error.InvalidCase;
    const limit: usize = if (single) first + 1 else if (dev) cases else total;
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    try w.writeAll("id,family,size,angle,shift,contrast,blur,grid,recovered,sides,junction_failure,face_failure,pixel_mean,mid_mean,coverage_mean,pixel_max,mid_max,coverage_max\n");
    for (first..limit) |id| try run(w, id, if (single) init.io else null);
    try w.flush();
}

test "half coverage and divider tie on both grids" {
    const square = Polygon.init(&.{
        .{ .x = 128, .y = 0 }, .{ .x = 256, .y = 0 }, .{ .x = 256, .y = 256 }, .{ .x = 128, .y = 256 },
    });
    for ([_]usize{ 8, 16 }) |density| {
        const half: u32 = @intCast(density * density / 2);
        try std.testing.expectEqual(Counts{ half, half, 0 }, sample(&.{square}, 128, 128, density));
        try std.testing.expectEqual(Counts{ half, 0, half }, sample(&.{ square, square }, 128, 128, density));
    }
}

test "bidirectional distances include missing boundaries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const l = Line{ .a = .{ 2, 2 }, .b = .{ 3, 2 } };
    const far = Line{ .a = .{ 2, 6 }, .b = .{ 3, 6 } };
    const s = try score(a, 8, &.{ l, far }, &.{l});
    try std.testing.expectEqual(1.0, s.mean);
    try std.testing.expectEqual(4.0, s.peak);
    try std.testing.expectEqual(@sqrt(@as(f64, 128)), (try score(a, 8, &.{l}, &.{})).mean);
}

test "dual contours preserve snapped centers on a rotated blurred rectangle" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = Trial.init(47);
    const pixels = try render(a, t, Shape.init(t));
    const n = t.size;
    const r = try aa.recover(a, a, .{ .data = std.mem.sliceAsBytes(pixels), .width = n, .height = n, .stride = 3 * n }, &.{ .{ 224, 32, 32 }, .{ 32, 224, 32 } }, .linear);
    for (std.enums.values(aa.Mode)) |m| {
        const lines = try geometry(a, &r, m);
        for (pixels, 0..) |rgb, i| {
            const x = real(i % n) + 0.5;
            const y = real(i / n) + 0.5;
            var inside = false;
            for (lines) |l| {
                if ((l.a[1] > y) == (l.b[1] > y)) continue;
                if (x < l.a[0] + (y - l.a[1]) * (l.b[0] - l.a[0]) / (l.b[1] - l.a[1])) inside = !inside;
            }
            try std.testing.expectEqual(rgb[1] > rgb[0], inside);
        }
        var svg: Writer.Allocating = .init(a);
        try trace.svg.writeSampled(&svg.writer, &r, m);
        try std.testing.expectEqual(2, std.mem.count(u8, svg.written(), "<path "));
        try std.testing.expect(std.mem.endsWith(u8, svg.written(), "</svg>\n"));
    }
}
