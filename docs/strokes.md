# T9 · Thin strokes and centerlines

Use this opt-in API on **main after v0.2.0**. It returns editable
centerlines, one width per connected component, and the original pixel
indices for both accepted and declined components. It makes no stacking
decision at a crossing. The ordinary filled-face tracer stays unchanged.

![Three blurred 1.25 pixel strips and the results of fitting binary and fractional masks](strokes/comparison.svg)

## Choose the evidence

When the two source colors are known, use the original pixels. This
retains coverage below the threshold for assigning a whole pixel to the
foreground. The input and both colors must share the same transfer function.

```zig
const tr = @import("trace_it");
const ink = tr.strokes.Ink{
    .paper = .{ 255, 255, 255 },
    .foreground = .{ 15, 23, 42 },
    .encoding = .srgb,
};
var lines = try tr.strokes.recover(allocator, scratch, image, ink, .{});
defer lines.deinit();
try tr.svg.writeStrokes(writer, &lines, tr.sampling.display(ink.foreground, ink.encoding));
```

For an existing [T8](segmentation.md) region, select its face ID from a
packed label map. The same entry point accepts object IDs from
`scene.render`. Zero is an ordinary selectable ID.

```zig
const s = &result.geometry.subdivision;
const ids = try s.faceMap(scratch);
defer scratch.free(ids);
var lines = try tr.strokes.fromLabels(allocator, scratch, s.width, s.height, ids, face_id, .{});
defer lines.deinit();
```

All inputs are borrowed for the call. The owned result groups paths
under `components`. The `pixels` slice uses row-major indices before
thinning. Each `Path` has pixel-space `points`, a `closed` flag and a
`length()` method. The options `max_width` and `min_length` default to
3 pixels each. A declined component retains its pixels with no paths.

The [SVG writer](../src/svg.zig) takes a display sRGB color, writes one
group per accepted component and gives each path its own ID. Straight
strokes have butt caps. Graph chains have round caps and joins. Closed
paths use Z. The writer omits the paper and declined components. In a
mixed drawing, keep the original fills for declined regions. Avoid
drawing both a recovered stroke and the full original fill for that ink.

## How it works

**Measure coverage.** Decode RGB to linear 16-bit channels using the
[T7 metric](palette.md). Project each sample onto the segment from
paper to ink and clamp its coefficient to [0,1]. Reject off-axis
samples beyond the R1 channel tolerance (257 for linear or 600 for
sRGB), and coefficients below 1/32. Store accepted weights in 16 bits.
The `.snapped` control assigns unit mass only above half coverage. Equal
paper and foreground colors are invalid. A label mask uses unit weights.

**Separate components.** Use eight-neighbor connectivity. A diagonal
graph edge is unnecessary if either two-step orthogonal route exists.
Separate components are never stitched across an empty gap. For support
without a filled 2 × 2 block, only an open chain with two endpoints and
no branches is eligible for straightening. This protects a one-pixel
spur even when it contributes very little mass.

**Fit a line.** Compute the weighted centroid and covariance of pixel
centers. For a uniform rectangle the major-axis variance is length
squared divided by 12. Adding the pixel footprint variance of 1/12
gives the length estimate sqrt(12λ + 1), with λ the larger covariance
eigenvalue. Place endpoints half this distance either side of the
centroid along the principal direction. Estimate width as total mass
divided by length. Require elongation of at least three, bounded
transverse spread and displacement, and a single run per transverse
section. These checks are heuristics. Blur and rounded caps can bias
the extent, and a slight bend can still be straightened.

**Trace a graph.** For other components, remove boundary samples in
four directional passes per round, rechecking the local ring after
each deletion. Keep endpoints and require one contiguous arc of
foreground neighbors. Skip thinning for already thin support. Decline
residual solid 2 × 2 blocks after four rounds. Walk each graph edge
once between endpoints and junctions, then close remaining cycles.
A component shares an approximate width equal to its mass divided by
total graph length plus half a pixel of length per open endpoint.
Very short or wide fits are declined. The graph path can retain pixel
staircases and directional bias. Variable-width calligraphy, ambiguous
touches and merged blur halos remain limitations.

The [implementation](../src/strokes.zig) uses a bounded number of
passes and linear space in the raster and emitted graph. It retains
only the component pixels, paths and their points after the call.

## Evaluation

The [protocol](strokes-protocol.md) uses all 384 synthetic 1.25-pixel
strips from [R1](sampling.md). The [runner](../bench/strokes.zig)
supplies the original ink pair to both methods. It evaluates geometry
against the known short-side midpoints of each rectangle. These are
reused fixtures with calibrated colors. T9 does not infer a missing
foreground color from a blended stroke.

One successful recovery requires exactly one component and one open
path. Binary snapping succeeded in 312 cases, lost all ink in 24, and
failed the single-path check in another 48. Fractional coverage recovered
a single straight path in all 384, including the 24 lost by snapping.

Mean absolute errors in pixels on the **312 shared successes** follow.
The center metric samples 128 reference points against the recovered
polyline. The endpoint metric uses the better orientation. Width and
length errors expose mistakes hidden by the one-way center metric.

| Input | Center | Width | Length | Endpoints |
|---|---:|---:|---:|---:|
| Snapped | 0.09128 | 0.34574 | 1.23656 | 0.68286 |
| Coverage | 0.01552 | 0.01622 | 0.07527 | 0.04753 |

Across all 384 cases, coverage averaged 0.01290 px center error,
0.01455 px width error, 0.08234 px length error and 0.04994 px endpoint
error. Charging one canvas diagonal per failure raises the snapped
center metric to 59.47113 px. This large penalty dominates the snapped
aggregate. The table below separates successes by contrast and blur.

| Blur | Contrast | Snapped successes | Coverage successes | Coverage center error | Coverage width error |
|---|---:|---:|---:|---:|---:|
| Off | 16 | 96/96 | 96/96 | 0.01313 | 0.01988 |
| Off | 192 | 96/96 | 96/96 | 0.01285 | 0.01486 |
| On | 16 | 60/96 | 96/96 | 0.01285 | 0.01308 |
| On | 192 | 60/96 | 96/96 | 0.01278 | 0.01035 |

Coverage improved the recorded center metric in 302 cases, tied in 77
and regressed in five. The largest regression, case **1312**, went from
0.00017 to 0.00075 px. Case **1160** had the largest coverage center
error (0.05051 px). Case **1472** had the largest coverage width error
(0.07582 px). Cases **1158**, **1199** and **1223** are pictured above.
The centerline trials do not measure general curved stroke accuracy.
Separate tests exercise gaps, dots, diagonals, bends, thin and thick
cycles, junctions, one-pixel branches, a filled square, sRGB row
padding, off-axis paint, allocation failures and SVG closure.

## Replay

```sh
zig build test
zig build strokes -Doptimize=ReleaseSafe > strokes.csv
cmp strokes.csv docs/strokes/results.csv
zig build sampling -- 1199
zig build strokes -- 1199
```

Use IDs 1152 through 1535. The sampling step writes the display input
under `zig-out/sampling/`. The stroke step writes both SVGs under
`zig-out/strokes/`. The [raw CSV](strokes/results.csv) leaves undefined
width, length and endpoint errors blank. Two local ReleaseSafe runs
matched byte for byte with SHA-256
`34dda6536cb7896ea2a7a1d9710f5a8b3f94c879decf68a69d5d8e43bc08a3cd`.
