//! Synthetic, point-sampled occlusion cues. Scoring metadata stays outside inference.
const std = @import("std");
const trace = @import("trace_it");
const sub = trace.subdivision;
const group = trace.grouping;
const ink = sub.RGB{ 190, 50, 20 };
const bar = sub.RGB{ 20, 50, 190 };
const bg = sub.RGB{ 255, 255, 255 };
const Case = enum { disk, rectangle, corner };

fn render(data: []sub.RGB, n: usize, kind: Case, angle: usize, shift: usize) void {
    const cs = [_]f64{ 1, 0.9659258262890683, 0.7071067811865476, 0 };
    const sn = [_]f64{ 0, 0.25881904510252074, 0.7071067811865476, 1 };
    const side: f64 = @floatFromInt(n);
    const offset = @as(f64, @floatFromInt(shift)) / 4;
    for (data, 0..) |*pixel, i| {
        const x = (@as(f64, @floatFromInt(i % n)) + 0.5 - offset) / side - 0.5;
        const y = (@as(f64, @floatFromInt(i / n)) + 0.5 - offset) / side - 0.5;
        const u = x * cs[angle] + y * sn[angle];
        const v = y * cs[angle] - x * sn[angle];
        const back = switch (kind) {
            .disk => u * u + v * v < 0.28 * 0.28,
            .rectangle => @abs(u) < 0.32 and @abs(v) < 0.17,
            .corner => u > -0.31 and u < 0.12 and v > -0.27 and v < 0.13,
        };
        const front = if (kind == .corner) u > -0.08 and u < 0.28 and v > -0.11 and v < 0.25 else @abs(u) < 0.075 and @abs(v) < 0.37;
        pixel.* = if (front) bar else if (back) ink else bg;
    }
}

const thresholds = [_]i32{ 1, 100, 250, 500, 750 };
const Metric = struct {
    total: usize = 0,
    answered: usize = 0,
    wrong: usize = 0,
    fn add(m: *Metric, value: i32, threshold: i32) void {
        m.total += 1;
        if (@abs(value) < threshold) return;
        m.answered += 1;
        if (value < 0) m.wrong += 1;
    }
};

const Counts = struct {
    scores: [3][thresholds.len]Metric = @splat(@splat(.{})),
    scenes: usize = 0,
    split: usize = 0,
    joined: usize = 0,
    incomplete: usize = 0,
    fn measure(c: *Counts, a: std.mem.Allocator, im: sub.Image) !void {
        var s = try sub.trace(a, a, im);
        defer s.deinit();
        var r = try group.infer(a, a, s, .{ .background = bg, .budget = 8 });
        defer r.deinit();
        c.scenes += 1;
        if (!r.complete) c.incomplete += 1;
        // Evaluate cues on the same one-object-per-color control, even if
        // the hard model fails. Color identity is used only by the scorer.
        const control = r.candidates[@min(1, r.candidates.len - 1)];
        const preferred = r.candidates[r.ranked[0]];
        var front: u32 = 0;
        var rear: u32 = 0;
        var first: ?usize = null;
        for (s.faces[1..], 1..) |f, i| {
            const color = f.color.?;
            if (std.mem.eql(u8, &color, &bar)) front = control.objects[i];
            if (std.mem.eql(u8, &color, &ink)) {
                rear = control.objects[i];
                if (first) |other| {
                    if (!preferred.visible_only and preferred.objects[other] == preferred.objects[i]) c.joined += 1 else c.split += 1;
                } else first = i;
            }
        }
        if (front == 0 or rear == 0) return error.MissingInk;
        const score = control.score(front, rear);
        for ([_]i32{ score.hull, score.junction, score.combined() }, 0..) |v, k| {
            for (thresholds, 0..) |t, i| c.scores[k][i].add(v, t);
        }
    }
};

pub fn main() !void {
    const a = std.heap.page_allocator;
    var counts: Counts = .{};
    for ([_]usize{ 32, 128, 512 }) |side| {
        const data = try a.alloc(sub.RGB, side * side);
        defer a.free(data);
        for (std.enums.values(Case)) |kind| {
            var family: Counts = .{};
            for (0..4) |angle| for (0..4) |shift| {
                render(data, side, kind, angle, shift);
                try family.measure(a, .{ .data = std.mem.sliceAsBytes(data), .width = side, .height = side, .stride = 3 * side });
            };
            std.debug.print("{d} {s} joins={d} splits={d} incomplete={d}\n", .{ side, @tagName(kind), family.joined, family.split, family.incomplete });
            counts.scenes += family.scenes;
            counts.joined += family.joined;
            counts.split += family.split;
            counts.incomplete += family.incomplete;
            for (&counts.scores, family.scores) |*dst, src| for (dst, src) |*m, r| {
                m.total += r.total;
                m.answered += r.answered;
                m.wrong += r.wrong;
            };
        }
    }
    std.debug.print("scenes={d} joins={d} splits={d} incomplete={d}\n", .{ counts.scenes, counts.joined, counts.split, counts.incomplete });
    std.debug.print("method,threshold,eligible,answered,wrong\n", .{});
    for (counts.scores, [_][]const u8{ "hull", "junction", "combined" }) |metrics, name| {
        for (metrics, thresholds) |m, t| std.debug.print("{s},{d},{d},{d},{d}\n", .{ name, t, m.total, m.answered, m.wrong });
    }
}

test "on a bar across a rectangle the two controls disagree about identity" {
    const a = std.testing.allocator;
    var pixels: [64 * 64]sub.RGB = undefined;
    render(&pixels, 64, .rectangle, 0, 0);
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&pixels), .width = 64, .height = 64, .stride = 192 });
    defer s.deinit();
    var r = try group.infer(a, a, s, .{ .background = bg });
    defer r.deinit();
    try std.testing.expectEqual(4, r.junctions.len);
    try std.testing.expectEqual(2, r.candidates.len);
    const p = try r.compare(a, 3, 4);
    try std.testing.expect(p.same and p.before and p.after);
    const score = r.candidates[1].score(1, 2);
    try std.testing.expect(score.hull > 0 and score.junction > 0);
    try std.testing.expect(!(try r.compare(a, 2, 3)).forcedBefore());
}

test "woven crossings retain opposite junctions and reject a global color stack" {
    const a = std.testing.allocator;
    var pixels: [64 * 64]sub.RGB = undefined;
    for (&pixels, 0..) |*p, i| {
        const x = i % 64;
        const y = i / 64;
        const blue = x >= 28 and x < 36 and y >= 4 and y < 60;
        const red = x >= 4 and x < 60 and ((y >= 12 and y < 20) or (y >= 44 and y < 52));
        p.* = if (blue and (!red or y < 32)) bar else if (red) ink else bg;
    }
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&pixels), .width = 64, .height = 64, .stride = 192 });
    defer s.deinit();
    var r = try group.infer(a, a, s, .{ .background = bg });
    defer r.deinit();
    try std.testing.expect(r.candidates[1].visible_only);
    try std.testing.expectEqualSlices(u32, r.candidates[0].objects, r.drawObjects(1));
    try std.testing.expectEqual(8, r.junctions.len);
    for (r.junctions) |j| {
        const expected = if (s.vertices[j.vertex].y < 32) bar else ink;
        try std.testing.expectEqual(expected, s.faces[j.cap].color.?);
    }
}

test "short arms have insufficient support for a vote" {
    const a = std.testing.allocator;
    var s = try sub.trace(a, a, .{ .data = std.mem.asBytes(&[_]sub.RGB{ bar, bar, ink, bg }), .width = 2, .height = 2, .stride = 6 });
    defer s.deinit();
    var r = try group.infer(a, a, s, .{});
    defer r.deinit();
    try std.testing.expectEqual(0, r.junctions.len);
}
