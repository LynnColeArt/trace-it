# T1 · Exact layer order from labeled samples

**Passed.** The solver found exactly the [T0 order sets](atlas-01.md)
on all 20,760 eligible images. This establishes agreement on the two tiny
grids. The [convex visibility argument](research.md) explains why the
construction generalizes under the stated assumptions.

## Contract

Supply one known identity per visible sample. Each identity describes a
single opaque convex object, possibly visible in several disconnected pieces.
Assume point sampling and one global stacking order. Treat a rejection as a
contradiction of these assumptions together with this labeling. For instance,
a ring with a background hole contradicts convexity without contradicting
the existence of the ring.

Import the Zig 0.16 module `trace_it`. Here a single dot interrupts a bar.

```zig
const std = @import("std");
const order = @import("trace_it").order;

pub fn example(allocator: std.mem.Allocator) !void {
    var result = try order.solve(allocator, allocator, .{
        .data = &.{ 1, 2, 1 },
        .width = 3, .height = 1, .stride = 3, .objects = 2,
    });
    defer result.deinit();
    switch (result.outcome) {
        .dag => |g| {
            std.debug.assert(try g.forcedBefore(allocator, 2, 1));
            var ids: [2]usize = undefined;
            try g.frontToBack(allocator, &ids);
            std.debug.assert(ids[0] == 2 and ids[1] == 1);
        },
        .background, .cycle => return error.UnexpectedContradiction,
    }
}
```

- The input is a borrowed slice of u32 labels. Stride counts elements.
  Zero means known background. IDs 1 through `objects` must all occur.
  Use zero objects for an all-background image. Each dimension is in
  [1, 2³⁰], subject to address space, buffer length and available memory.
  The solver checks the last active row without multiplying an unchecked stride.
- The first allocator owns the result. The second supplies temporary storage
  released before return. The result retains no pointers into the input.
  Treat the result as an owning value and call `deinit` once. Graph and
  witness slices expire with it. Invalid dimensions, a short buffer,
  out-of-range or missing labels, allocation failure and counter overflow
  are errors distinct from a successful diagnosis of infeasibility.
- A DAG edge runs from front to rear. Its zero-based (x,y) is the first
  row-major sample of the front object inside the rear hull. The edge list
  contains direct witnesses. Use strict reachability via `forcedBefore` for
  implied comparisons. If neither direction holds, both orders remain possible.
  `outgoing` requires a valid foreground ID.
- `frontToBack` writes exactly one ID per object, preferring the earliest
  visible sample among currently available objects. This choice does not
  add evidence. Reverse the result for back-to-front drawing.
- A background rejection gives a witness with front ID zero. A cycle gives
  a closed sequence of witnessed edges. The solver stops on the first
  background violation in rear-ID order, before checking for cycles.

## Construction and cost

Stable grouping preserves row-major order, so the monotone-chain hull needs
no sort. The coordinates (2x+1, 2y+1) are positive signed 32-bit integers.
Both determinant products and their difference fit signed 64-bit arithmetic.
Bounding boxes restrict the closed half-plane tests, including the point
and segment degeneracies. An array indexed by front ID remembers the last
rear ID seen, avoiding a dense pair matrix.

The first pass groups edges by rear. Counting sort builds forward adjacency.
Two iterative traversals in Kosaraju order isolate strongly connected
components. A return edge to the component root closes a path of tree edges.
The solver returns one such cycle and never enumerates permutations.

For P samples, N objects and E distinct edges, storage is O(P + N + E).
Beyond linear grouping and graph work, the worst-case containment cost is
the sum of each box's area times its hull vertex count. The `visited`
counter includes skipped own-label and previously witnessed samples inside
each box. Reachability costs O(N + E) per query. A requested topological
order costs O(E + N log N).

## Verification

Run `zig build test` and `zig build test -Doptimize=ReleaseSafe`. Both passed
17 tests at [0863881](https://github.com/LynnColeArt/trace-it/tree/0863881).
The [comparison harness](../bench/check.zig) checks every permutation against
the returned edges, every distinct directed pair against the feasible orders,
and the selected topological order against the reference bitset. For every
edge and rejection, it intersects all reference masks containing the rear
samples and checks the earliest valid witness. Every returned cycle must close.
The oracle remains independent of the production solver.

Additional tests cover a three-object cycle, padded rows, empty foreground,
allocation failures and coordinate bounds. A mismatch prints a replay command.

## Bounding-box benchmark

Run `zig build order-costs -Doptimize=ReleaseSafe`. The table records one
x86_64 Linux run on an AMD Ryzen 5 5600X with Zig 0.16.0. Each row uses
one warm-up and 30 measured solves. Times include temporary storage cleanup,
exclude input generation and result destruction, and use the page allocator.
Memory columns count scratch bytes requested from the backing allocator and
persistent bytes retained at return, excluding the input. These are allocator
measurements, not process resident sizes.

| Side | Labels | Outcome | Visited | Scratch B | Retained B | Allocations | Median µs | p95 µs |
|---:|---|---|---:|---:|---:|---:|---:|---:|
| 128 | Uniform | DAG | 16,384 | 688,758 | 108 | 4 | 341 | 459 |
| 128 | Checkerboard | Cycle | 32,768 | 197,760 | 296 | 3 | 360 | 388 |
| 128 | Nested | DAG | 312,000 | 197,838 | 25,044 | 4 | 859 | 908 |
| 128 | Stripes | Cycle | 397,312 | 197,838 | 48,852 | 4 | 1,095 | 1,554 |
| 512 | Uniform | DAG | 262,144 | 11,010,678 | 108 | 4 | 6,819 | 8,795 |
| 512 | Checkerboard | Cycle | 524,288 | 3,146,880 | 296 | 3 | 5,531 | 7,005 |
| 512 | Nested | DAG | 7,414,464 | 10,296,718 | 25,044 | 5 | 17,501 | 21,167 |
| 512 | Stripes | Cycle | 7,880,704 | 3,146,958 | 48,852 | 4 | 17,384 | 20,216 |

Nested labels use 31 one-pixel frames and a filled center. Stripes repeat
32 identities across columns. The checkerboard uses two identities. These
are deliberate stress cases. At 512², nesting visits about 28 times as many
samples as a single label. Scanline clipping alone would save little on
rectangular hulls. Retain this baseline and evaluate run-based skipping
when T2 supplies runs. No timing threshold is part of the correctness gate.
