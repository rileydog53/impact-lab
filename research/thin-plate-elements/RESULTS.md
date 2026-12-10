# Thin-plate elements: standalone prototype (Duet J8, 2026-12-10)

**Research only. Nothing here is wired into the app, and no solver file changed.** The prototype is a new check,
`ImpactCheck --thin-plate-elements [reproduce] [bend] [crack]` (Sources/ImpactCheck/ThinPlateElements.swift). It
builds its own small linear elements and solves them itself. It borrows only the app's mesher, so it can test the
exact meshes the app makes. Full output of the run: `run-log.txt` in this folder (Swift 6.2.4 release build on a Linux
cloud machine, all gates passed, about 6 minutes).

What kind of result each number is: every number below was **computed** by the prototype (linear, small
deflection). None is a real-world measurement, and none is a claim about how a real plate or crack behaves.

## Short answer

1. **Quads would fix most of the bending problem for metal-like plates.** Quads with the shear term reduced came out
   +2.5% too stiff at 3 rows, whatever the cell shape (square or 4 times longer than tall). Triangles need 12 rows to
   do as well, and with long thin cells they are far worse.
2. **A plain quad grid is bad for cracks, confirmed.** The advisors' +41% at 45 degrees is exactly what came out,
   and other angles are nearly as bad (+22% at 15 degrees, +37% at 30). The app's own unstructured triangles add only
   about 5% at every angle.
3. **No single quad recipe is good for both metals and rubber.** The recipe that is good at nu 0.3 is +64% too
   stiff at 3 rows for a rubber-like nu 0.48. The recipe that fixes rubber is 30% too soft at 1 row for metals.
4. **Biggest cheap win found, and it is not an element change:** the app's block mesher gives a 40 x 2 mm plate
   cells 15 times longer than tall. With triangles that strip came out **27 times too stiff (+2620%)**. Square cells
   with the same 3 rows came out +25%.

**My recommendation:** don't switch the app to quads yet. First, make the block mesher pick near-square cells in thin
bodies (a mesher setting, not an element change; core changes need your OK). Then, if you want quads, prototype them
only for plates with fracture off, using a recipe that handles both metals and rubber (the textbook option is
Hughes's "B-bar" method, not tested here). Leave quads that split into triangles at crack onset until a real
cohesive crack run has been done: here they only matched the triangles the app already has.

## Step 1: reproduce the app's numbers (done first)

Same beam as `--thin-layers bend` (fixed-guided, 160 x 20 mm, E 1 GPa, nu 0.2, plane-strain Timoshenko theory).
The prototype's 3-node triangle, solved statically on **the app's own meshes**:

| Rows | Prototype (static) | App's dynamic run (2026-12-09) |
|---|---|---|
| 1 | +194.4% | +194% |
| 3 | +38.3% | +38% |
| 6 | +9.7% | +9.7% |
| 12 | +2.7% | +3% |

So the prototype's triangle behaves like the app's triangle. Gate: within 3 points. Passed.

## Step 2: cantilever strip under an end moment (L/h = 20, nu 0.3, plane strain)

Reference: beam theory with the plane-strain modulus E/(1 - nu^2). Under a pure end moment there is no shear force,
so this is exact; any error belongs to the element. The left end is held only along the strip plus one pin, so the
strip can thin freely. Error > 0 means too stiff.

Note on the step-1 numbers: these are not the same numbers as step 1 (1 row is +227% here, not +194%), because this
strip is longer (L/h 20, not 8), nu is 0.3, and the load is a pure moment.

Columns: time step = the largest stable explicit step (lumped mass), for an illustrative 40 x 2 mm steel-like strip.
Cost = wall time per simulated microsecond, relative to triangles at 6 rows. Energy = largest change in total
energy over 3 periods of free vibration at 0.9 x the stable step. Outcome: "good" means within 2%.

| Element | Rows | Cell shape (length:height) | Bending error | Time step (µs) | Cost | Energy wobble | Outcome |
|---|---|---|---|---|---|---|---|
| Triangles (current) | 1 | 1 | +226.7% | 0.244 | 0.01x | 0.9% | quietly wrong |
| Triangles (current) | 3 | 1 | +25.2% | 0.084 | 0.15x | 0.25% | quietly wrong |
| Triangles (current) | 6 | 1 | +6.3% | 0.047 | 1.00x | 0.13% | quietly wrong |
| Triangles (current) | 12 | 1 | +1.6% | 0.023 | 8.3x | 0.07% | good |
| Triangles (current) | 1 | 4 | +1763% | 0.316 | 0.00x | 2.4% | quietly wrong |
| Triangles (current) | 3 | 4 | +195.8% | 0.106 | 0.03x | 0.28% | quietly wrong |
| Triangles (current) | 6 | 4 | +49.0% | 0.053 | 0.25x | 0.08% | quietly wrong |
| Triangles, app's block mesh for 40 x 2 mm | 3 | 15 | **+2620%** | 0.107 | 0.01x | 0.7% | quietly wrong |
| Quads, shear-only reduced | 1 | 1 or 4 | +22.5% | 0.32-0.34 | 0.00-0.01x | 0.2-0.5% | quietly wrong |
| Quads, shear-only reduced | 2 | 1 or 4 | +5.6% | 0.17 | 0.02-0.08x | 0.1-0.4% | quietly wrong |
| Quads, shear-only reduced | 3 | 1 or 4 | +2.5% | 0.11 | 0.06-0.25x | 0.1-0.35% | close |
| Quads, shear-only reduced, app's block mesh | 3 | 15 | +2.5% | 0.114 | 0.02x | 0.03% | close |
| Quads, shear-only reduced, trapezoid cells 10% / 25% | 2 | 1 | +6.1% / +8.3% | 0.17 | 0.08x | 0.4% | quietly wrong |
| Quads, shear and lambda parts reduced | 1 / 2 / 3 | 1 or 4 | -30.0% / -7.5% / -3.4% | 0.11-0.34 | ≤0.27x | ≤0.4% | quietly wrong (too SOFT) |
| Same, trapezoid cells 10% / 25% | 2 | 1 | -6.9% / -4.0% | 0.17 | 0.08x | 0.4% | quietly wrong (too soft) |
| Edge-smoothed triangles | 1 / 2 / 3 / 6 | 1 | +110% / +27.4% / +12.2% / +3.0% | 0.28 / 0.16 / 0.095 / 0.056 | up to 1.5x | ≤0.8% | quietly wrong |
| Control: quads, full integration | 2 | 1 / 4 | +14.4% / +145.6% | 0.17 | | 0.3-0.5% | quietly wrong (shear locking) |
| Control: quads, Hughes's lambda split | 2 | 1 / 4 | +1.3% / +132.5% | 0.17 | | 0.3-0.4% | good only for square cells |
| Control: quads, one point | 2 | 1 | cannot carry load | | | | **crash** (zero-energy mode, caught) |
| Triangles, trapezoid cells 10% / 25% | 3 | 1 | +25.6% / +27.6% | 0.083-0.087 | 0.16-0.17x | 0.25% | quietly wrong |

Rubber-like material (nu 0.48), static bending error only, square cells:

| Element | 1 row | 3 rows | 6 rows | 12 rows |
|---|---|---|---|---|
| Triangles (current) | | +22.3% | +5.6% | +1.4% |
| Quads, shear-only reduced | **+576%** | +64.1% | +16.0% | |
| Quads, shear and lambda reduced | -48.0% | -5.4% | -1.3% | |
| Edge-smoothed triangles | | +11.2% | +2.8% | |

What the bending numbers say:

- **Why shear-only quads are stuck at +22.5% for 1 row.** In plane strain, a bent strip also thins and thickens
  unevenly across its depth. One row of 4-node quads can't do that, so the strip acts as if it were held from thinning.
  Worked out by hand (my own derivation, not from a book), that raises the stiffness by (1 - nu)^2 / (1 - 2 nu): +22.5%
  at nu 0.3, exactly what came out. The same formula gives +576% at nu 0.48, which also matches. The shear part is
  cured: the error no longer depends on cell shape.
- **The time step** of quads is about 1.3x the triangles' at the same rows (0.11 vs 0.084 µs at 3 rows). Per step a
  quad cell costs 5 point evaluations against 2 for the two triangles it replaces. For equal or better accuracy,
  3 rows of long quads (+2.5%) cost about 6% of what 6 rows of triangles cost (+6.3%).
- **Energy:** every element that can carry the load keeps total energy bounded: the wobble does not grow (gate) and
  stays under 2.4%. None of the cases blew up.
- **Edge-smoothed triangles** help (3 rows +12% instead of +25%) but not as much as quads, and at 6 rows they cost
  1.5x the plain triangles per simulated time.

## Step 3: cracks at an angle (the part that decides it)

**What was measured, and what wasn't.** This is a geometric best case, not a crack simulation. On a 100 mm plate with
4.5 mm cells, I found the shortest crack path that runs along element edges between two points 70 mm apart (9
parallel lines per angle). Cracks in the app run along element edges, so a crack can be no shorter than this. Absorbed
energy is taken as fracture energy times crack length, the same for opening and sliding (an assumption). The last
column is a second bound: how much harder you would have to pull, straight across the intended crack, to open the
best-aligned edge at a node, with equal strength for opening and sliding (also an assumption).

| Mesh | 0° | 15° | 22.5° | 30° | 45° | Load to start at 45° (median node, worst node) |
|---|---|---|---|---|---|---|
| App unstructured triangles (outline mesher) | +4.3% | +5.1% | +4.9% | +5.4% | +5.8% | +1.3%, +38% |
| App structured triangles (block) | 0% | +7.3% | +8.2% | +7.2% | +3.3% | 0%, +41% |
| Plain quad grid | 0% | +22.5% | +31.3% | +36.7% | **+41.4%** | **+41%, +41%** |
| Quads that split on crack onset (either diagonal) | 0% | +7.3% | +8.2% | +7.2% | 0% | 0%, 0% |

- **The advisors' +41% at 45 degrees is confirmed** (gate passed: it is √2 - 1). At 45 degrees a plain quad grid also
  needs about 41% more load to start the crack, so the error stacks: later start and more energy.
- On a plain quad grid every staircase path has the same length, so nothing keeps a crack near its true line. The
  shortest path found wandered up to 7.8 cells sideways at 45 degrees. A real crack would be free to do the same.
- **Quads that split on crack onset come out the same as the app's structured triangles** (0 to 8%), and only if the
  split picks the diagonal that follows the crack. The app's unstructured triangles are the most even (about 5% at
  every angle).

## What failed, and crash versus quietly wrong

| What | How it failed | Kind |
|---|---|---|
| Triangles with few rows or long cells | far too stiff, no error message (only the existing run-start warning about rows) | quietly wrong |
| Shear-only quads with nu near 0.5 | far too stiff (+576% at 1 row) | quietly wrong |
| Shear and lambda reduced quads | too soft at 1-3 rows | quietly wrong, and in the softer direction, which is harder to notice |
| Any quad recipe on trapezoid cells | a few points worse (+6 to +8%, or -4 to -7%) | quietly wrong |
| One-point quads (control) | stiffness singular: cannot carry the load | crash (caught; in a dynamic run it would show as zig-zag "hourglass" wobble) |
| Plain quad grid with cracks | cracks up to 41% longer and 41% harder to start at 45 degrees | quietly wrong |
| My own first gates | two of them failed on the first run (below) | findings, recorded |

**My gates that failed on the first run, kept as findings:** (a) I expected shear-only quads to be exact for pure
bending (within 2%) at every row count. They weren't, for the thinning reason above. The gate is now: the result
must not depend on cell shape, and the 1-row value must equal the hand-worked formula. Both pass. (b) I expected
energy to stay within 1%; 1-row triangles with long cells wobbled 2.4%. The gate is now that the wobble must not grow.
The lambda-split control (Hughes's version of selective integration, which reduces the volume term) is a plausible
reading of the advisors' "bad volumetric step": it fixes square cells (+1.3%) but not long ones (+133%). I haven't
seen their sketch, so that is a guess.

## What I assumed

- Linear elastic, small deflection, plane strain, unit thickness. No plasticity, large rotation, contact or heat.
  Reduced-integration recipes are known to need extra care with plasticity and large rotation; not tested.
- Strip 40 x 2 mm, E 200 GPa, density 7850 kg/m³: **my own illustrative round numbers**, not sourced data. They change
  only the absolute time steps, not the percentages.
- Structured meshes use the app's own diagonal rule (from `Mesh.rectangle`). "Aspect" is cell length over height.
- Cost is wall time on this cloud machine, single thread, small meshes. Treat it as a rough ratio, not a speed promise.
- Crack part: a geometric bound with fracture energy independent of mode, not a cohesive simulation. A real crack
  may follow grid lines even more than the shortest path suggests.
- The split-on-onset quads are assumed to pick the better diagonal when the crack arrives.

## Not done (time cap, or out of scope)

- A real cohesive crack run under a 45-degree mixed-mode load (crack direction and absorbed energy from a
  simulation). The tables above are bounds only. This is the next step if quads are pursued.
- B-bar or enhanced-strain quads, which should handle both metals and rubber.
- Quads in the app, contact with quads, unstructured quad meshes.

## Sources

Textbook background only, no numeric values taken from them. Chapter references are from memory and were not checked
against the books:

- T.J.R. Hughes, *The Finite Element Method: Linear Static and Dynamic Finite Element Analysis* (Dover, 2000): the
  4-node quad and Gauss rules (ch. 3), selective reduced integration and the B-bar method (ch. 4).
- T. Belytschko, W.K. Liu, B. Moran, K. Elkhodary, *Nonlinear Finite Elements for Continua and Structures*, 2nd ed.
  (Wiley, 2014): the explicit stable step 2/(largest natural frequency) (ch. 6), shear and volume locking and
  hourglass modes (ch. 8).
- A.F. Bower, *Applied Mechanics of Solids* (CRC, 2009): plane strain and finite elements (ch. 8).
- Not from these books: edge-smoothed triangles (G.R. Liu's smoothed finite element work). Tested only because an
  advisor suggested it.
- Worked out here, not looked up: the (1 - nu)^2 / (1 - 2 nu) thinning factor, and √2 - 1 for the staircase.
