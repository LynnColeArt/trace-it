//! R2 opaque appearance experiment. Only the final RGB bytes reach fit().
const std = @import("std");
const trace = @import("trace_it");
const paint = trace.appearance;
const RGB = trace.subdivision.RGB;
const Writer = std.Io.Writer;
const Family = enum { flat, ramp, glow, stripe, seam };
const cases = 384;
const total = cases * std.enums.values(Family).len;
const angles = [_]usize{ 0, 15, 45, 90 };
fn real(i: anytype) f64 {
    return @floatFromInt(i);
}

const Trial = struct {
    family: Family,
    n: usize,
    rotation: usize,
    phase: f64,
    contrast: u8,
    base: u8,
    blur: bool,

    fn init(id: usize) Trial {
        return .{
            .family = @enumFromInt(id / cases),
            .n = ([_]usize{ 32, 128, 512 })[id / 128 % 3],
            .rotation = id / 32 % 4,
            .phase = real(id / 8 % 4) / 4,
            .contrast = if (id / 4 % 2 == 0) 16 else 64,
            .base = if (id / 2 % 2 == 0) 96 else 176,
            .blur = id % 2 != 0,
        };
    }

    fn value(t: Trial, x: usize, y: usize) f64 {
        const c = ([_]f64{ 1, 0.9659258262890683, 0.7071067811865476, 0 })[t.rotation];
        const s = ([_]f64{ 0, 0.25881904510252074, 0.7071067811865476, 1 })[t.rotation];
        const a = (real(x) + 0.5 - t.phase) / real(t.n) - 0.5;
        const b = (real(y) + 0.5 - t.phase) / real(t.n) - 0.5;
        const u = a * c + b * s;
        const v = b * c - a * s;
        const signal: f64 = switch (t.family) {
            .flat => 0,
            .ramp => u + v / 4,
            .glow => 0.5 - @sqrt((u - 0.13) * (u - 0.13) + (v + 0.17) * (v + 0.17)),
            .stripe => if (u >= -0.12 and u < 0.12) -1 else 0,
            .seam => if (u >= 0) -1 else 0,
        };
        return real(t.base) + real(t.contrast) * signal;
    }
};

fn render(t: Trial, raw: []f64, out: []RGB) void {
    const n = t.n;
    for (raw, 0..) |*v, i| v.* = t.value(i % n, i / n);
    for (out, 0..) |*rgb, i| {
        var v = raw[i];
        if (t.blur) {
            const weights = [_]f64{ 1, 2, 1 };
            v = 0;
            for (weights, 0..) |wy, j| for (weights, 0..) |wx, k| {
                const y = @min(n - 1, (i / n + j) -| 1);
                const x = @min(n - 1, (i % n + k) -| 1);
                v += raw[y * n + x] * wy * wx;
            };
            v /= 16;
        }
        rgb.* = @splat(@intFromFloat(@round(v)));
    }
}

fn exportCase(init: std.process.Init, id: usize, t: Trial, out: []RGB, r: *const paint.Report) !void {
    const dir = std.Io.Dir.cwd();
    const a = init.arena.allocator();
    try dir.createDirPath(init.io, "zig-out/appearance");
    var buf: Writer.Allocating = .init(a);
    const w = &buf.writer;
    for ([_]?paint.Kind{ null, .constant, .affine, .radial, .band }) |kind| {
        buf.clearRetainingCapacity();
        try w.print("P6\n{d} {d}\n255\n", .{ t.n, t.n });
        const f = if (kind) |k| r.candidates.get(k).?.fill else null;
        for (out, 0..) |rgb, i| {
            const linear = if (f) |fill| fill.pixel(i % t.n, i / t.n) else rgb;
            try w.writeAll(&trace.sampling.display(linear, .linear));
        }
        const name = if (kind) |k| @tagName(k) else "input";
        try dir.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/appearance/{d}-{s}.ppm", .{ id, name }), .data = buf.written() });
    }
    // A separate single-pixel compositing experiment with declared backdrop.
    const observed = out[t.n / 2 * t.n + t.n / 2];
    const background: RGB = @splat(t.base);
    buf.clearRetainingCapacity();
    try w.writeAll("observed,background,alpha,foreground_min,foreground_max\n");
    for (0..256) |i| {
        const alpha: u8 = @intCast(i);
        const range = trace.opacity.foregrounds(observed, background, alpha) orelse continue;
        try w.print("{d},{d},{d},{d},{d}\n", .{ observed[0], t.base, i, range.min[0], range.max[0] });
    }
    try dir.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/appearance/{d}-opacity.csv", .{id}), .data = buf.written() });
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len > 2) return error.ExpectedCaseId;
    const single = args.len == 2;
    const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else 0;
    if (first >= total) return error.InvalidCase;
    const stop = if (single) first + 1 else total;
    const raw = try a.alloc(f64, 512 * 512);
    const pixels = try a.alloc(RGB, 512 * 512);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const w = &stdout.interface;
    try w.writeAll("id,family,size,angle,phase,contrast,base,blur,winner,constant_sse,affine_sse,radial_sse,band_sse,constant_cost,affine_cost,radial_cost,band_cost\n");
    for (first..stop) |id| {
        const t = Trial.init(id);
        const n = t.n;
        const out = pixels[0 .. n * n];
        render(t, raw[0 .. n * n], out);
        const r = try paint.fit(.{ .width = n, .height = n, .stride = n * 3, .data = std.mem.sliceAsBytes(out) }, .{});
        if (single) try exportCase(init, id, t, out, &r);
        try w.print("{d},{s},{d},{d},{d:.2},{d},{d},{d},{s}", .{ id, @tagName(t.family), n, angles[t.rotation], t.phase, t.contrast, t.base, @intFromBool(t.blur), @tagName(r.best) });
        for (std.enums.values(paint.Kind)) |k| try w.print(",{d:.8}", .{r.candidates.get(k).?.sse});
        for (std.enums.values(paint.Kind)) |k| try w.print(",{d:.8}", .{r.candidates.get(k).?.cost});
        try w.writeByte('\n');
    }
    try w.flush();
}

test "a shadow and opaque paint have the same pixels and incompatible removal targets" {
    var raw: [32 * 32]f64 = undefined;
    var input: [32 * 32]RGB = undefined;
    var shadow: [32 * 32]RGB = undefined;
    const t = Trial.init(3 * cases);
    render(t, &raw, &input);
    for (&shadow, 0..) |*c, i| {
        const x = i % 32;
        const transmission: f64 = if (x >= 12 and x < 20) 5.0 / 6.0 else 1;
        c.* = @splat(@intFromFloat(@round(96 * transmission)));
    }
    try std.testing.expectEqualSlices(RGB, &input, &shadow);
    const im = trace.Image{ .width = 32, .height = 32, .stride = 96, .data = std.mem.asBytes(&input) };
    var other = im;
    other.data = std.mem.asBytes(&shadow);
    try std.testing.expectEqualDeep(try paint.fit(im, .{}), try paint.fit(other, .{}));
    const painted = input[16];
    const uncovered: RGB = @splat(t.base);
    try std.testing.expect(!std.mem.eql(u8, &painted, &uncovered));
    try std.testing.expectEqual(painted, trace.opacity.over(@splat(0), uncovered, 42));
    try std.testing.expectEqual(painted, trace.opacity.over(painted, uncovered, 255));
}
