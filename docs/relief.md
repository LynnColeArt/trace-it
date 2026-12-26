# R3 · Relief integration

**Use explicit surface cuts when available.** A derivative across two
disconnected surfaces can invent a steep slope. On 480 synthetic cases
the mean angular error fell from 0.986° without cuts to 0.197° with
known IDs. Height-based cuts missed small jumps and RGB cuts followed
paint even on a continuous surface. The default tracer stays unchanged.

![Normal error on four tiles, with cut sources across columns and unavailable normals in blue](relief/comparison.svg)

## Opt-in API

The [adapter](../src/relief.zig) uses
[Relief 11ec40b](https://github.com/LynnColeArt/relief/tree/11ec40b87e97e5c9df9f64267f0b655c2355f19b).
The revision and Zig package hash are pinned in [build.zig.zon](../build.zig.zon).
With Zig 0.16.0, enable the bridge on the trace-it dependency in your build.

```zig
const dep = b.dependency("trace_it", .{
    .target = target, .optimize = optimize, .relief = true,
});
app.root_module.addImport("trace_it", dep.module("trace_it"));
app.root_module.addImport("trace_it_relief", dep.module("trace_it_relief"));
```

Given a trace-it subdivision, calibrated height field and disjoint
output buffers, call Relief directly on the proposed domain.

```zig
const bridge = @import("trace_it_relief");
const g = bridge.geometry;

fn compute(a: @import("std").mem.Allocator,
    s: *const @import("trace_it").subdivision.Subdivision,
    camera: g.Camera, z: g.Height, out: g.Normals) !usize
{
    var cuts = try bridge.Cuts.fromSubdivision(a, s);
    defer cuts.deinit();
    return g.normalsInto(camera, cuts.domain(), z, out);
}
```

| Constructor | Source and assumption |
|---|---|
| `Cuts.fromSubdivision(a, &s)` | Walk each undirected T2 side once. Every interior face boundary is a candidate surface break. |
| `Cuts.fromLabels(a, w, h, ids)` | Compare packed surface IDs on four-neighbor links. To use a scene, render visible IDs with `try scene.render(ids, .none)`. Zero is a regular label. |
| `Cuts.fromHeights(a, camera, z, max_slope)` | Block links where absolute height difference divided by lateral pitch exceeds the supplied within-surface slope bound. Requires finite measured heights. |

Each result owns two bytes per site. The input need only survive the
constructor. Keep the masks alive while using the borrowed domain or
operators derived from it. The right and down masks permit a link when
nonzero. Frame edges are handled by Relief. Its orthographic camera uses
x right, y down and z away from the viewer. Pitches and heights share a
unit. Supply height strides in elements. Never use layer ranks as heights.
See the pinned [geometry API](https://github.com/LynnColeArt/relief/blob/11ec40b87e97e5c9df9f64267f0b655c2355f19b/docs/geometry.md)
for output layouts and support masks.

## Known-height comparison

The [protocol](relief-protocol.md) was frozen at `731644e`. Each method
gets the same synthetic heights for differentiation. Only the **source
of the cuts** changes. The RGB method uses T2 on the observed colors
alone to propose cuts. The measured method uses a slope limit of 0.5.
The RGB tracer itself has no height information.

Relief uses a forward difference where possible, then a backward
difference. A normal needs both axes. The [scorer](../bench/relief.zig)
compares each normal to the analytic direction (1/8, −1/16, −1) using
the angle from the cross and dot products. A missing normal costs 90°.
Each row averages 48 case means equally. The paint controls have no
actual height step at either setting.

| Family | Jump setting | Uncut | Known IDs | RGB faces | Measured |
|---|---:|---:|---:|---:|---:|
| Aligned | 0.25 | 0.405° | 0.035° | 0.035° | 0.405° |
| Aligned | 4 | 2.033° | 0.035° | 0.035° | 0.035° |
| Hidden | 0.25 | 0.405° | 0.035° | 0.405° | 0.405° |
| Hidden | 4 | 2.033° | 0.035° | 2.033° | 0.035° |
| Paint | 0.25 | 0° | 0° | 0.029° | 0° |
| Paint | 4 | 0° | 0° | 0.029° | 0° |
| Mismatch | 0.25 | 0.405° | 0.035° | 0.435° | 0.405° |
| Mismatch | 4 | 2.033° | 0.035° | 2.063° | 0.035° |
| Thin | 0.25 | 0.426° | 0.879° | 0.879° | 0.426° |
| Thin | 4 | 2.121° | 0.879° | 0.879° | 0.879° |

Across the [raw trials](relief/cuts.csv), count each right/down link
once per method. A positive is a blocked internal link. Missing normals
count pixels separately and include isolated samples at the frame.

| Method | True cuts | False cuts | Missed cuts | True continuations | Missing normals | Mean |
|---|---:|---:|---:|---:|---:|---:|
| Uncut | 0 | 0 | 215,290 | 89,026,310 | 0 | 0.986° |
| Known IDs | 215,290 | 0 | 0 | 89,026,310 | 15,020 | 0.197° |
| RGB faces | 109,418 | 56,504 | 105,872 | 88,969,806 | 14,980 | 0.682° |
| Measured | 107,645 | 0 | 107,645 | 89,026,310 | 7,510 | 0.263° |

Measured cuts improved on RGB in 180 cases, tied in 240 and lost in
60. At the large jump all 107,645 true cuts were detected. At the
small jump all 107,645 were missed. This separation follows directly
from the chosen slope bound and noiseless plane. It cannot establish
performance on noisy sensors or steep continuous surfaces.

- **105** shows the largest gain over RGB, 4.807° to 0°. A uniform ink
  hides the entire step.
- **8** shows the worst regression against RGB, 0° to 0.949°. The
  smaller jump stays below the threshold.
- **400** shows why even exact cuts can score worse than no cuts.
  Isolating the diagonal strip removes one derivative axis at 36 sites.
  Penalized error rises from 1.213° to 3.164°. Returning an invalid flag
  preserves the distinction between missing evidence and zero slope.

## What can one exposure determine?

The [lighting trials](relief/light.csv) compare four candidate height
fields against independently rendered linear grayscale intensities.
Candidate number k has slope −1/8 for k = 0,1 or +1/8 for k = 2,3.
Odd numbers add four units on the right half. The midline is a known
cut throughout. Bit k of `winner_mask` records a minimum squared residual.

| Known light | Cases | Minimum set | Identifiable within this family |
|---|---:|---|---|
| Frontal | 8 | All four (mask 15) | Neither sign nor offset |
| Oblique | 8 | 0 and 1, or 2 and 3 (mask 3 or 12) | Slope sign only |

Even two flat patches separated by a cut can move independently in
depth without changing their normals. Here each component has enough
samples for both derivatives. Adding a constant to one component
cancels in every allowed difference. With known uniform albedo, frontal
light also gives the same dot product for opposite slopes. Oblique light
breaks this sign symmetry. For example, albedo 224 produces bytes 161
and 194 under the oblique light, and 222 for both under frontal light.
These are controlled hypothesis tests with no shadows, perspective or
unknown paint. They leave absolute layer separation unresolved.

## Replay

From the repository root, use Zig 0.16.0. The first opt-in build needs
network access unless the pinned package is already cached.

```sh
zig build test
zig build test -Drelief=true
zig build test -Drelief=true -Doptimize=ReleaseSafe
zig build relief -Drelief=true -Doptimize=ReleaseSafe > cuts.csv
zig build relief -Drelief=true -Doptimize=ReleaseSafe -- light > light.csv
cmp cuts.csv docs/relief/cuts.csv
cmp light.csv docs/relief/light.csv
zig build relief -Drelief=true -- 105
```

An ID from 0 to 479 prints four rows and writes
`zig-out/relief/<id>.ppm` with vertically stacked error maps in CSV order.
Red intensity is four times the angle in degrees, saturated at 255.
Cyan marks missing normals. The figure groups the red values at 40°.
The runner was committed at `6ded8ba`. Debug matched ReleaseSafe on
the 16 lighting trials and ten replay IDs (0, 1, 8, 9, 97, 105, 385,
387, 392, 393). A clean source archive passed the default tests with
package fetching disabled and an empty package directory.
The opt-in module imports also built in a separate Zig consumer.
Two local Linux ReleaseSafe sweeps produced identical cut CSV bytes
with SHA-256 `272515d716e0ec30ad7deef362642a581054cc449be4df6de540f186620448b4`.
