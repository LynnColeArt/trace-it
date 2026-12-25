# T5 · Editing behind an occluder

**Decision.** Keep hidden geometry opt-in. The least convex footprint gave
the lowest exposed-pixel error on both held-out solid shapes. Two cut pieces
can produce exactly the same bitmap as a solid shape. For those pieces,
leaving the gap empty gave the correct edit.

| Observed | Move the bar | Delete, convex | Delete, visible pieces |
|---|---|---|---|
| ![Observed](edits/disk-convex-none.svg) | ![Moved](edits/disk-convex-move.svg) | ![Completed](edits/disk-convex-remove.svg) | ![Fragments](edits/disk-visible-remove.svg) |

Open [the editable SVG](edits/disk-convex-none.svg) in Inkscape and hide
Layer 01. The flat sections of the revealed disk show what the convex model
can guarantee from the available samples. It has no circularity assumption.

## Build an owned scene

```zig
const std = @import("std");
const trace = @import("trace_it");

pub fn example(a: std.mem.Allocator) ![]u8 {
    const rear = trace.subdivision.RGB{ 224, 86, 50 };
    const front = trace.subdivision.RGB{ 22, 64, 78 };
    const pixels = [_]trace.subdivision.RGB{ rear, front, rear };
    var s = try trace.subdivision.trace(a, a, .{
        .data = std.mem.asBytes(&pixels), .width = 3, .height = 1, .stride = 9,
    });
    defer s.deinit();
    var search = try trace.grouping.infer(a, a, s, .{});
    defer search.deinit();

    // Here candidate 1 joins the two red samples under the central bar.
    var model = try trace.scene.build(a, a, s, search, .{
        .candidate = 1, .method = .convex,
    });
    defer model.deinit();
    return trace.svg.layers(a, model, .{
        .labels = &.{ "Rear", "Bar" },
        .edit = .{ .move = .{ .id = 2, .dx = 1, .dy = 0 } },
    });
}
```

The caller frees the SVG bytes. Use `.edit = .{ .remove = 2 }` for removal,
or omit the edit to keep both objects in place. Each edit is applied to the
unchanged scene. Integer translations clip at the viewport. Labels are
optional UTF-8 strings indexed by object ID minus one. The writer escapes
XML attributes and rejects invalid labels. It preserves the original numeric
layer names and object IDs across edits of a scene. IDs are local to a
chosen partition.

[Scene construction](../src/scene.zig) takes a persistent allocator, scratch
allocator, T2 subdivision, matching T3 search and options. It copies the
required data. The inputs may be released after construction. Use
`model.render(out, edit)` with a width × height u32 slice for an object-ID
render. Zero is transparent unless a visible background was declared at T3.
In that case the scene uses its color for a full-frame backdrop.

## Evidence and failure behavior

- Defaults are candidate 0 and `.visible`. Choose a candidate from the
  [grouping search](grouping.md) explicitly. The same-color control is index
  1 only when it differs from the separate control. Selection does not
  certify identity, even when the search is complete.
- `selected_map` and `evidence` preserve the requested hypothesis and its
  direct witnesses, contradiction or cycle. `search_complete` records
  budget exhaustion. For cycles, exposed background contradictions or
  preference conflicts, `fallback` identifies the reason and the output
  uses the original separate pieces. No synthetic completion is attempted.
- `front_to_back` is a deterministic linear extension. Only a direct
  witnessed edge from the visible owner to the proposed rear object allows
  an added sample. A tie in paint order provides no permission. Reject the
  whole object's proposal if one sample would cover background or
  unwitnessed ink. Other objects remain eligible.
- Each object retains its source face IDs, observed and inferred row-major
  pixel offsets, status and closed boundary walks. An arc with nonzero
  `hidden_by` bounds inferred ink under that covering object. A fully
  internal patch may add samples without adding a perimeter. The source
  subdivision is unchanged.
- After acceptance, retrace the union of visible and inferred samples in
  its local bounding box. The zero-area hull of two sample centers can
  therefore produce a drawable one-pixel stroke. Compare the unedited
  object-ID render with the source at every center before returning.
  SVG groups paint back to front with exact integer boundaries and
  even-odd fill. The cubic proposals below are sampled before vectorization.
  This export does not apply T4 smoothing to the completed masks.

## Four completion methods

[The proposal code](../src/completion.zig) supports `.convex`, `.straight`,
`.tangent` and `.regularized`. The first adds the grid centers inside the
hull of all visible samples of the selected object. The others interpolate
upper and lower pixel boundaries across empty columns or, if unsupported,
empty rows. They require single-interval profiles, reject disconnected or
crossed bridges, and leave unsupported cases unchanged. They are alternative
shape hypotheses, without a guarantee of convexity.

For a gap of normalized length one, let d be the displacement between
endpoints. Straight continuation uses endpoint derivatives d. Tangent
continuation estimates derivatives a and b by one-sided secants over up
to half the span on each flank. The regularized Hermite curve minimizes

    integral_0^1 (f''(t))² dt + 4 ((f'(0) − a)² + (f'(1) − b)²).

The derivative pair solves a two-by-two system with diagonal 8,
off-diagonal 2 and right-hand side (6d + 4a, 6d + 4b). This penalizes
second derivatives of the boundary profile. It is an approximation to
bending energy for small slopes. The implementation uses six fractional
bits for derivatives and nearest-integer boundary sampling.

## Measured results

[Protocol frozen before implementation](edit-protocol.md) ·
[Raw counts and worst regressions](edits/results.csv) ·
[Trial code](../bench/edits.zig)

The table reports pooled wrong-color percentages over **newly exposed
pixels**. Each entry gives deletion / translation. Each family has 48
transforms, totaling 580,340 exposed pixels for deletion and 483,460 for
translation. Larger inputs carry more weight. Rejected and unsupported
proposals contribute their visible fallback.

| Family | Visible | Convex | Straight | Tangent | Regularized |
|---|---:|---:|---:|---:|---:|
| Disk | 76.40 / 75.30 | 2.98 / 3.14 | 39.62 / 46.77 | 39.20 / 46.39 | 38.40 / 45.67 |
| Actual gap | 0 / 0 | 73.43 / 72.15 | 36.79 / 28.53 | 39.23 / 30.73 | 38.42 / 30.00 |
| Held-out ellipse | 57.44 / 55.43 | 2.01 / 2.12 | 29.67 / 35.02 | 29.28 / 34.67 | 28.85 / 34.28 |
| Held-out diamond | 53.96 / 51.83 | 10.40 / 10.94 | 32.07 / 36.71 | 28.69 / 33.67 | 29.82 / 34.69 |

Convex completion added samples in all 48 trials per family. Tangent and
regularized bridges succeeded in 24 per family. Straight bridges succeeded
in 24 disk and gap cases, 25 ellipses and 26 diamonds. A missing axial
gap or unavailable tangent support limits these methods on rotated inputs.
On the ellipse, a single tangent trial regressed by 55.69 percentage points
against convex deletion. The CSV records maximum signed changes in parts
per million, explicit rejections and uncovered counts. Unsupported cases
are the remainder for these one-gap completion trials.

There were zero unedited sample changes, errors outside the edit footprints,
wrong destination pixels or transparent holes. Uncovered samples show the
declared background and can still be wrong. The held-out results condition
on a selected color grouping, not automatic identification. The identical
disk and gap inputs force the same output. No method wins both.

## Reproduce

At [4b05213](https://github.com/LynnColeArt/trace-it/tree/4b05213) all 48 tests passed with Zig 0.16.0 in Debug and ReleaseSafe. Two ReleaseSafe runs produced identical CSV and SVG bytes.

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build edits -Doptimize=ReleaseSafe > results.csv
python3 bench/check_edits.py
```

The final command is optional. The [independent render check](../bench/check_edits.py)
uses Inkscape 1.2.2 and Pillow 10.2.0. All 60 SVGs from the unrotated,
unshifted 128-pixel fixtures matched the object renderer pixel for pixel.
The check also verifies stable IDs and identical SVG bytes for the paired
disk and gap. The library itself has no third-party dependencies.
