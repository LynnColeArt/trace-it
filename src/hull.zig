//! Pixel centers on the doubled lattice. Nonnegative i32 coordinates keep
//! each difference within i32 and |det| <= 2*(2^31-1)^2 < 2^63.
const std = @import("std");

pub const Point = struct {
    x: i32,
    y: i32,

    pub fn center(x: usize, y: usize) Point {
        return .{ .x = @intCast(2 * x + 1), .y = @intCast(2 * y + 1) };
    }
};

fn orient(a: Point, b: Point, c: Point) i64 {
    return @as(i64, b.x - a.x) * (c.y - a.y) - @as(i64, b.y - a.y) * (c.x - a.x);
}

fn append(buf: []Point, n: *usize, base: usize, p: Point) void {
    while (n.* >= base + 2 and orient(buf[n.* - 2], buf[n.* - 1], p) <= 0) n.* -= 1;
    buf[n.*] = p;
    n.* += 1;
}

/// Monotone chain on unique row-major points, using y as the primary axis.
/// The reverse chain starts at the final vertex of the forward chain.
pub fn build(points: []const Point, buf: []Point) []const Point {
    std.debug.assert(points.len > 0 and buf.len > points.len);
    if (points.len == 1) return points;
    var n: usize = 0;
    for (points) |p| append(buf, &n, 0, p);
    const base = n - 1;
    var i = points.len - 1;
    while (i > 0) {
        i -= 1;
        append(buf, &n, base, points[i]);
    }
    return buf[0 .. n - 1];
}

/// Closed containment. The caller has already clipped to the bounding box.
pub fn covers(poly: []const Point, p: Point) bool {
    var a = poly[poly.len - 1];
    for (poly) |b| {
        if (orient(a, b, p) < 0) return false;
        a = b;
    }
    return true;
}

test "row-major chain retains corners, discards collinear interior points" {
    const c = Point.center;
    const points = [_]Point{ c(0, 0), c(1, 0), c(2, 0), c(0, 1), c(1, 1), c(0, 2) };
    var buf: [points.len + 1]Point = undefined;
    const tri = build(&points, &buf);
    try std.testing.expectEqual(3, tri.len);
    try std.testing.expect(covers(tri, c(1, 1)));
    try std.testing.expect(!covers(tri, c(2, 1)));
    const line = build(points[0..3], &buf);
    try std.testing.expectEqual(2, line.len);
    try std.testing.expect(covers(line, c(1, 0)));
    try std.testing.expectEqual(1, build(points[0..1], &buf).len);
}

test "largest supported center coordinates" {
    const c = Point.center;
    const m = (1 << 30) - 1;
    try std.testing.expect(orient(c(0, 0), c(m, 0), c(0, m)) > 0);
}
