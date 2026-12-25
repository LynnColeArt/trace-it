# trace-it 0.1.0 · Linux x86-64

[Package and checksums](https://github.com/LynnColeArt/trace-it/releases/tag/v0.1.0)
· [MIT license](../LICENSE) · [In-memory example](../examples/trace.zig)

This release supports **Linux x86-64 with Zig 0.16.0**. The archive contains
the Zig library, tests, research fixtures, documentation and a statically
linked ReleaseSafe example built for the baseline x86-64 CPU. The executable
writes an SVG from an embedded example. Use the source module to trace your
own decoded bitmap. No other platform was validated for this release.

## Verify and run

Download the Linux archive and SHA256SUMS into the same directory.

```sh
sha256sum -c SHA256SUMS
tar -xzf trace-it-0.1.0-linux-x86_64.tar.gz
cd trace-it-0.1.0-linux-x86_64
./bin/trace-it-example > layers.svg
```

To rebuild with Zig, use `zig build install-example -Doptimize=ReleaseSafe
-Dtarget=x86_64-linux-musl -Dcpu=baseline`. Run
`./zig-out/bin/trace-it-example > rebuilt.svg` and compare the SVGs with
`cmp layers.svg rebuilt.svg`. See the [README](../README.md) for integration.

## Contract

`trace_it.trace(persistent, scratch, image, options)` takes interleaved
RGB8 rows in top-to-bottom order. Supply a byte stride of at least three
times the width. Padding after the last active row is optional. The input
is borrowed for the call. The resulting scene owns its data. Keep the
persistent allocator alive until calling `model.deinit()` once. Scratch
allocations are released as their stages finish. Both allocators can be
the same. The caller controls when an arena reclaims freed storage.

| Option | Effect |
|---|---|
| `.background = null` | Treat every color as ink. Deleting an object can expose transparency. |
| `.background = .{ 255, 255, 255 }` | Treat visible white as known background and use it for the full backdrop. |
| `.identity = .separate` | Default. Evaluate only the four-connected face partition. |
| `.identity = .by_color` | Select one object per exact color, retaining the separate control for fallback. |
| `.identity = .{ .ranked = 8 }` | Evaluate up to eight partitions and use the preferred one. Minimum budget is two. |
| `.completion = .visible` | Default. Add no hidden samples. |
| `.completion = .convex` | Add the least convex footprint where witnessed occluders allow it. |
| `.straight`, `.tangent`, `.regularized` | Experimental completion methods for axis-aligned gaps. |

`search_complete` says whether all same-color partitions were evaluated.
It can be false even for a successful default trace. A complete search
can still admit multiple valid explanations. Use [grouping.Search.compare](grouping.md)
on a staged search for comparisons across alternatives.

Object IDs start at one. `front_to_back` is one deterministic linear extension.
The earlier visible sample breaks ties among ready objects. A tie-break is
not evidence. The selected hypothesis and its witnesses are available as
`selected_map` and `evidence`. The latter refers to the requested grouping
even when a fallback changes the output objects.

`svg.writeLayers` validates edit and label options, then streams exact
integer boundaries in reverse paint order to a caller-owned writer. Flush
it yourself. A writer failure may leave a partial stream. For an owned byte
slice use `svg.layers` and free the result with the supplied allocator.
The separate [fitter](fit.md) produces compact visible SVGs with cubic
curves. It can introduce antialiasing seams. Layered output uses exact
pixel boundaries, including on completed objects.

### Failures and limits

- Invalid or empty dimensions, a short stride or an incomplete last row
  raise `InvalidDimensions`, `InvalidStride` or `ShortBuffer`. Invalid
  ranked budgets raise `InvalidBudget`. Allocation and counter failures
  propagate as errors. A failed internal round trip raises
  `VisibilityMismatch` instead of returning a changed scene.
- An unsupported model is a successful diagnosis. Inspect `fallback` for
  background contradictions, cycles or preference conflicts. These return
  visible pieces. A rejected or unsupported completion leaves that object's
  visible samples intact. See [edit behavior](scene.md).
- Invalid layer edits and labels raise `InvalidObject`, `InvalidLabelCount`
  or `InvalidLabel`. Writer I/O failure raises `WriteFailed`. The owned
  layer encoder reports allocation failure as `OutOfMemory`.
- The input cap is 536,870,911 pixels. Memory usually limits practical
  size much earlier. A checkerboard can produce one face per pixel.
  The [512² T2 checkerboard](subdivision.md) alone retained about 49 MB.
  The scene also stores sample offsets, contours, object data and evidence.
  Each evaluated partition adds a face map and sparse graph data. The
  number of possible partitions grows as a product of Bell numbers.
  Budget limits count evaluations, without bounding the cost of one
  [overlapping-hull scan](order.md). Use caller-limited allocators for
  untrusted sizes.
- Intended inputs are opaque, flat-color illustrations. Exact RGB equality
  can fragment antialiased or photographic inputs. The model assumes a global
  stacking order, cannot separate touching same-color objects within one
  face, and makes no metric-depth claim. No runtime model, network access,
  Python or renderer is needed by the library.

## Verification and replay

The Linux release checks use a clean source extraction with Zig 0.16.0,
`-Dtarget=x86_64-linux-musl -Dcpu=baseline`. Both Debug and ReleaseSafe
passed 51 tests. Tests exercise failed allocations, short writes, expired
input and scratch storage, alternative allocator layouts, row padding,
model contradictions and deterministic SVG output. An independent consumer
imported the module without examples, benchmark code or research files.
The library has no worker pool or learned parameters.

The example emitted identical bytes in both modes and from the packaged
executable. Its SHA-256 is
`10661e80590b7af9c5d2cd859f23db047e9b7d097f4b6680e496936dd543130a`.
Inkscape 1.2.2 reproduced all 16,384 input RGB samples at native size.

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build replay -- 3x3 16
zig build replay -- 3x3 47
zig build atlas -- --csv > atlas.csv
zig build fit
zig build edits -Doptimize=ReleaseSafe > edits.csv
```

- ID 16 forces B in front of A. ID 47 rejects a single convex B because
  its midpoint is visible background. The [atlas](atlas-01.md) defines
  every ID and the expected CSV digest. The Linux build reproduced it.
- A woven crossing has opposing local evidence. The [grouping study](grouping.md)
  retains those junctions and rejects the conflicting color stack.
- The [paired trials](scene.md) show why completion stays opt-in. Convex
  completion reduced deletion error on held-out ellipses to 2.01%, but
  filled real gaps on the indistinguishable two-cap control, causing
  73.43% error on newly exposed samples. The examples condition on the
  chosen grouping. They do not establish general object recognition.
