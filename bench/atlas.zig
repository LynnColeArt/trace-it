const std = @import("std");
const grid = @import("grid.zig");
const oracle = @import("oracle.zig");
const paint = @import("paint.zig");

pub fn orderBit(index: usize) u8 {
    return @as(u8, 1) << @intCast(index);
}

/// Bit i identifies the i-th lexicographic front-to-back permutation.
/// A zero byte is meaningful only for IDs containing all object labels.
pub fn Atlas(comptime G: type) type {
    return struct {
        orders: [G.count]u8 = @splat(0),

        pub fn init() @This() {
            const family = oracle.Family(G).init();
            var table: @This() = .{};
            var shapes: G.Labels = undefined;
            table.enumerate(family.slice(), &shapes, 0);
            return table;
        }

        fn enumerate(self: *@This(), masks: []const grid.Mask, shapes: *G.Labels, depth: usize) void {
            if (depth < shapes.len) {
                for (masks) |m| {
                    shapes[depth] = m;
                    self.enumerate(masks, shapes, depth + 1);
                }
                return;
            }
            for (0..G.orders.len) |i| {
                const labels = paint.visible(G, shapes.*, i);
                if (G.eligible(labels)) self.orders[G.encode(labels)] |= orderBit(i);
            }
        }

        pub fn report(self: *const @This(), out: *std.Io.Writer, csv: bool) !void {
            var counts: [G.orders.len + 1]usize = @splat(0);
            var eligible: usize = 0;
            for (self.orders, 0..) |bits, id| {
                if (!G.eligible(G.decode(id))) continue;
                eligible += 1;
                counts[@popCount(bits)] += 1;
                if (csv) try out.print("{d}x{d},{d},{d}\n", .{ G.width, G.height, id, bits });
            }
            if (csv) return;
            try out.print("{d}x{d}: {d} convex masks, {d} eligible images\n", .{ G.width, G.height, oracle.Family(G).init().len, eligible });
            for (counts, 0..) |count, i| try out.print("  {d} feasible orders: {d}\n", .{ i, count });
        }
    };
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const csv = args.len == 2 and std.mem.eql(u8, args[1], "--csv");
    if (args.len != 1 and !csv) {
        std.debug.print("usage: zig build atlas -- [--csv]\n", .{});
        return error.InvalidArguments;
    }
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    if (csv) try out.writeAll("grid,id,orders\n");
    inline for (.{ grid.square, grid.tall }) |G| {
        const table = Atlas(G).init();
        try table.report(out, csv);
    }
    try out.flush();
}

test "one-row observations distinguish forced, ambiguous and impossible cases" {
    const G = grid.Grid(3, 1, 2);
    const row = Atlas(G).init();
    try std.testing.expectEqual(2, row.orders[G.encode(.{ 5, 2 })]); // ABA
    try std.testing.expectEqual(1, row.orders[G.encode(.{ 2, 5 })]); // BAB
    try std.testing.expectEqual(3, row.orders[G.encode(.{ 1, 6 })]); // ABB
    const H = grid.Grid(4, 1, 2);
    const longer = Atlas(H).init();
    try std.testing.expectEqual(0, longer.orders[H.encode(.{ 5, 8 })]); // A.AB
    try std.testing.expectEqual(0, longer.orders[H.encode(.{ 5, 10 })]); // ABAB
}

// Check every observation by asking which samples all admissible extensions
// must cover. This runs in the opposite direction to the forward compositor.
test "every order bit agrees with mandatory coverage" {
    inline for (.{ grid.square, grid.tall }) |G| {
        const family = oracle.Family(G).init();
        var required: [G.masks]grid.Mask = @splat(G.full);
        for (&required, 0..) |*r, v| {
            for (family.slice()) |m| {
                if (v & m == v) r.* &= m;
            }
        }
        const table = Atlas(G).init();
        var counts: [7]usize = @splat(0);
        var a_only: usize = 0;
        for (table.orders, 0..) |bits, id| {
            const labels = G.decode(id);
            if (!G.eligible(labels)) {
                try std.testing.expectEqual(0, bits);
                continue;
            }
            var expected: u8 = 0;
            for (G.orders, 0..) |order, i| {
                var allowed: grid.Mask = 0;
                for (order) |name| {
                    const v = labels[name - 'A'];
                    allowed |= v;
                    if (required[v] & ~allowed != 0) break;
                } else expected |= orderBit(i);
            }
            if (bits != expected) std.debug.print("grid {d}x{d} id {d}\n", .{ G.width, G.height, id });
            try std.testing.expectEqual(expected, bits);
            counts[@popCount(bits)] += 1;
            if (bits == 1) a_only += 1;
        }
        if (G == grid.square) {
            try std.testing.expectEqual(2371, a_only);
            try std.testing.expectEqual([_]usize{ 8610, 4742, 5308, 0, 0, 0, 0 }, counts);
        } else try std.testing.expectEqual([_]usize{ 108, 12, 12, 384, 0, 0, 1584 }, counts);
    }
}
