# R3 · Frozen geometry comparison

Can surface cuts prevent derivative artifacts? Compare no cuts, known
surface IDs, exact RGB face boundaries from T2, and jumps in a measured
height field. The latter receives extra input. Use no layer ranks as
heights. Keep the default RGB tracer independent.

Develop on a two-plane vertical step. Hold out five families. At sizes
32, 128 and 512, rotate the axes by 0, 15, 45 or 90 degrees, and shift
the center by 0, ¼, ½ or ¾ pixel in both directions. Let u be the
projection of the pixel center relative to this origin on the rotated
x axis. Use a broad band −0.12n ≤ u < 0.12n, a narrow band
−0.625 ≤ u < 0.625, and a paint region u ≥ 0.

| Family | Offset support | Second ink |
|---|---|---|
| aligned | broad | broad |
| hidden | broad | none |
| paint | none | paint region |
| mismatch | broad | paint region |
| thin | narrow | narrow |

Use unit pitch. Add 0.25 or 4 height units on the offset support to
the plane z = x/8 − y/16. The same plane slope holds on each side.
Use RGB8 gray 96 and 160. Block measured jumps strictly above 0.5 per
unit pitch. This is a stated slope prior. Do not adapt it to each step.
Score each right/down link once against the known cuts. Measure angular
error to the analytic facing normal in degrees at every site, charging
90° for an unavailable normal. Report missing counts separately. Publish
all 480 cases, worst regressions and link confusion counts. Compare
paired results by jump and family. Require lower penalized error and fewer
link mistakes on each family before recommending a replacement for RGB.

## Controlled single exposure

Use an independent Lambertian renderer with uniform known albedo 128 or
224, no ambient, cast shadows or interreflection. Compare two slopes
(±1/8, 0), two known unit lights (0,0,−1) and (0.6,0,−0.8), and two
offsets (0 or 4 on the right half of a 32 × 32 tile). Use explicit
midline cuts for every candidate and nearest-byte quantization. Compare
all four candidate height fields by squared residual on the observed
image. Report the complete tied minimum set for each of the 16 inputs.
A signed slope can be identifiable even when component offsets are not.
No unknown lighting, unknown albedo or photographic claims.
