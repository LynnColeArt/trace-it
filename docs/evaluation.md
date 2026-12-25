# Layer recoverability atlas

This protocol defines the planned tests for the [implementation stages](plan.md).
The tiny-grid totals come from the [exploratory calculation](research.md).
All other experiments are prospective.

## 1. Exact reference for T0 and T1

Index pixels by k = y·width + x, starting at the upper left. Encode
background, A and B as ternary digits 0, 1 and 2. The image ID is the sum
of digit k times 3ᵏ. Count all orientations and both labelings. Skip images
missing either object. Background may be absent.

Use an independent finite construction for the reference. Start with the
full 3 × 3 grid. For every nonzero integer normal (a,b) with both coordinates
between −2 and 2, form the half-planes ax + by ≤ t for t equal to each
observed projection. Retain existing masks and their intersections with each
half-plane, deduplicating by nine-bit mask. Drop the empty mask. Every polygon
edge between grid points has a perpendicular in this set. Opposite inequalities
handle a line and axis bounds can truncate it to a segment or point.

For each ordered pair of masks F and R paint R first and F last. Skip fully
hidden R. Set the A-front bit of the image with A = F and B = R ∖ F, and
the B-front bit of the swapped image. Repeated observations set the same bit.
Reference construction must never call the production hull or graph routines.

| Check | Expected |
|---|---:|
| Nonempty masks | 213 |
| Eligible observations | 18,660 |
| A front only | 2,371 |
| B front only | 2,371 |
| Both bits | 5,308 |
| Neither bit | 8,610 |

Compare **every image ID**, since matching totals can hide compensating
errors. Verify witnesses by checking the sample label and containment in
every reference mask containing the rear object's visible samples. Verify
cycle closure. A background rejection and a cycle can coexist. Accept either
valid explanation. Repeat on a 2 × 3 grid with three visible labels and six
possible orders, extending the encoding to base four.

An exploratory half-plane enumeration gives 48 nonempty masks for the
2 × 3 grid. Of 2,100 eligible images, 108 admit no order, 12 admit one,
12 admit two, 384 admit three and 1,584 admit all six. No image admits
exactly four or five. This checks that the solver can express partial
orders beyond a single comparison. Reproduce these counts in Zig as well.

For a failing case retain the grid, expected and actual order sets, witnesses,
grouping, and command to reproduce it. Reduce by cropping or removing labels
only while the discrepancy persists. Keep both original and reduced examples.

## 2. Synthetic scenes and separation of inputs

The generator owns the complete paths, object IDs, render order, sampled
coverage and deletion renders. The scorer alone sees hidden geometry.
A labeled trial supplies visible object IDs. An RGB trial supplies pixels,
dimensions, stride and any declared background hint. Record these as distinct
tracks. Never score RGB recovery using the generator's grouping as input.

| Family | Vary independently | Failure to expose |
|---|---|---|
| Disk behind a bar | Width, position, orientation | Joining across a genuine gap |
| Disjoint twins and touching shapes | Color reuse, tangent contact | Invented order or merged identity |
| Nested rings and islands | Hole width, nesting depth | Lost holes and reversed boundaries |
| Crescent and woven ribbons | Concavity, crossing order | A false global order |
| Checkerboard and narrow strokes | Parity, rotation, downsampling | Diagonal leaks and collapsed components |
| Shaded plane and painted stripe | Contrast, illumination, blur | Treating appearance as depth |

Use paired counterfactuals. A solid disk behind a bar and two cut pieces can
produce identical pixels and different deletion targets. Require identical
output for identical input. Report the incompatible targets together so a
lucky match to one cannot count as evidence of unique recovery.

Start with 32, 128 and 512 pixel square canvases, translations of 0, ¼, ½,
and ¾ pixel, and rotations of 0°, 15°, 45° and 90°. Use point sampling for
exact trials. For coverage trials start with a regular 8 × 8 subpixel grid
in linear light and repeat at 16 × 16 to estimate reference sensitivity.
Store the source geometry with the case. Separate development and held-out
templates before tuning. Keep every transform of a template in one split.
Freeze the manifest and parameters before opening the held-out results.

## 3. Measurements and decisions

**Ordering.** For labeled exact trials compare the entire feasible set.
For cue experiments evaluate pairs with a defined local overlap relation.
For each threshold report coverage (answered eligible pairs divided by all
eligible pairs) and error (incorrect answers divided by answered pairs).
An empty denominator is undefined. Report false claims on ambiguous pairs
separately. For woven objects evaluate each crossing locally. Compare methods
on the same eligible pairs and at matched coverage. A tie-break never counts
as a recovered order.

**Grouping.** Score whether pairs of visible components share object identity.
Report false joins and false splits separately. For noisy segmentation, first
match visible regions by maximum total intersection area with unmatched
regions allowed. Record unmatched area and the tie rule. Report both results
with reference segmentation and end-to-end results.

**Topology.** Check that every directed edge has exactly one reciprocal twin,
that face successors form cycles and that every edge belongs to one walk.
For the planar graph with C connected components, include the exterior face
and verify V − E + F = 1 + C. Count geometric faces, including distinct
disconnected regions of the same color. Also compare component and hole counts
per label and test for unintended crossings. Euler alone cannot catch a swap
of face colors.

**Appearance and economy.** Require zero mismatched center labels for exact
point-sampled fixtures. For fitted curves report maximum symmetric boundary
distance in pixels, fit tolerance, line and cubic counts, and serialized bytes.
Use adaptive subdivision with documented error bounds. Report any
uncertified comparison separately. Render serialized SVG at 1× and 4× in
a pinned renderer to inspect seam artifacts independently of center tests.

**Editing.** Remove each front object in turn. On the newly exposed pixels
compare the trace with the generator's deletion render. Report wrong-label
fraction, area left uncovered and error outside the edited footprint. Repeat
with a translation by one quarter of the canvas width. Report completion
coverage and retain abstentions in the aggregate by using their visible-only
fallback. Compare with both the visible-only and minimal convex baselines.

**Promotion rule.** Exact invariants allow zero failures. For approximate
methods publish per-family paired results, including worst regressions.
Prefer the simplest method when a gain vanishes under finer reference sampling.
Enable completion by default only for families where it improves held-out
deletion error over visible-only tracing without visible or topological
regressions. Require a more complex method to improve on the convex baseline
as well. If the family cannot be identified from the input, keep the method
opt-in. Never choose a method using hidden test metadata.

## 4. Determinism, cost and publication

- Order inputs and graph traversals by stable integer keys. Resolve exact
  ties explicitly. Reject nonfinite fit parameters. Fix curve precision,
  rounding, SVG attribute order and line endings. Exclude clocks and paths.
- Repeat each reference run with the same executable and compare canonical
  scene and SVG bytes. Vary row padding, allocator layout and worker count
  where supported. Compare Debug and ReleaseSafe builds. Require matching
  exact-stage decisions across supported platforms. Report cross-platform
  floating-point differences before claiming byte identity across machines.
- Check reflection and label permutations on forced relations after mapping
  IDs back. A row-major tie break may change under reflection. Exclude that
  choice from the mathematical comparison.
- Benchmark uniform, checkerboard, nested and fragmented inputs at increasing
  sizes. Record CPU, compiler, optimization, peak scratch and retained bytes,
  allocations, visited hull samples, candidate count, segment count, and
  per-stage median and 95th percentile over 30 timed runs after warm-up.
  Report budget exhaustion and declined fits alongside timing.
- Each atlas report should include source commit, build command, manifest
  digest, parameters, raw counts, per-family tables, paired renders, failure
  examples and a decision. Keep the first failing case reproducible without
  network access. Publish only synthetic or redistribution-cleared fixtures.
