# Atlas 01 · Which orders can paint these samples?

**T0 passed.** The reference enumerator reproduced the [frozen protocol](evaluation.md)
for all 20,760 eligible observations. The visible labels are given. Each label
belongs to one opaque convex object, every object is visible, and the stack
has a single global order. Background is optional. This experiment measures
ambiguity under those assumptions. It does not infer identity from RGB.

## Reproduce

From the repository root with Zig 0.16.0, no dependencies or data downloads:

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build atlas
zig build atlas -- --csv > atlas.csv
zig build replay -- 3x3 16
zig build replay -- 2x3 2923
```

Source revision [3cf3fe7](https://github.com/LynnColeArt/trace-it/tree/3cf3fe7).
On x86_64 Linux the Debug and ReleaseSafe CSV streams were byte-identical,
including the header and final newline. SHA-256 of the generated CSV:

```text
a7a4bcfda2cf5fefc365ec3b88360b217d70eb37975615552481d8cf00acc3ca
```

## Counts

| Grid (width × height) | Masks | Eligible images | 0 orders | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 3 × 3, A B | 213 | 18,660 | 8,610 | 4,742 | 5,308 | — | — | — | — |
| 2 × 3, A B C | 48 | 2,100 | 108 | 12 | 12 | 384 | 0 | 0 | 1,584 |

Exactly 2,371 images force A in front of B and 2,371 force B in front of A.
With three labels, even one forced pair removes half the six permutations.
This explains the empty four- and five-order columns.

## Reading a row

CSV columns are `grid,id,orders`. Rows run in increasing ID within each grid.
Read left to right, top to bottom, with the upper-left sample the **least**
significant digit. Use digits 0 for background, 1 for A, 2 for B and 3 for C.
The radix is three on 3 × 3 and four on 2 × 3. IDs missing a required label
are absent. Replay rejects them.

The final decimal integer is a bitset. Bit zero is the first permutation.
A zero bitset records an eligible image with no explanation.

| Grid | Permutations from low bit to high bit, front first |
|---|---|
| 3x3 | AB, BA |
| 2x3 | ABC, ACB, BAC, BCA, CAB, CBA |

| Replay arguments | Visible rows | Bitset | Interpretation |
|---|---|---:|---|
| `3x3 5` | BA. / ... / ... | 3 | AB and BA both work. |
| `3x3 16` | ABA / ... / ... | 2 | B hides the midpoint of A. |
| `3x3 47` | B.B / A.. / ... | 0 | The midpoint of B cannot be background. |
| `2x3 2923` | CB / BA / CB | 1 | A hides part of B and B hides part of C. Only ABC works. |

## Checks and limits

[The reference](../bench/oracle.zig) constructs all nonempty intersections
of discrete half-planes. [The atlas](../bench/atlas.zig) paints each tuple
of masks in each order and collects all orders yielding the same observation.
The test traverses the inverse problem independently of painting. For each
visible mask it intersects every containing reference mask, then checks if
any mandatory sample would be exposed under each candidate order. Every bit
agreed. These two paths share the same mask family.

A separate one-off check computed containment using segments and triangles
of visible points in Python and compared every CSV bitset. All rows agreed.
The repeatable acceptance suite is the Zig test suite. The Python check is
supplementary and is not a build dependency.

The enumeration cost grows exponentially. Keep it in the benchmark.
T1 should consume these observations as tests of a separate solver and
compare feasible order sets per ID. Matching only the totals would miss
swapped labels and permutations.
