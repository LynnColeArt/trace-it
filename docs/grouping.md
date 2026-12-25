# T3 · Which visible fragments belong together?

A red disk behind a blue bar and two separate red caps can have the same
bitmap. Moving the bar reveals the difference. The tracer preserves both
hypotheses when each satisfies the convex model. A preferred interpretation
is useful for preview, but its rank cannot prove which scene was drawn.

## Use the search

Start with a [T2 subdivision](subdivision.md). Here the two A samples may
be separate objects or a single bar behind B. There is no background hint.

```zig
const std = @import("std");
const trace = @import("trace_it");

pub fn example(a: std.mem.Allocator) !void {
    var s = try trace.subdivision.trace(a, a, .{
        .data = &.{ 255, 0, 0, 0, 0, 255, 255, 0, 0 },
        .width = 3, .height = 1, .stride = 9,
    });
    defer s.deinit();
    var search = try trace.grouping.infer(a, a, s, .{ .budget = 8 });
    defer search.deinit();
    const p = try search.compare(a, 1, 3);
    std.debug.assert(p.complete and p.feasible == 2);
    std.debug.assert(p.same and p.before and p.after);
    std.debug.assert(!p.forcedBefore());
}
```

The first allocator owns the search. The second supplies scratch storage.
The search owns its evidence and can outlive the subdivision. Keep the
subdivision for drawing and for looking up vertex and face IDs. Pass
`.background = .{ 255, 255, 255 }` only when white is known background.
Otherwise white, black and border colors are ordinary ink.

- `candidates[0]` keeps visible faces separate. When distinct,
  `candidates[1]` joins every face of the same RGB color. The array keeps
  enumeration order. `ranked` contains candidate indices in preference order.
- `candidate.objects[f]` maps face f to a dense object ID local to this
  candidate. Exterior and declared background map to zero. Never compare
  numeric object IDs between candidates.
- `candidate.outcome` is the [T1 result](order.md) under this identity map.
  `overlaps` records the first witness and number of covered samples per
  directed pair, even when the model fails. `contradicted` counts background
  samples inside proposed hulls, counting each hull separately.
- `compare` takes two distinct foreground **face IDs**. Its three flags
  report whether co-membership, first in front or second in front is
  possible. For a DAG either direction is possible unless reachability
  forces the opposite. The union of possibilities across feasible partitions
  gives the comparisons that survive every interpretation. `feasible` counts
  partitions, not their linear extensions.
- `forcedBefore()` requires a complete search and exactly the first direction.
  Zero feasible partitions means the assumptions failed if complete, and
  that no solution was found yet otherwise. No tie break is a comparison.

## Search and ranking

The [search](../src/grouping.zig) recovers face runs from vertical half-edges.
Every face either starts an object or refers to an earlier same-color root.
Choosing the earliest face as root makes each partition unique. An iterative
successor increments the last eligible choice and resets its suffix. Across
colors with multiplicities mᵢ the number of partitions is the product of
Bell numbers B(mᵢ). The separate control is evaluated first and omitted at
the end of enumeration.

The default budget is 64 candidate evaluations, including controls. The
minimum is two. If all colors are unique only one evaluation is needed.
The search reports `complete = false` when another partition remains.
The budget limits the number of evaluations, not their memory or hull scan
cost. Each candidate retains its face map, graph evidence and sparse scores.
For highly fragmented images, try a budget of two first. Enumeration order
can bias a truncated search toward splits of later faces. Ranking applies
only to the evaluated candidates.

For each joined fragment, compare its bounding box with the first fragment
of its object. For a horizontal bridge add the gap in columns to the
absolute mismatch of the top and bottom endpoints, divide by the smaller
height and scale by 1,000. Also try the transposed boxes. Sum the smaller
costs, rounding down per bridge. This is an axis-aligned approximation.
It does not fit a hidden contour.

Rank usable candidates first, then fewer contradicted samples, then smaller
bridge cost plus 1,000 per object, then enumeration index. These are fixed
heuristics. Only the convex test controls feasibility. The search cannot
split a single connected T2 face into multiple objects.

## Local evidence and fallback

[The junction detector](../src/junction.zig) visits interior degree-three
vertices. It follows each arm for four unit sides, stopping at a second
junction. At supports of 1, 2 and 4 sides it compares integer displacement
vectors. Exactly one pair must lie within 30 degrees of opposite at each
support and that pair must persist. The common face of that pair is the
cap. It votes in front of the two faces touching the terminating arm.
Exterior and declared background contribute no object votes.

For objects i and j, `candidate.score(i,j)` is signed in thousandths.
Positive favors i in front. The hull term subtracts the fraction of j in
i's hull from the fraction of i in j's hull, flooring each scaled fraction.
The junction term divides 1,000 times the net vote by one plus the total
vote count. `combined()` takes the arithmetic mean rounded toward zero.
Scores are preferences, not probabilities. A zero score abstains.

If combined preferences plus mandatory arcs form a cycle, or the convex
test already rejected a candidate, `visible_only` is true. Calling
`search.drawObjects(index)` then returns the separate control's face map
for the entire candidate. This conservative fallback may discard unrelated
joins. It preserves the local junctions and the original evidence for
inspection. [T4](fit.md) exports visible face paths independently of grouping.

## Verification and cue study

Run from the repository root with Zig 0.16.0.

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build grouping -Doptimize=ReleaseSafe
```

The [independent check](../bench/partitions.zig) exhausts all 64 binary
2 × 3 inputs. It flood-fills the faces and assigns paint ranks directly,
allowing equal ranks only for the same color. It intersects containing T0
masks to test whether earlier ranks cover the mandatory samples. All
face-pair possibilities agreed. A separate test checks the 75 distinct
partitions of four A, three B and one C face and truncation at 74.
A woven fixture contains two crossings with opposite local depth. All
eight junctions retain the correct local cap. The global color hypothesis
falls back to visible pieces.

The [cue experiment](../bench/grouping.zig) uses three synthetic templates,
each rendered at 32, 128 and 512 pixels square. Rotate by 0°, 15°, 45°
and 90° and translate both axes together by 0, ¼, ½ and ¾ pixel. Each
image has a declared white background and one known overlapping pair.
The templates are a disk behind a bar, a rectangle behind a bar and
rectangles overlapping at one corner. The scorer evaluates all three
methods on the same one-object-per-color control. Inference sees only the
T2 result, background hint and budget of eight. This is a diagnostic set,
not a held-out accuracy estimate.

At [f5df435](https://github.com/LynnColeArt/trace-it/tree/f5df435), 35 tests
passed in Debug and ReleaseSafe. All 144 searches completed. The table
reports answered pairs out of 144 at each minimum absolute score.
Conditional error was **zero for every nonempty cell**. An abstention is
excluded from its error denominator.

| Threshold | Hull coverage | Junction coverage | Combined coverage |
|---:|---:|---:|---:|
| 1 | 144 | 87 | 144 |
| 100 | 144 | 87 | 125 |
| 250 | 96 | 87 | 104 |
| 500 | 48 | 87 | 56 |
| 750 | 3 | 48 | 24 |

At full coverage the combination tied the hull cue. Junctions alone
never reached full coverage. These score scales are uncalibrated, so larger
counts at a shared threshold do not establish a better estimator. There
is no evidence here for replacing the hard solver with a combined score.

**Identity is harder.** The preferred drawable grouping joined 48 of 48
disk pairs and 36 of 48 rectangle pairs. That gives 12 false splits out
of 96 true joins. The corner cases have no split rear object. For the
paired counterfactual, remove the invisible middle of every split rear
object, making the two caps genuinely separate. Each input stays identical,
so the same 84 joins become **84 false joins out of 96**. These counts
follow directly from the same decisions, without a second independent
sample. The hidden deletion renders would differ. Those are a T5 test.

Retain both explanations and expose ranked grouping as a preference.
Before using it automatically, test off-axis bridges, repeated colors and
nonconvex shapes on separate held-out templates. The current measurements
do not support inferring unique object identities from these bitmaps.
