//! Compare identical T7+R1 inputs with and without regional paint fitting.
const std = @import("std");
const trace = @import("trace_it");
const aa = trace.sampling;
const RGB = trace.subdivision.RGB;
const Writer = std.Io.Writer;
const Family = enum { flat, affine, radial };
const shifts = [_]f64{ -0.375, -0.25, 0, 0.25, 0.375 };
const total = 3 * 3 * 2 * 2 * shifts.len;
fn real(x: anytype) f64 {
    return @floatFromInt(x);
}
const Trial = struct {
    family: Family,
    n: usize,
    horizontal: bool,
    encoding: aa.Encoding,
    shift: f64,

    fn init(id: usize) Trial {
        return .{
            .family = @enumFromInt(id / 60),
            .n = ([_]usize{ 32, 128, 512 })[id / 20 % 3],
            .horizontal = id / 10 % 2 != 0,
            .encoding = if (id / 5 % 2 == 0) .linear else .srgb,
            .shift = shifts[id % 5],
        };
    }

    // A single vertical or horizontal step, using center-sampled paint
    // and exact box coverage. R2 models are not used by the renderer.
    fn render(t: Trial, pixels: []RGB) void {
        const n = real(t.n);
        for (pixels, 0..) |*rgb, i| {
            const x = real(i % t.n) + 0.5;
            const y = real(i / t.n) + 0.5;
            const u = if (t.horizontal) y else x;
            const v = if (t.horizontal) x else y;
            const dx = u / n - 0.25;
            const dy = v / n - 0.375;
            const shade: f64 = switch (t.family) {
                .flat => 32,
                .affine => 24 + 48 * u / n + 40 * v / n,
                .radial => 32 + 100 * @sqrt(dx * dx + dy * dy),
            };
            const coverage = std.math.clamp(u + 0.5 - n / 2 - t.shift, 0, 1);
            const left = [_]f64{ shade, shade + 16, shade + 24 };
            const right = [_]f64{ 224, 192, 176 };
            for (rgb, left, right) |*c, l, r| c.* = @intFromFloat(@round(l + coverage * (r - l)));
            if (t.encoding == .srgb) rgb.* = aa.display(rgb.*, .linear);
        }
    }
};

const Score = struct {
    extra: usize = 0,
    missing: usize,
    recovered: usize = 0,
    error_sum: f64 = 0,

    fn measure(t: Trial, r: *const aa.Result) Score {
        const s = &r.subdivision;
        var score = Score{ .missing = t.n };
        for (r.crossings, 0..) |hit, i| {
            if (hit.status == .frame) continue;
            const p = s.vertices[s.edges[2 * i].origin];
            const q = s.vertices[s.edges[2 * i + 1].origin];
            const match = if (t.horizontal) p.y == q.y and p.y == t.n / 2 else p.x == q.x and p.x == t.n / 2;
            if (!match) {
                score.extra += 1;
                continue;
            }
            score.missing -= 1;
            if (hit.status == .recovered) score.recovered += 1;
            score.error_sum += @abs(real(hit.offset) / 1000 - t.shift);
        }
        score.error_sum += real(score.missing) * 0.5;
        return score;
    }
};

fn run(w: *Writer, id: usize, io: ?std.Io) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = Trial.init(id);
    const n = t.n;
    const pixels = try a.alloc(RGB, n * n);
    t.render(pixels);
    const im = trace.Image{ .data = std.mem.sliceAsBytes(pixels), .width = n, .height = n, .stride = 3 * n };
    const opts = trace.segmentation.Options{ .palette_options = .{ .encoding = t.encoding, .source = .interior } };
    const r = try trace.segmentation.segment(a, std.heap.page_allocator, im, opts);
    const base = try aa.recover(a, std.heap.page_allocator, im, r.palette.colors(), t.encoding);
    for ([_]*const aa.Result{ &base, &r.geometry }, [_][]const u8{ "palette", "regional" }, 0..) |result, name, k| {
        const score = Score.measure(t, result);
        try w.print("{d},{s},{d},{s},{s},{d:.3},{s},{d},{d},{d},{d},{d},{d:.8}\n", .{
            id,                               @tagName(t.family),             n,           if (t.horizontal) "y" else "x", @tagName(t.encoding), t.shift,                   name,
            result.subdivision.faces.len - 1, if (k == 0) 0 else r.gradients, score.extra, score.missing,                  score.recovered,      score.error_sum / real(n),
        });
        if (io) |stream| {
            const dir = std.Io.Dir.cwd();
            try dir.createDirPath(stream, "zig-out/segmentation");
            var buf: Writer.Allocating = .init(a);
            try trace.svg.writeSampled(&buf.writer, result, .coverage);
            try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/segmentation/{d}-{s}.svg", .{ id, name }), .data = buf.written() });
            const faces = try result.subdivision.faceMap(a);
            buf.clearRetainingCapacity();
            try buf.writer.print("P6\n{d} {d}\n255\n", .{ n, n });
            for (faces, 0..) |face, i| {
                const rgb = if (k == 0) aa.display(result.subdivision.faces[face].color.?, t.encoding) else aa.display(r.fill(face).?.pixel(i % n, i / n), .linear);
                try buf.writer.writeAll(&rgb);
            }
            try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/segmentation/{d}-{s}.ppm", .{ id, name }), .data = buf.written() });
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) return error.ExpectedCaseId;
    const single = args.len == 2;
    const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else 0;
    if (first >= total) return error.InvalidCase;
    const stop = if (single) first + 1 else total;
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    try w.writeAll("id,family,size,axis,encoding,shift,method,faces,gradients,extra,missing,recovered,mae_px\n");
    for (first..stop) |id| try run(w, id, if (single) init.io else null);
    try w.flush();
}
