//! Frozen point-sampled scenes from docs/edit-protocol.md.
const std = @import("std");
const trace = @import("trace_it");
const scene = trace.scene;
const RGB = trace.subdivision.RGB;
const Allocator = std.mem.Allocator;
const bg = RGB{ 251, 238, 211 };
const ink = RGB{ 224, 86, 50 };
const bar = RGB{ 22, 64, 78 };
const Family = enum { disk, gap, ellipse, diamond };
const methods = std.enums.values(scene.Method);
const Row = struct {
    accepted: u64 = 0,
    rejected: u64 = 0,
    exposed: u64 = 0,
    wrong: u64 = 0,
    uncovered: u64 = 0,
    transparent: u64 = 0,
    outside: u64 = 0,
    destination: u64 = 0,
    worst_ppm: i64 = std.math.minInt(i64),
};
const Results = [methods.len][2]Row;
const Fixture = struct {
    family: Family,
    side: usize,
    angle: usize,
    shift: usize,

    fn render(f: Fixture, input: []RGB, back: []bool) void {
        const cs = [_]f64{ 1, 0.9659258262890683, 0.7071067811865476, 0 };
        const sn = [_]f64{ 0, 0.25881904510252074, 0.7071067811865476, 1 };
        const n: f64 = @floatFromInt(f.side);
        const off = @as(f64, @floatFromInt(f.shift)) / 4;
        for (input, back, 0..) |*pixel, *rear, i| {
            const x = (@as(f64, @floatFromInt(i % f.side)) + 0.5 - off) / n - 0.5;
            const y = (@as(f64, @floatFromInt(i / f.side)) + 0.5 - off) / n - 0.5;
            const u = x * cs[f.angle] + y * sn[f.angle];
            const v = y * cs[f.angle] - x * sn[f.angle];
            const front = @abs(u) < 0.09 and @abs(v) < 0.36;
            rear.* = switch (f.family) {
                .disk, .gap => u * u + v * v < 0.28 * 0.28,
                .ellipse => (u / 0.30) * (u / 0.30) + (v / 0.21) * (v / 0.21) < 1,
                .diamond => @abs(u) / 0.29 + @abs(v) / 0.23 < 1,
            };
            if (f.family == .gap and front) rear.* = false;
            pixel.* = if (front) bar else if (rear.*) ink else bg;
        }
    }
};

fn color(model: scene.Scene, id: u32) RGB {
    return if (id == 0) model.background.? else model.objects[id - 1].color;
}

fn equal(a: RGB, b: RGB) bool {
    return std.mem.eql(u8, &a, &b);
}

fn save(io: std.Io, a: Allocator, model: scene.Scene, edit: scene.Edit, f: Fixture, method: scene.Method) !void {
    const labels = try a.alloc([]const u8, model.objects.len);
    defer a.free(labels);
    for (model.objects, labels) |obj, *label| label.* = if (equal(obj.color, bar)) "Bar" else "Vermilion";
    const svg = try trace.svg.layers(a, model, .{ .edit = edit, .labels = labels });
    defer a.free(svg);
    var buffer: [128]u8 = undefined;
    const path = try std.fmt.bufPrint(&buffer, "zig-out/edits/{s}-{s}-{s}", .{ @tagName(f.family), @tagName(method), @tagName(edit) });
    const dir = std.Io.Dir.cwd();
    var file: [140]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&file, "{s}.svg", .{path}), .data = svg });
    const ids = try a.alloc(u32, f.side * f.side);
    defer a.free(ids);
    try model.render(ids, edit);
    const pixels = try a.alloc(RGB, ids.len);
    defer a.free(pixels);
    for (ids, pixels) |id, *p| p.* = color(model, id);
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&file, "{s}.rgb", .{path}), .data = std.mem.sliceAsBytes(pixels) });
}

fn trial(io: ?std.Io, a: Allocator, f: Fixture, results: *Results) !void {
    const n = f.side;
    const pixels = try a.alloc(RGB, n * n);
    defer a.free(pixels);
    const back = try a.alloc(bool, n * n);
    defer a.free(back);
    f.render(pixels, back);
    var sub = try trace.subdivision.trace(a, a, .{ .data = std.mem.sliceAsBytes(pixels), .width = n, .height = n, .stride = n * 3 });
    defer sub.deinit();
    var search = try trace.grouping.infer(a, a, sub, .{ .background = bg, .budget = 2 });
    defer search.deinit();
    const ids = try a.alloc(u32, n * n);
    defer a.free(ids);
    var rows: Results = @splat(@splat(.{}));
    for (methods, 0..) |method, m| {
        const selected: usize = if (method == .visible) 0 else @min(1, search.candidates.len - 1);
        var model = try scene.build(a, a, sub, search, .{ .candidate = selected, .method = method });
        defer model.deinit();
        try model.render(ids, .none);
        for (ids, pixels) |id, pixel| if (!equal(color(model, id), pixel)) return error.VisibleMismatch;
        var front: u32 = 0;
        var accepted = false;
        var rejected = model.fallback != .none;
        for (model.objects) |obj| {
            if (equal(obj.color, bar)) {
                if (front != 0) return error.FragmentedBar;
                front = obj.id;
            }
            accepted = accepted or obj.status == .complete;
            rejected = rejected or obj.status == .rejected;
        }
        if (front == 0) return error.MissingBar;
        if (io) |out| try save(out, a, model, .none, f, method);
        const edits = [_]scene.Edit{ .{ .remove = front }, .{ .move = .{ .id = front, .dx = @intCast(n / 4), .dy = 0 } } };
        for (edits, &rows[m]) |edit, *row| {
            if (io) |out| try save(out, a, model, edit, f, method);
            try model.render(ids, edit);
            row.accepted = @intFromBool(accepted);
            row.rejected = @intFromBool(rejected);
            for (ids, 0..) |id, i| {
                const old = equal(pixels[i], bar);
                const dest = edit == .move and i % n >= n / 4 and equal(pixels[i - n / 4], bar);
                const expected = if (dest) bar else if (back[i]) ink else bg;
                const wrong = !equal(color(model, id), expected);
                if (old and !dest) {
                    row.exposed += 1;
                    row.wrong += @intFromBool(wrong);
                    row.uncovered += @intFromBool(id == 0);
                    row.transparent += @intFromBool(id == 0 and model.background == null);
                } else if (dest) {
                    row.destination += @intFromBool(wrong);
                } else row.outside += @intFromBool(wrong);
            }
            if (row.outside != 0 or row.exposed == 0) return error.InvalidEdit;
        }
    }
    for (rows, results) |pair, *sum| for (pair, sum, rows[@intFromEnum(scene.Method.convex)]) |r, *dst, base| {
        if (r.exposed != base.exposed) return error.DifferentFootprint;
        const delta = @as(i64, @intCast(r.wrong)) - @as(i64, @intCast(base.wrong));
        dst.worst_ppm = @max(dst.worst_ppm, @divTrunc(delta * 1000000, @as(i64, @intCast(r.exposed))));
        inline for (std.meta.fields(Row)) |field| {
            if (comptime field.type == u64) @field(dst, field.name) += @field(r, field.name);
        }
    };
}

pub fn main(init: std.process.Init) !void {
    try std.Io.Dir.cwd().createDirPath(init.io, "zig-out/edits");
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const w = &stdout.interface;
    try w.writeAll("family,method,edit,accepted,rejected,exposed,wrong,uncovered,transparent,outside,destination,maximum_delta_vs_convex_ppm\n");
    for (std.enums.values(Family)) |family| {
        var results: Results = @splat(@splat(.{}));
        for ([_]usize{ 32, 128, 512 }) |n| for (0..4) |angle| for (0..4) |shift| {
            const sample = n == 128 and angle == 0 and shift == 0;
            try trial(if (sample) init.io else null, std.heap.page_allocator, .{ .family = family, .side = n, .angle = angle, .shift = shift }, &results);
        };
        for (methods, results) |method, pair| for (pair, [_][]const u8{ "delete", "translate" }) |r, name| {
            try w.print("{s},{s},{s},{d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{ @tagName(family), @tagName(method), name, r.accepted, r.rejected, r.exposed, r.wrong, r.uncovered, r.transparent, r.outside, r.destination, r.worst_ppm });
        };
        try w.flush();
    }
}

test "paired disk and gap have identical observations and opposite deletion losses" {
    var disk: Results = @splat(@splat(.{}));
    var gap: Results = @splat(@splat(.{}));
    const f = Fixture{ .family = .disk, .side = 32, .angle = 0, .shift = 0 };
    var g = f;
    g.family = .gap;
    var one: [1024]RGB = undefined;
    var two: [1024]RGB = undefined;
    var mask: [1024]bool = undefined;
    f.render(&one, &mask);
    g.render(&two, &mask);
    try std.testing.expectEqualSlices(RGB, &one, &two);
    try trial(null, std.testing.allocator, f, &disk);
    try trial(null, std.testing.allocator, g, &gap);
    try std.testing.expect(disk[1][0].wrong < disk[0][0].wrong);
    try std.testing.expect(gap[1][0].wrong > gap[0][0].wrong);
}
