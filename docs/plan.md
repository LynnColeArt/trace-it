# Research and implementation plan

**Status** · [R1](sampling.md), [R2](appearance.md) and [R3](relief.md) are available as opt-in experiments.

[T0](atlas-01.md), [T1](order.md), [T2](subdivision.md), [T3](grouping.md), [T4](fit.md), [T5](scene.md), [T6](release-0.1.0.md), [T7](palette.md), [T8](segmentation.md) and [T9](strokes.md) are implemented. The [research guide](research.md)
contains the derivation and the [evaluation protocol](evaluation.md) defines
the reference cases and acceptance checks.

## Product and first release

Given a single bitmap, produce an editable vector scene with a visible
subdivision, candidate objects, evidence for their stacking order, and
optional completions behind occluders. Use deterministic algorithms throughout.
No training, learned weights, runtime model service, or external depth input
is required. A depth map is not a prerequisite for recovering layer order.

Target opaque flat-color illustrations for the first release. Accept decoded
RGB8 pixels with a caller-supplied row stride. Preserve the input color values.
Start with exact palette equality. A background color may be specified, otherwise
treat all colors as potential regions. Do not silently discard the largest
region or turn a border pixel into a background assumption.

A successful first demonstration traces a disk crossed by a bar, exports SVG,
then removes the bar and shows which part of the disk was reconstructed.
A second demonstration uses the same visible fragments with a real gap between
them. Show both interpretations when the pixels cannot discriminate. A useful
trace must survive a move or deletion as well as the initial render.

## Decisions that shape the implementation

1. **Keep identity explicit.** A face is a connected visible region. An object
   groups one or more faces. A drawable fragment is one part of an object
   in a particular paint order. None of these identifiers is a color.
2. **Separate three sources of order.** Record consequences of stated
   assumptions, fallible preferences from cues, and tie breaks used only for
   export. A comparison forced under a proposed grouping remains conditional
   on that grouping. Keep its witness and the assumptions needed to replay it.
3. **Store visible edges once.** Adjacent faces traverse shared edges in
   opposite directions. Completed paths refer to retained visible arcs and
   additional hidden arcs. Never overwrite the original subdivision.
4. **Make uncertainty actionable.** An unresolved case can be exported as
   visible pieces. A model contradiction carries a background witness or a
   directed cycle. A search stopped by a budget has a separate status.
5. **Keep Relief independent.** A layer rank has no metric units. Introduce
   [Relief](https://github.com/LynnColeArt/relief) only in an experiment
   requiring actual heights, normals or cut-aware derivatives. Pin the tested
   revision there. The flat-color tracer should build without it.

## Delivery sequence

| Stage | Requires | Review artifact | Decision |
|---|---|---|---|
| T0 | — | Independent tiny-grid reference and fixtures | Can the scorer distinguish ambiguity from failure? |
| T1 | T0 | Conditional convex order solver | Does it recover every feasible order? |
| T2 | T0 | RGB to exact visible faces and paths | Does topology survive a round trip? |
| T3 | T1, T2 | Grouping and ordering alternatives | Which comparisons survive changes of identity? |
| T4 | T2 | Shared fitted curves and visible SVG | Can we simplify safely? |
| T5 | T3, T4 | Completed scene and edit benchmark | Does editing improve without altering visible evidence? |
| T6 | T5 | Public Zig package and reproducibility report | Is the supported domain useful and documented? |
| R1–R3 | See below | Separate research reports | Which assumptions can we relax? |
| T7 | T2, R1 | [Palette discovery and quantization](palette.md) | Can we reduce colors while preserving the source inks? |
| T8 | T7, R1, R2 | [Unified segmentation](segmentation.md) | Can we recover crossings without splitting gradients into flat bands? |
| T9 | R1, T7, T8 | [Thin strokes and centerlines](strokes.md) | Can fractional ink coverage recover strokes lost to snapping? |

T2 and T4 can proceed even if object recovery stalls. The fallback is always
the exact visible subdivision. Failure to establish layering blocks a claim
of recovered layers, even if the SVG looks convincing.

### T0 · Build an independent measurement system

Use Zig 0.16.0 initially to align with Relief. Keep the oracle out of the
library. Implement in this order, with each row a reviewable commit.

| Change | Proposed files | Acceptance check |
|---|---|---|
| Package skeleton | `build.zig`, `build.zig.zon`, `src/root.zig` | `zig build test` runs with no network or external dependencies |
| Grid masks and compositor | `bench/grid.zig`, `bench/paint.zig` | Exhaust the one-row cases from the guide, including reversed draw order |
| Reference masks | `bench/oracle.zig` | Generate the 213 nonempty convex masks by half-plane intersection |
| Reference observations | `bench/atlas.zig` | Emit the four 3 × 3 counts and an order bitset per image |
| Replay and report | `bench/replay.zig`, `docs/atlas-01.md` | Reconstruct any failing image from its integer ID and record both valid orders when available |

Freeze the expected table before implementing T1. A discrepancy is a research
finding. Inspect the smallest counterexample before changing an expected count.

### T1 · Solve the labeled problem exactly

Use doubled integer coordinates for centers and pixel corners. Build a
monotone-chain hull per object, retaining point and segment cases. Start with
exact orientation tests and a bounding-box scan. Check intermediate products
in a widened integer type. Document the largest supported dimensions.

For each covered center with a different foreground label, insert a front-to-back
arc from the observed object to the hull owner. Keep the first row-major witness
per directed pair. Reject exposed background inside a hull. Use strongly
connected components to localize contradictions, then return an actual cycle
with witness pixels. For a DAG, answer forced-order queries by reachability.
Choose a stable topological order only when a consumer requests one.

Compare the complete set of linear extensions against the oracle for small
scenes. Include three objects to exercise transitivity. Never enumerate orders
in production. Pass only with zero discrepancies and valid witnesses on every
rejection. Benchmark large overlapping hull boxes before considering scanline
spans or spatial indexing. Report samples visited as well as elapsed time.

### T2 · Recover visible topology from RGB

Label maximal four-connected runs of equal color. Union matching runs across
rows, canonicalizing IDs by first sample. Emit a pixel-side boundary only
between unlike faces or at the frame. Pair oriented half-edges, link face
cycles, and record the exterior explicitly. At a diagonal touch keep opposite
quadrants separate and preserve the shared vertex. Preserve holes and nested
islands. RGB without a background hint has no exposed-background test.

Rasterize the resulting polygons with an independent center-sampling routine.
Require byte equality, closed walks, valid twins and the Euler check in the
[protocol](evaluation.md). Test thin lines, corner contacts, checkerboards,
empty dimensions, padded strides and the single-color image. This establishes
a baseline for every approximate method.

### T3 · Infer identity and compare ordering cues

Begin with two competing partitions, one object per connected face and one
object per color. Generate further candidates by splitting or joining
same-color fragments across a potential occluder. Rank proposals by endpoint
alignment, gap length normalized by local scale, and the visible area that
a proposed hull would contradict. Retain the input partition as a control.

On tiny cases exhaust same-color partitions and run T1 for each. Intersect
forced comparisons on **visible face pairs** across feasible partitions.
Report co-membership as a distinct possibility. On larger cases bound the
number of candidate expansions, with stable keys for equal costs. An
incomplete search cannot certify consensus over all groupings.

Compare hull overlap, T-junction continuation and their combination on the
same segmentations. Start with a local tangent estimated on either side of
the junction at several support lengths. Reject unstable arm assignments.
Publish the error versus coverage curves. Keep cue scores separate from hard
constraints. If preferences form a cycle, retain the local evidence and export
visible pieces for that group. A woven scene is a required negative control.

### T4 · Fit curves without breaking the subdivision

Split boundary walks at junctions and persistent corners. Establish an exact
polyline SVG baseline before fitting lines and cubic Béziers. Fit each shared
arc once with fixed endpoints, subdividing at the largest error with a
deterministic tie rule. Check both directions of geometric deviation, preserve
junction incidence and reject crossings, collapsed holes or changed center
labels. Keep the exact arc when subdivision cannot certify a fit. Check the
whole accepted arrangement again after decimal serialization.

Compare segment count and geometric error at several tolerances. Test SVG
painting separately at multiple scales. Shared coordinates alone cannot
guarantee seam-free antialiasing in a renderer. Keep the exact visible export
available even when compact curves are enabled.

### T5 · Complete behind occluders and test edits

Start with the least convex footprint under the T1 assumptions. For vector
output, a hull of sample centers can have zero area. Use it for inference,
then construct drawable contours from pixel boundaries and validate coverage.
Compare leaving fragments separate, straight continuation, tangent-matched
cubics and curvature-regularized completion. Normalize coordinates before
comparing curvature costs. Permit added area only under verified or explicitly
selected occluders. Reject any candidate that covers exposed background or
changes a visible sample. Retain the original fragments on failure.

Emit back-to-front SVG groups with stable object IDs, numeric layer names,
and optional caller labels. Keep inferred arcs and order evidence available
through the scene API. Demonstrate deletion and translation on held-out scenes.
Promote a completion method only under the edit criteria in the protocol.

### T6 · Package and release

Expose one convenience trace operation and separately testable stages.
Document input lifetime, output ownership, failure modes, supported scenes,
ordering semantics and resource limits. Ship a minimal in-memory example,
SVG writer, fixture replay instructions, and a report including rejected
cases. Verify clean builds in Debug and ReleaseSafe, allocation failure paths,
and deterministic serialization. Resolve the project license before distribution
as a reusable package. Keep research dependencies out of the build graph.

## Proposed Zig boundaries

| Module | Owns | Must not depend on |
|---|---|---|
| `raster` | Borrowed views, validation, component labels | SVG or depth assumptions |
| `subdivision` | Vertices, half-edges, face cycles | Object grouping |
| `order` | Hulls, evidence graph, reachability and witnesses | RGB processing |
| `grouping` | Candidate partitions, cue evaluation, search budgets | Rendering |
| `fit` | Shared arcs, geometry and topology checks | Serialization |
| `scene` | Objects, completions, provenance, selected draw order | File I/O |
| `svg` | Canonical formatting through a writer | Inference |
| `bench` | Reference compositor, trials, comparisons | Production inference inside the oracle |

Borrow pixels only for the duration of a call. Have the caller supply an
allocator for persistent scene data and separate scratch storage. Return a
scene with a single deinitialization path. Validate dimensions, stride, buffer
extent and allocation arithmetic before touching pixels. Distinguish invalid
input and out-of-memory errors from valid traces with inconclusive evidence.

Target linear storage in samples, boundary elements and observed graph edges.
Avoid dense pair matrices in the default path. Report pathological checkerboards,
deep nesting and many mutually overlapping hulls explicitly. Bound candidate
count and curve subdivision depth by work units, never by elapsed time.

## Research beyond flat artwork

- **[R1 · Sampling and antialiasing](sampling.md), implemented after T2.** Render known polygons with
  controlled subpixel shifts and linear-light coverage. Compare naive palette
  snapping with deterministic two-color coverage inversion. Vary contrast and
  blur independently. Require improved held-out boundary error without extra
  junction failures before changing the default front end.
- **[R2 · Appearance](appearance.md), implemented after T5.** Compare constant, affine and radial fills with
  a penalty for added parameters. Include shadows, painted stripes and genuine
  boundaries at constant depth. Treat transparency as a separate inverse
  problem with explicit compositing assumptions. Report multiple equivalent
  explanations.
- **[R3 · Relief](relief.md), implemented after T5.** Begin with known synthetic heights and explicit
  cuts. Compare normals with and without the cuts, then replace known cuts
  with inferred ones. Only test single-image height hypotheses against
  controlled lighting and albedo alternatives. Retain the RGB-only baseline
  if geometry adds no measurable benefit. Photographic reconstruction remains
  an open research question.

For each experiment record the claim, strongest baseline, smallest counterexample,
decision and link to replay data. Demote a failed hypothesis without blocking
unrelated stages. Keep AI-assisted conjectures labeled until independently
proved or refuted. The shipped computation remains deterministic.
