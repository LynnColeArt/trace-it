//! Canonical SVG for visible faces. Only absolute M/L/C/Z commands are emitted.
const std = @import("std");
const sub = @import("subdivision.zig");
const fit = @import("fit.zig");
const curve = @import("curve.zig");
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;
const header = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {d} {d}\" width=\"{d}\" height=\"{d}\" fill-rule=\"evenodd\">\n";
const face_tag = "<path id=\"face-{d}\" fill=\"#{x}\" d=\"";
const end_path = "\"/>\n";
const footer = "</svg>\n";

fn coord(w: *Writer, v: i64) !void {
    if (v < 0) try w.writeByte('-');
    const a = @abs(v);
    try w.print("{d}", .{a / 1000});
    if (a % 1000 != 0) try w.print(".{d:0>3}", .{a % 1000});
    try w.writeByte(' ');
}

fn point(w: *Writer, p: fit.Point) !void {
    try coord(w, p.x);
    try coord(w, p.y);
}

fn write(w: *Writer, s: sub.Subdivision, paths: fit.Paths) !void {
    try w.print(header, .{ s.width, s.height, s.width, s.height });
    for (s.faces[1..], 1..) |f, id| {
        try w.print(face_tag, .{ id, &f.color.? });
        var walk = f.first_walk;
        while (walk) |index| {
            const loop = s.walks[index];
            const first = paths.start(s, loop);
            try w.writeAll("M ");
            try point(w, fit.point(s, first));
            var e = first;
            while (true) {
                const seg = paths.segment(e);
                if (seg.cubic) |c| {
                    try w.writeAll("C ");
                    try point(w, c.a);
                    try point(w, c.b);
                } else try w.writeAll("L ");
                e = s.edges[seg.last].next;
                try point(w, fit.point(s, e));
                if (e == first) break;
            }
            try w.writeAll("Z ");
            walk = loop.next;
        }
        try w.writeAll(end_path);
    }
    try w.writeAll(footer);
}

const Reader = struct {
    rest: []const u8,

    fn take(r: *Reader, prefix: []const u8) !void {
        if (!std.mem.startsWith(u8, r.rest, prefix)) return error.InvalidSvg;
        r.rest = r.rest[prefix.len..];
    }

    fn number(r: *Reader) !i64 {
        const end = std.mem.indexOfScalar(u8, r.rest, ' ') orelse return error.InvalidSvg;
        var t = r.rest[0..end];
        r.rest = r.rest[end + 1 ..];
        const neg = t.len > 0 and t[0] == '-';
        if (neg) t = t[1..];
        const dot = std.mem.indexOfScalar(u8, t, '.') orelse t.len;
        if (dot == 0 or dot > 10 or (dot < t.len and t.len - dot != 4)) return error.InvalidSvg;
        var v: i64 = 0;
        for (t, 0..) |c, i| {
            if (i == dot) continue;
            if (!std.ascii.isDigit(c)) return error.InvalidSvg;
            v = v * 10 + (c - '0');
        }
        if (dot == t.len) v *= 1000;
        return if (neg) -v else v;
    }

    fn expectPoint(r: *Reader, p: fit.Point) !void {
        if (try r.number() != p.x or try r.number() != p.y) return error.InvalidSvg;
    }
};

/// Reconstruct the unit intervals behind each serialized segment. The
/// correspondence is also a crossing and pixel-center certificate.
fn checkSegment(s: sub.Subdivision, seg: fit.Segment, tol: u16, seen: []bool) !void {
    var points: [curve.limit + 1]fit.Point = undefined;
    var e = seg.first;
    var n: usize = 0;
    while (true) {
        if (seen[e]) return error.InvalidWalk;
        seen[e] = true;
        if (n < curve.limit) points[n] = fit.point(s, e);
        n += 1;
        if (e == seg.last) break;
        const next = s.edges[e].next;
        if (s.edges[sub.twin(next)].next != sub.twin(e)) return error.JunctionLost;
        e = next;
    }
    const q = fit.point(s, sub.twin(e));
    const d = q.minus(points[0]);
    if (seg.cubic == null and (@abs(d.x) == @as(u64, n) * 1000 or @abs(d.y) == @as(u64, n) * 1000)) return;
    if (n > curve.limit) return error.Uncertified;
    points[n] = q;
    const p = points[0 .. n + 1];
    const bound = if (seg.cubic) |c| curve.certify(p, c, tol) else curve.chord(p, tol);
    if (bound == null or bound.? > seg.bound) return error.Uncertified;
}

/// Check the canonical stream, including both uses of each shared arc.
/// This recognizes only this module's output format, not general SVG.
pub fn verify(tmp: Allocator, s: sub.Subdivision, paths: fit.Paths, bytes: []const u8) !void {
    var r = Reader{ .rest = bytes };
    var buf: [192]u8 = undefined;
    try r.take(try std.fmt.bufPrint(&buf, header, .{ s.width, s.height, s.width, s.height }));
    const seen = try tmp.alloc(bool, s.edges.len);
    defer tmp.free(seen);
    @memset(seen, false);
    for (s.faces[1..], 1..) |face, id| {
        try r.take(try std.fmt.bufPrint(&buf, face_tag, .{ id, &face.color.? }));
        var loop = face.first_walk;
        while (loop) |index| {
            const first = paths.start(s, s.walks[index]);
            try r.take("M ");
            try r.expectPoint(fit.point(s, first));
            var e = first;
            while (true) {
                const seg = paths.segment(e);
                if (seg.cubic) |c| {
                    try r.take("C ");
                    try r.expectPoint(c.a);
                    try r.expectPoint(c.b);
                } else try r.take("L ");
                e = s.edges[seg.last].next;
                try r.expectPoint(fit.point(s, e));
                try checkSegment(s, seg, paths.tolerance, seen);
                if (e == first) break;
            }
            try r.take("Z ");
            loop = s.walks[index].next;
        }
        try r.take(end_path);
    }
    try r.take(footer);
    if (r.rest.len != 0) return error.InvalidSvg;
    for (s.edges, seen) |edge, hit| if (hit != (edge.face != 0)) return error.InvalidWalk;
}

/// Caller frees the returned bytes. Paths must belong to this subdivision.
pub fn encode(a: Allocator, tmp: Allocator, s: sub.Subdivision, paths: fit.Paths) ![]u8 {
    var stream = Writer.Allocating.init(a);
    defer stream.deinit();
    try write(&stream.writer, s, paths);
    try verify(tmp, s, paths, stream.written());
    return stream.toOwnedSlice();
}

test "serialized holes, exact RGB and corruption detection" {
    const a = std.testing.allocator;
    var data = [_]sub.RGB{.{ 1, 2, 15 }} ** 9;
    data[4] = .{ 0, 128, 255 };
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&data), .width = 3, .height = 3, .stride = 9 });
    defer s.deinit();
    var paths = try fit.build(a, a, s, 499);
    defer paths.deinit();
    const bytes = try encode(a, a, s, paths);
    defer a.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "#01020f") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "#0080ff") != null);
    try std.testing.expectEqual(3, std.mem.count(u8, bytes, "M "));
    const dot = std.mem.indexOfPos(u8, bytes, std.mem.indexOf(u8, bytes, "C ").?, ".").?;
    bytes[dot + 1] = if (bytes[dot + 1] == '9') '8' else '9';
    try std.testing.expectError(error.InvalidSvg, verify(a, s, paths, bytes));
}

const scene = @import("scene.zig");

pub const LayerOptions = struct {
    edit: scene.Edit = .none,
    /// Optional UTF-8 names indexed by object ID minus one. Empty means numeric.
    labels: []const []const u8 = &.{},
};

fn validateLabel(text: []const u8) !void {
    if (!std.unicode.utf8ValidateSlice(text) or std.mem.indexOf(u8, text, "\xef\xbf\xbe") != null or std.mem.indexOf(u8, text, "\xef\xbf\xbf") != null)
        return error.InvalidLabel;
    for (text) |c| if (c < 32) return error.InvalidLabel;
}

fn attribute(w: *Writer, text: []const u8) !void {
    for (text) |c| switch (c) {
        '&' => try w.writeAll("&amp;"),
        '"' => try w.writeAll("&quot;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        else => try w.writeByte(c),
    };
}

/// Emit exact integer pixel boundaries. Edits retain object IDs and layer numbers.
pub fn layers(a: Allocator, s: scene.Scene, options: LayerOptions) ![]u8 {
    var stream = Writer.Allocating.init(a);
    defer stream.deinit();
    writeLayers(&stream.writer, s, options) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    return stream.toOwnedSlice();
}

/// Validate the edit and labels before writing. The caller flushes the writer.
pub fn writeLayers(w: *Writer, s: scene.Scene, options: LayerOptions) !void {
    try options.edit.validate(s.objects.len);
    if (options.labels.len != 0 and options.labels.len != s.objects.len) return error.InvalidLabelCount;
    for (options.labels) |label| try validateLabel(label);
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:inkscape=\"http://www.inkscape.org/namespaces/inkscape\" viewBox=\"0 0 {d} {d}\" width=\"{d}\" height=\"{d}\" fill-rule=\"evenodd\">\n", .{ s.width, s.height, s.width, s.height });
    if (s.background) |color| {
        try w.print("<rect id=\"background\" width=\"{d}\" height=\"{d}\" fill=\"#{x}\"/>\n", .{ s.width, s.height, &color });
    }
    var i = s.front_to_back.len;
    while (i > 0) {
        i -= 1;
        const id = s.front_to_back[i];
        if (options.edit == .remove and options.edit.remove == id) continue;
        const obj = s.objects[id - 1];
        try w.print("<g id=\"object-{d}\" inkscape:groupmode=\"layer\" inkscape:label=\"Layer {d:0>2}", .{ id, i + 1 });
        if (options.labels.len != 0 and options.labels[id - 1].len > 0) {
            try w.writeAll(" - ");
            try attribute(w, options.labels[id - 1]);
        }
        try w.writeByte('"');
        if (options.edit == .move and options.edit.move.id == id) {
            const move = options.edit.move;
            try w.print(" transform=\"translate({d} {d})\"", .{ move.dx, move.dy });
        }
        try w.print(" data-inferred-pixels=\"{d}\">\n<path fill=\"#{x}\" d=\"", .{ obj.inferred.len, &obj.color });
        var start = true;
        for (obj.arcs) |arc| {
            if (start) try w.print("M {d} {d} ", .{ arc.from.x, arc.from.y });
            try w.print("L {d} {d} ", .{ arc.to.x, arc.to.y });
            if (arc.close) try w.writeAll("Z ");
            start = arc.close;
        }
        try w.writeAll("\"/>\n</g>\n");
    }
    try w.writeAll(footer);
}

test "stable group order, escaped labels, translation and deletion" {
    const a = std.testing.allocator;
    var s = try sub.trace(a, a, .{ .data = &.{ 255, 0, 0, 0, 0, 255, 255, 0, 0 }, .width = 3, .height = 1, .stride = 9 });
    defer s.deinit();
    var search = try @import("grouping.zig").infer(a, a, s, .{});
    defer search.deinit();
    var model = try scene.build(a, a, s, search, .{ .candidate = 1, .method = .convex });
    defer model.deinit();
    const moved = try layers(a, model, .{ .edit = .{ .move = .{ .id = 2, .dx = 2, .dy = -1 } }, .labels = &.{ "Red & \"rear\"", "<front>" } });
    defer a.free(moved);
    try std.testing.expect(std.mem.indexOf(u8, moved, "Layer 02 - Red &amp; &quot;rear&quot;").? < std.mem.indexOf(u8, moved, "Layer 01 - &lt;front&gt;").?);
    try std.testing.expect(std.mem.indexOf(u8, moved, "translate(2 -1)") != null);
    const deleted = try layers(a, model, .{ .edit = .{ .remove = 2 } });
    defer a.free(deleted);
    try std.testing.expect(std.mem.indexOf(u8, deleted, "object-2") == null);
    try std.testing.expect(std.mem.indexOf(u8, deleted, "Layer 02") != null);
    try std.testing.expectError(error.InvalidLabel, layers(a, model, .{ .labels = &.{ "bad\x00", "" } }));
}

const sampling = @import("sampling.zig");

/// Join crossings within dual cells. All branches of a junction share the
/// original vertex. The exact T2 subdivision remains available separately.
pub fn writeSampled(w: *Writer, result: *const sampling.Result, mode: sampling.Mode) !void {
    const s = &result.subdivision;
    try w.print(header, .{ s.width, s.height, s.width, s.height });
    for (s.faces[1..], 1..) |face, id| {
        const color = sampling.display(face.color.?, result.encoding);
        try w.print(face_tag, .{ id, &color });
        var walk = face.first_walk;
        while (walk) |idx| {
            const loop = s.walks[idx];
            var e = loop.start;
            while (true) {
                try w.writeAll(if (e == loop.start) "M " else "L ");
                try point(w, result.point(e, mode));
                if (result.anchor(e)) |p| {
                    try w.writeAll("L ");
                    try point(w, p);
                }
                e = s.edges[e].next;
                if (e == loop.start) break;
            }
            try w.writeAll("Z ");
            walk = loop.next;
        }
        try w.writeAll(end_path);
    }
    try w.writeAll(footer);
}

/// Write only accepted strokes, one independently editable path per chain.
/// Ink is sRGB. Keep declined components as fills in the calling application.
pub fn writeStrokes(w: *Writer, result: *const @import("strokes.zig").Result, ink: sub.RGB) !void {
    try w.print(header, .{ result.width, result.height, result.width, result.height });
    for (result.components, 0..) |component, i| {
        if (component.method == .declined) continue;
        const cap = if (component.method == .straight) "butt" else "round";
        try w.print("<g id=\"stroke-{d}\" fill=\"none\" stroke=\"#{x}\" stroke-width=\"{d:.4}\" stroke-linecap=\"{s}\" stroke-linejoin=\"round\">\n", .{ i + 1, &ink, component.width, cap });
        for (component.paths, 0..) |path, j| {
            try w.print("<path id=\"stroke-{d}-{d}\" d=\"", .{ i + 1, j + 1 });
            for (path.points, 0..) |p, k| try w.print("{s}{d:.4} {d:.4} ", .{ if (k == 0) "M" else "L", p.x, p.y });
            if (path.closed) try w.writeByte('Z');
            try w.writeAll(end_path);
        }
        try w.writeAll("</g>\n");
    }
    try w.writeAll(footer);
}
