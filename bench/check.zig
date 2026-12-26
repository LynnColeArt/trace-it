//! Compare the production graph to T0 without exposing production code to the oracle.
const std = @import("std");
const order = @import("trace_it").order;
const grid = @import("grid.zig");
const oracle = @import("oracle.zig");
const atlas = @import("atlas.zig");
const expect = std.testing.expect;

test {
    _ = @import("replay.zig");
    _ = @import("topology.zig");
    _ = @import("grouping.zig");
    _ = @import("partitions.zig");
    _ = @import("fit.zig");
    _ = @import("edits.zig");
    _ = @import("sampling.zig");
    _ = @import("appearance.zig");
}

fn verifyWitness(comptime G: type, labels: G.Labels, required: []const grid.Mask, edge: order.Edge) !void {
    try expect(edge.x < G.width and edge.y < G.height);
    try expect(edge.rear > 0 and edge.rear <= labels.len);
    try expect(edge.front <= labels.len and edge.front != edge.rear);
    var visible = G.full;
    if (edge.front == 0) {
        for (labels) |m| visible &= ~m;
    } else visible = labels[edge.front - 1];
    // Intersection over all reference extensions, independent of the hull code.
    const witnesses = visible & required[labels[edge.rear - 1]];
    try expect(witnesses != 0);
    try expect(@ctz(witnesses) == edge.y * G.width + edge.x);
}

fn check(comptime G: type, id: usize, expected: u8, required: []const grid.Mask) !void {
    errdefer std.debug.print("replay: zig build replay -- {d}x{d} {d}\n", .{ G.width, G.height, id });
    var storage: [16384]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    const a = fixed.allocator();
    const labels = G.decode(id);
    var data: [G.size]u32 = @splat(0);
    for (labels, 1..) |m, v| for (&data, 0..) |*p, i| {
        if (m & grid.bit(i) != 0) p.* = @intCast(v);
    };
    var result = try order.solve(a, a, .{ .data = &data, .width = G.width, .height = G.height, .stride = G.width, .objects = labels.len });
    defer result.deinit();
    var actual: u8 = 0;
    switch (result.outcome) {
        .background => |edge| {
            try expect(edge.front == 0);
            try verifyWitness(G, labels, required, edge);
        },
        .cycle => |edges| {
            try expect(edges.len >= 2 and edges.len <= labels.len);
            for (edges, 0..) |edge, i| {
                try verifyWitness(G, labels, required, edge);
                try expect(edge.rear == edges[(i + 1) % edges.len].front);
            }
        },
        .dag => |dag| {
            try expect(expected != 0);
            for (dag.edges) |edge| try verifyWitness(G, labels, required, edge);
            var sorted: [G.radix - 1]usize = undefined;
            try dag.frontToBack(a, &sorted);
            var valid_sort = false;
            for (G.orders, 0..) |perm, i| {
                var rank: [G.radix]usize = undefined;
                var matches = true;
                for (perm, 0..) |c, j| {
                    const v = c - 'A' + 1;
                    rank[v] = j;
                    matches = matches and sorted[j] == v;
                }
                if (matches and expected & atlas.orderBit(i) != 0) valid_sort = true;
                for (dag.edges) |e| {
                    if (rank[e.front] >= rank[e.rear]) break;
                } else actual |= atlas.orderBit(i);
            }
            try expect(valid_sort);
            for (1..G.radix) |u| for (1..G.radix) |v| {
                if (u == v) continue;
                var forced = true;
                for (G.orders, 0..) |perm, i| {
                    if (expected & atlas.orderBit(i) == 0) continue;
                    for (perm) |c| {
                        if (c - 'A' + 1 == u) break;
                        if (c - 'A' + 1 == v) forced = false;
                    }
                }
                try expect(forced == try dag.forcedBefore(a, u, v));
            };
        },
    }
    try std.testing.expectEqual(expected, actual);
}

test "all eligible T0 images agree on order sets, reachability and witnesses" {
    inline for (.{ grid.square, grid.tall }) |G| {
        const table = atlas.Atlas(G).init();
        const family = oracle.Family(G).init();
        var required: [G.masks]grid.Mask = @splat(G.full);
        for (&required, 0..) |*r, v| for (family.slice()) |m| {
            if (v & m == v) r.* &= m;
        };
        for (table.orders, 0..) |expected, id| {
            if (G.eligible(G.decode(id))) try check(G, id, expected, &required);
        }
    }
}
