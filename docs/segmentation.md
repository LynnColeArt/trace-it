# T8 · Unified antialiasing and appearance-aware segmentation

The [segmenter](../src/segmentation.zig) combines [palette discovery](palette.md),
[regional paint fitting](appearance.md) and [subpixel boundary recovery](sampling.md).
It works on opaque, strided RGB8. The result describes visible faces.
Color variation and region boundaries do not establish object identity,
depth or occlusion. The existing exact `trace` API stays unchanged.

```zig
const tr = @import("trace_it");
var result = try tr.segmentation.segment(allocator, scratch, image, .{});
defer result.deinit();

const s = &result.geometry.subdivision;
const ids = try s.faceMap(scratch);
defer scratch.free(ids);
const paint = result.fill(ids[y * s.width + x]).?;
const linear_rgb = paint.pixel(x, y);
try tr.svg.writeSampled(writer, &result.geometry, .coverage);
```

Indices x and y address pixel centers. The caller owns the result and can
release the input and scratch storage after the call. Deinitialize only
the result. The subdivision and crossings belong to it. The optional
`fill` lookup returns null for exterior face 0 or an invalid ID. Paints
are linear RGB8, even for sRGB input. Use `sampling.display` to convert
them for display. The sampled SVG is a **flat preview** using one swatch
per face. Gradient SVG generation is deferred to T10.

![Regional paint previews, face counts and boundary errors](segmentation/comparison.svg)

## Decisions and fallback

1. Discover a palette using T7. The default `palette_options` uses
   `.source = .interior` and `.encoding = .srgb`. For linear input set
   both fields explicitly. The palette budget bounds fallback colors.
   Regional paints have their own limit.
2. Decode a linear RGB8 working image. Flood four-neighbor links with
   absolute changes of at most `link_delta` (8) in every channel. Exclude
   pixels incident to rejected links from fitting. Require `min_support`
   (12) interior pixels. Uniform cores get constant paint. Otherwise
   run R2 on the sorted core indices. Reject band fits and any model
   exceeding `tolerance` (2) in any interior channel. At most 128 eligible
   components are examined. If the budget runs out, `budget_exhausted`
   is true and the whole image falls back to T7 plus R1. The same path
   applies when no gradient survives.
3. Assign pixels agreeing with their local paint. At unresolved sites,
   consult only the original assignments within three pixels on each axis.
   Exactly two neighboring paints can supply a mixture. Evaluate both
   at this site, choose the closer endpoint by coverage and break half ties
   by first raster encounter. Use the nearest palette entry for unsupported
   sites, including junctions with three or more candidate paints.
4. Segment by paint index with T2. Equal preview colors therefore cannot
   silently fuse different models. For each six-sample R1 profile evaluate
   both paints separately at every sample. Intersect each channel's
   admissible interval for t in C ≈ A + t(B − A) with [0,1]. Clip the
   least-squares estimate to the feasible set using rational comparisons.
   Identical endpoints or an empty intersection decline recovery. Require
   pure ends within tolerance, monotonic weights and one ownership switch.
   Integrate the weights in millionths, clamp accepted shifts to ±499
   millipixels, and leave unsupported crossings at midpoint. Both half-edges
   use one crossing. Junction and frame anchors stay fixed.

The method may split a steep ramp, merge a low-contrast seam, or interpret
a thin third ink as an edge mixture. R2's bounded radial search and the
linear RGB8 working precision also limit recovery. The palette fallback
does not reconstruct a stroke missing from the input. Use exact tracing
when every observed color boundary must survive.

## Development comparison

The [runner](../bench/segmentation.zig) renders flat, affine and radial
paint next to a contrasting flat fill. A step is horizontal or vertical,
shifted by −0.375, −0.25, 0, 0.25 or 0.375 pixel. Sizes are 32, 128 and
512. The generator mixes center-sampled paints with exact box coverage,
rounds to linear RGB8, and optionally encodes sRGB. Both methods get the
same observed bytes and discovered palette. No masks or geometry enter
either fit.

A layout is exact when every expected center link crosses a boundary
and there are no other nonframe sides. For each expected link score
absolute offset error in pixels. A missing crossing costs 0.5 px.
Extra links are counted separately. Each case contributes equally.

| Family | Exact layouts, T7 + R1 | Exact layouts, T8 | Mean error, T7 + R1 | Mean error, T8 |
|---|---:|---:|---:|---:|
| Flat | 60/60 | 60/60 | 0.00060 | 0.00060 |
| Affine | 0/60 | 60/60 | 0.24250 | 0.00215 |
| Radial | 12/60 | 60/60 | 0.24897 | 0.00217 |
| Total | 72/180 | 180/180 | 0.16402 | 0.00164 |

T7 plus R1 introduced 150,968 extra sides and missed 88. T8 recovered
all 40,320 expected crossings without extras. Case 126 had the largest
T8 mean error, 0.00397 px. Cases 68 and 78 exposed a one-pixel fragment
with the initial unconstrained projection. They motivated the channel
interval check. These are development results, with no claim of held-out
accuracy on photographs, blur, textured surfaces or general contours.
Separate tests cover diagonal ownership between two ramps, stride padding,
allocation failures, equal swatches and budget exhaustion.

## Reproduce

```sh
zig build test
zig build segmentation -Doptimize=ReleaseSafe > segmentation.csv
cmp segmentation.csv docs/segmentation/results.csv
zig build segmentation -- 64
zig build segmentation -- 124
```

Pass any ID from the [paired CSV](segmentation/results.csv) for two SVG
previews and two PPM paint renders in `zig-out/segmentation/`. PPMs show
paint evaluated at assigned pixel centers. The plot uses those renders.
Two local ReleaseSafe runs produced identical CSV bytes, SHA-256
`9e0188aeb65a8928c8baec72e19806757019ad6dc8043bef8d38ad5aae06d889`.
