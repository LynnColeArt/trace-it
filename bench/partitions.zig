//! Tiny independent oracle: assign a paint rank directly to each visible face.
//! Equal ranks mean identical objects. No production grouping or graph code
//! participates in constructing the expected answers.
const std = @import("std");
const trace = @import("trace_it");
const grid = @import("grid.zig");
const oracle = @import("oracle.zig");
const G = grid.tall;
const Mask = grid.Mask;
const expect = std.testing.expect;

const Truth = struct {
    masks: [6]Mask = @splat(0),
    colors: [6]bool = @splat(false),
    n: usize = 0,
    answers: [6][6]u8 = @splat(@splat(0)),
    feasible_orders: usize = 0,

    fn init(code: Mask) Truth {
        var t = Truth{};
        var remaining = G.full;
        while (remaining != 0) {
            const first = grid.bit(@ctz(remaining));
            const color = first & code != 0;
            const all = if (color) code else ~code;
            var filled = first;
            while (true) {
                const near = (filled << 2) | (filled >> 2) | ((filled & 0b010101) << 1) | ((filled & 0b101010) >> 1);
                const more = near & all & remaining & ~filled;
                if (more == 0) break;
                filled |= more;
            }
            remaining &= ~filled;
            t.masks[t.n] = filled;
            t.colors[t.n] = color;
            t.n += 1;
        }
        return t;
    }

    fn enumerate(t: *Truth, required: []const Mask) void {
        const limit = std.math.pow(usize, t.n, t.n);
        outer: for (0..limit) |id| {
            var rest = id;
            var ranks: [6]usize = undefined;
            var levels: [6]Mask = @splat(0);
            var colors: [6]bool = undefined;
            for (0..t.n) |i| {
                const k = rest % t.n;
                rest /= t.n;
                if (levels[k] != 0 and colors[k] != t.colors[i]) continue :outer;
                colors[k] = t.colors[i];
                ranks[i] = k;
                levels[k] |= t.masks[i];
            }
            var covered: Mask = 0;
            for (levels) |m| {
                if (m == 0) break;
                covered |= m;
                if (required[m] & ~covered != 0) continue :outer;
            }
            if (covered != G.full) continue;
            t.feasible_orders += 1;
            for (0..t.n) |i| for (0..t.n) |j| {
                t.answers[i][j] |= if (ranks[i] == ranks[j]) @as(u8, 1) else if (ranks[i] < ranks[j]) @as(u8, 2) else 4;
            };
        }
    }
};

test "every face comparison on all 64 binary 2x3 images matches direct rank assignments" {
    const a = std.testing.allocator;
    const family = oracle.Family(G).init();
    var required: [G.masks]Mask = @splat(G.full);
    for (&required, 0..) |*r, v| for (family.slice()) |m| {
        if (v & m == v) r.* &= m;
    };
    for (0..G.masks) |code| {
        errdefer std.debug.print("binary 2x3 ID {d}\n", .{code});
        var truth = Truth.init(@intCast(code));
        truth.enumerate(&required);
        var image: [6]trace.subdivision.RGB = undefined;
        for (&image, 0..) |*p, i| p.* = @splat(@intFromBool(code & grid.bit(i) != 0));
        var s = try trace.subdivision.trace(a, a, .{ .data = std.mem.asBytes(&image), .width = 2, .height = 3, .stride = 6 });
        defer s.deinit();
        var search = try trace.grouping.infer(a, a, s, .{});
        defer search.deinit();
        try expect(search.complete);
        try expect(s.faces.len == truth.n + 1);
        for (0..truth.n) |i| for (0..i) |j| {
            const r = try search.compare(a, i + 1, j + 1);
            const bits = truth.answers[i][j];
            try expect((r.feasible != 0) == (truth.feasible_orders != 0));
            try expect(r.same == (bits & 1 != 0));
            try expect(r.before == (bits & 2 != 0));
            try expect(r.after == (bits & 4 != 0));
            try expect(r.forcedBefore() == (bits == 2));
        };
    }
}
