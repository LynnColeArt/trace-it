//! A rectilinear planar subdivision with the incident face on the right.
//! Coordinates are pixel corners, x rightwards and y downwards.
const std = @import("std");
const raster = @import("raster.zig");
const Allocator = std.mem.Allocator;
const none = std.math.maxInt(u32);

pub const Image = raster.Image;
pub const RGB = raster.RGB;
pub const Vertex = struct { x: u32, y: u32 };
pub const HalfEdge = struct {
    origin: u32,
    face: u32,
    next: u32,
};
pub const Face = struct {
    /// Only face zero (the unbounded exterior) has no color.
    color: ?RGB = null,
    first_walk: ?u32 = null,
};
pub const Walk = struct {
    start: u32,
    next: ?u32,
    /// Pixel units. Positive for outer contours, negative for holes and exterior.
    area: i64,
};

/// The two orientations of a side occupy consecutive slots.
pub fn twin(edge: u32) u32 {
    return edge ^ 1;
}

pub const Subdivision = struct {
    arena: std.heap.ArenaAllocator,
    width: usize,
    height: usize,
    vertices: []const Vertex,
    edges: []const HalfEdge,
    faces: []const Face,
    walks: []const Walk,

    /// Upward half-edges seed the run immediately east of each vertical side.
    pub fn faceMap(self: Subdivision, a: Allocator) ![]u32 {
        const pixels = try a.alloc(u32, self.width * self.height);
        @memset(pixels, 0);
        for (self.edges, 0..) |e, i| {
            const p = self.vertices[e.origin];
            const q = self.vertices[self.edges[twin(@intCast(i))].origin];
            if (q.y < p.y and p.x < self.width) pixels[q.y * self.width + p.x] = e.face;
        }
        for (pixels, 0..) |*v, i| {
            if (v.* == 0) v.* = pixels[i - 1];
        }
        return pixels;
    }

    pub fn deinit(self: *Subdivision) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

const Builder = struct {
    vertices: []Vertex,
    edges: []HalfEdge,
    vertex_count: u32 = 0,
    edge_count: u32 = 0,

    fn side(b: *Builder, right: u32, left: u32) u32 {
        if (right == left) return none;
        const id = b.edge_count;
        b.edge_count += 2;
        b.edges[id] = .{ .origin = undefined, .next = undefined, .face = right };
        b.edges[twin(id)] = .{ .origin = undefined, .next = undefined, .face = left };
        return id;
    }

    // In clockwise order, each incoming twin leaves by the preceding ray.
    // This local rotation also handles T-junctions and diagonal pinches.
    fn link(b: *Builder, x: usize, y: usize, rays: [4]u32) void {
        const v = b.vertex_count;
        b.vertex_count += 1;
        b.vertices[v] = .{ .x = @intCast(x), .y = @intCast(y) };
        var prev: u32 = none;
        for (rays) |e| {
            if (e != none) prev = e;
        }
        for (rays) |e| {
            if (e == none) continue;
            b.edges[e].origin = v;
            b.edges[twin(e)].next = prev;
            std.debug.assert(b.edges[twin(e)].face == b.edges[prev].face);
            prev = e;
        }
    }
};

const Size = struct { vertices: usize = 0, edges: usize = 0 };

/// Count first so a large checkerboard never needs to grow a persistent edge
/// buffer. During emission only one row of unfinished vertical sides is live.
fn sweep(labels: raster.Labels, width: usize, rows: []u32, north: []u32, builder: ?*Builder) Size {
    var above = rows[0 .. width + 2];
    var below = rows[width + 2 ..];
    @memset(rows, 0);
    @memset(north, none);
    var size: Size = .{};
    for (0..labels.rows.len) |y| {
        if (y + 1 < labels.rows.len) labels.expand(y, below[1 .. width + 1]) else @memset(below, 0);
        var west: u32 = none;
        for (0..width + 1) |x| {
            const nw = above[x];
            const ne = above[x + 1];
            const sw = below[x];
            const se = below[x + 1];
            if (nw == ne and nw == sw and nw == se) continue;
            if (builder) |b| {
                const east = b.side(se, ne);
                const south = b.side(sw, se);
                b.link(x, y, .{ east, south, west, north[x] });
                west = if (east == none) none else twin(east);
                north[x] = if (south == none) none else twin(south);
            } else {
                size.vertices += 1;
                if (se != ne) size.edges += 2;
                if (sw != se) size.edges += 2;
            }
        }
        std.mem.swap([]u32, &above, &below);
    }
    return size;
}

fn collect(a: Allocator, tmp: Allocator, b: Builder, faces: []Face) ![]const Walk {
    const seen = try tmp.alloc(bool, b.edges.len);
    @memset(seen, false);
    var walks: std.ArrayList(Walk) = .empty;
    for (b.edges, 0..) |edge, id| {
        if (seen[id]) continue;
        const start: u32 = @intCast(id);
        var e = start;
        var area: i64 = 0;
        while (true) {
            std.debug.assert(!seen[e]);
            seen[e] = true;
            const p = b.vertices[b.edges[e].origin];
            e = b.edges[e].next;
            const q = b.vertices[b.edges[e].origin];
            // Integral of x dy along the closed axis-aligned walk.
            area += @as(i64, p.x) * (@as(i64, q.y) - p.y);
            if (e == start) break;
        }
        const face = &faces[edge.face];
        try walks.append(tmp, .{ .start = start, .area = area, .next = face.first_walk });
        face.first_walk = @intCast(walks.items.len - 1);
    }
    return a.dupe(Walk, walks.items);
}

/// All colors, including black and the frame's color, are ordinary ink.
/// The returned subdivision borrows neither the bitmap nor scratch storage.
pub fn trace(persistent: Allocator, scratch: Allocator, im: Image) !Subdivision {
    return build(persistent, scratch, im, null);
}

/// Segment by packed RGB indices, then assign display colors. Distinct
/// models may share the same display color without losing their boundary.
pub fn traceIndexed(persistent: Allocator, scratch: Allocator, im: Image, colors: []const RGB) !Subdivision {
    return build(persistent, scratch, im, colors);
}

fn build(persistent: Allocator, scratch: Allocator, im: Image, colors: ?[]const RGB) !Subdivision {
    var work = std.heap.ArenaAllocator.init(scratch);
    defer work.deinit();
    const tmp = work.allocator();
    const labels = try raster.segment(tmp, im);
    const rows = try tmp.alloc(u32, 2 * (im.width + 2));
    const north = try tmp.alloc(u32, im.width + 1);
    const size = sweep(labels, im.width, rows, north, null);

    var arena = std.heap.ArenaAllocator.init(persistent);
    errdefer arena.deinit();
    const a = arena.allocator();
    const faces = try a.alloc(Face, labels.count + 1);
    @memset(faces, .{});
    for (labels.runs) |run| {
        if (colors) |inks| {
            const id = std.mem.readInt(u24, &run.color, .big);
            if (id >= inks.len) return error.InvalidIndex;
            faces[run.face].color = inks[id];
        } else faces[run.face].color = run.color;
    }
    var b = Builder{ .vertices = try a.alloc(Vertex, size.vertices), .edges = try a.alloc(HalfEdge, size.edges) };
    _ = sweep(labels, im.width, rows, north, &b);
    std.debug.assert(b.vertex_count == size.vertices and b.edge_count == size.edges);
    const walks = try collect(a, tmp, b, faces);
    return .{ .arena = arena, .width = im.width, .height = im.height, .vertices = b.vertices, .edges = b.edges, .faces = faces, .walks = walks };
}

test "single pixel and exterior have opposite unit area" {
    const a = std.testing.allocator;
    var s = try trace(a, a, .{ .data = &.{ 0, 0, 0 }, .width = 1, .height = 1, .stride = 3 });
    defer s.deinit();
    try std.testing.expectEqual(4, s.vertices.len);
    try std.testing.expectEqual(8, s.edges.len);
    try std.testing.expectEqual(-1, s.walks[s.faces[0].first_walk.?].area);
    try std.testing.expectEqual(1, s.walks[s.faces[1].first_walk.?].area);
}

test "reject empty dimensions, short rows and overflowing extents" {
    const a = std.testing.allocator;
    var im = Image{ .data = &.{ 1, 2, 3 }, .width = 0, .height = 1, .stride = 3 };
    try std.testing.expectError(error.InvalidDimensions, trace(a, a, im));
    im.width = 1;
    im.height = 0;
    try std.testing.expectError(error.InvalidDimensions, trace(a, a, im));
    im.height = 1;
    im.stride = 2;
    try std.testing.expectError(error.InvalidStride, trace(a, a, im));
    im.stride = std.math.maxInt(usize);
    im.height = 2;
    try std.testing.expectError(error.ShortBuffer, trace(a, a, im));
    im.height = std.math.maxInt(usize);
    try std.testing.expectError(error.InvalidDimensions, trace(a, a, im));
}

fn allocationTrial(a: Allocator) !void {
    var data = [_]u8{ 1, 2, 3, 3, 2, 1, 0, 3, 2, 1, 1, 2, 3 };
    var s = try trace(a, a, .{ .data = &data, .width = 2, .height = 2, .stride = 7 });
    defer s.deinit();
    @memset(&data, 0);
    try std.testing.expectEqual(5, s.faces.len);
    try std.testing.expectEqual(RGB{ 1, 2, 3 }, s.faces[1].color.?);
}

test "subdivision owns its colors and cleans up partial allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
}
