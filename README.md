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

The first implementation task is to reproduce the small-grid experiment
with an independent reference enumerator. No tracing API is available yet.
