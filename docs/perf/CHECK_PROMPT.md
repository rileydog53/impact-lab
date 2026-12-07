# Check prompt for a second model (paste with docs/perf/SPEED_BRIEF.md and Astra's answer)

You are a skeptical reviewer. Below are (1) a brief about an explicit 2D FEM physics solver and (2) another model's ranked list of speedups. Do not write a new list. In under 600 words:
1. For each item, mark: AGREE / OVERSTATED / WRONG / ALREADY DONE OR REJECTED (see the brief's table), with one line of reason. Flag any expected-gain number that the brief's measurements contradict.
2. Flag any item labelled "bit-identical" or "last-digit drift" that would actually change results (e.g. reordering sums, Float, FMA, approximating transcendentals) and say how large the change could be.
3. Say which item you think is the single best first step, and whether the "measure first" idea about the ~1,400 ns per triangle-step snapshot is sound.
4. Name anything important missing. If nothing is, say so.
5. Final line: is the claimed overall best case believable, yes/no/maybe.
Be concrete; "looks fine" is not an answer. Mark guesses as guesses.
