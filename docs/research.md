# What can a bitmap tell us about its layers?

Reading guide and mathematical notes · 25 December 2026

**Start with the order of opaque shapes.** Two flat inks can reveal which stroke crosses on top even when there is no shading to measure. Conversely, a beautifully shaded sphere may tell us nothing about its position relative to a second, disjoint sphere. Treat order at a crossing, grouping into objects, and relief within an object as separate questions.

The target is one bitmap in, editable paths out, with deterministic inference and no trained models. The references below serve different purposes. The first three give competing ways to reason about occlusion. The mathematical note gives a small case where the answer can be checked exactly.

## First reading session

1. **Ho Law and Sung Ha Kang, [Image Vectorization with Depth](https://arxiv.org/pdf/2409.06648)** (SIAM DOI `10.1137/24M1692551`, [authors’ implementation](https://github.com/marklaw1006/Image-Vectorization-with-Depth)). Closest match. Read the ordering energy in equation (2), Figure 6 and the remark just before §4, then the completion model in §4. They turn same-color connected components into shapes, compare overlaps with convex hulls, resolve directed cycles, and extend hidden boundaries using Euler’s elastica before fitting curves. Their treatment of conflicting junctions is particularly relevant to small icons. Start comparisons with identical palette labels. Their implementation includes k-means, so a comparison from RGB would also measure quantization and initialization.
2. **Guillem Palou and Philippe Salembier, [Monocular Depth Ordering Using T-Junctions and Convexity Occlusion Cues](https://pubmed.ncbi.nlm.nih.gov/23335666/)**. Read as a challenge to the first paper. They use a hierarchy of regions to find candidate junctions and supplement them with convexity. Draw a small T, move it half a pixel, and resample. Does the same arm still appear to terminate? Test the cue at multiple scales before trusting it.
3. **Mark Nitzberg and David Mumford, [The 2.1-D Sketch](https://www.dam.brown.edu/people/mumford/vision/papers/1990a--2.1DSketch-Nitzberg-DAM.pdf)**. Read for the choice of unknowns. A description of visible regions, their relative positions and continued contours can explain an image without a metric reconstruction. Compare the cost of jointly choosing order and completion with Law and Kang’s decision to order first.

**Question to carry through all three papers:** if two blue patches flank a red stripe, who decided that the patches belong to the same blue object? Treating every connected component as an object loses a possible continuation. Treating every color as an object connects unrelated marks. The distinction changes what the geometry can prove.

## A solvable case for the first experiment

The following is a derivation for this project, inspired by Law and Kang’s use of hulls. It makes stronger assumptions than their scoring method. No priority claim is intended.

Take a finite grid of sample centers G. Each sample has one known object label or the background label. Assume opaque, uniformly colored objects with distinct labels, one global stacking order, point sampling, and convex footprints. Allow point and segment degeneracies. Every object has a visible sample. Let Vᵢ be the visible samples of object i and Hᵢ = conv(Vᵢ) ∩ G.

Draw an arrow **j → i** whenever a sample labeled j lies in Hᵢ, for j different from i. It means j must be in front of i. Record the witness sample. Reject the model if a background sample lies in any Hᵢ.

**Claim.** With the background check satisfied, the feasible front-to-back orders are exactly the topological orders of this graph.

**Necessity.** Any convex footprint containing Vᵢ contains its hull. Wherever another label wins inside that hull, the other object has to be above i. Background cannot win there.

**Sufficiency.** Choose the hulls themselves as footprints. At each foreground sample the observed label covers it, and every other covering hull has an incoming arrow from that label. Thus the observed label wins in every topological order. Background remains uncovered. A directed cycle precludes a global order. ∎

Consequently, reachability gives every forced comparison. For an incomparable pair, either orientation can be added without a cycle. A deterministic export can break the tie by first visible sample in row-major order while keeping the inference result unordered. Reverse the front-to-back list for ordinary SVG painting.

| One scanline | Consequence |
|---|---|
| A B A | B covers a sample that A must occupy. B is in front. |
| A B B | Both orders work. Neither overlap nor relative depth is forced. |
| A · A | The background dot rules out one convex A. |
| A B A B | Each object must cover a visible sample of the other. No global order works. |

These examples also expose the importance of identity. Split the two A samples in the first row into separate objects and the forced comparison disappears. Similarly, an unmarked overlap between identically colored objects may leave no evidence at all.

### Exhaustive check on a 3 × 3 grid

Both A and B must appear. Background is optional. Rotations, reflections and label swaps count separately. There are 3⁹ − 2·2⁹ + 1 = 18,660 labelings.

| Feasible orders | Labelings |
|---|---:|
| Only A in front | 2,371 |
| Only B in front | 2,371 |
| Either order | 5,308 |
| Neither order | 8,610 |

I enumerated all 511 nonempty masks and found 213 equal to their grid hull. For every ordered pair of these convex masks F and R, insert (F, R ∖ F) in a set when the rear remains visible. This produced 7,679 distinct observations with A in front. Independently test disjoint nonempty visible sets A and B for Hₐ = A and Hᵦ ⊆ A ∪ B. The two sets of observations agreed exactly. Intersecting the first set with its label swap gives the 5,308 ambiguous cases.

To reproduce the hull operation on this grid, include the original samples, every grid midpoint of two samples, and every grid point inside or on a nondegenerate triangle of samples. In two dimensions three witnesses suffice by Carathéodory’s theorem. A second enumeration using intersections of supporting half-planes gave the same total of 10,050 feasible images.

This is a count over distinct tiny images, not an estimate of ambiguity in artwork. It verifies a special case of the argument. It says nothing about the uniqueness of hidden contours. Antialiasing, concavities, transparency, merged colors and incorrect grouping all invalidate assumptions. A failed check should return the witness or cycle for inspection.

### A useful generalization

The proof needs only a **least admissible footprint** containing each visible set, independently for each object. It carries over to axis-aligned rectangles by replacing the hull with the bounding box. It can fail for a choice of horizontal or vertical completion when neither contains the other. That is where discrete hypothesis search first becomes interesting.

## Mathematics for the cases that escape the model

| Read | Use in the tracer | Boundary of the analogy |
|---|---|---|
| Mumford and Shah, [Optimal Approximations by Piecewise Smooth Functions](https://www.dam.brown.edu/people/mumford/vision/papers/1989c--Mumford-Shah-Wiley.pdf) | Balance appearance error, within-region variation and boundary length. Test a painted stripe against a smooth ramp. | A color discontinuity alone does not establish occlusion. |
| Jiang et al., [Statistical Ranking and Combinatorial Hodge Theory](https://arxiv.org/abs/0811.1067) | Decompose signed pairwise scores into a potential difference and inconsistent residual. Inspect long cycles as well as triangles. | This fits cardinal differences. Unit gaps on A → B → C and A → C are inconsistent as differences yet perfectly valid as inequalities. |
| [Visibility Sorting and Compositing without Splitting](https://www.microsoft.com/en-us/research/publication/visibility-sorting-and-compositing-without-splitting-for-image-layer-decompositions/) | Isolate mutually occluding groups before choosing how to composite them. | The paper starts with geometry. In a bitmap a cycle may also come from a bad grouping. |
| Mark de Berg, [Removing Depth-Order Cycles Among Triangles](https://arxiv.org/abs/1701.00679) | Study why fragmenting an object can restore a valid drawing order. Try three ribbons crossing at separate locations. | Bounds for known 3D triangles do not transfer to inferred planar regions. |
| Simon Masnou, [Disocclusion using level lines](https://pubmed.ncbi.nlm.nih.gov/18244613/) | Study how to pair contour endpoints across a missing region before fitting the continuation. | The missing region must first be identified. Several pairings may be plausible. |

**Revisit the proposed quadratic regularizer.** On two unrelated objects the minimum-norm solution assigns both depth zero. The evidence said nothing about their relationship. Even for a single arrow, minimizing w·max(0, 1 − d)² + ε·d²/2 over the gap d gives d = 2w/(2w + ε), below the unit margin. This follows by centering the two depths at ±d/2. Keep verified inequalities separate from noisy preferences. A unique optimizer can still leave the physical question unanswered.

**Completion scale matters.** For a curve with curvature κ, the elastica energy α∫ds + β∫κ²ds has terms scaling as s and 1/s under magnification by s. To preserve relative weighting with α fixed, multiply β by s² or normalize coordinates first. Render one scene at three resolutions to catch scale-dependent changes of preferred continuation.

## From regions to editable curves

- [Kopf and Lischinski, Depixelizing Pixel Art](https://johanneskopf.de/publications/pixelart/). Study diagonal connectivity before smoothing. Use a two-by-two checkerboard to force a documented tie rule.
- [Noris et al., Topology-Driven Vectorization of Clean Line Drawings](https://cgl.ethz.ch/publications/papers/paperNor13.php). Read for junction reconstruction. A stroke network and a subdivision into filled faces have different topology. Keep their evaluations separate.
- [Selinger, Potrace](https://ftp.yz.yamagata-u.ac.jp/pub/linux/momonga/development/source/SOURCES/potrace.pdf). A binary baseline for polygon selection, corners and curve optimization. Compare path economy on one mask at a time. Independently fitted masks can disagree along shared edges.
- [Richardt et al., Vectorising Bitmaps into Semi-Transparent Gradient Layers](https://richardt.name/publications/layered-vectorisation/). Read after opaque shapes. The interactive method constrains foreground gradients to reduce compositing ambiguity. Record which decisions come from the user before attempting automation.

A visible edge can appear once in a planar subdivision, referenced with opposite orientations by its incident faces. After completion, the rear object's boundary may run underneath the front object. Keep the visible subdivision and the completed layer paths separately. An edit should never turn a guessed hidden arc into an observed contour.

## Recent work and the role of AI

**Learned vectorizers as evaluation references only.** Two recent preprints ask good questions about edits. [Underdraw](https://arxiv.org/abs/2611.36075) predicts missing SVG segments and allows leaving a gap unchanged. Borrow the abstention option. [HALO](https://arxiv.org/abs/2612.20683) uses occlusion relationships to guide generative completion. Borrow the object-removal test. Neither learned component belongs in the proposed library. These are author-reported results, not reproduced comparisons.

**Machine-generated conjectures.** I found no verified LLM-generated theorem that directly solves single-image layer recovery. The most transferable work concerns how to formulate, challenge and track mathematical claims. These 2026 preprints differ in what the machine actually does.

- [Kambhamettu, Krashen and Ungar, Guiding AI Agents to Generate Conjectures](https://arxiv.org/abs/2611.19108). LLM agents compare hypotheses and conclusions across related theorems. The evaluation includes judgments of interest, which do not establish truth. Apply the move above from convexity to least admissible footprints, then remove the least-footprint hypothesis and seek a counterexample.
- [Pastorek, AutoGraphForge](https://arxiv.org/abs/2609.03478). A Graffiti3 generator feeds on counterexamples. This is automated conjecturing, distinct from LLM authorship. Borrow its practice of retaining a small adversarial corpus. For this problem generate realizable labeled images as well as abstract graphs.
- [Cazenave, Lemmas and Conjectures in Spectral Graph Theory](https://arxiv.org/abs/2611.03879). The report separates Lean-certified results from AI-reviewed arguments. Apply that distinction to our own ledger. A proof on paper, finite enumeration and an empirical trend warrant different labels.

**Next question for a proof or counterexample.** With a fixed family of candidate object groupings, how few same-color splits restore feasibility? For a fixed grouping, a witness cycle certifies an obstruction. A split changes hulls and can remove several arrows at once. Test whether branching only on labels of one witnessed cycle suffices when operations are restricted to splitting existing groups. Any split outside that cycle leaves all its witness samples and hulls intact, so at least one cycle label must eventually split. This gives a branching rule, without establishing that a greedy choice is optimal.

## First experimental sequence

1. **Oracle labels.** Render opaque convex polygons at sample centers. Give the tracer labels, withhold the original shapes and order. Compare every forced pair against all feasible orders on small cases. Count contradictions, forced pairs, incomparable pairs and false assertions separately.
2. **Unknown identity.** Keep the raster fixed while varying whether disconnected same-color patches belong together. Compare connected components, grouping by color and candidate splits. Include a true gap, a stripe crossing a disk, a concave crescent and a woven cycle.
3. **RGB and antialiasing.** Vary palette distance, subpixel translation, blur and scale independently. Compare hull votes, junction votes and abstention on identical segmentations. Plot ordering error against fraction of pairs answered. Track changes under reflection and label permutation.
4. **Editing.** Re-render the original, then remove one foreground object. Compare the newly revealed area against the synthetic scene rendered without that object. Report hidden-area error separately from visible-edge displacement, topology changes and Bézier segment count. Check byte reproducibility under repeated runs and varied thread counts.

[Relief’s recoverability atlas](https://github.com/LynnColeArt/relief/blob/3a8fe00/docs/recoverability-atlas.md) is a good model for varying one source of ambiguity at a time. Its [geometry module](https://github.com/LynnColeArt/relief/blob/3a8fe00/docs/geometry.md) accepts explicit cuts and known heights. When shading experiments begin, use trusted occlusion boundaries to block derivatives across surfaces. Keep ordinal layer indices out of the height buffer. Their numerical gaps have no physical slope interpretation.
