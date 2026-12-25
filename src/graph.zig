const std = @import("std");
const Allocator = std.mem.Allocator;

/// The sample (x,y) belongs to front and lies in the hull of rear.
pub const Edge = struct { front: usize, rear: usize, x: usize, y: usize };

pub const Graph = struct {
    edges: []const Edge,
    offsets: []const usize,
    first: []const usize,

    pub fn count(g: Graph) usize {
        return g.first.len - 1;
    }

    pub fn outgoing(g: Graph, label: usize) []const Edge {
        return g.edges[g.offsets[label]..g.offsets[label + 1]];
    }

    /// Stable counting sort from rear-major input into front-major adjacency.
    pub fn init(a: Allocator, tmp: Allocator, first: []const usize, incoming: []const Edge) !Graph {
        const offsets = try a.alloc(usize, first.len + 1);
        @memset(offsets, 0);
        for (incoming) |e| offsets[e.front + 1] += 1;
        for (1..offsets.len) |i| offsets[i] += offsets[i - 1];
        const next = try tmp.dupe(usize, offsets);
        const edges = try a.alloc(Edge, incoming.len);
        for (incoming) |e| {
            edges[next[e.front]] = e;
            next[e.front] += 1;
        }
        return .{ .edges = edges, .offsets = offsets, .first = try a.dupe(usize, first) };
    }

    /// Kosaraju's algorithm. Finish on the transpose, then visit each SCC
    /// in the original graph. A return edge to the root closes a tree path.
    pub fn findCycle(g: Graph, a: Allocator, tmp: Allocator, incoming: []const Edge, start: []const usize) !?[]const Edge {
        const n = g.count();
        const seen = try tmp.alloc(bool, n + 1);
        @memset(seen, false);
        const stack = try tmp.alloc(usize, n);
        const finish = try tmp.alloc(usize, n);
        const cursor = try tmp.dupe(usize, start);
        var done: usize = 0;
        for (1..n + 1) |root| {
            if (seen[root]) continue;
            seen[root] = true;
            stack[0] = root;
            var size: usize = 1;
            while (size > 0) {
                const v = stack[size - 1];
                if (cursor[v] == start[v + 1]) {
                    finish[done] = v;
                    done += 1;
                    size -= 1;
                    continue;
                }
                const u = incoming[cursor[v]].front;
                cursor[v] += 1;
                if (seen[u]) continue;
                seen[u] = true;
                stack[size] = u;
                size += 1;
            }
        }

        @memset(seen, false);
        const parent = try tmp.alloc(usize, n + 1);
        while (done != 0) {
            done -= 1;
            const root = finish[done];
            if (seen[root]) continue;
            seen[root] = true;
            stack[0] = root;
            var size: usize = 1;
            while (size != 0) {
                size -= 1;
                const v = stack[size];
                for (g.outgoing(v), g.offsets[v]..) |e, i| {
                    if (e.rear == root) {
                        var path: std.ArrayList(Edge) = .empty;
                        try path.append(tmp, e);
                        var u = v;
                        while (u != root) {
                            const prev = g.edges[parent[u]];
                            try path.append(tmp, prev);
                            u = prev.front;
                        }
                        std.mem.reverse(Edge, path.items);
                        return try a.dupe(Edge, path.items);
                    }
                    if (seen[e.rear]) continue;
                    seen[e.rear] = true;
                    parent[e.rear] = i;
                    stack[size] = e.rear;
                    size += 1;
                }
            }
        }
        return null;
    }

    /// Strict reachability. Incomparable objects return false in both directions.
    pub fn forcedBefore(g: Graph, tmp: Allocator, front: usize, rear: usize) !bool {
        if (front == 0 or front > g.count() or rear == 0 or rear > g.count()) return error.InvalidLabel;
        if (front == rear) return false;
        const seen = try tmp.alloc(bool, g.first.len);
        defer tmp.free(seen);
        @memset(seen, false);
        const queue = try tmp.alloc(usize, g.count());
        defer tmp.free(queue);
        queue[0] = front;
        seen[front] = true;
        var end: usize = 1;
        var i: usize = 0;
        while (i < end) : (i += 1) {
            for (g.outgoing(queue[i])) |e| {
                if (e.rear == rear) return true;
                if (seen[e.rear]) continue;
                seen[e.rear] = true;
                queue[end] = e.rear;
                end += 1;
            }
        }
        return false;
    }

    fn earlier(first: []const usize, a: usize, b: usize) std.math.Order {
        return std.math.order(first[a], first[b]);
    }

    /// Kahn's algorithm with first visible pixel as the tie breaker.
    pub fn frontToBack(g: Graph, tmp: Allocator, out: []usize) !void {
        if (out.len != g.count()) return error.InvalidLength;
        const degree = try tmp.alloc(usize, g.first.len);
        defer tmp.free(degree);
        @memset(degree, 0);
        for (g.edges) |e| degree[e.rear] += 1;
        var ready = std.PriorityQueue(usize, []const usize, earlier).initContext(g.first);
        defer ready.deinit(tmp);
        for (1..g.first.len) |v| if (degree[v] == 0) {
            try ready.push(tmp, v);
        };
        for (out) |*v| {
            v.* = ready.pop() orelse return error.Cycle;
            for (g.outgoing(v.*)) |e| {
                degree[e.rear] -= 1;
                if (degree[e.rear] == 0) try ready.push(tmp, e.rear);
            }
        }
    }
};
