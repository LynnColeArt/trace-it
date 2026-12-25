//! Local evidence on the original subdivision, independent of object hypotheses.
const std = @import("std");
const sub = @import("subdivision.zig");

pub const Junction = struct {
    vertex: u32,
    cap: u32,
    stem: [2]u32,
};

const Vector = struct {
    x: i32,
    y: i32,

    fn dot(a: Vector, b: Vector) i32 {
        return a.x * b.x + a.y * b.y;
    }

    // Within 30 degrees of opposite. Coordinates are at most four steps.
    fn aligned(a: Vector, b: Vector) bool {
        const d = a.dot(b);
        return d < 0 and 4 * d * d >= 3 * a.dot(a) * b.dot(b);
    }
};

fn other(s: sub.Subdivision, e: u32) u32 {
    return s.edges[sub.twin(e)].face;
}

fn detect(s: sub.Subdivision, vertex: u32, arms: [3]u32) ?Junction {
    const p = s.vertices[vertex];
    var cursor = arms;
    var winner: ?usize = null;
    for (1..5) |length| {
        var rays: [3]Vector = undefined;
        for (&cursor, 0..) |*e, i| {
            if (length > 1) {
                const next = s.edges[e.*].next;
                // Do not continue through a second junction, even if the
                // same face happens to appear on both sides of that turn.
                if (s.edges[sub.twin(next)].next != sub.twin(e.*)) return null;
                e.* = next;
            }
            const q = s.vertices[s.edges[sub.twin(e.*)].origin];
            rays[i] = .{ .x = @as(i32, @intCast(q.x)) - @as(i32, @intCast(p.x)), .y = @as(i32, @intCast(q.y)) - @as(i32, @intCast(p.y)) };
        }
        if (length == 3) continue;
        var stem: ?usize = null;
        for (0..3) |i| {
            if (rays[(i + 1) % 3].aligned(rays[(i + 2) % 3])) {
                if (stem != null) return null;
                stem = i;
            }
        }
        if (stem == null or (winner != null and winner != stem)) return null;
        winner = stem;
    }
    const e = arms[winner.?];
    const sides = [2]u32{ s.edges[e].face, other(s, e) };
    for (arms) |arm| {
        const f = s.edges[arm].face;
        if (f != sides[0] and f != sides[1]) return .{ .vertex = vertex, .cap = f, .stem = sides };
    }
    return null;
}

/// Visit each interior three-ray vertex once via its smallest outgoing edge.
pub fn collect(a: std.mem.Allocator, s: sub.Subdivision) ![]const Junction {
    var found: std.ArrayList(Junction) = .empty;
    for (s.edges, 0..) |edge, index| {
        const first: u32 = @intCast(index);
        const second = s.edges[sub.twin(first)].next;
        if (second <= first) continue;
        const third = s.edges[sub.twin(second)].next;
        if (third <= first or s.edges[sub.twin(third)].next != first) continue;
        if (edge.face == 0 or s.edges[second].face == 0 or s.edges[third].face == 0) continue;
        if (detect(s, edge.origin, .{ first, second, third })) |j| try found.append(a, j);
    }
    return found.items;
}
