# T9 · Thin stroke evaluation

Use every R1 strip ID from 1152 to 1535. Give both methods the same
known foreground and paper inks. The binary control selects foreground
above half coverage. The second method uses the linear-light projection
of each observed sample onto the paper-to-ink segment. Fit both with
the same centerline extractor. Never supply source geometry to recovery.

For each 1.25 px strip, require one open path, one accepted component
and no discarded fragments. Report empty inputs and failures separately.
Compare length, width, endpoint distance (best of the two orientations)
and mean point-to-polyline distance from 128 equally spaced reference
centerline samples. Use the midpoints of the two short sides of the
1/256-pixel generator polygon as reference endpoints. Report errors on
successes and charge the canvas diagonal on failures for an all-case
centerline metric. Include the worst paired regression. Split by blur
and contrast. Compare against R1's 24 empty snapped contours.

Check curves, loops, junctions, touching diagonals, gaps, dots and
filled shapes separately. The strip experiment alone cannot validate
general handwriting. Keep recovery opt-in. Never infer occlusion or
join separate components solely from proximity.
