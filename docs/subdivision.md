# T2 · Exact visible faces from RGB8

A [subdivision](../src/subdivision.zig) describes the boundaries visible in
the bitmap. A bar crossing a disk can leave two disconnected disk fragments.
This stage preserves both as faces. Whether they belong to the same object is
a T3 question. Passing face IDs directly to T1 would silently assume an answer.

## Trace a bitmap

Use the `trace_it` module with Zig 0.16.0. This two-by-two example contains
two black and two white pixels. Each touches its matching neighbor at just
one vertex, so there are four bounded faces.

```zig
const std = @import("std");
const sub = @import("trace_it").subdivision;

pub fn example(a: std.mem.Allocator) !void {
    const pixels = [_]u8{
        0, 0, 0,       255, 255, 255,
        255, 255, 255, 0, 0, 0,
    };
    var s = try sub.trace(a, a, .{
        .data = &pixels, .width = 2, .height = 2, .stride = 6,
    });
    defer s.deinit();
    std.debug.assert(s.faces.len == 5); // Includes the exterior.

    var path = s.faces[1].first_walk;
    while (path) |id| {
        const walk = s.walks[id];
        var e = walk.start;
        while (true) {
            const p = s.vertices[s.edges[e].origin];
            std.debug.print("({d},{d}) ", .{ p.x, p.y });
            e = s.edges[e].next;
            if (e == walk.start) break;
        }
        path = walk.next;
    }
}
```

Input is interleaved RGB8 in top-to-bottom order. Stride counts **bytes**.
The last row needs no trailing padding. Width and height must be positive.
The implementation caps the image at 536,870,911 pixels to fit even the
conservative bound of eight half-edges per pixel in u32 indices. Available
memory usually sets a much lower limit. Invalid dimensions, short strides
and truncated buffers return errors before segmentation.

The first allocator owns the output. The second supplies scratch space,
released before return. The result owns its colors and geometry. Call
`deinit` exactly once. No color is reserved as background.

## Reading the graph

- Pixel (x,y) occupies the unit square with top left corner (x,y). The
  origin is at the upper left of the image. Positive y points down.
- Face 0 is the unbounded exterior with a null color. Faces 1 onward
  follow the first pixel of each four-connected region in row-major order.
- Each half-edge keeps its face on the right. The other orientation is
  `sub.twin(e)`. Its origin is the destination of e. The `next` field
  follows a boundary of the same face.
- Follow `first_walk` and `walk.next` until null. A bounded face has one
  positive outer walk and zero or more negative hole walks, in no guaranteed
  order. Sum their signed areas for the pixel count. The exterior walk has
  negative area. A walk can revisit a vertex at a pinch. Stop on the
  starting **edge**, never on its first vertex alone.

## Construction

[Run segmentation](../src/raster.zig) compares all three channels exactly.
It intersects successive rows of horizontal runs using two cursors. Equal
runs with positive overlap are joined by rank with path compression. A
final pass assigns IDs independently of the chosen union-find roots.

A sweep over lattice corners compares the four surrounding labels with an
exterior border. The first pass counts vertices and sides for allocation.
The second creates only east and south sides and receives west and north
sides from earlier vertices. At a four-way junction the incoming edge leaves
by the preceding ray in clockwise order around the vertex. This keeps
opposite sectors separate even when they share a color. A final traversal
collects cycles and integrates x dy for signed area.

For P pixels, R horizontal runs and E boundary sides, work is
O(P + R α(R) + E), with α the inverse Ackermann function. Scratch space
is O(R + width + E). Persistent storage is linear in boundary size.
Every unit side is retained, including collinear sequences. Curve fitting
and SVG serialization belong to T4.

## Validation

Run `zig build test` and `zig build test -Doptimize=ReleaseSafe`.
The [independent checker](../bench/topology.zig) exhausts all 19,683
three-color 3 × 3 images. The palette includes black and a color one blue
level away from black. Another 36 padded cases cover single rows and
columns, nested rings, repeated holes, checkerboards and thin strokes.

A four-neighbor flood fill supplies reference IDs. An eight-neighbor fill
of each face's complement counts holes that cannot escape to the frame.
An even-odd center rasterizer consumes only the walk vertices and compares
both face membership and all active RGB bytes. The checker verifies signed
areas, unique unit sides, shared endpoints, reciprocal twins, closed walks
and exactly one walk per half-edge. It independently counts graph components
and verifies V − E + F = 1 + C including the exterior.

## Fragmentation costs

Run `zig build subdivision-costs -Doptimize=ReleaseSafe`. At revision
[ffe50b0](https://github.com/LynnColeArt/trace-it/tree/ffe50b0) all 23 tests
passed in both Debug and ReleaseSafe. Measurements below used Zig 0.16.0,
x86_64 Linux, Ryzen 5 5600X and the page allocator. Each of two runs used
one warm-up and 30 timed traces per fixture. Input setup and result destruction
are excluded. Scratch and retained columns report backing allocator bytes,
excluding input pixels. Faces exclude the unbounded exterior.

| Side | Pattern | Faces | Sides | Scratch B | Retained B | Allocations | Median µs (runs 1 / 2) | p95 µs (runs 1 / 2) |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 128 | Uniform | 1 | 512 | 8,910 | 34,384 | 5 | 179 / 184 | 1,795 / 6,178 |
| 128 | Rings | 64 | 16,640 | 679,504 | 1,104,216 | 9 | 1,324 / 5,649 | 5,546 / 12,590 |
| 128 | Stripes | 128 | 16,768 | 1,111,402 | 1,114,326 | 9 | 1,987 / 4,084 | 6,443 / 12,229 |
| 128 | Checkerboard | 16,384 | 33,024 | 2,941,282 | 3,089,430 | 10 | 6,181 / 4,165 | 20,081 / 10,793 |
| 512 | Uniform | 1 | 2,048 | 47,376 | 135,760 | 6 | 6,554 / 2,165 | 14,150 / 5,403 |
| 512 | Rings | 256 | 263,168 | 8,482,718 | 17,391,480 | 10 | 63,648 / 39,507 | 120,992 / 118,164 |
| 512 | Stripes | 512 | 263,680 | 8,482,718 | 17,431,830 | 10 | 56,987 / 24,698 | 152,453 / 38,139 |
| 512 | Checkerboard | 262,144 | 525,312 | 19,013,280 | 49,220,118 | 11 | 122,903 / 44,209 | 285,303 / 56,980 |

Timing varied substantially. Use the counts and memory costs for capacity
planning and repeat the timing on a controlled host before judging speedups.
The checkerboard shows the cost of treating every distinct neighbor as a
boundary. Noisy photographs can approach this case under exact color equality.
