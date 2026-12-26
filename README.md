# trace-it

Trace an RGB8 bitmap into editable SVG layers with Zig 0.16.0. Trace-it
finds visible regions, tests which stacking orders are possible under a
convex model, and can complete an object behind an occluder. It uses
deterministic algorithms with no trained models or external dependencies.

**[Download v0.2.0 for Linux x86-64](https://github.com/LynnColeArt/trace-it/releases/tag/v0.2.0)**
· [Release report](docs/release-0.2.0.md) · [MIT license](LICENSE)

The Linux release includes [unified segmentation](docs/segmentation.md).

## Try it

From the extracted package, run the included static Linux example and open
the resulting SVG in Inkscape. Hide Layer 01 to see the completed disk.

```sh
./bin/trace-it-example > layers.svg
```

From a source checkout, use `zig build example > layers.svg` instead.
The [example](examples/trace.zig) generates its input in memory. Applications
supply decoded pixels. No image decoder or command-line converter is included.

## Add the Zig module

From a Zig 0.16.0 project with a package manifest, run

```sh
zig fetch --save=trace_it https://github.com/LynnColeArt/trace-it/releases/download/v0.2.0/trace-it-0.2.0-linux-x86_64.tar.gz
```

For offline use, extract the package under `vendor/trace-it` and add
`.trace_it = .{ .path = "vendor/trace-it" },` to the `.dependencies` table
in `build.zig.zon`. In either case, import the module in `build.zig` using
your executable, target and optimization settings.

```zig
const dep = b.dependency("trace_it", .{ .target = target, .optimize = optimize });
app.root_module.addImport("trace_it", dep.module("trace_it"));
```

## Trace in memory

```zig
const std = @import("std");
const trace_it = @import("trace_it");

pub fn convert(a: std.mem.Allocator, rgb: []const u8, width: usize,
    height: usize, stride: usize, out: *std.Io.Writer) !void {
    var model = try trace_it.trace(a, a, .{
        .data = rgb, .width = width, .height = height, .stride = stride,
    }, .{});
    defer model.deinit();
    try trace_it.svg.writeLayers(out, model, .{});
}
```

Stride is in bytes. The caller flushes the writer. Defaults keep visible
faces separate. To try the hypothesis that all fragments of each color
belong together, pass `.{ .identity = .by_color, .completion = .convex }`
as the last argument to `trace`. See the [flat tracer API and limits](docs/release-0.1.0.md)
before interpreting the result.

## Documentation

- [Research guide](docs/research.md) covers prior work, a proof for convex
  layers, and an exhaustive 3 × 3 example.
- [Research and implementation plan](docs/plan.md) defines the experiments,
  Zig library milestones, and release criteria.
- [Evaluation protocol](docs/evaluation.md) specifies the reference cases,
  measurements, and reproducibility checks.

## Run the first experiment

[Atlas 01](docs/atlas-01.md) enumerates every feasible stacking order on two
small grids. Use Zig 0.16.0 from the repository root.

```sh
zig build test
zig build atlas
zig build replay -- 3x3 16
```

## Solve a labeled image

[The T1 solver](docs/order.md) accepts known object IDs and returns a
partial order, a background contradiction, or a witnessed cycle.
Run `zig build order-costs -Doptimize=ReleaseSafe` to benchmark it.

## Trace RGB pixels

[The T2 tracer](docs/subdivision.md) converts a strided RGB8 bitmap into
four-connected faces with shared edges and oriented boundary walks.
Run `zig build subdivision-costs -Doptimize=ReleaseSafe` for the fragmentation
benchmark.

## Discover a palette

[T7](docs/palette.md) discovers up to 16 colors by default and preserves
every observed color when it fits that budget. In a checkout of main, use
the quantized image with the existing tracer.

```zig
var q = try trace_it.palette.quantize(a, a, image, .{ .max_colors = 8 });
defer q.deinit();
var model = try trace_it.trace(a, a, q.image(), .{});
defer model.deinit();
```

For antialiased artwork, try `.source = .interior` with
`palette.discover` and pass the resulting colors alongside the original
pixels to R1. Run `zig build palette -- 446` to compare both approaches.

## Segment shaded artwork

[T8](docs/segmentation.md) fits affine and radial paints inside connected
regions and estimates subpixel crossings where neighboring paints meet.
Use `trace_it.segmentation.segment(a, a, image, .{})` on sRGB8. The
returned geometry works with `svg.writeSampled` for a flat preview.
Use `result.fill(face_id)` for the spatially varying paint.
Run `zig build segmentation -- 64` for the ramp example.

![T8 regional paint and edge comparison](docs/segmentation/comparison.svg)

## Recover antialiased edges

With a known palette, [R1](docs/sampling.md) estimates subpixel crossings
from linear RGB8 or sRGB and exports visible faces to SVG. This experimental
API is available on main. Run `zig build sampling -Doptimize=ReleaseSafe -- 429`
to reproduce the triangle comparison.

![Sampling and coverage comparison](docs/sampling/triangle.svg)

## Model color variation

[R2](docs/appearance.md) fits constant, affine, radial and two-color band
fills to linear RGB8 pixels. Compare the candidate errors before treating
a color change as a new region. The optional fitter accepts a whole image
or a list of visible pixels. Run `zig build appearance -Doptimize=ReleaseSafe -- 772`
to inspect a radial example. The default tracer still uses flat colors.

## Compute surface normals with Relief

[The R3 experiment](docs/relief.md) uses optional calibrated heights and
surface boundaries to prevent derivatives across depth jumps. Run
`zig build relief -Drelief=true -Doptimize=ReleaseSafe -- 105` for a step
invisible in RGB. Enabling the option fetches a pinned Relief revision.
Ordinary builds use no external packages.

## Recover thin strokes

[T9](docs/strokes.md) is available on main after v0.2.0. Recover editable
centerlines from an existing face mask or from a bitmap with known ink
and paper colors. The latter uses fractional coverage to recover some
strokes lost during palette snapping. Run `zig build strokes -- 1199`
to compare the two SVGs under `zig-out/strokes/`.

![Blurred strips, binary fits and coverage fits](docs/strokes/comparison.svg)

## Compare object groupings

[T3](docs/grouping.md) tests alternative identities for same-color faces,
preserves ambiguous comparisons and reports budget exhaustion. Run
`zig build grouping -Doptimize=ReleaseSafe` to compare hull and junction
evidence on the same scenes.

## Export SVG

[The T4 fitter](docs/fit.md) builds shared lines and cubic Bézier curves
from visible faces. Run `zig build fit` to generate the RGB fixture and
five verified SVGs in `zig-out/fit`. Compare the [exact](docs/fit/boat-0.svg)
and [fitted](docs/fit/boat-499.svg) versions.

![Sailboat traced from RGB pixels](docs/fit/boat-499.svg)

## Edit objects

[The T5 scene API](docs/scene.md) builds editable SVG layers from a chosen
grouping. Hidden completion is opt-in. Open the [example](docs/edits/disk-convex-none.svg)
in Inkscape and hide Layer 01, or run `zig build edits -Doptimize=ReleaseSafe`
to generate the edit trials under `zig-out/edits`.

| Observed | Move the bar | Remove with completion | Remove without completion |
|---|---|---|---|
| ![Observed](docs/edits/disk-convex-none.svg) | ![Moved](docs/edits/disk-convex-move.svg) | ![Completed](docs/edits/disk-convex-remove.svg) | ![Fragments](docs/edits/disk-visible-remove.svg) |
