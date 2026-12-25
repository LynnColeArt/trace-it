# T4 · Shared curves and visible SVG

[Exact SVG](fit/boat-0.svg) · [Fitted SVG](fit/boat-499.svg)

![Fitted sailboat, generated from 192 by 128 RGB samples](fit/boat-499.svg)

The fixture starts as a sampled illustration. The tracer receives RGB bytes
alone. Each visible face becomes one editable path with its own fill and
even-odd subpaths. Shared edges have one geometric definition in memory.
The SVG repeats the commands in opposite directions where two faces meet.
Hidden contours and object completion belong to T5.

## Library use

```zig
const std = @import("std");
const trace = @import("trace_it");

pub fn vectorize(a: std.mem.Allocator, image: trace.subdivision.Image) ![]u8 {
    var s = try trace.subdivision.trace(a, a, image);
    defer s.deinit();
    var paths = try trace.fit.build(a, a, s, 450);
    defer paths.deinit();
    return trace.svg.encode(a, a, s, paths);
}
```

The caller frees the returned slice. Each call takes persistent and scratch
allocators. Keep the original [subdivision](subdivision.md) alive and unchanged
while using paths. Tolerance is an integer number of thousandths of a pixel
from 0 to 499. Zero coalesces straight runs exactly. Larger values permit
simplification. An out-of-range value returns `error.InvalidTolerance`.
The encoder buffers the SVG and verifies it before releasing the bytes.

## Fitting and acceptance

1. [Split the graph](../src/fit.zig) at junctions and right-angle corners
   supported by at least two straight sides on both arms. Walk any remaining
   closed component from the first unused half-edge. Keep the frame exact.
   A segment references its first and last source sides. Its reverse swaps
   endpoints and Bézier handles.
2. Search up to 48 sides ahead for digital straight lines. Require strictly
   increasing projection onto the chord. This covers the chord continuously,
   so the maximum perpendicular residual at source vertices bounds both
   directed distances. This test removes many stairs on sloping sails.
3. On remaining spans try a chord, then a cubic with fixed endpoints and
   tangents along the terminal sides. [The solver](../src/curve.zig) clears
   the Bernstein denominator before solving two integer normal equations.
   It rounds handles to millipixels, constrains them to the endpoint box
   and tries a shorter pair if necessary. A two-side elbow uses 0.552-pixel
   handles. Split failures at the first largest squared knot residual.
   Bisect spans longer than 256 sides before cubic fitting. At recursion
   depth 24 retain exact runs. Keep the original arc whenever fitting fails
   to reduce its segment count.
4. For a cubic covering n sides, restrict the curve to each successive
   interval of length 1/n by evaluating its blossom. Subtract the corresponding
   degree-elevated source side. The largest norm of the four difference
   controls bounds the distance for the entire interval. Bisect inconclusive
   differences up to three times using integer de Casteljau subdivision.
   Reject unresolved bounds. This correspondence covers both paths, giving
   a symmetric bound. A strictly monotone coordinate prevents self-intersection.
5. [Read back the SVG](../src/svg.zig). Parse emitted coordinates as decimal
   integers with a scale of 1,000, compare commands with the shared segments,
   rerun the bounds in each painted direction, reject skipped junctions and
   verify that every non-exterior half-edge occurs exactly once. This verifier
   accepts only the encoder's own grammar.

### Why the local checks protect the arrangement

Nonincident unit grid sides are at least one pixel apart. Each corresponding
piece moves strictly less than half a pixel, so those pieces remain disjoint.
Where two segments meet, require their terminal pieces to stay inside open
45-degree wedges around the original outgoing rays, except at the fixed
endpoint. The wedges separate the branches and preserve their cyclic order.
Within one segment, monotonicity rules out a crossing. At junctions all
incident segments retain the same endpoint.

Each pixel center starts at least half a pixel from any side. Interpolating
from the original sides to the fitted geometry cannot sweep across a center.
Face membership therefore stays fixed, including samples inside holes. These
claims concern point sampling. Antialiasing integrates coverage over a pixel
and behaves differently.

## Reproduce the measurements

At [86d3bcd](https://github.com/LynnColeArt/trace-it/tree/86d3bcd), Zig 0.16.0
on x86_64 Linux passed all 40 tests in both builds. The five SVG streams
matched byte for byte between Debug and ReleaseSafe. Tests include all
19,683 ternary 3 × 3 inputs at tolerance 499, reversed shared handles,
serialized coordinate corruption, allocation failures and a 256-side
translation test.

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build fit -Doptimize=ReleaseSafe
python3 bench/check_svg.py
```

The [fixture generator](../bench/fit.zig) writes the input and SVGs under
`zig-out/fit`. The last command is optional. The [independent reader](../bench/check_svg.py)
uses Python 3, Pillow 10.2.0 and Inkscape 1.2.2 (b0a8486541). These tools
are outside the Zig package's build and runtime dependencies.

| Tolerance px | Shared lines | Shared cubics | Certified upper bound px | Measured symmetric distance px | SVG bytes |
|---:|---:|---:|---:|---:|---:|
| 0 | 746 | 0 | 0 | 0 | 14,463 |
| 0.200 | 746 | 0 | 0 | 0 | 14,463 |
| 0.350 | 740 | 2 | 0.334 | 0.1974–0.2019 | 14,447 |
| 0.450 | 436 | 39 | 0.448 | 0.4434–0.4479 | 11,441 |
| 0.499 | 371 | 28 | 0.499 | 0.4945–0.4990 | 9,555 |

The independent reader parses XML, flattens cubic pieces to within 1/4096
pixel and uses scanline parity at half-integer centers. All 24,576 samples
matched both the exact face IDs and original RGB at every tolerance, with
no gaps or multiple owners. For each face it measures both directions
against the exact boundary. Midpoint samples give a lower bound. Lipschitz
continuity and distance to a single convex segment bound the remaining
intervals. Adaptive bisection stops within 1/256 pixel, plus the flattening
allowance. The table rounds interval endpoints outward. There were no
uncertified exports.

### Renderer seams

Partial alpha counts for the full opaque illustration in Inkscape:

| Tolerance px | 192 × 128 | 768 × 512 |
|---:|---:|---:|
| 0 and 0.200 | 0 | 0 |
| 0.350 | 4 | 20 |
| 0.450 | 388 | 1,673 |
| 0.499 | 927 | 3,798 |

Adjacent antialiased fills can leave translucent seams even with matching
geometry. Use the exact export for opaque integer-scale pixel reproduction.
The fitted export keeps the visible faces independently editable. It adds
no underpaint, expanded strokes or guessed hidden geometry. These numbers
describe one synthetic illustration and one renderer.
