# trace-it

trace-it is a research project for a deterministic, depth-aware bitmap tracing
library. The goal is to turn a single bitmap into editable vector layers
without machine learning.

The first experiment asks which stacking orders the visible pixels force
when opaque, convex shapes overlap. When several orders fit the same image,
the tracer should preserve that ambiguity.

Related project: [Relief](https://github.com/LynnColeArt/relief).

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
