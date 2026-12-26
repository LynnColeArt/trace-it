# R1 · Frozen sampling experiment

**Claim to test.** Given a known flat palette, a monotone two-color mixture
can localize a boundary more accurately than assigning a whole pixel to its
nearest ink. The primary comparison is against the same dual-grid contour
with every crossing at the midpoint. Also report ordinary T2 pixel outlines.
All three use the same nearest-palette ownership. No generator geometry,
rotation or blur setting enters inference.

## Fixtures

Use a rectangle for development. Hold out a scalene triangle, a rectangle
divided into two colors with two T-junctions, and a thin strip. Geometry
below uses fractions of the canvas measured from its center, y down.

| Template | Coordinates |
|---|---|
| rectangle | half-width 0.30, half-height 0.19 |
| triangle | (−0.31,0.21), (−0.09,−0.30), (0.29,0.14) |
| divided | half-width 0.28, half-height 0.18, split at x = 0 |
| strip | half-width 0.31, total height 1.25 pixels at every resolution |

Use sizes 32, 128 and 512. Rotate about the center through 0, 15, 45 and
90 degrees. Then shift both coordinates together by 0, ¼, ½ or ¾ pixel.
Round rotated vertices to 1/256 pixel. Include boundary samples and give
the right half priority on the divider. Integrate on 8 × 8 and 16 × 16
regular subpixel center grids. Independently apply either no blur or the
separable [1,2,1]/4 kernel before quantization. RGB channels are linear
in this trial. Begin each at 32 and add either 16 or 192 to one channel
per ink (red for background, green for first shape, blue for second).
Supply only the inks in the template, breaking distance ties in palette
order. This gives 384 observations per template.

## Scoring

Sample analytic and recovered segments at uniform subinterval midpoints
no farther than ¼ pixel apart. Measure Euclidean distance to the nearest
opposite segment in each direction, ignoring the frame. Average by length
within each direction, then weight the directions equally. Record the
largest sampled residual separately. This is a sampled boundary metric,
not a certified Hausdorff bound. Charge a canvas diagonal for an empty
target. Score every fallback at its actual output position.

Count interior degree-three or higher vertices. The divided template needs
exactly two three-way junctions within one pixel of their matched targets.
Every other template expects none. Also count cases with unexpected face
counts. Aggregate by equal case weight, per template, blur, contrast and
sampling density. Keep worst paired regressions and replay identifiers.
Require lower mean error on every held-out family against both controls
at both densities without additional junction failures before considering
a default change. A palette-dependent method remains opt-in for unknown
palettes. Do not tune on the held-out set.
