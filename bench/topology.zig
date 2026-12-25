//! Independent checks for the exact RGB subdivision. No run or row-sweep code.
const std = @import("std");
const sub = @import("trace_it").subdivision;
const Allocator = std.mem.Allocator;
const expect = std.testing.expect;

fn pixel(im: sub.Image, i: usize) sub.RGB {
    return im.data[i / im.width * im.stride + 3 * (i % im.width) ..][0..3].*;
}

const Reference = struct {
    im: sub.Image,
    ids: []u32,
    queue: []usize,

    /// Equal-color regions use four neighbors. The complement of one
    /// region uses eight, so a diagonal escape is not a hole.
    fn fill(ref: Reference, seed: usize, face: u32, outside: ?[]bool) usize {
        const w = ref.im.width;
        ref.queue[0] = seed;
        if (outside) |seen| seen[seed] = true else ref.ids[seed] = face;
        var n: usize = 1;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const p = ref.queue[i];
            const x = p % w;
            const y = p / w;
            for (y -| 1..@min(y + 2, ref.im.height)) |v| for (x -| 1..@min(x + 2, w)) |u| {
                const q = v * w + u;
                if (outside) |seen| {
                    if (seen[q] or ref.ids[q] == face) continue;
                    seen[q] = true;
                } else {
                    if ((x != u and y != v) or ref.ids[q] != 0) continue;
                    if (!std.mem.eql(u8, &pixel(ref.im, p), &pixel(ref.im, q))) continue;
                    ref.ids[q] = face;
                }
                ref.queue[n] = q;
                n += 1;
            };
        }
        return n;
    }

    fn holes(ref: Reference, face: u32, seen: []bool) usize {
        @memset(seen, false);
        var total: usize = 0;
        const w = ref.im.width;
        for (ref.ids, 0..) |id, i| {
            if (id == face or seen[i]) continue;
            const n = ref.fill(i, face, seen);
            for (ref.queue[0..n]) |p| {
                if (p < w or p >= ref.ids.len - w or p % w == 0 or p % w == w - 1) break;
            } else total += 1;
        }
        return total;
    }
};

/// Even-odd ray casting at pixel centers from walk vertices alone. A vertical
/// unit edge crosses all leftward samples in exactly one scanline.
fn paintFace(s: sub.Subdivision, face: sub.Face, inside: []bool) void {
    @memset(inside, false);
    var walk = face.first_walk;
    while (walk) |id| {
        const path = s.walks[id];
        var e = path.start;
        while (true) {
            const p = s.vertices[s.edges[e].origin];
            e = s.edges[e].next;
            const q = s.vertices[s.edges[e].origin];
            if (p.x == q.x) {
                const row = @min(p.y, q.y) * s.width;
                for (inside[row..][0..p.x]) |*b| b.* = !b.*;
            }
            if (e == path.start) break;
        }
        walk = path.next;
    }
}

fn root(parents: []u32, v: u32) u32 {
    var r = v;
    while (parents[r] != r) r = parents[r];
    return r;
}

fn topology(a: Allocator, s: sub.Subdivision) !void {
    const parents = try a.alloc(u32, s.vertices.len);
    const used = try a.alloc(bool, (s.width + 1) * (s.height + 1));
    @memset(used, false);
    for (s.vertices, 0..) |v, i| {
        try expect(v.x <= s.width and v.y <= s.height);
        const k = v.y * (s.width + 1) + v.x;
        try expect(!used[k]);
        used[k] = true;
        parents[i] = @intCast(i);
    }
    // Distinct unit lattice sides cannot cross away from a shared endpoint.
    const sides = try a.alloc(bool, 2 * used.len);
    @memset(sides, false);
    var components = s.vertices.len;
    for (s.edges, 0..) |edge, i| {
        const id: u32 = @intCast(i);
        const t = sub.twin(id);
        try expect(t < s.edges.len and sub.twin(t) == id);
        const other = s.edges[t];
        try expect(edge.face != other.face and edge.face < s.faces.len);
        try expect(edge.next < s.edges.len and edge.origin < s.vertices.len);
        try expect(other.origin == s.edges[edge.next].origin);
        if (id > t) continue;
        const p = s.vertices[edge.origin];
        const q = s.vertices[other.origin];
        try expect(@max(p.x, q.x) - @min(p.x, q.x) + @max(p.y, q.y) - @min(p.y, q.y) == 1);
        const k = 2 * (@min(p.y, q.y) * (s.width + 1) + @min(p.x, q.x)) + @as(usize, @intFromBool(p.x == q.x));
        try expect(!sides[k]);
        sides[k] = true;
        const u = root(parents, edge.origin);
        const v = root(parents, other.origin);
        if (u != v) {
            parents[u] = v;
            components -= 1;
        }
    }
    try expect(s.vertices.len + s.faces.len == s.edges.len / 2 + 1 + components);
    const seen = try a.alloc(bool, s.edges.len);
    const paths = try a.alloc(bool, s.walks.len);
    @memset(seen, false);
    @memset(paths, false);
    for (s.faces, 0..) |face, f| {
        try expect(face.first_walk != null and (face.color == null) == (f == 0));
        var path = face.first_walk;
        while (path) |id| {
            try expect(id < paths.len and !paths[id]);
            paths[id] = true;
            const walk = s.walks[id];
            var e = walk.start;
            while (true) {
                try expect(e < seen.len and !seen[e] and s.edges[e].face == f);
                seen[e] = true;
                e = s.edges[e].next;
                if (e == walk.start) break;
            }
            path = walk.next;
        }
    }
    try expect(std.mem.allEqual(bool, seen, true) and std.mem.allEqual(bool, paths, true));
}

fn check(a: Allocator, im: sub.Image) !void {
    var s = try sub.trace(a, a, im);
    defer s.deinit();
    try topology(a, s);
    const n = im.width * im.height;
    const ref = Reference{ .im = im, .ids = try a.alloc(u32, n), .queue = try a.alloc(usize, n) };
    @memset(ref.ids, 0);
    var count: u32 = 0;
    for (ref.ids, 0..) |id, i| {
        if (id != 0) continue;
        count += 1;
        _ = ref.fill(i, count, null);
        try expect(count < s.faces.len);
        try expect(std.mem.eql(u8, &pixel(im, i), &s.faces[count].color.?));
    }
    try expect(s.faces.len == count + 1);
    const inside = try a.alloc(bool, n);
    for (s.faces[1..], 1..) |face, id| {
        const holes = ref.holes(@intCast(id), inside);
        var path = face.first_walk;
        var positive: usize = 0;
        var negative: usize = 0;
        var area: i64 = 0;
        while (path) |w| {
            const walk = s.walks[w];
            try expect(walk.area != 0);
            if (walk.area > 0) positive += 1 else negative += 1;
            area += walk.area;
            path = walk.next;
        }
        try expect(positive == 1 and negative == holes);
        paintFace(s, face, inside);
        var pixels: usize = 0;
        for (inside, ref.ids, 0..) |hit, label, i| {
            try expect(hit == (id == label));
            if (!hit) continue;
            try expect(std.mem.eql(u8, &pixel(im, i), &face.color.?));
            pixels += 1;
        }
        try expect(area == pixels);
    }
}

const palette = [_]sub.RGB{ .{ 0, 0, 0 }, .{ 0, 0, 1 }, .{ 255, 127, 0 } };

test "all 19683 ternary 3x3 bitmaps round-trip with exact topology" {
    var buf: [32768]u8 = undefined;
    for (0..19683) |id| {
        errdefer std.debug.print("ternary 3x3 ID {d}\n", .{id});
        var pixels: [9]sub.RGB = undefined;
        var code = id;
        for (&pixels) |*p| {
            p.* = palette[code % 3];
            code /= 3;
        }
        var fixed = std.heap.FixedBufferAllocator.init(&buf);
        try check(fixed.allocator(), .{ .data = std.mem.asBytes(&pixels), .width = 3, .height = 3, .stride = 9 });
    }
}

test "nested islands, multiple holes, one-pixel contours, diagonal contacts and padding" {
    for ([_]usize{ 1, 7, 11 }) |w| for ([_]usize{ 1, 9, 13 }) |h| {
        for (0..4) |kind| {
            var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
            defer arena.deinit();
            const a = arena.allocator();
            const stride = w * 3 + 5;
            const data = try a.alloc(u8, stride * h - 5);
            @memset(data, 0xaa);
            for (0..h) |y| for (0..w) |x| {
                const color = switch (kind) {
                    0 => @min(x, y, w - 1 - x, h - 1 - y) % 3,
                    1 => (x + y) % 2,
                    2 => @as(usize, @intFromBool(x % 2 == 1 and y % 2 == 1)),
                    else => @as(usize, @intFromBool(x == y or x == w / 2 or y == h / 2)),
                };
                data[y * stride + 3 * x ..][0..3].* = palette[color];
            };
            try check(a, .{ .data = data, .width = w, .height = h, .stride = stride });
        }
    };
}
