//! Owned, editable objects. Only a selected feasible grouping can add pixels.
const std = @import("std");
const sub = @import("subdivision.zig");
const grouping = @import("grouping.zig");
const order = @import("order.zig");
const completion = @import("completion.zig");
const Allocator = std.mem.Allocator;
pub const Method = completion.Method;
pub const Options = struct {
    candidate: usize = 0,
    method: Method = .visible,
};

pub const Arc = struct {
    from: sub.Vertex,
    to: sub.Vertex,
    /// Zero for observed ink. Otherwise the covering object in the input.
    hidden_by: u32,
    close: bool = false,
};

pub const Object = struct {
    id: u32,
    color: sub.RGB,
    faces: []const u32,
    visible: []const usize,
    inferred: []const usize = &.{},
    arcs: []const Arc = &.{},
    status: enum { visible, complete, unsupported, rejected } = .visible,
};

pub const Edit = union(enum) {
    none,
    remove: u32,
    move: struct { id: u32, dx: i32, dy: i32 },

    pub fn validate(edit: Edit, n: usize) !void {
        const id = switch (edit) {
            .none => return,
            .remove => |id| id,
            .move => |m| m.id,
        };
        if (id == 0 or id > n) return error.InvalidObject;
    }
};

pub const Scene = struct {
    arena: std.heap.ArenaAllocator,
    width: usize,
    height: usize,
    background: ?sub.RGB,
    objects: []const Object,
    front_to_back: []const usize,
    /// Evidence refers to the requested hypothesis, even on fallback.
    evidence: []const order.Edge,
    selected_map: []const u32,
    search_complete: bool,
    fallback: enum { none, background, cycle, preferences },
    options: Options,

    pub fn deinit(self: *Scene) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Render object IDs. Zero means declared backdrop, or transparency
    /// when no background was supplied. Coordinates are clipped to the frame.
    pub fn render(self: Scene, out: []u32, edit: Edit) !void {
        if (out.len != self.width * self.height) return error.InvalidLength;
        try edit.validate(self.objects.len);
        @memset(out, 0);
        var i = self.front_to_back.len;
        while (i != 0) {
            i -= 1;
            const obj = self.objects[self.front_to_back[i] - 1];
            if (edit == .remove and edit.remove == obj.id) continue;
            const move = edit == .move and edit.move.id == obj.id;
            for ([_][]const usize{ obj.visible, obj.inferred }) |pixels| for (pixels) |p| {
                if (!move) {
                    out[p] = obj.id;
                    continue;
                }
                const x = @as(i64, @intCast(p % self.width)) + edit.move.dx;
                const y = @as(i64, @intCast(p / self.width)) + edit.move.dy;
                if (x >= 0 and y >= 0 and x < self.width and y < self.height)
                    out[@as(usize, @intCast(y)) * self.width + @as(usize, @intCast(x))] = obj.id;
            };
        }
    }
};

const Outline = struct {
    arcs: std.ArrayList(Arc) = .empty,
    owners: []const u32,
    width: usize,
    id: u32,

    fn face(o: *Outline, tmp: Allocator, s: sub.Subdivision, f: sub.Face, x0: u32, y0: u32) !void {
        var walk = f.first_walk;
        while (walk) |index| {
            const loop = s.walks[index];
            const base = o.arcs.items.len;
            var e = loop.start;
            while (true) {
                var p = s.vertices[s.edges[e].origin];
                e = s.edges[e].next;
                var q = s.vertices[s.edges[e].origin];
                p.x += x0;
                p.y += y0;
                q.x += x0;
                q.y += y0;
                // Every bounded face is on the right of its oriented sides.
                const x = @min(p.x, q.x) - @as(u32, @intFromBool(q.y > p.y));
                const y = @min(p.y, q.y) - @as(u32, @intFromBool(q.x < p.x));
                const owner = o.owners[y * o.width + x];
                const by = if (owner == o.id) 0 else owner;
                const prev = if (o.arcs.items.len > base) &o.arcs.items[o.arcs.items.len - 1] else null;
                if (prev != null and prev.?.hidden_by == by and (prev.?.from.x == q.x or prev.?.from.y == q.y)) {
                    prev.?.to = q;
                } else try o.arcs.append(tmp, .{ .from = p, .to = q, .hidden_by = by });
                if (e == loop.start) break;
            }
            o.arcs.items[o.arcs.items.len - 1].close = true;
            walk = loop.next;
        }
    }

    fn completed(o: *Outline, tmp: Allocator, arcs_allocator: Allocator, obj: Object) !void {
        var xmin: usize = o.width;
        var ymin: usize = std.math.maxInt(usize);
        var xmax: usize = 0;
        var ymax: usize = 0;
        const parts = [_][]const usize{ obj.visible, obj.inferred };
        for (parts) |pixels| for (pixels) |i| {
            xmin = @min(xmin, i % o.width);
            ymin = @min(ymin, i / o.width);
            xmax = @max(xmax, i % o.width);
            ymax = @max(ymax, i / o.width);
        };
        const w = xmax - xmin + 1;
        const h = ymax - ymin + 1;
        const mask = try tmp.alloc(sub.RGB, w * h);
        @memset(mask, .{ 0, 0, 0 });
        for (parts) |pixels| for (pixels) |i| {
            mask[(i / o.width - ymin) * w + (i % o.width - xmin)] = .{ 255, 255, 255 };
        };
        var local = try sub.trace(tmp, tmp, .{ .data = std.mem.sliceAsBytes(mask), .width = w, .height = h, .stride = 3 * w });
        defer local.deinit();
        for (local.faces[1..]) |f| {
            if (f.color.?[0] == 255) try o.face(arcs_allocator, local, f, @intCast(xmin), @intCast(ymin));
        }
    }
};

/// Counting-sort indices by foreground ID. Slot zero is omitted.
const Index = struct {
    items: []usize,
    offsets: []usize,

    fn init(a: Allocator, ids: []const u32, n: usize) !Index {
        const offsets = try a.alloc(usize, n + 1);
        @memset(offsets, 0);
        for (ids) |id| offsets[id] += 1;
        offsets[0] = 0;
        for (1..n + 1) |i| offsets[i] += offsets[i - 1];
        const cursor = try a.dupe(usize, offsets);
        const items = try a.alloc(usize, offsets[n]);
        for (ids, 0..) |id, i| {
            if (id == 0) continue;
            items[cursor[id - 1]] = i;
            cursor[id - 1] += 1;
        }
        return .{ .items = items, .offsets = offsets };
    }
    fn get(idx: Index, id: usize) []const usize {
        return idx.items[idx.offsets[id - 1]..idx.offsets[id]];
    }
};

fn complete(a: Allocator, tmp: Allocator, obj: *Object, s: sub.Subdivision, owners: []const u32, allowed: []const u32, method: Method) !void {
    const proposal = try completion.propose(tmp, .{ .width = s.width, .height = s.height, .pixels = obj.visible }, method);
    switch (proposal) {
        .invalid => obj.status = .rejected,
        .unsupported => obj.status = .unsupported,
        .added => |pixels| {
            if (pixels.len == 0) return;
            for (pixels) |i| {
                if (owners[i] == 0 or allowed[owners[i]] != obj.id) {
                    obj.status = .rejected;
                    return;
                }
            }
            obj.inferred = try a.dupe(usize, pixels);
            obj.status = .complete;
        },
    }
}

/// The supplied search must have been computed from this subdivision.
pub fn build(persistent: Allocator, scratch: Allocator, s: sub.Subdivision, search: grouping.Search, options: Options) !Scene {
    if (options.candidate >= search.candidates.len) return error.InvalidCandidate;
    const c = search.candidates[options.candidate];
    if (c.objects.len != s.faces.len) return error.InvalidCandidate;
    const chosen = if (c.visible_only) search.candidates[0] else c;
    const n = chosen.object_count;
    var arena = std.heap.ArenaAllocator.init(persistent);
    errdefer arena.deinit();
    const a = arena.allocator();
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    const objects = try a.alloc(Object, n);
    const stack = try a.alloc(usize, n);
    if (!c.visible_only) try c.outcome.dag.frontToBack(tmp, stack) else {
        for (stack, 1..) |*v, id| v.* = id;
    }
    const edges: []const order.Edge = switch (c.outcome) {
        .dag => |g| g.edges,
        .cycle => |path| path,
        .background => |e| try tmp.dupe(order.Edge, &.{e}),
    };
    const evidence = try a.dupe(order.Edge, edges);
    const selected = try a.dupe(u32, c.objects);
    const owners = try s.faceMap(tmp);
    for (owners) |*v| v.* = chosen.objects[v.*];
    var background: ?sub.RGB = null;
    for (s.faces[1..], 1..) |face, f| {
        if (chosen.objects[f] == 0) background = face.color.?;
    }
    const faces = try Index.init(tmp, chosen.objects, n);
    const samples = try Index.init(tmp, owners, n);
    const visible = try a.dupe(usize, samples.items);
    const rear = try tmp.alloc(u32, if (c.visible_only) 0 else edges.len);
    for (rear, 0..) |*v, i| v.* = @intCast(edges[i].rear);
    const incoming = try Index.init(tmp, rear, n);
    const allowed = try tmp.alloc(u32, n + 1);
    @memset(allowed, 0);
    // Reuse the walk buffer across faces, including highly fragmented inputs.
    var outline = Outline{ .owners = owners, .width = s.width, .id = 0 };
    for (objects, 1..) |*obj, id| {
        var local = std.heap.ArenaAllocator.init(scratch);
        defer local.deinit();
        const t = local.allocator();
        const group = faces.get(id);
        const source = try a.alloc(u32, group.len);
        for (source, group) |*f, v| f.* = @intCast(v);
        obj.* = .{ .id = @intCast(id), .faces = source, .color = s.faces[group[0]].color.?, .visible = visible[samples.offsets[id - 1]..samples.offsets[id]] };
        const covers = incoming.get(id);
        if (options.method != .visible and covers.len > 0) {
            for (covers) |i| allowed[edges[i].front] = @intCast(id);
            try complete(a, t, obj, s, owners, allowed, options.method);
        }
        outline.id = obj.id;
        outline.arcs.clearRetainingCapacity();
        if (obj.inferred.len == 0) {
            for (group) |face| try outline.face(tmp, s, s.faces[face], 0, 0);
        } else try outline.completed(t, tmp, obj.*);
        obj.arcs = try a.dupe(Arc, outline.arcs.items);
    }
    var result = Scene{
        .arena = arena,
        .width = s.width,
        .height = s.height,
        .background = background,
        .objects = objects,
        .front_to_back = stack,
        .evidence = evidence,
        .selected_map = selected,
        .search_complete = search.complete,
        .options = options,
        .fallback = switch (c.outcome) {
            .cycle => .cycle,
            .background => .background,
            .dag => if (c.visible_only) .preferences else .none,
        },
    };
    const check = try tmp.alloc(u32, owners.len);
    try result.render(check, .none);
    if (!std.mem.eql(u32, owners, check)) return error.VisibilityMismatch;
    return result;
}

fn line(a: Allocator, text: []const u8, method: Method) !Scene {
    var pixels: [32]sub.RGB = undefined;
    for (text, 0..) |v, i| pixels[i] = @splat(v);
    var s = try sub.trace(a, a, .{ .width = text.len, .height = 1, .stride = text.len * 3, .data = std.mem.sliceAsBytes(pixels[0..text.len]) });
    defer s.deinit();
    var search = try grouping.infer(a, a, s, .{ .background = @splat('.') });
    defer search.deinit();
    return build(a, a, s, search, .{ .candidate = @min(1, search.candidates.len - 1), .method = method });
}

test "edit a one-pixel-high completed object after releasing the input" {
    const a = std.testing.allocator;
    for (std.enums.values(Method)) |method| {
        var result = try line(a, ".AAABBAAA.", method);
        defer result.deinit();
        try std.testing.expectEqual(2, result.objects.len);
        try std.testing.expectEqual(2, result.front_to_back[0]);
        try std.testing.expectEqual(1, result.evidence.len);
        var out: [10]u32 = undefined;
        try result.render(&out, .{ .remove = 2 });
        const expected: u32 = if (method == .visible) 0 else 1;
        try std.testing.expectEqual([_]u32{ 0, 1, 1, 1, expected, expected, 1, 1, 1, 0 }, out);
        try result.render(&out, .{ .move = .{ .id = 2, .dx = 5, .dy = 0 } });
        try std.testing.expectEqual([_]u32{ 0, 1, 1, 1, expected, expected, 1, 1, 1, 2 }, out);
        try std.testing.expectError(error.InvalidObject, result.render(&out, .{ .remove = 0 }));
        if (method != .visible) {
            var hidden: usize = 0;
            for (result.objects[0].arcs) |arc| {
                if (arc.hidden_by == 2) hidden += 1;
            }
            try std.testing.expectEqual(2, hidden);
        }
    }
}

test "background contradictions and cycles keep original visible pieces" {
    const a = std.testing.allocator;
    var gap = try line(a, "A.A", .convex);
    defer gap.deinit();
    try std.testing.expect(gap.fallback == .background and gap.objects.len == 2);
    var weave = try line(a, "ABAB", .tangent);
    defer weave.deinit();
    try std.testing.expect(weave.fallback == .cycle and weave.objects.len == 4);
    for (weave.objects) |o| try std.testing.expectEqual(0, o.inferred.len);
    var blank = try line(a, "...", .convex);
    defer blank.deinit();
    try std.testing.expectEqual(0, blank.objects.len);
}

fn allocationTrial(a: Allocator) !void {
    var result = try line(a, "AAABBAAA", .regularized);
    defer result.deinit();
}
test "completed scenes clean up partial allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
}

test "reject a tangent bridge extending onto background or an unrelated object" {
    const a = std.testing.allocator;
    for ([_]u8{ '.', 'C' }) |top| {
        const pattern = ".........." ++
            "..ABBBBA.." ++
            ".AABBBBAA." ++
            "AAABBBBAAA";
        var pixels: [pattern.len]sub.RGB = undefined;
        for (pattern, 0..) |c, i| pixels[i] = @splat(if (i < 10) top else c);
        var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&pixels), .width = 10, .height = 4, .stride = 30 });
        defer s.deinit();
        var search = try grouping.infer(a, a, s, .{ .background = @splat('.') });
        defer search.deinit();
        var result = try build(a, a, s, search, .{ .candidate = 1, .method = .tangent });
        defer result.deinit();
        try std.testing.expect(result.fallback == .none);
        var rejected = false;
        for (result.objects) |obj| {
            if (obj.color[0] == 'A') rejected = obj.status == .rejected and obj.inferred.len == 0;
        }
        try std.testing.expect(rejected);
    }
}
