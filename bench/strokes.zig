//! Paired evaluation on every strip from the R1 protocol.
const std = @import("std");
const trace = @import("trace_it");
const generator = @import("sampling.zig");
const strokes = trace.strokes;
const Point = strokes.Point;
const Writer = std.Io.Writer;
const first_strip = 1152;

fn real(i: anytype) f64 {
    return @floatFromInt(i);
}
fn midpoint(p: anytype, q: @TypeOf(p)) Point {
    return .{ .x = real(p.x + q.x) / 512, .y = real(p.y + q.y) / 512 };
}
fn interpolate(a: Point, b: Point, t: f64) Point {
    return .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t };
}
fn distance(p: Point, path: strokes.Path) f64 {
    var best = std.math.inf(f64);
    for (path.points[1..], path.points[0 .. path.points.len - 1]) |b, a| {
        const x = b.x - a.x;
        const y = b.y - a.y;
        const t = ((p.x - a.x) * x + (p.y - a.y) * y) / (x * x + y * y);
        best = @min(best, p.distance(interpolate(a, b, std.math.clamp(t, 0, 1))));
    }
    return best;
}

fn measure(w: *Writer, r: *const strokes.Result, a: Point, b: Point) !void {
    const empty = r.components.len == 0;
    if (empty or r.components.len != 1 or r.components[0].paths.len != 1 or r.components[0].paths[0].closed) {
        try w.print("{s},{d:.8},,,\n", .{ if (empty) "empty" else "failed", @sqrt(2.0) * real(r.width) });
        return;
    }
    const c = r.components[0];
    const path = c.paths[0];
    const p = path.points[0];
    const q = path.points[path.points.len - 1];
    const endpoint = @min(p.distance(a) + q.distance(b), p.distance(b) + q.distance(a)) / 2;
    var sum: f64 = 0;
    for (0..128) |i| sum += distance(interpolate(a, b, (real(i) + 0.5) / 128), path);
    try w.print("{s},{d:.8},{d:.8},{d:.8},{d:.8}\n", .{
        @tagName(c.method), sum / 128, @abs(c.width - 1.25), @abs(path.length() - a.distance(b)), endpoint,
    });
}

fn run(w: *Writer, id: usize, io: ?std.Io) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try generator.generate(a, id);
    const t = f.trial;
    const n = t.size;
    const im = trace.Image{ .width = n, .height = n, .stride = 3 * n, .data = std.mem.sliceAsBytes(f.pixels) };
    const corners = f.shape.corners;
    const left = midpoint(corners[0], corners[3]);
    const right = midpoint(corners[1], corners[2]);
    var ink = strokes.Ink{ .paper = f.palette[0], .foreground = f.palette[1], .encoding = .linear };
    for (0..2) |k| {
        ink.mode = if (k == 0) .snapped else .coverage;
        var r = try strokes.recover(a, std.heap.page_allocator, im, ink, .{});
        defer r.deinit();
        try w.print("{d},{d},{d},{d:.2},{d},{d},{d},{s},{d},", .{
            id, n, ([_]usize{ 0, 15, 45, 90 })[t.angle], real(t.phase) / 4, t.contrast, @intFromBool(t.blur), t.density, @tagName(ink.mode), r.components.len,
        });
        try measure(w, &r, left, right);
        if (io) |stream| {
            const dir = std.Io.Dir.cwd();
            try dir.createDirPath(stream, "zig-out/strokes");
            var svg: Writer.Allocating = .init(a);
            try trace.svg.writeStrokes(&svg.writer, &r, trace.sampling.display(ink.foreground, ink.encoding));
            try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/strokes/{d}-{s}.svg", .{ id, @tagName(ink.mode) }), .data = svg.written() });
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) return error.ExpectedCaseId;
    const single = args.len == 2;
    const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else first_strip;
    if (first < first_strip or first >= generator.total) return error.ExpectedStrip;
    const stop = if (single) first + 1 else generator.total;
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const w = &out.interface;
    try w.writeAll("id,size,angle,phase,contrast,blur,grid,mode,components,status,center_error,width_error,length_error,endpoint_error\n");
    for (first..stop) |id| try run(w, id, if (single) init.io else null);
    try w.flush();
}
