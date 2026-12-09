# Fragment self-contact speedup

Measured 2026-12-07/08 on Joseph's M4 MacBook Air (fanless), release builds. "Copper tear" is the built-in
`copperTear` example run to its end (51,558 steps).

## Result

The contact margin now adapts. A pair list that has to be rebuilt after fewer than 12 steps gets a margin five times
wider (0.1 of the shortest rest edge instead of 0.02). Once a list lasts more than 60 steps it goes back to the
narrow margin. The margin decides only how long a candidate list is reused, never which triangles touch, so contacts,
forces and cracking are unchanged.

## What the existing tree already pruned

Read from `TriangleContact.swift` before changing anything:

- a bounding-box tree over the triangles (median split on rest positions);
- a cached candidate list, rebuilt only when the node count changes, a split clears it, or a node moves past the margin;
- padded-box rejection, pairs sharing an edge dropped, shared-corner pairs that stay apart across the margin dropped;
- a cheap separation test per candidate each step, then a six-axis test before any force is computed.

So most of the outside advice (boxes, grid or sweep, cached pairs) was already there.

## Where the time went (measured)

Sampling profile of copper tear before the change. Self-contact was about 45% of step time. Within self-contact:

| Part | Share of self-contact |
|---|---|
| Rebuilding the candidate list | 62% |
| Overlap tests and hit forces | 31% |
| Applying hits (force scatter, active list, load dictionaries) | 3-4% |
| of which dictionary and `active.contains` lookups | under 1% |

Inside the overlap share, roughly a quarter was computing real hits, under a tenth was allocating the hit's force
array, and the rest was rejecting non-touching pairs. Building `tree.state()` only wraps two existing arrays and did
not show up.

Candidate counts over the whole run at the old margin: 436.2 million candidate tests, 97.1 million rejected by the
first separation test, 6.86 million hits (1.6%).

## Margin sweep (copper tear, counters on)

Hits and final state were identical at every value. The first two rows ran while CI was also running.

| Margin (share of edge) | Rebuilds | Candidate tests | Rebuild s | Pair loop s |
|---|---|---|---|---|
| 0.02 | 8,610 | 436 M | 11.0 | 6.8 |
| 0.06 | 3,040 | 503 M | 4.3 | 7.0 |
| 0.12 | 1,576 | 740 M | 2.0 | 6.5 |
| 0.25 | 803 | 1,037 M | 1.0 | 7.4 |
| 0.5 | 445 | 1,318 M | 0.7 | 12.3 |

A flat 0.1 margin was tried and rejected. It gave about 1.23x on copper tear, but on tank burst it multiplied
candidate tests about eight times and self-contact time went from 6.5 s to 10.5 s on the full run. The adaptive rule
exists for that reason.

## Work counted per scene (before / after)

Same builds with temporary counters; "wide" is the number of steps that used the wider margin.

| Scene | Wide steps | Rebuilds | Candidate tests | Self-contact seconds |
|---|---|---|---|---|
| Copper tear | 51,251 of 51,558 | 8,610 to 1,877 | 436 M to 667 M | 13.6 to 7.7 |
| Tank burst | none | 3,750, unchanged | 377 M, unchanged | same work |
| Can burst | none | 1,252, unchanged | 52 M, unchanged | same work |
| Notched beam | none | 679, unchanged | 6 M, unchanged | same work |

## Whole-run timings

TIMINGS_PLACEHOLDER

## Bit-for-bit check

IDENTITY_PLACEHOLDER

## Not measured, and guesses

- Not measured: the interactive app, peak memory, other scenes with fragments that users build themselves.
- The 12 and 60 step limits and the factor of five were chosen from the sweep on these scenes. They are not tuned,
  and a different mesh could gain nothing. A scene that widens and then meets many more candidate pairs could run
  slower than before; none of the scenes here does that.
- Not tried: removing the per-hit array allocation, or restructuring the tree traversal (about 1.1x in a first try).
