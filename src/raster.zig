//! Exact RGB8 segmentation. Runs and union-find parents live only in scratch.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const RGB = [3]u8;
pub const Image = struct {
    data: []const u8,
    width: usize,
    height: usize,
    /// Bytes between row starts. The last row needs no trailing padding.
    stride: usize,

    pub fn validate(im: Image) !void {
        // At most four sides per pixel and two half-edges per side.
        if (im.width == 0 or im.height == 0 or im.width > (std.math.maxInt(u32) / 8) / im.height)
            return error.InvalidDimensions;
        const bytes = 3 * im.width;
        if (im.stride < bytes) return error.InvalidStride;
        if (im.data.len < bytes or im.height - 1 > (im.data.len - bytes) / im.stride)
            return error.ShortBuffer;
    }
};

const Run = struct {
    end: u32,
    color: RGB,
    rank: u8 = 0,
    parent: u32,
    face: u32 = 0,
};

fn root(runs: []Run, id: u32) u32 {
    var i = id;
    while (runs[i].parent != i) {
        runs[i].parent = runs[runs[i].parent].parent;
        i = runs[i].parent;
    }
    return i;
}

fn join(runs: []Run, a: u32, b: u32) void {
    var x = root(runs, a);
    var y = root(runs, b);
    if (x == y) return;
    if (runs[x].rank < runs[y].rank) std.mem.swap(u32, &x, &y);
    runs[y].parent = x;
    if (runs[x].rank == runs[y].rank) runs[x].rank += 1;
}

pub const Labels = struct {
    runs: []const Run,
    rows: []const usize,
    count: u32,

    pub fn expand(labels: Labels, y: usize, out: []u32) void {
        var x: usize = 0;
        for (labels.runs[labels.rows[y]..labels.rows[y + 1]]) |run| {
            @memset(out[x..run.end], run.face);
            x = run.end;
        }
    }
};

/// The caller supplies a temporary arena. Identity zero is reserved for the exterior.
pub fn segment(tmp: Allocator, im: Image) !Labels {
    try im.validate();
    const rows = try tmp.alloc(usize, im.height + 1);
    var runs: std.ArrayList(Run) = .empty;
    for (0..im.height) |y| {
        rows[y] = runs.items.len;
        const row = im.data[y * im.stride ..][0 .. 3 * im.width];
        var x: usize = 0;
        while (x < im.width) {
            const color = row[3 * x ..][0..3].*;
            x += 1;
            while (x < im.width and std.mem.eql(u8, &color, row[3 * x ..][0..3])) x += 1;
            try runs.append(tmp, .{ .end = @intCast(x), .color = color, .parent = @intCast(runs.items.len) });
        }
        if (y == 0) continue;
        // Both rows partition the same interval. Only positive overlaps meet.
        var i = rows[y - 1];
        var j = rows[y];
        while (i < rows[y] and j < runs.items.len) {
            const a = runs.items[i];
            const b = runs.items[j];
            if (std.mem.eql(u8, &a.color, &b.color)) join(runs.items, @intCast(i), @intCast(j));
            if (a.end <= b.end) i += 1;
            if (b.end <= a.end) j += 1;
        }
    }
    rows[im.height] = runs.items.len;
    // Rank chooses the tree root. First occurrence chooses the public ID.
    var count: u32 = 0;
    for (runs.items, 0..) |*run, i| {
        const owner = &runs.items[root(runs.items, @intCast(i))];
        if (owner.face == 0) {
            count += 1;
            owner.face = count;
        }
        run.face = owner.face;
    }
    return .{ .runs = runs.items, .rows = rows, .count = count };
}

test "a later bridge joins runs without renumbering other faces" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const labels = try segment(arena.allocator(), .{
        .data = &.{ 1, 2, 3, 1, 2, 4, 1, 2, 3, 99, 1, 2, 3, 1, 2, 3, 1, 2, 3 },
        .width = 3,
        .height = 2,
        .stride = 10,
    });
    var row: [3]u32 = undefined;
    labels.expand(0, &row);
    try std.testing.expectEqual([_]u32{ 1, 2, 1 }, row);
    labels.expand(1, &row);
    try std.testing.expectEqual([_]u32{ 1, 1, 1 }, row);
}
