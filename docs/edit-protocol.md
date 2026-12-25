# T5 edit trials

Freeze this design before implementing the estimators. Development uses a
disk of radius 0.28 canvas widths. Its paired control removes every rear
sample hidden by the bar, leaving two distinct caps. Both produce the same
RGB observations. The held-out shapes are an ellipse with radii 0.30 and
0.21 and a diamond with half-diagonals 0.29 and 0.23. All are centered.
The foreground rectangle has half-width 0.09 and half-height 0.36.

Use point samples on square canvases of side 32, 128 and 512. Rotate both
objects together by 0, 15, 45 and 90 degrees. Move the common center by
0, 1/4, 1/2 or 3/4 pixel in both dimensions together. Use strict interior
tests and the rotation constants from the T3 experiment. Keep all 48
transforms of each family, including failed proposals.

Trace the three-color bitmap with a declared background and the same
one-object-per-color hypothesis for every completion method. This conditions
the experiment on a user choice, without passing generator labels to the
solver. The visible-only control keeps fragments separate. Compare the
minimal convex mask, straight interpolation, tangent-matched cubics and
regularized cubics. Delete the bar, then independently translate it right
by a quarter canvas width with clipping. Never refit after either edit.

For each family, edit and method report counts of accepted completions,
wrong colors on newly exposed pixels, exposed pixels lacking any foreground
coverage, transparent holes and color errors outside the union of old and
new bar footprints. Report the worst per-case change in error fraction
against the convex method. Check the unedited image exactly. See the
[promotion rule](evaluation.md). The paired ambiguity precludes choosing
between a solid rear object and a physical gap from the input alone.
