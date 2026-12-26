# R1 · Sampling and antialiasing

Use this experimental path when you know the original opaque inks. Supply
the palette in the same encoding as the pixels. The ordinary `trace` path,
scene grouping and hidden completion remain unchanged. The sampled SVG
contains visible faces, including the background.

```zig
const trace = @import("trace_it");
const palette = [_]trace.subdivision.RGB{
    .{ 255, 255, 255 }, .{ 16, 24, 32 },
};
var result = try trace.sampling.recover(allocator, scratch, image, &palette, .srgb);
defer result.deinit();
try trace.svg.writeSampled(writer, &result, .coverage);
```

Pass a strided RGB8 `trace.Image`, one to 256 distinct colors, and either
`.linear` or `.srgb`. The result owns the snapped subdivision and one
crossing per undirected edge. Inputs and scratch are borrowed for the call.
For a half-edge index `e`, inspect `result.crossings[e / 2]`. Both directions
share one position. Use `.midpoint` in the writer for the control.
SVG paints are converted to sRGB. No palette estimation or alpha
unmixing is performed.

## How a crossing moves

Decode to linear 16-bit channels, then assign each pixel to the nearest
ink in squared Euclidean distance, breaking ties by palette order. Run T2
on those labels. For each interior side take three samples on each side
along the row or column connecting the two pixel centers. Let A and B
be the snapped inks in increasing coordinate order. Project each sample
onto the segment between the inks.

```text
uᵢ = clamp(dot(Cᵢ − A, B − A) / dot(B − A, B − A), 0, 1)
δ  = 3 − Σᵢ uᵢ
```

For a straight step displaced by δ pixels, the right ink occupies 3 − δ
pixels of this window. A symmetric normalized blur preserves this integral
when the transition stays inside the window. Corners and nearby edges can
violate that model. The implementation sums integer numerators before
rounding once to millipixels.

Require three A labels followed by three B labels, pure endpoints,
monotone projections and a residual of at most 257 linear units per
channel for linear RGB8 or 600 for sRGB. Reject offsets beyond half a
pixel. Missing support, mixed inks and reversals leave the crossing at
the midpoint. Accepted offsets saturate at ±499 millipixels so even ties
stay strictly inside the center link.

In each dual cell, join two crossings by a chord. At higher degree,
connect each crossing to the original junction. Frame contacts are fixed.
The cell sides are crossed in the same order and the chords cannot pass
through pixel centers. This preserves snapped ownership. A missing stroke
or spurious component from snapping remains a problem for all three
methods. The measured geometry consists of lines before any T4 fitting.

## Reproduce the comparison

The [protocol](sampling-protocol.md) fixes the development rectangle and
three held-out templates. Its SHA-256 is
`8209aceef0daef8afb3a412d6306c1369204f983613e060af7d5fa22850726b8`.
The [runner](../bench/sampling.zig) was frozen at `858b962`. Run from the
repository root with Zig 0.16.0.

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build sampling -Doptimize=ReleaseSafe -- dev > development.csv
zig build sampling -Doptimize=ReleaseSafe > results.csv
cmp results.csv docs/sampling/results.csv
zig build sampling -Doptimize=ReleaseSafe -- 429
```

Use any row ID from the [raw CSV](sampling/results.csv) to regenerate
the source segments (`-truth.csv`, in pixels), display-encoded input
(`.ppm`) and both SVGs under `zig-out/sampling/`. The benchmark uses
linear RGB8 directly, before display conversion. IDs enumerate template,
size, angle, phase, contrast, blur and grid in that order with grid fastest.

![Triangle input and three matched contours with true edges in black](sampling/triangle.svg)

Case 429 shows the gain along straight edges and the remaining corner
error. Black lines mark the analytic boundary. Inkscape 1.2.2 rendered
the two SVGs at 32 and 128 pixels wide. Even with identical shared
geometry, separate antialiased face fills leave partially transparent
pixels along the seam. On transparent canvases the midpoint SVG had
42 and 88 such pixels respectively, and coverage had 63 and 240.
The score below measures geometry independently of SVG compositing.

## Results and decision

**Keep recovery opt-in.** Triangles and divided rectangles improved at
both sampling densities. The 1.25-pixel strip failed the promotion rule
against pixel outlines at both densities. The three methods share the
same snapped graph and fixed junctions, so the additional junction failure
count is zero by construction. The absolute failure counts still matter.

Each row averages 192 cases equally. Distances are sampled symmetric
means in pixels, with length weighting within each direction. J and F
count cases with incorrect junctions and face counts. Accepted counts
include successful estimates of zero displacement and exclude the frame.

| Template | Grid | Pixel | Midpoint | Coverage | J | F | Accepted / sides |
|---|---:|---:|---:|---:|---:|---:|---:|
| Rectangle (dev) | 8 | 0.22781 | 0.20332 | 0.04605 | 0 | 0 | 85544 / 97444 |
| Rectangle (dev) | 16 | 0.22582 | 0.20111 | 0.03846 | 0 | 0 | 85198 / 97492 |
| Triangle | 8 | 0.22617 | 0.18988 | 0.05889 | 0 | 0 | 74325 / 94480 |
| Triangle | 16 | 0.22616 | 0.18986 | 0.05898 | 0 | 0 | 74297 / 94480 |
| Divided | 8 | 0.23314 | 0.21538 | 0.05298 | 1 | 0 | 94095 / 109258 |
| Divided | 16 | 0.23166 | 0.21379 | 0.05079 | 1 | 0 | 93678 / 109321 |
| Strip | 8 | 20.03463 | 20.06174 | 20.06114 | 69 | 93 | 1286 / 56468 |
| Strip | 16 | 20.03560 | 20.06311 | 20.06258 | 71 | 95 | 1036 / 56392 |

The 1,152 held-out cases split into four groups of 288. Blur dominated
the contrast effect because 24 blurred strips vanished entirely. Each
empty contour incurs a canvas diagonal. Even on the remaining 360 strips,
coverage averaged 0.28039 px against 0.25187 for pixel outlines. Both
sides of a narrow stroke often fall in the same six-sample window.

| Contrast | Blur | Pixel | Midpoint | Coverage | J | F |
|---|---|---:|---:|---:|---:|---:|
| 16 | off | 0.22961 | 0.21620 | 0.10595 | 44 | 44 |
| 16 | on | 13.43681 | 13.43519 | 13.34330 | 26 | 60 |
| 192 | off | 0.22916 | 0.21529 | 0.10272 | 24 | 24 |
| 192 | on | 13.42932 | 13.42249 | 13.34493 | 48 | 60 |

Coverage beat midpoint in 825 held-out cases, tied in 319 and lost in
eight. Against pixel outlines it won 840, tied 24 and lost 288.
The CSV includes maximum sampled distances. These are estimates without
a certified Hausdorff bound.

- **835** is the first junction failure. The divided rectangle retains
  the correct face count. All methods share the failed junction test.
- **1154** is the first lost strip. **1410** shows the largest penalty,
  724.07734 px for an empty contour on a 512-pixel canvas.
- **1200** has the largest regression against midpoint, from 0.16584
  to 0.16772 px. Only eight of 52 sides accepted recovery.
- **1227** has the largest regression against pixel outlines, from
  0.32745 to 0.44012 px. Every side used midpoint fallback.

Two local Linux ReleaseSafe runs produced identical CSV bytes with SHA-256
`ff8b3cfc570a776970abccde588098bb4a6474726ba44abf985e301d1585b4bf`.
Case 429 also reproduced the same row, input, reference geometry and SVGs
in Debug. These trials cover synthetic flat inks with a supplied palette.
They do not establish accuracy for photographs, gradients or transparency.
