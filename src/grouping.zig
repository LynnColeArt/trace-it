//! Alternative identities for exact-color faces. Hard evidence is conditional
//! on one partition. Cue scores never enter the convex feasibility test.
const std = @import("std");
const sub = @import("subdivision.zig");
const order = @import("order.zig");
const junction = @import("junction.zig");
const Allocator = std.mem.Allocator;

pub const Options = struct {
    background: ?sub.RGB = null,
    /// Includes both controls. Less than two would silently omit a control.
    budget: usize = 64,
};

pub const Score = struct {
    hull: i32 = 0,
    junction: i32 = 0,

    pub fn combined(s: Score) i32 {
        return @divTrunc(s.hull + s.junction, 2);
    }
};

pub const Candidate = struct {
    /// T2 face ID -> dense T1 object ID. Zero marks exterior or declared background.
    objects: []const u32,
    outcome: order.Outcome,
    overlaps: []const order.Overlap,
    contradicted: u64,
    bridge_cost: u64,
    object_count: u32,
    signals: []const Signal,
    visible_only: bool,

    /// Signed thousandths. Positive favors the first object in front.
    pub fn score(c: Candidate, first: u32, second: u32) Score {
        for (c.signals) |s| {
            if (s.lo == first and s.hi == second) return s.score;
            if (s.lo == second and s.hi == first) return .{ .hull = -s.score.hull, .junction = -s.score.junction };
        }
        return .{};
    }
};

pub const Possibilities = struct {
    complete: bool,
    feasible: usize = 0,
    same: bool = false,
    before: bool = false,
    after: bool = false,

    pub fn forcedBefore(p: Possibilities) bool {
        return p.complete and p.before and !p.after and !p.same;
    }
};

pub const Search = struct {
    arena: std.heap.ArenaAllocator,
    candidates: []const Candidate,
    /// Indices in preference order. Candidate 0 always keeps visible pieces.
    ranked: []const usize,
    junctions: []const junction.Junction,
    complete: bool,

    pub fn deinit(self: *Search) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// A conflicted candidate is drawn as uncompleted visible pieces.
    pub fn drawObjects(self: Search, index: usize) []const u32 {
        const c = self.candidates[index];
        return if (c.visible_only) self.candidates[0].objects else c.objects;
    }

    /// Union over all feasible order extensions in the explored partitions.
    pub fn compare(self: Search, tmp: Allocator, u: usize, v: usize) !Possibilities {
        const faces = self.candidates[0].objects;
        if (u >= faces.len or v >= faces.len or faces[u] == 0 or faces[v] == 0 or u == v) return error.InvalidFace;
        var p = Possibilities{ .complete = self.complete };
        for (self.candidates) |c| {
            if (c.outcome != .dag) continue;
            p.feasible += 1;
            const x = c.objects[u];
            const y = c.objects[v];
            if (x == y) {
                p.same = true;
                continue;
            }
            if (!p.before) p.before = !try c.outcome.dag.forcedBefore(tmp, y, x);
            if (!p.after) p.after = !try c.outcome.dag.forcedBefore(tmp, x, y);
        }
        return p;
    }
};

const Box = struct {
    x0: u32 = std.math.maxInt(u32),
    y0: u32 = std.math.maxInt(u32),
    x1: u32 = 0,
    y1: u32 = 0,
    pixels: u64 = 0,

    fn add(b: *Box, x: u32, y: u32) void {
        b.x0 = @min(b.x0, x);
        b.x1 = @max(b.x1, x);
        b.y0 = @min(b.y0, y);
        b.y1 = @max(b.y1, y);
        b.pixels += 1;
    }

    // Endpoint mismatch of the two facing box sides plus the empty span,
    // normalized by the smaller transverse span. Try both bridge axes.
    fn horizontal(b: Box, c: Box) u64 {
        const gap = @max(b.x0, c.x0) -| (@min(b.x1, c.x1) + 1);
        const mismatch = (@max(b.y0, c.y0) - @min(b.y0, c.y0)) + (@max(b.y1, c.y1) - @min(b.y1, c.y1));
        const scale = 1 + @min(b.y1 - b.y0, c.y1 - c.y0);
        return (@as(u64, gap) + mismatch) * 1000 / scale;
    }

    fn transpose(b: Box) Box {
        return .{ .x0 = b.y0, .x1 = b.y1, .y0 = b.x0, .y1 = b.x1 };
    }
};

const Signal = struct { lo: u32, hi: u32, score: Score = .{} };
const Votes = struct {
    hull: i32 = 0,
    net: i64 = 0,
    total: i64 = 0,
};
const Pairs = std.AutoHashMapUnmanaged([2]u32, Votes);

fn pair(map: *Pairs, tmp: Allocator, x: u32, y: u32) !*Votes {
    const entry = try map.getOrPut(tmp, .{ @min(x, y), @max(x, y) });
    if (!entry.found_existing) entry.value_ptr.* = .{};
    return entry.value_ptr;
}

fn signalsFor(a: Allocator, tmp: Allocator, objects: []const u32, areas: []const u64, measure: order.Measurements, local: []const junction.Junction) ![]const Signal {
    var map: Pairs = .empty;
    for (measure.overlaps.items) |o| {
        const x: u32 = @intCast(o.witness.front);
        const y: u32 = @intCast(o.witness.rear);
        const votes = try pair(&map, tmp, x, y);
        const value: i32 = @intCast(@as(u64, o.pixels) * 1000 / areas[x]);
        votes.hull += if (x < y) value else -value;
    }
    for (local) |j| {
        const x = objects[j.cap];
        for (j.stem) |f| {
            const y = objects[f];
            if (x == 0 or y == 0 or x == y) continue;
            const votes = try pair(&map, tmp, x, y);
            votes.net += if (x < y) @as(i64, 1) else -1;
            votes.total += 1;
        }
    }
    const list = try a.alloc(Signal, map.count());
    var it = map.iterator();
    for (list) |*s| {
        const entry = it.next().?;
        const v = entry.value_ptr;
        s.* = .{ .lo = entry.key_ptr[0], .hi = entry.key_ptr[1], .score = .{ .hull = v.hull, .junction = @intCast(@divTrunc(1000 * v.net, 1 + v.total)) } };
    }
    std.mem.sort(Signal, list, {}, struct {
        fn less(_: void, l: Signal, r: Signal) bool {
            return if (l.lo == r.lo) l.hi < r.hi else l.lo < r.lo;
        }
    }.less);
    return list;
}

// Check the union of the proposed preferences and the mandatory arcs.
// Keep the original graph untouched even when the cues conflict.
fn conflicts(tmp: Allocator, dag: order.Graph, signals: []const Signal) !bool {
    var arcs: std.ArrayList(order.Edge) = .empty;

    for (signals) |s| {
        const value = s.score.combined();
        // A vote in the direction of an existing hull edge cannot add a cycle.
        if (value == 0 or (value > 0 and s.score.hull > 0) or (value < 0 and s.score.hull < 0)) continue;
        try arcs.append(tmp, .{ .front = if (value > 0) s.lo else s.hi, .rear = if (value > 0) s.hi else s.lo, .x = 0, .y = 0 });
    }
    if (arcs.items.len == 0) return false;
    try arcs.appendSlice(tmp, dag.edges);
    const graph = try order.Graph.init(tmp, tmp, dag.first, arcs.items);
    const sorted = try tmp.alloc(usize, dag.count());
    graph.frontToBack(tmp, sorted) catch |err| switch (err) {
        error.Cycle => return true,
        else => return err,
    };
    return false;
}

const Scene = struct {
    width: usize,
    pixels: []const u32,
    boxes: []const Box,
    local: []const junction.Junction,

    fn evaluate(scene: Scene, a: Allocator, scratch: Allocator, parent: []const u32) !Candidate {
        var work = std.heap.ArenaAllocator.init(scratch);
        defer work.deinit();
        const tmp = work.allocator();
        const objects = try a.alloc(u32, parent.len);
        const areas = try tmp.alloc(u64, parent.len);
        @memset(areas, 0);
        var n: u32 = 0;
        var cost: u64 = 0;
        objects[0] = 0;
        for (parent[1..], 1..) |root, i| {
            if (root == i) {
                n += 1;
                objects[i] = n;
            } else {
                objects[i] = objects[root];
                if (root != 0) {
                    const b = scene.boxes[root];
                    const c = scene.boxes[i];
                    cost += @min(b.horizontal(c), b.transpose().horizontal(c.transpose()));
                }
            }
            areas[objects[i]] += scene.boxes[i].pixels;
        }
        const data = try tmp.alloc(u32, scene.pixels.len);
        for (data, scene.pixels) |*d, f| d.* = objects[f];
        var m: order.Measurements = .{};
        var visited: u64 = 0;
        const outcome = try order.evaluate(a, scratch, .{ .data = data, .width = scene.width, .height = data.len / scene.width, .stride = scene.width, .objects = n }, &visited, &m);
        const signals = try signalsFor(a, tmp, objects, areas, m, scene.local);
        return .{
            .objects = objects,
            .object_count = n,
            .outcome = outcome,
            .contradicted = m.background_pixels,
            .overlaps = m.overlaps.items,
            .bridge_cost = cost,
            .signals = signals,
            .visible_only = outcome != .dag or try conflicts(tmp, outcome.dag, signals),
        };
    }
};

// Restricted-growth enumeration. Each non-background face chooses itself
// or one earlier same-color root. Reset suffixes to their first legal root.
fn advance(parent: []u32, first: []const u32, next: []const u32) bool {
    var i = parent.len;
    while (i > 1) {
        i -= 1;
        if (parent[i] == 0) continue;
        if (parent[i] == i) {
            parent[i] = first[i];
            continue;
        }
        var r = next[parent[i]];
        while (r != i and parent[r] != r) r = next[r];
        parent[i] = r;
        return true;
    }
    return false;
}

fn penalty(c: Candidate) u64 {
    return @as(u64, c.object_count) * 1000 + c.bridge_cost;
}

fn less(candidates: []const Candidate, i: usize, j: usize) bool {
    const x = candidates[i];
    const y = candidates[j];
    if (x.visible_only != y.visible_only) return !x.visible_only;
    if (x.contradicted != y.contradicted) return x.contradicted < y.contradicted;
    const l = penalty(x);
    const r = penalty(y);
    return if (l == r) i < j else l < r;
}

/// Use only the subdivision. A downward side has its right-hand face to
/// the west, so the upward twin seeds the run immediately east of the side.
pub fn infer(persistent: Allocator, scratch: Allocator, s: sub.Subdivision, options: Options) !Search {
    if (options.budget < 2) return error.InvalidBudget;
    return searchLimited(persistent, scratch, s, options);
}

/// Only the separate-face hypothesis. No inference across repeated colors.
pub fn separate(persistent: Allocator, scratch: Allocator, s: sub.Subdivision, background: ?sub.RGB) !Search {
    return searchLimited(persistent, scratch, s, .{ .budget = 1, .background = background });
}

fn searchLimited(persistent: Allocator, scratch: Allocator, s: sub.Subdivision, options: Options) !Search {
    var arena = std.heap.ArenaAllocator.init(persistent);
    errdefer arena.deinit();
    const a = arena.allocator();
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    const pixels = try s.faceMap(tmp);
    const boxes = try tmp.alloc(Box, s.faces.len);
    @memset(boxes, .{});
    for (pixels, 0..) |v, i| boxes[v].add(@intCast(i % s.width), @intCast(i / s.width));
    const scene = Scene{ .width = s.width, .pixels = pixels, .boxes = boxes, .local = try junction.collect(a, s) };
    const first = try tmp.alloc(u32, s.faces.len);
    const next = try tmp.alloc(u32, s.faces.len);
    const split = try tmp.alloc(u32, s.faces.len);
    first[0] = 0;
    split[0] = 0;
    var last: std.AutoHashMapUnmanaged(sub.RGB, u32) = .empty;
    for (s.faces[1..], 1..) |face, i| {
        const rgb = face.color.?;
        if (options.background) |bg| {
            if (std.mem.eql(u8, &rgb, &bg)) {
                first[i] = 0;
                split[i] = 0;
                continue;
            }
        }
        split[i] = @intCast(i);
        const previous = try last.fetchPut(tmp, rgb, @intCast(i));
        if (previous) |prev| {
            next[prev.value] = @intCast(i);
            first[i] = first[prev.value];
        } else first[i] = @intCast(i);
    }
    const parent = try tmp.dupe(u32, first);
    var candidates: std.ArrayList(Candidate) = .empty;
    try candidates.append(tmp, try scene.evaluate(a, scratch, split));
    var complete = true;
    while (!std.mem.eql(u32, parent, split)) {
        if (candidates.items.len == options.budget) {
            complete = false;
            break;
        }
        try candidates.append(tmp, try scene.evaluate(a, scratch, parent));
        if (!advance(parent, first, next)) break;
    }
    const ranked = try a.alloc(usize, candidates.items.len);
    for (ranked, 0..) |*id, i| id.* = i;
    std.mem.sort(usize, ranked, candidates.items, less);
    const owned = try a.dupe(Candidate, candidates.items);
    return .{ .arena = arena, .candidates = owned, .ranked = ranked, .junctions = scene.local, .complete = complete };
}

fn line(a: Allocator, str: []const u8, options: Options) !Search {
    var buf: [96]u8 = undefined;
    for (str, 0..) |c, i| @memset(buf[3 * i ..][0..3], c);
    var s = try sub.trace(a, a, .{ .data = &buf, .width = str.len, .height = 1, .stride = 3 * str.len });
    defer s.deinit();
    return infer(a, a, s, options);
}

test "same color across a bar remains ambiguous" {
    const a = std.testing.allocator;
    var r = try line(a, "ABA", .{});
    defer r.deinit();
    const p = try r.compare(a, 1, 3);
    try std.testing.expect(r.complete and p.feasible == 2 and p.same and p.after and p.before);
    try std.testing.expectEqual(1000, r.candidates[1].score(2, 1).hull);
}

test "restricted growth matches Bell products without duplicates" {
    const a = std.testing.allocator;
    // Four A faces, three B faces and one C: B4 * B3 * B1 = 75.
    var r = try line(a, "ABABABAC", .{ .budget = 75 });
    defer r.deinit();
    try std.testing.expect(r.complete);
    try std.testing.expectEqual(75, r.candidates.len);
    for (r.candidates, 0..) |c, i| {
        for (r.candidates[0..i]) |old| try std.testing.expect(!std.mem.eql(u32, old.objects, c.objects));
        for (c.objects[1..], 1..) |x, j| for (1..j) |k| {
            if (x == c.objects[k]) try std.testing.expect("ABABABAC"[k - 1] == "ABABABAC"[j - 1]);
        };
    }
    var short = try line(a, "ABABABAC", .{ .budget = 74 });
    defer short.deinit();
    try std.testing.expect(!short.complete);
    for (short.candidates, 0..) |c, i| try std.testing.expectEqualSlices(u32, r.candidates[i].objects, c.objects);
    try std.testing.expectError(error.InvalidBudget, line(a, "ABA", .{ .budget = 1 }));
}

test "known background prevents a bridge and is excluded from comparisons" {
    const a = std.testing.allocator;
    var r = try line(a, "A.A", .{ .background = @splat('.') });
    defer r.deinit();
    try std.testing.expectEqual(1, r.candidates[1].contradicted);
    try std.testing.expect(r.candidates[1].visible_only);
    const p = try r.compare(a, 1, 3);
    try std.testing.expect(!p.same and p.before and p.after);
    try std.testing.expectError(error.InvalidFace, r.compare(a, 1, 2));
}

test "unstable junctions abstain and a witnessed cycle falls back to pieces" {
    const a = std.testing.allocator;
    var r = try line(a, "ABAB", .{});
    defer r.deinit();
    try std.testing.expectEqual(0, r.junctions.len);
    try std.testing.expect(r.candidates[1].outcome == .cycle and r.candidates[1].visible_only);
    try std.testing.expectEqual(2, r.candidates[1].overlaps.len);
}

test "a cycle of soft preferences leaves the hard graph alone" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dag = try order.Graph.init(a, a, &.{ 0, 1, 2, 3 }, &.{});
    try std.testing.expect(try conflicts(a, dag, &.{
        .{ .lo = 1, .hi = 2, .score = .{ .junction = 500 } },
        .{ .lo = 2, .hi = 3, .score = .{ .junction = 500 } },
        .{ .lo = 1, .hi = 3, .score = .{ .junction = -500 } },
    }));
    try std.testing.expect(!try dag.forcedBefore(a, 1, 2));
}

fn trial(a: Allocator) !void {
    var r = try line(a, "ABAC", .{});
    defer r.deinit();
    _ = try r.compare(a, 1, 3);
}

test "all allocation failure paths clean up" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, trial, .{});
}

test "budget exhaustion cannot certify even a unanimous explored comparison" {
    const p = Possibilities{ .complete = false, .feasible = 2, .before = true };
    try std.testing.expect(!p.forcedBefore());
    const a = std.testing.allocator;
    var r = try line(a, "ABABABA", .{ .budget = 2 });
    defer r.deinit();
    try std.testing.expect(!r.complete);
    try std.testing.expect(!(try r.compare(a, 1, 2)).complete);
}
