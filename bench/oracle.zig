//! Enumerate every grid-convex mask without computing a convex hull.
const std = @import("std");
const grid = @import("grid.zig");

pub fn Family(comptime G: type) type {
    return struct {
        items: [G.masks]grid.Mask = undefined,
        len: usize = 0,

        pub fn slice(self: *const @This()) []const grid.Mask {
            return self.items[0..self.len];
        }

        pub fn init() @This() {
            var family: @This() = .{};
            var seen = [_]bool{false} ** G.masks;
            seen[0] = true; // Every object has a visible sample.
            seen[G.full] = true;
            family.items[0] = G.full;
            family.len = 1;

            // Perpendiculars to all possible grid segments lie in this box.
            // The tightest offset of a supporting line touches a grid point.
            for (0..5) |x| for (0..5) |y| {
                if (x == 2 and y == 2) continue;
                const a: i32 = @as(i32, @intCast(x)) - 2;
                const b: i32 = @as(i32, @intCast(y)) - 2;
                var dots: [G.size]i32 = undefined;
                for (&dots, 0..) |*d, i| {
                    d.* = a * @as(i32, @intCast(i % G.width)) + b * @as(i32, @intCast(i / G.width));
                }
                for (dots) |limit| {
                    var plane: grid.Mask = 0;
                    for (dots, 0..) |d, i| {
                        if (d <= limit) plane |= grid.bit(i);
                    }
                    // The slice captures the old length. Intersecting a second
                    // time with this same plane would yield nothing new.
                    for (family.slice()) |mask| {
                        const cut = mask & plane;
                        if (seen[cut]) continue;
                        seen[cut] = true;
                        family.items[family.len] = cut;
                        family.len += 1;
                    }
                }
            };
            return family;
        }
    };
}

test "convex families include points and diagonals but exclude gaps" {
    const square = Family(grid.square).init();
    try std.testing.expectEqual(213, square.len);
    try std.testing.expectEqual(48, Family(grid.tall).init().len);
    for (0..9) |i| try std.testing.expect(std.mem.indexOfScalar(grid.Mask, square.slice(), grid.bit(i)) != null);
    try std.testing.expect(std.mem.indexOfScalar(grid.Mask, square.slice(), 0x111) != null);
    try std.testing.expect(std.mem.indexOfScalar(grid.Mask, square.slice(), 0x101) == null);
}
test {
    _ = @import("paint.zig");
}
