//! Exact conditional ordering of visible labels under the opaque convex model.
const std = @import("std");
const hull = @import("hull.zig");
const graph = @import("graph.zig");
const Allocator = std.mem.Allocator;

pub const Graph = graph.Graph;
pub const Edge = graph.Edge;

pub const Image = struct {
    data: []const u32,
    width: usize,
    height: usize,
    stride: usize,
    objects: usize,

    fn validate(im: Image) !void {
        if (im.width == 0 or im.height == 0 or im.width > 1 << 30 or im.height > 1 << 30 or im.stride < im.width)
            return error.InvalidDimensions;
        if (im.data.len < im.width or im.height - 1 > (im.data.len - im.width) / im.stride)
            return error.ShortBuffer;
        if (im.objects > im.width * im.height or im.objects > std.math.maxInt(u32)) return error.InvalidLabel;
    }

    fn at(im: Image, x: usize, y: usize) usize {
        return im.data[y * im.stride + x];
    }
};

pub const Outcome = union(enum) {
    dag: Graph,
    background: Edge,
    cycle: []const Edge,
};

/// Optional full scan used for scoring hypotheses, including rejected ones.
pub const Overlap = struct { witness: Edge, pixels: usize };
pub const Measurements = struct {
    overlaps: std.ArrayList(Overlap) = .empty,
    background_pixels: u64 = 0,
};

pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    visited: u64,
    outcome: Outcome,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Zero is known background. Every ID from 1 through objects must appear.
/// The result owns its evidence and never borrows input or scratch memory.
pub fn solve(persistent: Allocator, scratch: Allocator, im: Image) !Result {
    var result = Result{ .arena = std.heap.ArenaAllocator.init(persistent), .visited = 0, .outcome = undefined };
    errdefer result.deinit();
    result.outcome = try evaluate(result.arena.allocator(), scratch, im, &result.visited, null);
    return result;
}

/// Arena-backed variant for batch evaluation. Supply fresh measurements per call.
pub fn evaluate(a: Allocator, scratch: Allocator, im: Image, visited: *u64, measurements: ?*Measurements) !Outcome {
    try im.validate();
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    visited.* = 0;
    var background: ?Edge = null;

    // Stable grouping preserves row-major order for the monotone chain.
    const n = im.objects;
    const offsets = try tmp.alloc(usize, n + 2);
    @memset(offsets, 0);
    for (0..im.height) |y| for (0..im.width) |x| {
        const v = im.at(x, y);
        if (v > n) return error.InvalidLabel;
        if (v != 0) offsets[v + 1] += 1;
    };
    var largest: usize = 0;
    for (1..n + 1) |v| {
        if (offsets[v + 1] == 0) return error.MissingLabel;
        largest = @max(largest, offsets[v + 1]);
        offsets[v + 1] += offsets[v];
    }
    const points = try tmp.alloc(hull.Point, offsets[n + 1]);
    const next = try tmp.dupe(usize, offsets);
    for (0..im.height) |y| for (0..im.width) |x| {
        const v = im.at(x, y);
        if (v == 0) continue;
        points[next[v]] = hull.Point.center(x, y);
        next[v] += 1;
    };

    const buf = try tmp.alloc(hull.Point, largest + 1);
    const first = try tmp.alloc(usize, n + 1);
    first[0] = 0;
    const seen = try tmp.alloc(usize, n + 1);
    @memset(seen, 0);
    const indices = if (measurements != null) try tmp.alloc(usize, n + 1) else null;
    const start = try tmp.alloc(usize, n + 2);
    start[0] = 0;
    var incoming: std.ArrayList(Edge) = .empty;
    for (1..n + 1) |rear| {
        start[rear] = incoming.items.len;
        const samples = points[offsets[rear]..offsets[rear + 1]];
        const poly = hull.build(samples, buf);
        const ymin: usize = @intCast(samples[0].y >> 1);
        const ymax: usize = @intCast(samples[samples.len - 1].y >> 1);
        first[rear] = ymin * im.width + @as(usize, @intCast(samples[0].x >> 1));
        var xmin = im.width;
        var xmax: usize = 0;
        for (poly) |p| {
            const x: usize = @intCast(p.x >> 1);
            xmin = @min(xmin, x);
            xmax = @max(xmax, x);
        }
        for (ymin..ymax + 1) |y| for (xmin..xmax + 1) |x| {
            visited.* = try std.math.add(u64, visited.*, 1);
            const front = im.at(x, y);
            if (front == rear or (measurements == null and seen[front] == rear)) continue;
            if (!hull.covers(poly, hull.Point.center(x, y))) continue;
            const edge = Edge{ .front = front, .rear = rear, .x = x, .y = y };
            if (front == 0) {
                if (measurements) |m| {
                    if (background == null) background = edge;
                    m.background_pixels += 1;
                    continue;
                }
                return .{ .background = edge };
            }
            if (measurements) |m| {
                if (seen[front] == rear) {
                    m.overlaps.items[indices.?[front]].pixels += 1;
                    continue;
                }
                indices.?[front] = m.overlaps.items.len;
                try m.overlaps.append(a, .{ .witness = edge, .pixels = 1 });
            }
            seen[front] = rear;
            try incoming.append(tmp, edge);
        };
    }
    start[n + 1] = incoming.items.len;
    if (background) |edge| return .{ .background = edge };
    const dag = try Graph.init(a, tmp, first, incoming.items);
    if (try dag.findCycle(a, tmp, incoming.items, start)) |cycle| {
        return .{ .cycle = cycle };
    }
    return .{ .dag = dag };
}

test "transitivity, first witness and row-major tie break with padding" {
    const a = std.testing.allocator;
    var result = try solve(a, a, .{ .data = &.{ 3, 2, 4, 99, 2, 1, 2, 99, 3, 2, 4 }, .width = 3, .height = 3, .stride = 4, .objects = 4 });
    defer result.deinit();
    const dag = result.outcome.dag;
    try std.testing.expect(try dag.forcedBefore(a, 1, 3));
    try std.testing.expect(!try dag.forcedBefore(a, 4, 3));
    try std.testing.expect(!try dag.forcedBefore(a, 3, 4));
    var out: [4]usize = undefined;
    try dag.frontToBack(a, &out);
    try std.testing.expectEqual([_]usize{ 1, 2, 3, 4 }, out);
}

test "cyclic interleaving" {
    const a = std.testing.allocator;
    var result = try solve(a, a, .{ .data = &.{ 1, 2, 1, 2 }, .width = 4, .height = 1, .stride = 4, .objects = 2 });
    defer result.deinit();
    try std.testing.expectEqual(2, result.outcome.cycle.len);
}

test "invalid views and inconsistent identities are input errors" {
    const a = std.testing.allocator;
    var im = Image{ .data = &.{ 1, 3 }, .width = 2, .height = 1, .stride = 2, .objects = 2 };
    try std.testing.expectError(error.InvalidLabel, solve(a, a, im));
    im.data = &.{ 1, 1 };
    try std.testing.expectError(error.MissingLabel, solve(a, a, im));
    im.stride = 1;
    try std.testing.expectError(error.InvalidDimensions, solve(a, a, im));
    im.stride = std.math.maxInt(usize);
    im.height = 2;
    try std.testing.expectError(error.ShortBuffer, solve(a, a, im));
    im.width = (1 << 30) + 1;
    try std.testing.expectError(error.InvalidDimensions, solve(a, a, im));
}

fn allocationTrial(a: Allocator) !void {
    var result = try solve(a, a, .{ .data = &.{ 2, 1, 1, 2 }, .width = 4, .height = 1, .stride = 4, .objects = 2 });
    defer result.deinit();
    const dag = result.outcome.dag;
    try std.testing.expectEqual(1, dag.edges.len);
    try std.testing.expectEqual(1, dag.edges[0].x);
    try std.testing.expect(try dag.forcedBefore(a, 1, 2));
    var out: [2]usize = undefined;
    try dag.frontToBack(a, &out);
}

test "allocation failures release scratch and result storage" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
}

test "three disjoint crossings form one directed cycle" {
    const a = std.testing.allocator;
    var result = try solve(a, a, .{ .data = &.{
        0, 0, 0, 3,
        1, 2, 1, 0,
        0, 3, 0, 0,
        0, 2, 0, 0,
    }, .width = 4, .height = 4, .stride = 4, .objects = 3 });
    defer result.deinit();
    const path = result.outcome.cycle;
    try std.testing.expectEqual(3, path.len);
    for (path, 0..) |e, i| try std.testing.expectEqual(e.rear, path[(i + 1) % path.len].front);
}

test "background only is a valid empty DAG" {
    const a = std.testing.allocator;
    var result = try solve(a, a, .{ .data = &.{0}, .width = 1, .height = 1, .stride = 1, .objects = 0 });
    defer result.deinit();
    try result.outcome.dag.frontToBack(a, &.{});
    try std.testing.expectEqual(0, result.visited);
}

test "full measurements keep the first contradiction and count every overlap" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var m: Measurements = .{};
    var visited: u64 = 0;
    const outcome = try evaluate(arena.allocator(), std.testing.allocator, .{
        .data = &.{ 1, 0, 2, 2, 0, 1 },
        .width = 6,
        .stride = 6,
        .height = 1,
        .objects = 2,
    }, &visited, &m);
    try std.testing.expectEqual(1, outcome.background.x);
    try std.testing.expectEqual(2, m.background_pixels);
    try std.testing.expectEqual(1, m.overlaps.items.len);
    try std.testing.expectEqual(2, m.overlaps.items[0].pixels);
}
