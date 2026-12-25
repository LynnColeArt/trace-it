# trace-it

trace-it is a research project for a deterministic, depth-aware bitmap tracing
library. The goal is to turn a single bitmap into editable vector layers
without machine learning.

The first experiment asks which stacking orders the visible pixels force
when opaque, convex shapes overlap. When several orders fit the same image,
the tracer should preserve that ambiguity.

Related project: [Relief](https://github.com/LynnColeArt/relief).
