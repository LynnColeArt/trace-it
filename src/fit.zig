//! Shared segment fitting. Indices refer to the original subdivision.
const std = @import("std");
const sub = @import("subdivision.zig");
const curve = @import("curve.zig");
const Allocator = std.mem.Allocator;
pub const Point = curve.Point;
pub const Cubic = curve.Cubic;
pub const none = std.math.maxInt(u32);

pub const Segment = struct {
    first: u32,
    last: u32,
    cubic: ?Cubic,
    bound: u16,

    pub fn reverse(s: Segment) Segment {
        return .{ .first = sub.twin(s.last), .last = sub.twin(s.first), .cubic = if (s.cubic) |c| c.reverse() else null, .bound = s.bound };
    }
};

pub const Paths = struct {
    allocator: Allocator,
    segments: []const Segment,
    /// Only the start of a directed segment has a reference.
    refs: []const u32,
    tolerance: u16,

    pub fn deinit(p: *Paths) void {
        p.allocator.free(p.refs);
        p.allocator.free(p.segments);
        p.* = undefined;
    }

    pub fn segment(p: Paths, e: u32) Segment {
        const ref = p.refs[e];
        const s = p.segments[ref / 2];
        return if (ref % 2 == 0) s else s.reverse();
    }

    pub fn start(p: Paths, s: sub.Subdivision, walk: sub.Walk) u32 {
        var e = walk.start;
        while (p.refs[e] == none) e = s.edges[e].next;
        return e;
    }
};

pub fn point(s: sub.Subdivision, e: u32) Point {
    return Point.from(s.vertices[s.edges[e].origin]);
}

fn previous(s: sub.Subdivision, e: u32) u32 {
    return sub.twin(s.edges[sub.twin(e)].next);
}

fn straight(s: sub.Subdivision, a: u32, b: u32) bool {
    const p = point(s, a);
    const q = point(s, sub.twin(b));
    return p.x == q.x or p.y == q.y;
}

fn cut(s: sub.Subdivision, e: u32) bool {
    const incoming = previous(s, e);
    if (s.edges[incoming].next != e) return true;
    if (straight(s, incoming, e)) return false;
    return straight(s, previous(s, incoming), incoming) and straight(s, e, s.edges[e].next);
}

fn shorten(p: Point, handle: Point) Point {
    const delta = handle.minus(p);
    return .{ .x = p.x + @divTrunc(7 * delta.x, 8), .y = p.y + @divTrunc(7 * delta.y, 8) };
}

const Builder = struct {
    a: Allocator,
    refs: []u32,
    segments: std.ArrayList(Segment) = .empty,
    tolerance: u16,

    fn emit(b: *Builder, edges: []const u32, c: ?Cubic, err: u16) !void {
        const first = edges[0];
        const last = edges[edges.len - 1];
        const id: u32 = @intCast(2 * b.segments.items.len);
        b.refs[first] = id;
        b.refs[sub.twin(last)] = id + 1;
        try b.segments.append(b.a, .{ .first = first, .last = last, .cubic = c, .bound = err });
    }

    fn exact(b: *Builder, edges: []const u32, p: []const Point) !void {
        var first: usize = 0;
        for (1..edges.len) |i| {
            if (p[i - 1].x == p[i + 1].x or p[i - 1].y == p[i + 1].y) continue;
            try b.emit(edges[first..i], null, 0);
            first = i;
        }
        try b.emit(edges[first..], null, 0);
    }

    // Look for straight digital runs before fitting the residual pieces.
    // An anchor on a turn can otherwise bias a whole staircase to one side.
    fn arc(b: *Builder, edges: []const u32, p: []const Point) !void {
        if (b.tolerance == 0) return b.exact(edges, p);
        const base = b.segments.items.len;
        var first: usize = 0;
        var i: usize = 0;
        var exact_count: usize = 1;
        for (1..edges.len) |j| {
            if (p[j - 1].x != p[j + 1].x and p[j - 1].y != p[j + 1].y) exact_count += 1;
        }
        if (exact_count == 1) return b.emit(edges, null, 0);
        while (i + 3 <= edges.len) {
            var end = @min(i + 48, edges.len);
            while (end >= i + 3) : (end -= 1) {
                if (p[i].x == p[end].x or p[i].y == p[end].y) continue;
                if (curve.chord(p[i .. end + 1], b.tolerance)) |err| {
                    if (first < i) try b.fit(edges[first..i], p[first .. i + 1], 0);
                    try b.emit(edges[i..end], null, err);
                    first = end;
                    i = end;
                    break;
                }
            } else i += 1;
        }
        if (first < edges.len) try b.fit(edges[first..], p[first..], 0);
        if (b.segments.items.len - base >= exact_count) {
            for (b.segments.items[base..]) |seg| {
                b.refs[seg.first] = none;
                b.refs[sub.twin(seg.last)] = none;
            }
            b.segments.shrinkRetainingCapacity(base);
            try b.exact(edges, p);
        }
    }

    fn fit(b: *Builder, edges: []const u32, p: []const Point, depth: u8) !void {
        const n = edges.len;
        if (b.tolerance == 0 or depth == 24 or n == 1) return b.exact(edges, p);
        const delta = p[n].minus(p[0]);
        if (@abs(delta.x) == @as(u64, n) * 1000 or @abs(delta.y) == @as(u64, n) * 1000) return b.emit(edges, null, 0);
        var split = n / 2;
        if (n <= curve.limit) {
            if (curve.chord(p, b.tolerance)) |err| return b.emit(edges, null, err);
            const trial = curve.propose(p);
            if (curve.certify(p, trial.cubic, b.tolerance)) |err| return b.emit(edges, trial.cubic, err);
            // A least-squares handle can overshoot a stair at its midpoint.
            // Try a shorter tangent before fragmenting the whole run.
            const short = Cubic{
                .a = shorten(p[0], trial.cubic.a),
                .b = shorten(p[n], trial.cubic.b),
            };
            if (curve.certify(p, short, b.tolerance)) |err| return b.emit(edges, short, err);
            split = trial.split;
        }
        try b.fit(edges[0..split], p[0 .. split + 1], depth + 1);
        try b.fit(edges[split..], p[split..], depth + 1);
    }
};

/// Tolerance in thousandths of a pixel. Zero gives exact rectilinear paths.
pub fn build(persistent: Allocator, scratch: Allocator, s: sub.Subdivision, tolerance: u16) !Paths {
    if (tolerance >= 500) return error.InvalidTolerance;
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    const used = try tmp.alloc(bool, s.edges.len / 2);
    @memset(used, false);
    var b = Builder{ .a = persistent, .refs = try persistent.alloc(u32, s.edges.len), .tolerance = tolerance };
    errdefer persistent.free(b.refs);
    errdefer b.segments.deinit(persistent);
    @memset(b.refs, none);
    var edges: std.ArrayList(u32) = .empty;
    var points: std.ArrayList(Point) = .empty;
    // Start at every anchor, then handle closed components with no anchor.
    for ([_]bool{ true, false }) |anchored| {
        for (0..s.edges.len) |i| {
            const start: u32 = @intCast(i);
            if (used[i / 2] or (anchored and !cut(s, start))) continue;
            edges.clearRetainingCapacity();
            points.clearRetainingCapacity();
            var e = start;
            while (true) {
                std.debug.assert(!used[e / 2]);
                used[e / 2] = true;
                try edges.append(tmp, e);
                try points.append(tmp, point(s, e));
                e = s.edges[e].next;
                if (e == start or cut(s, e)) break;
            }
            try points.append(tmp, point(s, e));
            if (s.edges[start].face == 0 or s.edges[sub.twin(start)].face == 0)
                try b.exact(edges.items, points.items)
            else
                try b.arc(edges.items, points.items);
        }
    }
    return .{ .allocator = persistent, .segments = try b.segments.toOwnedSlice(persistent), .refs = b.refs, .tolerance = tolerance };
}

test "a diagonal chain is shared in reverse" {
    const a = std.testing.allocator;
    var data: [9 * 9]sub.RGB = undefined;
    for (&data, 0..) |*pixel, i| pixel.* = @splat(@intFromBool(i % 9 < i / 9));
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&data), .width = 9, .height = 9, .stride = 27 });
    defer s.deinit();
    var exact = try build(a, a, s, 0);
    defer exact.deinit();
    var fitted = try build(a, a, s, 499);
    defer fitted.deinit();
    try std.testing.expect(fitted.segments.len < exact.segments.len);
    for (fitted.segments) |seg| {
        try std.testing.expectEqualDeep(seg.reverse(), fitted.segment(sub.twin(seg.last)));
    }
    try std.testing.expectError(error.InvalidTolerance, build(a, a, s, 500));
}
