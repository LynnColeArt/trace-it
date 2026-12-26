//! Optional bridge from trace-it boundaries to Relief's orthographic domain.
//! Masks store permissions. A zero forbids differentiation across a link.
const std = @import("std");
const sub = @import("trace_it").subdivision;
pub const geometry = @import("relief").geometry;
const Allocator = std.mem.Allocator;

pub const Cuts = struct {
    width: usize,
    height: usize,
    storage: []u8,
    allocator: Allocator,

    fn init(a: Allocator, w: usize, h: usize) !Cuts {
        if (w == 0 or h == 0) return error.InvalidDimensions;
        const n = try std.math.mul(usize, w, h);
        const data = try a.alloc(u8, try std.math.mul(usize, 2, n));
        @memset(data, 1);
        return .{ .width = w, .height = h, .storage = data, .allocator = a };
    }

    pub fn deinit(self: *Cuts) void {
        self.allocator.free(self.storage);
        self.* = undefined;
    }

    /// Borrows the masks until deinit. Relief handles the outer frame.
    pub fn domain(self: Cuts) geometry.Domain {
        const n = self.width * self.height;
        return .{
            .width = self.width,
            .height = self.height,
            .right = .{ .width = self.width, .height = self.height, .stride = self.width, .data = self.storage[0..n] },
            .down = .{ .width = self.width, .height = self.height, .stride = self.width, .data = self.storage[n..] },
        };
    }

    /// Treat every visible interior side as a proposed cut, once per twin pair.
    pub fn fromSubdivision(a: Allocator, s: *const sub.Subdivision) !Cuts {
        const w = s.width;
        const h = s.height;
        const cuts = try init(a, w, h);
        for (0..s.edges.len / 2) |i| {
            const p = s.vertices[s.edges[2 * i].origin];
            const q = s.vertices[s.edges[2 * i + 1].origin];
            if (p.x == q.x) {
                if (p.x != 0 and p.x < w) cuts.storage[@as(usize, @min(p.y, q.y)) * w + p.x - 1] = 0;
            } else if (p.y != 0 and p.y < h) {
                cuts.storage[w * h + (@as(usize, p.y) - 1) * w + @min(p.x, q.x)] = 0;
            }
        }
        return cuts;
    }

    /// Packed surface or visible object IDs. Zero is an ordinary label.
    pub fn fromLabels(a: Allocator, w: usize, h: usize, ids: []const u32) !Cuts {
        if (ids.len != try std.math.mul(usize, w, h)) return error.InvalidLength;
        const cuts = try init(a, w, h);
        for (ids, 0..) |id, i| {
            if (i % w + 1 < w and id != ids[i + 1]) cuts.storage[i] = 0;
            if (i + w < ids.len and id != ids[i + w]) cuts.storage[ids.len + i] = 0;
        }
        return cuts;
    }

    /// Assume a bound on absolute within-surface slope in calibrated units.
    /// A link exactly at the bound remains connected.
    pub fn fromHeights(a: Allocator, cam: geometry.Camera, z: geometry.Height, max_slope: f64) !Cuts {
        try cam.validate();
        try z.validate();
        if (!std.math.isFinite(max_slope) or max_slope < 0) return error.InvalidSlope;
        var cuts = try init(a, z.width, z.height);
        errdefer cuts.deinit();
        const n = z.width * z.height;
        for (0..z.height) |y| {
            const row = z.row(y);
            for (row, 0..) |v, x| {
                if (!std.math.isFinite(v)) return error.NonFinite;
                const i = y * z.width + x;
                if (x + 1 < z.width and @abs(row[x + 1] - v) / cam.pitch_x > max_slope) cuts.storage[i] = 0;
                if (y + 1 < z.height and @abs(z.row(y + 1)[x] - v) / cam.pitch_y > max_slope) cuts.storage[n + i] = 0;
            }
        }
        return cuts;
    }
};

test "shared sides agree with object IDs including holes and a frame contact" {
    const a = std.testing.allocator;
    const ids = [_]u32{ 0, 0, 0, 2, 0, 1, 0, 2, 0, 0, 0, 0 };
    var rgb: [ids.len]sub.RGB = undefined;
    for (&rgb, ids) |*c, id| c.* = @splat(@intCast(id));
    var s = try sub.trace(a, a, .{ .width = 4, .height = 3, .stride = 12, .data = std.mem.asBytes(&rgb) });
    var sides = try Cuts.fromSubdivision(a, &s);
    s.deinit();
    defer sides.deinit();
    var labels = try Cuts.fromLabels(a, 4, 3, &ids);
    defer labels.deinit();
    try std.testing.expectEqualSlices(u8, labels.storage, sides.storage);
    try std.testing.expect(sides.domain().next(5, .x) == null);
    try std.testing.expect(sides.domain().next(5, .y) == null);
    try std.testing.expectEqual(1, sides.domain().next(0, .x).?);
}

test "calibrated jumps skip padding and preserve equality at the bound" {
    const a = std.testing.allocator;
    const cam = geometry.Camera{ .pitch_x = 2, .pitch_y = 0.5 };
    var z = geometry.Height{ .width = 2, .height = 2, .stride = 3, .data = &.{ 0, 1, std.math.nan(f64), 0.5, 3 } };
    var c = try Cuts.fromHeights(a, cam, z, 0.5);
    defer c.deinit();
    try std.testing.expectEqual(1, c.domain().next(0, .x).?);
    try std.testing.expect(c.domain().next(0, .y) == null);
    try std.testing.expect(c.domain().next(2, .x) == null);
    try std.testing.expectError(error.InvalidSlope, Cuts.fromHeights(a, cam, z, -1));
    z.data = &.{ 0, 1, 0, 0, std.math.inf(f64) };
    try std.testing.expectError(error.NonFinite, Cuts.fromHeights(a, cam, z, 0.5));
    try std.testing.expectError(error.InvalidLength, Cuts.fromLabels(a, 2, 2, &.{1}));
    try std.testing.expectError(error.InvalidDimensions, Cuts.fromLabels(a, 0, 0, &.{}));
}
