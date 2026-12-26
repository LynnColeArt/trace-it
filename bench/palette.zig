//! T7 uses R1's linear RGB observations. The scorer alone receives the inks.
const std = @import("std");
const trace = @import("trace_it");
const p = trace.palette;
const generator = @import("sampling.zig");
const RGB = trace.subdivision.RGB;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const Vote = struct {
    rgb: RGB,
    count: u32,
    fn before(_: void, x: Vote, y: Vote) bool {
        if (x.count != y.count) return x.count > y.count;
        return std.mem.order(u8, &x.rgb, &y.rgb) == .lt;
    }
};

fn popular(a: Allocator, im: trace.Image, k: usize) !p.Palette {
    var h: std.AutoHashMapUnmanaged(RGB, u32) = .empty;
    for (0..im.width * im.height) |i| {
        const v = try h.getOrPut(a, im.data[3 * i ..][0..3].*);
        if (!v.found_existing) v.value_ptr.* = 0;
        v.value_ptr.* += 1;
    }
    const votes = try a.alloc(Vote, h.count());
    var it = h.iterator();
    for (votes) |*v| {
        const item = it.next().?;
        v.* = .{ .rgb = item.key_ptr.*, .count = item.value_ptr.* };
    }
    std.mem.sortUnstable(Vote, votes, {}, Vote.before);
    var palette = p.Palette{ .len = k, .source = .all, .encoding = .linear, .distinct = h.count(), .votes = im.width * im.height };
    for (votes[0..k], 0..) |v, i| palette.entries[i] = v.rgb;
    return palette;
}

fn exact(colors: []const RGB, truth: []const RGB) bool {
    if (colors.len != truth.len) return false;
    for (truth) |ink| {
        for (colors) |v| {
            if (std.mem.eql(u8, &ink, &v)) break;
        } else return false;
    }
    return true;
}

fn run(w: *Writer, id: usize, io: ?std.Io) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const f = try generator.generate(a, id);
    const n = f.trial.size;
    const im = trace.Image{ .data = std.mem.sliceAsBytes(f.pixels), .width = n, .height = n, .stride = n * 3 };
    const all = try p.discover(a, im, .{ .encoding = .linear });
    const interior = try p.discover(a, im, .{ .encoding = .linear, .source = .interior });
    const baseline = try popular(a, im, all.len);
    for (&[_]p.Palette{ baseline, all, interior }, [_][]const u8{ "popular", "all", "interior" }) |*palette, name| {
        const q = try p.apply(a, im, palette);
        const match = exact(palette.colors(), f.palette[0..f.colors]);
        try w.print("{d},{s},{d},{s},{s},{d},{d},{d},{d},{d:.8}\n", .{
            id,                  @tagName(f.trial.family), n,        name, @tagName(palette.source), all.distinct, palette.len,
            @intFromBool(match), q.sse,                    q.rmse(),
        });
        if (io) |stream| {
            const dir = std.Io.Dir.cwd();
            try dir.createDirPath(stream, "zig-out/palette");
            var ppm: Writer.Allocating = .init(a);
            try ppm.writer.print("P6\n{d} {d}\n255\n", .{ n, n });
            for (q.pixels) |rgb| try ppm.writer.writeAll(&trace.sampling.display(rgb, .linear));
            try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/palette/{d}-{s}.ppm", .{ id, name }), .data = ppm.written() });
            var swatches: Writer.Allocating = .init(a);
            try swatches.writer.writeAll("r,g,b\n");
            for (palette.colors()) |rgb| try swatches.writer.print("{d},{d},{d}\n", .{ rgb[0], rgb[1], rgb[2] });
            try dir.writeFile(stream, .{ .sub_path = try std.fmt.allocPrint(a, "zig-out/palette/{d}-{s}.csv", .{ id, name }), .data = swatches.written() });
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) return error.ExpectedCaseId;
    const single = args.len == 2;
    const first = if (single) try std.fmt.parseInt(usize, args[1], 10) else 0;
    if (first >= generator.total) return error.InvalidCase;
    const stop = if (single) first + 1 else generator.total;
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const w = &out.interface;
    try w.writeAll("id,family,size,method,source,input_colors,colors,exact_inks,sse16,rmse\n");
    for (first..stop) |id| try run(w, id, if (single) init.io else null);
    try w.flush();
}
