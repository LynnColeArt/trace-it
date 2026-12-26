//! R3. Synthetic geometry stays outside the optional adapter.
const std = @import("std");
const trace = @import("trace_it");
const bridge = @import("bridge");
const g = bridge.geometry;
const Cuts = bridge.Cuts;
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;
const camera = g.Camera{ .pitch_x = 1, .pitch_y = 1 };
const Family = enum { aligned, hidden, paint, mismatch, thin };
const Method = enum { uncut, explicit, rgb, measured };
const angles = [_]usize{ 0, 15, 45, 90 };
const cases = 96;
const total = cases * std.enums.values(Family).len;

fn real(i: anytype) f64 {
    return @floatFromInt(i);
}
fn field(a: Allocator, n: usize) !g.Field {
    return .{ .data = try a.alloc(f64, n * n), .width = n, .height = n, .stride = n };
}
fn workspace(a: Allocator, n: usize) !g.Normals {
    return .{
        .x = try field(a, n),
        .y = try field(a, n),
        .z = try field(a, n),
        .valid = .{ .data = try a.alloc(u8, n * n), .width = n, .height = n, .stride = n },
    };
}
fn heights(data: []const f64, n: usize) g.Height {
    return .{ .data = data, .width = n, .height = n, .stride = n };
}

const Trial = struct {
    family: Family,
    n: usize,
    rotation: usize,
    shift: f64,
    jump: f64,

    fn init(id: usize) Trial {
        return .{
            .family = @enumFromInt(id / cases),
            .n = ([_]usize{ 32, 128, 512 })[id / 32 % 3],
            .rotation = id / 8 % 4,
            .shift = real(id / 2 % 4) / 4,
            .jump = if (id % 2 == 0) 0.25 else 4,
        };
    }

    fn render(t: Trial, z: []f64, ids: []u32, rgb: []trace.subdivision.RGB) void {
        const c = ([_]f64{ 1, 0.9659258262890683, 0.7071067811865476, 0 })[t.rotation];
        const s = ([_]f64{ 0, 0.25881904510252074, 0.7071067811865476, 1 })[t.rotation];
        const center = real(t.n) / 2 + t.shift;
        for (z, ids, rgb, 0..) |*v, *label, *color, i| {
            const x = real(i % t.n) + 0.5;
            const y = real(i / t.n) + 0.5;
            const u = (x - center) * c + (y - center) * s;
            const half = if (t.family == .thin) 0.625 else 0.12 * real(t.n);
            const surface = t.family != .paint and u >= -half and u < half;
            const ink = switch (t.family) {
                .aligned, .thin => surface,
                .hidden => false,
                .paint, .mismatch => u >= 0,
            };
            label.* = @intFromBool(surface);
            color.* = @splat(if (ink) 160 else 96);
            v.* = x / 8 - y / 16 + if (surface) t.jump else 0;
        }
    }
};

const Score = struct {
    tp: usize = 0,
    fp: usize = 0,
    missed: usize = 0,
    tn: usize = 0,
    missing: usize = 0,
    mean: f64 = 0,
    peak: f64 = 0,
};

// atan2(|n cross t|, n dot t) avoids acos loss of precision at zero.
fn angle(out: g.Normals, i: usize) f64 {
    if (out.valid.data[i] == 0) return 90;
    const x = out.x.data[i];
    const y = out.y.data[i];
    const z = out.z.data[i];
    const a = -y + z / 16;
    const b = z / 8 + x;
    const c = -x / 16 - y / 8;
    return std.math.atan2(@sqrt(a * a + b * b + c * c), x / 8 - y / 16 - z) * 180 / std.math.pi;
}

fn score(domain: g.Domain, z: g.Height, ids: []const u32, out: g.Normals) !Score {
    const count = try g.normalsInto(camera, domain, z, out);
    var r = Score{ .missing = ids.len - count };
    for (ids, 0..) |label, i| {
        inline for (.{ g.Axis.x, g.Axis.y }) |axis| {
            const j = if (axis == .x) i + 1 else i + z.width;
            if (j < ids.len and (axis == .y or j % z.width != 0)) {
                const cut = domain.next(i, axis) == null;
                if (label != ids[j]) {
                    if (cut) r.tp += 1 else r.missed += 1;
                } else if (cut) r.fp += 1 else r.tn += 1;
            }
        }
        const e = angle(out, i);
        r.mean += e;
        r.peak = @max(r.peak, e);
    }
    r.mean /= real(ids.len);
    return r;
}

fn run(w: *Writer, id: usize, io: ?std.Io) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = Trial.init(id);
    const n = t.n;
    const ids = try a.alloc(u32, n * n);
    const rgb = try a.alloc(trace.subdivision.RGB, n * n);
    const z = try a.alloc(f64, n * n);
    t.render(z, ids, rgb);
    const im = trace.Image{ .width = n, .height = n, .stride = 3 * n, .data = std.mem.sliceAsBytes(rgb) };
    var s = try trace.subdivision.trace(std.heap.page_allocator, std.heap.page_allocator, im);
    defer s.deinit();
    const truth = try Cuts.fromLabels(a, n, n, ids);
    const visible = try Cuts.fromSubdivision(a, &s);
    const inferred = try Cuts.fromHeights(a, camera, heights(z, n), 0.5);
    const out = try workspace(a, n);
    var preview: Writer.Allocating = .init(a);
    if (io != null) try preview.writer.print("P6\n{d} {d}\n255\n", .{ n, n * 4 });
    for (std.enums.values(Method)) |method| {
        const dom: g.Domain = switch (method) {
            .uncut => .{ .width = n, .height = n },
            .explicit => truth.domain(),
            .rgb => visible.domain(),
            .measured => inferred.domain(),
        };
        const r = try score(dom, heights(z, n), ids, out);
        try w.print("{d},{s},{d},{d},{d:.2},{d:.2},{s},{d},{d},{d},{d},{d},{d:.9},{d:.9}\n", .{
            id,
            @tagName(t.family),
            n,
            angles[t.rotation],
            t.shift,
            t.jump,
            @tagName(method),
            r.tp,
            r.fp,
            r.missed,
            r.tn,
            r.missing,
            r.mean,
            r.peak,
        });
        if (io != null) for (0..n * n) |i| {
            const intensity: u8 = @intFromFloat(@round(@min(255, angle(out, i) * 4)));
            const color = if (out.valid.data[i] == 0) [3]u8{ 25, 180, 225 } else [3]u8{ intensity, 0, 0 };
            try preview.writer.writeAll(&color);
        };
    }
    if (io) |stream| {
        const dir = std.Io.Dir.cwd();
        try dir.createDirPath(stream, "zig-out/relief");
        try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/relief/{d}.ppm", .{id}), .data = preview.written() });
    }
}

// Forward-render one observation analytically, independent of Relief.
// Candidate bit 0 chooses the offset and bit 1 chooses the slope sign.
fn slope(k: usize) f64 {
    return if (k & 2 == 0) -0.125 else 0.125;
}
fn byte(v: f64) u8 {
    return @intFromFloat(@round(v));
}
fn exposure(a: Allocator, w: *Writer) !void {
    const n = 32;
    const out = try workspace(a, n);
    var ids: [n * n]u32 = undefined;
    for (&ids, 0..) |*v, i| v.* = @intFromBool(i % n >= n / 2);
    const cuts = try Cuts.fromLabels(a, n, n, &ids);
    var z: [n * n]f64 = undefined;
    try w.writeAll("albedo,light,truth,observed,sse0,sse1,sse2,sse3,winner_mask\n");
    for ([_]u8{ 128, 224 }) |albedo| for (0..2) |light| {
        const lx: f64 = if (light == 0) 0 else 0.6;
        const lz: f64 = if (light == 0) -1 else -0.8;
        var errors = [_][4]u64{.{ 0, 0, 0, 0 }} ** 4;
        var observed: [4]u8 = undefined;
        for (&observed, 0..) |*v, k| {
            const p = slope(k);
            v.* = byte(real(albedo) * (p * lx - lz) / @sqrt(1 + p * p));
        }
        for (0..4) |k| {
            for (&z, ids, 0..) |*v, label, i| v.* = slope(k) * real(i % n) + if (label == 1 and k & 1 != 0) @as(f64, 4) else 0;
            if (try g.normalsInto(camera, cuts.domain(), heights(&z, n), out) != n * n) return error.MissingNormal;
            for (0..n * n) |i| {
                const estimate = byte(real(albedo) * (lx * out.x.data[i] + lz * out.z.data[i]));
                for (observed, 0..) |v, j| {
                    const d = @as(i32, v) - estimate;
                    errors[j][k] += @intCast(d * d);
                }
            }
        }
        for (errors, 0..) |row, j| {
            const best = @reduce(.Min, @as(@Vector(4, u64), row));
            var mask: u8 = 0;
            for (row, 0..) |v, k| if (v == best) {
                mask |= @as(u8, 1) << @intCast(k);
            };
            try w.print("{d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{ albedo, light, j, observed[j], row[0], row[1], row[2], row[3], mask });
        }
    };
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len > 2) return error.ExpectedCaseIdOrLight;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const w = &stdout.interface;
    const single = args.len == 2;
    if (single and std.mem.eql(u8, args[1], "light")) {
        try exposure(a, w);
    } else {
        const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else 0;
        if (first >= total) return error.InvalidCase;
        const stop = if (single) first + 1 else total;
        try w.writeAll("id,family,size,angle,shift,jump,method,tp,fp,fn,tn,missing,mean_deg,max_deg\n");
        for (first..stop) |id| try run(w, id, if (single) init.io else null);
    }
    try w.flush();
}

test "a cut removes the spurious tilt at a vertical step" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ids = [_]u32{ 0, 0, 1, 1 } ** 4;
    var z: [16]f64 = undefined;
    for (&z, ids, 0..) |*v, label, i| v.* = real(i % 4) / 8 - real(i / 4) / 16 + 4 * real(label);
    const out = try workspace(a, 4);
    const plain = try score(.{ .width = 4, .height = 4 }, heights(&z, 4), &ids, out);
    const cuts = try Cuts.fromLabels(a, 4, 4, &ids);
    const fixed = try score(cuts.domain(), heights(&z, 4), &ids, out);
    try std.testing.expectEqual(4, plain.missed);
    try std.testing.expect(plain.peak > 60);
    try std.testing.expectEqual(4, fixed.tp);
    try std.testing.expectEqual(0, fixed.missing);
    try std.testing.expect(fixed.peak < 1e-12);
}

test "one-pixel surface lacks an x stencil, including on backward fallback" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ids = [_]u32{ 0, 0, 1, 0, 0 } ** 5;
    const z = [_]f64{0} ** 25;
    const cuts = try Cuts.fromLabels(a, 5, 5, &ids);
    const out = try workspace(a, 5);
    const result = try score(cuts.domain(), heights(&z, 5), &ids, out);
    try std.testing.expectEqual(5, result.missing);
    for (out.valid.data, 0..) |v, i| try std.testing.expectEqual(@intFromBool(i % 5 != 2), v);
    try std.testing.expectEqual(90, result.peak);
}

test "frontal illumination cannot distinguish signs and offsets remain ambiguous" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buffer: Writer.Allocating = .init(a);
    try exposure(a, &buffer.writer);
    var lines = std.mem.tokenizeScalar(u8, buffer.written(), '\n');
    _ = lines.next();
    var count: usize = 0;
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, ',');
        _ = fields.next();
        const frontal = std.mem.eql(u8, fields.next().?, "0");
        const truth = try std.fmt.parseInt(u8, fields.next().?, 10);
        _ = fields.next();
        for (0..4) |k| {
            const residual = try std.fmt.parseInt(u64, fields.next().?, 10);
            try std.testing.expectEqual(frontal or k / 2 == truth / 2, residual == 0);
        }
        const mask = try std.fmt.parseInt(u8, fields.next().?, 10);
        const expected: u8 = if (frontal) 15 else if (truth < 2) 3 else 12;
        try std.testing.expectEqual(expected, mask);
        count += 1;
    }
    try std.testing.expectEqual(16, count);
}
