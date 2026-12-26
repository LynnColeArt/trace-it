# T7 · Automatic palette discovery and quantization

Choose the input evidence according to the intended output.

- **Reduce the number of colors for tracing.** Use `.all`, the default.
  Every pixel votes. If the distinct colors fit the budget, the result is
  lossless. Otherwise the algorithm spends up to the budget to reduce
  linear-light reconstruction error.
- **Estimate original inks for R1.** Use `.interior`. Each uniform 2 × 2
  block casts one vote. This can remove blended edge colors. It can also
  miss an entire thin stroke. When fewer than two distinct inks have
  support, the algorithm retries using all pixels. Check `palette.source`
  to see which histogram was used.

![Case 446 with source observation, frequency baseline and two palette discovery approaches](palette/triangle.svg)

The blurred triangle has two source inks and 121 observed colors. The
all-pixel palette spends ten slots representing the transition. Interior
discovery finds the original pair. The last panel shows nearest-color
assignment before subpixel recovery.

## Library

Use a checkout of main with Zig 0.16.0. [The API](../src/palette.zig)
accepts the same borrowed, strided RGB8 image as `trace`. No external
dependency is required. For an sRGB illustration with a declared white
background, reserve the exact backdrop in the palette.

```zig
const tr = @import("trace_it");
const white = tr.subdivision.RGB{ 255, 255, 255 };
var q = try tr.palette.quantize(allocator, scratch, image, .{
    .max_colors = 8,
    .fixed = white,
});
defer q.deinit();
var scene = try tr.trace(allocator, scratch, q.image(), .{ .background = white });
defer scene.deinit();
try tr.svg.writeLayers(writer, scene, .{});
```

`q.image()` borrows tightly packed RGB8 pixels until `q.deinit()`.
The scene owns its geometry after tracing. `q.palette` is an inline value
that can be copied and reused with `palette.apply(allocator, image, &p)`.
The colors slice borrows its palette. The whole-image error is available
through `q.sse` (squared linear RGB16 units) and `q.rmse()` (per-channel
linear RGB8 units). Quantization remains opt-in and does no dithering.

To preserve the mixtures used by [R1](sampling.md), pass the original
image to recovery. Discovery alone allocates only temporary storage.

```zig
const p = try tr.palette.discover(scratch, image, .{ .source = .interior });
var result = try tr.sampling.recover(allocator, scratch, image, p.colors(), p.encoding);
defer result.deinit();
try tr.svg.writeSampled(writer, &result, .coverage);
```

| Option | Default | Meaning |
|---|---|---|
| `encoding` | `.srgb` | Transfer function of input and returned colors. Use `.linear` for linear RGB8. |
| `max_colors` | 16 | Inclusive limit from 1 through 256 |
| `target_rmse` | 2 | Integer stopping target on the selected histogram when over budget. Zero requests continued refinement to the cap. |
| `source` | `.all` | All pixels or uniform blocks |
| `fixed` | `null` | One exact color, consuming a slot even if absent. No background is inferred. |

The budget takes precedence over the error target. For linear bytes use
`sampling.display` when converting to sRGB for display. The flat tracer
preserves the supplied byte values. Quantization can merge neighboring
regions, create bands on smooth gradients, or discard small features.
It supplies no object identity or depth evidence.

## Algorithm and bounds

1. Count exact RGB triples. Keep every distinct vote when it fits,
   including any reserved color. Otherwise start with the fixed color
   or the most frequent sample.
2. Decode channels to linear 16-bit values using the [shared R1
   metric](../src/color.zig). Each bin caches its nearest seed and squared
   Euclidean distance. Add the observed color with largest count times
   squared distance. Resolve equal scores by ascending RGB bytes.
   Stop when SSE ≤ 3 × votes × (257 × target)² or the budget is spent.
3. For each nonfixed group take the weighted mean in linear light and
   choose its nearest representable channel value, rounding half ties down.
   This is one least-squares update. For fixed assignments, squared loss
   differs from the loss at the mean by count times squared distance
   to the mean. Each original seed is itself representable, so this update
   cannot increase the loss. Coalesce duplicate colors and sort by RGB.
4. Reassign every original pixel to the nearest returned color. Equal
   distances select the first palette entry. This final assignment also
   cannot increase the selected histogram loss. The procedure is greedy
   and does not guarantee a global optimum.

For N pixels, U distinct voting colors and K palette entries, discovery
takes expected O(N + UK + K²) time and O(U + K) storage with a bounded
256-entry workspace. Mapping costs O(NK) time and three output bytes per
pixel. The image validation limit keeps total RGB16 SSE below 2⁶³. Integer
accumulation and explicit tie rules remove dependence on hash iteration
order. Spatial rearrangement can change uniform-block votes by design.

## Evaluation

[The runner](../bench/palette.zig) reuses the [R1 generator](sampling-protocol.md)
at both sampling densities. Only RGB bytes and the linear encoding reach
discovery. The scorer knows the original inks. The baseline takes the K
most frequent observed colors, using the same K as all-pixel discovery on
each image. Each family has 384 cases. Values are arithmetic means of
per-image channel RMSE. Exact matches require identical unordered ink sets.

| Family | Frequency | All pixels | Interior | Exact all | Exact interior |
|---|---:|---:|---:|---:|---:|
| Rectangle | 1.305 | 0.530 | 4.190 | 55 | 384 |
| Triangle | 2.926 | 1.115 | 4.053 | 128 | 384 |
| Divided | 1.725 | 0.904 | 4.565 | 68 | 384 |
| Thin strip | 0.743 | 0.360 | 0.472 | 0 | 0 |
| All 1,536 | 1.675 | 0.727 | 3.320 | 251 | 1,152 |

All 629 inputs with at most 16 colors round-tripped exactly in all-pixel
mode. Of the 907 larger histograms, 630 improved over frequency selection
and 277 tied. The average palette size was 6.53 across all cases. The
budget left 44 images above the target error of 2. Case **446** improved
from 12.878 to 1.833. These synthetic observations reuse earlier research
fixtures and do not establish performance on arbitrary artwork.

**Failure case 1152.** The 1.25-pixel strip contributes a uniform blend
of (38,42,32) over two adjacent rows. Interior discovery keeps it as a
second ink instead of the true (32,48,32). In 336 of the 384 strip
trials there were too few supported colors and discovery fell back to all
pixels. Neither policy recovered the exact ink set on any strip. When
an important accent is known, `fixed` can reserve it.

## Replay

```sh
zig build test
zig build palette -Doptimize=ReleaseSafe > palette.csv
cmp palette.csv docs/palette/results.csv
zig build sampling -- 446
zig build palette -- 446
```

The sampling step writes the display input in `zig-out/sampling/`.
The palette step writes display PPM files and linear RGB swatches under
`zig-out/palette/`. IDs range from 0 through 1535. Two local ReleaseSafe
runs of [the full CSV](palette/results.csv) matched byte for byte, SHA-256
`21ee8780d519d65634a756ef52236573effeacede03d84fff803aba2b6f5d6af`.
The complete R1 CSV also reproduced byte for byte after sharing its
color metric and generator with T7.
