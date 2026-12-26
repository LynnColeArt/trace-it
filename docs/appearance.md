# R2 · Appearance modeling

**Decision.** Use the fitter to compare paint hypotheses on a supplied
region. Keep depth, identity and occlusion independent of this choice.
The three smooth families were identified in every trial. Diagonal
stripes and seams show why the winning model alone cannot establish that
a surface is smooth. The default tracer and its flat SVG paints are unchanged.

![Five inputs and four fitted paints with per-channel error and selected model](appearance/comparison.svg)

## Using the library

Supply **linear RGB8** pixels with the original row stride. If you have
a scene built from a label raster, use its visible offsets with a color
image of the same dimensions. Exclude inferred pixels behind occluders.
Omit `.pixels` to fit the whole image. The fitter can also accept a
region supplied independently of trace-it.

```zig
const trace = @import("trace_it");
const report = try trace.appearance.fit(linear_image, .{
    .pixels = object.visible,
    .penalty = 16,
});
const chosen = report.selected();
const rgb = chosen.fill.pixel(x, y);
const affine = report.candidates.get(.affine); // optional Candidate
```

`pixels` contains row-major pixel indices, independent of byte stride.
Repeated indices count as repeated observations. Use a stable ordering
for reproducibility. An empty list or an out-of-range offset is an error.
The report is a value with no allocations or borrowed slices.
`predict(x,y)` evaluates an unclipped RGB vector at pixel index (x,y).
`pixel(x,y)` rounds and clamps to linear bytes. For display use
`trace.sampling.display(rgb, .linear)`. No segmentation or automatic
sRGB decoding occurs here.

## Model comparison

The [implementation](../src/appearance.zig) minimizes the sum of squared
residuals over all channels and supplied pixels, plus λ times the parameter
count. The configurable default λ = 16 uses squared byte units. Exact
ties prefer fewer parameters, then the order below. A missing candidate
lacks usable spatial support. Each candidate retains its coefficients,
unpenalized SSE, parameter count and penalized cost.

| Fill | Parameters | Estimator |
|---|---:|---|
| Constant | 3 | Mean RGB |
| Affine | 9 | Centered least squares on x and y, with independent slopes per channel |
| Radial | 8 | Common center and a linear function of radius per channel |
| Band | 9 | Two mean colors, orientation and two parallel cuts |

For collinear points the affine fit uses the coordinate with greater
spread and charges six parameters. The radial search starts with a 5 × 5
grid spanning pixel centers inside the image. Eight refinements halve the
spacing around the best center. At most 1,024 stratified observations
guide the search. The final coefficients and residuals use the full
region. This bounded search can miss an optimum or a center outside the
image. The band search tries every nonempty horizontal and vertical
interval with a nonempty complement, grouping each axis into at most 512
bins. It maximizes the sum of squared color sums divided by their counts.
A band touching the frame can model a single seam.

**Smallest penalty counterexample.** Two adjacent gray pixels 0 and 1
admit an exact one-dimensional ramp. A constant 0.5 costs 1.5 in RGB
squared error but saves three parameters. The default chooses constant,
while λ = 0 chooses affine. A single pixel cannot show this tradeoff.

## Held-out results

The [frozen protocol](appearance-protocol.md) covers 384 trials per family.
The [runner](../bench/appearance.zig) fits only the observed RGB image.
Each cell is pooled channel RMSE in linear byte units, computed as the
square root of total SSE divided by total channel count. Larger images
therefore contribute more pixels. Winners count each case once.

| Family | Constant | Affine | Radial | Band | Selected | Winners |
|---|---:|---:|---:|---:|---:|---|
| Flat | 0 | 0 | 0 | 0 | 0 | 384 constant |
| Ramp | 13.883 | 0.289 | 4.003 | 8.400 | 0.289 | 384 affine |
| Glow | 8.604 | 5.863 | 0.289 | 6.371 | 0.289 | 384 radial |
| Stripe | 20.352 | 20.351 | 18.589 | 13.108 | 12.939 | 288 band, 96 radial |
| Seam | 23.300 | 12.157 | 13.433 | 11.642 | 8.881 | 288 band, 96 affine |

The penalty incurred zero increase over the lowest candidate RMSE on
these 1,920 cases at the recorded precision. This suite offers little
evidence for choosing a particular positive λ. The two-pixel example
shows how small features can be lost.

At 0° and 90° the selected band had pooled errors of 0.799 for stripes
and 0.569 for seams. At 15° it still won every case, with errors of
15.077 and 11.616. At 45° every stripe selected radial and every seam
selected affine. Case **1374** had the largest selected error, 28.990.
The modeled stripe can only align with an axis. Inspect residuals before
using a fill, especially when all the choices fit poorly.

## Identical observations, incompatible edits

Case **1152** has a gray stripe of 80 against gray 96. A painted stripe,
a coplanar inlay, a shadow transmitting 5/6 of the incident light and a
front strip of opaque gray 80 all yield the same samples. The same blur
preserves this equality. Removing a shadow or lifting the front strip
reveals 96. Moving an unrelated light leaves the painted stripe at 80.
The [paired test](../bench/appearance.zig) constructs the shadow separately
and checks equal RGB and equal reports. The seam family also places a
real material change on a single plane.

**Transparency is a separate inverse problem.** The [opacity module](../src/opacity.zig)
assumes one unpremultiplied linear RGB8 foreground F over a known opaque
background B, with integer alpha a from 0 through 255. The observation is
the nearest integer to (aF + (255 − a)B) / 255 in each channel.
`trace.opacity.foregrounds(observed, background, alpha)` returns an inclusive
RGB box or null. The bounds follow from requiring the numerator to lie
within 127 of 255 times the observed byte. At alpha zero all colors work
if the observation equals B. Use `trace.opacity.over` to verify a choice.

Even **one pixel** of 80 over 96 admits 214 distinct alpha bytes, from
42 through 255. Black at alpha 42 and gray 80 at alpha 255 both work.
The [complete list](appearance/1152-opacity.csv) gives the same independent
interval for each channel in this gray example. No prior selects one
explanation.

## Reproduction

With Zig 0.16.0, from the repository root, run

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build appearance -Doptimize=ReleaseSafe > appearance.csv
cmp appearance.csv docs/appearance/results.csv
zig build appearance -Doptimize=ReleaseSafe -- 1152
```

Pass any ID from the [raw CSV](appearance/results.csv) to write the input,
four predictions as display-encoded PPM files, and the central pixel's
opacity table under `zig-out/appearance/`. Only the separate opacity
experiment receives the declared base color. The comparison figure uses
cases 420, 772, 1156, 1220 and 1604.

Protocol commit `9771206`, implementation and runner `d5d94d8`.
Two local Linux ReleaseSafe runs produced the same CSV with SHA-256
`b64bdaea7d566c75fcffc3d51551367f5f9fdfd5e5dd6b75965eb0b637085568`.
Case 1152 also matched byte-for-byte in Debug, including the five images
and opacity table. Floating-point results have only been checked locally.
The holdouts are synthetic grayscale images. Separate unit tests cover
independent channel slopes, strided buffers and selected subsets.
