# R2 · Frozen appearance comparison

Test whether a penalty for extra coefficients preserves flat paint and
recognizes smooth ramps and radial shading on opaque RGB8. The input is
linear light. Fit to pixel centers, in channel units 0–255. Minimize
summed squared RGB residuals plus 16 per parameter. Compare constant
(3), affine (9), radial (8 including a free center), and a two-color
axis-aligned band (9 including orientation and two cuts). Break score
ties by fewer parameters then declaration order. Report all scores.
Use a fixed radial search inside the image, then refit the winner on
all samples. Use no depth evidence or reference masks.

Develop on exact flat and horizontal ramp unit tests. Hold out the following
RGB fixtures and all their transforms. Use square sizes 32, 128 and 512,
angles 0, 15, 45 and 90 degrees, and phases 0, ¼, ½ and ¾ pixel in both
axes. Vary contrast (16 or 64), illumination (base 96 or 176) and blur
(none or separable [1,2,1]/4, replicate borders) independently. Round once
to bytes after filtering. Each family has 384 cases.

Use pixel centers relative to the shifted canvas center, divided by width.
Let u,v be the coordinates after rotating the axes. Begin with neutral
base gray B, then add the indicated scalar to all channels.

| Family | Signal |
|---|---|
| flat | 0 |
| ramp | contrast × (u + 0.25v) |
| glow | contrast × (0.5 − distance to (0.13,−0.17) in rotated coordinates) |
| stripe | −contrast where −0.12 ≤ u < 0.12 |
| seam | −contrast where u ≥ 0 |

A dark stripe represents four worlds with the same observation. Paint,
a cast shadow with transmittance (B − contrast)/B, a flush inlay and an
opaque occluder all give identical RGB before and after filtering. The
seam is a genuine material boundary at constant depth. Treat stripe and
seam as appearance tests, never positive labels for occlusion. Separately
enumerate feasible opacity and foreground values for a single observed
linear RGB8 pixel over a known opaque background with round-to-nearest
source-over compositing.

Publish raw case scores, winners, per-family pooled channel RMSE,
model counts and worst regressions against the unpenalized best candidate.
Retain unsupported orientations in the aggregate. Require correct
selection on every flat and ramp, lower pooled error on glow than affine,
and explicit reporting of identical observations before recommending
opt-in use. Keep the flat tracer unchanged.
