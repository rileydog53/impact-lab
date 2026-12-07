# Stage 5: a crack that tears and vents gas (2026-12-06)

Research prototype only, in this folder. Nothing here is used by the app. Coupling to the app is not
approved.

## The answer in plain words

**Decision (2026-12-06, yours): record and close.** You approved closing once the side thread's last run
was in and the cutoff was on this PR. Stage 5 is closed on this basis: the gate passes (a crack opens by
the orifice model then by flow on the grid; the orifice outflow matches the choked-flow formula; no gas
gets through a closed crack). The orifice uses the papers' sharp-slit coefficient up to a crack 6 cells
across, then the grid. The wide crack's own number is recorded, not settled: on the grid it comes down
with finer cells toward about 0.83 ± 0.01 (the side thread's estimate, inferred), and `resolved-slit`
still reports FAIL on its guessed 0.75 to 0.95 band; neither the test nor the band was changed. Left open:
the ring test reading about 7% above steady flow. The draft PR stays unmerged until you say.

**The fix (later on Dec 6, your word "Build the fix").** The gap now opens on the grid at 6 cells as
before, so the gas pushes on the real crack faces, but the flow through it is held to the papers' value
until the crack is 24 cells across and blended to the grid's own flow by 48. In the tear-and-vent run
this removes the break at the switch (it was a 94% drop for a few steps, then the grid passing 9 to 21%
too much; now +0.6%), and the solid is unchanged (seam strain 0.050, crack 36.2 mm at 0.275 ms). A new
test, `resolved-held`, passes after one disclosed fix. Details under "The fix" below.

Most of the stage 5 gate from `COUPLING.md` passes on Linux. The one miss is the flow through a wide crack,
which reads above a band I had to guess. A thin-slit check against published theory, added to test the
solver itself, passes within 0.9%.

- **Gate part 1 passes. A crack opens, first by the orifice model, then by flow on the grid:** in the
  tear-and-vent demonstration a pressurised ring yields, its seam splits at a strain limit, gas leaves
  through the orifice model while the crack is narrow (under 2 cells in the first runs, 6 now), then the crack becomes part of the grid
  and the gas flows out through it. Mass is kept to 4e-13 and the gas-solid energy books close to 3e-15.
- **Gate part 2, the choked-flow formula, passes for the orifice model:** a vessel emptying through a
  narrow crack follows the exact isentropic choked blowdown within 0.15% at half the time constant and
  0.23% at the time constant (band 1%).
- **The orifice model now uses the papers' coefficient, not the ideal 1 (added later on Dec 6, at your
  ask).** A sharp-edged slit passes 0.849 of the ideal flow when fully choked, falling to 0.745 at the
  critical pressure ratio and 0.611 with no compressibility, from Kosolapov and Sivoborod (1984) and
  Jobson (1955). The same blowdown now empties more slowly (0.462 of the gas left at 2.5 ms, against 0.403
  with coefficient 1) and matches the exact blowdown with the coefficient it used within 0.06% and 0.10%
  (band 1%). In the tear-and-vent run the orifice now carries 0.88% of the gas instead of 1.04%.
- **The switch from the papers' numbers to the grid is now at 6 cells across, not 2 (your call; the
  width was my judgment).** I tried 2, 6, 12, 24 and 48 cells in the tear-and-vent run. Up to 6 the solid
  behaves the same. From 12 up, the closed stand-in wall that the orifice model puts across the gap pushes
  on the crack wrongly: the seam strains 7 to 15 times more and the crack ends 2 to 5 mm wider. The cost is
  flow accuracy: just above 6 cells the grid passes about 8% more gas than the side thread's best estimate
  in steady flow (more in the ring test), falling to about 3% at 48 cells and 1.5% at 96. Details under
  "Choosing the cutoff" below. That cost is now mostly removed by the fix (next section but one).
- **Gate part 3 passes. No gas gets through a closed crack:** with the seam tied shut, the gas inside the
  ring changes by 1.8e-14 of its mass (band 1e-12).
- **The wide crack still misses its band.** A crack 3 mm across at the bore (as deep as it is wide, faces
  spreading apart) passes 0.970 of the ideal choked flow on 0.5 mm cells, 0.941 on 0.25 mm cells and 0.922
  on 0.125 mm cells, still falling. The
  band I set before the run was 0.75 to 0.95, a guess; no paper gives a no-viscosity number for this
  shape.
- **So I added a thin-slit check against published theory (your go-ahead, after the first run). It now
  passes, after two disclosed fixes to the test (both with your yes):** a thin sharp-edged slit passes
  within 0.75%, 0.86% and 0.78% of Kosolapov and Sivoborod (1984) at back pressures 0.1, 0.3 and 0.5
  (gate 3%), steady to under 1%.
  - First run: about 6% low, because my test's inlet lost about 6.5% of the reservoir pressure.
  - Second run, with a corrected inlet: within 1.2 to 1.5%, but the gas was still ringing in the reservoir.
  - Third run, four times longer: both checks pass.

What this means for you: the gas solver gets a published crack-like flow right to under 1% when the opening
is resolved, and the crack machinery opens, vents and keeps its books exactly. The open question is the
wide crack: no paper gives its number, and on the grids I can run it reads high, most likely because the
cells round off its sharp entrance.

## What I built

- `Sources/GasProto/TriSolid.swift`: a crack seam in the triangle solid.
  - `crackedRing` builds a ring with one radial line of doubled nodes (each original node has a copy).
  - Tied pairs move together with their shared momentum until the seam is released, so the gap stays
    exactly 0.
  - The seam is released when the mean plastic strain of the triangles touching it reaches a set limit.
  - The crack path is chosen in advance (one radial line). Cracks that pick their own path are not built.
- `Sources/GasProto/Deform2D.swift`: the gas side of the seam.
  - While the seam is shut or narrow, the gas sees a closed outline through the midpoint of each pair.
    Forces on a midpoint are split half and half between the pair, so the work books stay exact.
- `Sources/GasProto/Crack2D.swift` (new): the crack modes.
  - **sealed:** no flow.
  - **orifice:** while the narrowest gap is under the cutoff (2 cells at first, 6 cells since the later
    change), gas crosses by the standard orifice formula (choked or subsonic, from the side with the higher
    stagnation pressure), with discharge coefficient 1 at first, the papers' sharp-slit value since the
    later change. Mass, momentum and energy move exactly between small patches of cells at the inner and
    outer mouths, at most 20% of a patch per step (since the cutoff change, a patch is at least as wide as
    the gap). The push of the jet on the solid is not modelled.
  - **resolved:** once the gap reaches the cutoff, the solid's outline becomes one open C-shaped loop and the
    gap cells are uncovered by the stage 3 remap, so the gas flows through the crack on the grid.
  - A ledger of everything the orifice moved, and counts of choked, subsonic and reverse steps.
- `Sources/GasProto/CrackTests.swift` (new): `crack-sealed`, `orifice-blow`, `resolved-slit`, `tear-vent`.
- `Sources/GasProto/SlitTests.swift` (new): `thin-slit`, plus the diagnostic `thin-slit-one`.
- `Sources/GasProto/EB2D.swift`: a `stagnation` inlet for the outer edge (used only by `thin-slit`).

Run times on the 4-core Linux VM: the crack tests take a few minutes; `thin-slit` takes about an hour (six
runs side by side); the 0.125 mm crack run took 65 minutes.

## Results (computed and numerically checked on Linux)

**crack-sealed** (coupled): elastic steel ring (stage 4 material), bore 8 mm, outside 11 mm, 2,400
triangles, tied seam. Inside 2 MPa, outside 0.1 MPa, 2,000 gas steps.

- Gas inside the ring changed by 1.8e-14 of its mass (gate 1e-12). **PASS.**
- Largest seam gap 0 m (gate 1e-15). Total gas mass change 3.5e-13. No floor clamps.
- The 2 MPa only moves the bore 4e-8 m, so this checks the closed outline, not a hard squeeze.

**orifice-blow** (coupled, solid held): seam opened 0.4 mm at the bore (0.8 cell), inside 1 MPa, outside
0.1 MPa, orifice model with coefficient 1. Exact answer: isentropic choked blowdown, time constant 2.5 ms.

- Gas left inside at half the time constant: 0.62184 against 0.62092 (+0.148%); at the time constant:
  0.40282 against 0.40188 (+0.233%) (gate 1%). **PASS.**
- All 8,450 steps choked; vessel-to-outside pressure ratio at the end 0.452.
- The orifice's own books match the vessel's loss to 8.6e-15 of the starting mass; total mass and energy
  kept to 5e-14 and 3e-14 (gates 1e-12). **PASS.**

**orifice-cd** (added later on Dec 6): the sharp-slit coefficient against the numbers it is built from.

- Kosolapov and Sivoborod (1984) formula (1.3) at back pressure 0.1, 0.3, 0.5: 0.84894, 0.82195, 0.75960
  against 0.8489, 0.8220, 0.7596. Jobson's Table 1 points: exact. 0.611 with no compressibility. Never rises
  with pressure ratio on a 2,001-point sweep. **PASS.**
- The two pieces meet with a small step at the critical ratio 0.5283: 0.7472 from the formula, 0.7449 from
  the table (0.3%). Left as the papers give it, not smoothed.

**orifice-blow-slit** (added later on Dec 6, coupled, solid held): the orifice-blow case with the sharp-slit
coefficient. The coefficient now depends on the pressure ratio at the mouth, so there is no closed-form
answer. The reference is the exact choked blowdown taken step by step with the coefficient the model used on
each step. This checks the transfer and the books; `orifice-cd` checks the coefficient itself.

- Coefficient 0.8489 on the first step, falling to 0.8387 at 1.25 ms and 0.8048 at 2.5 ms as the vessel
  empties (mouth ratio 0.37 at the end; all 8,192 steps choked).
- Gas left inside: 0.66703 against 0.66660 (+0.064%) at 1.25 ms; 0.46172 against 0.46127 (+0.099%) at
  2.5 ms (gate 1%). **PASS.**
- Before and after, gas left at 2.5 ms: 0.403 with coefficient 1, 0.457 for a fixed 0.8489 (exact), 0.462
  with the papers' changing coefficient.
- Books 1.3e-14 of the starting mass; total mass and energy 4.6e-14 and 3.7e-14. **PASS.**

**tear-vent** (coupled, demonstration): the same ring in an illustrative test material (yields at 100 MPa,
no hardening, steel density and stiffness; not a real alloy), 40 MPa inside, seam releases at a mean plastic
strain of 0.05 (illustrative). Collapse pressure of this ring 36.8 MPa.

- With the 6-cell cutoff and the papers' coefficient (the final code): released at 72.2 µs, the orifice
  carries 4.2% of the gas (326 choked steps), the switch to grid flow comes at 120.6 µs, the crack is
  36.3 mm wide at 0.275 ms with 0.2398 of the gas left, seam strain 0.050. All five checks **PASS.**
- With the papers' coefficient and the old 2-cell cutoff (rerun later on
  Dec 6): released at the same 72.2 µs, the orifice carries 0.88% of the gas instead of 1.04% (161 choked
  steps instead of 164), the switch to grid flow comes at 98.57 µs instead of 98.64 µs, gas left at 0.275 ms
  0.2396 instead of 0.2400, mass 4.2e-13, books −1.5e-15. All five checks still **PASS.**
- The first runs, coefficient 1 and 2-cell cutoff: the ring yields; the seam releases at 72 µs; the
  orifice carries 1.04% of the gas (164 choked steps);
  the crack reaches 2 cells at 99 µs and becomes flow on the grid; by 0.275 ms it is 36 mm wide and 76% of
  the gas has left.
- 2,019 gas steps, 12,074 solid steps; 1,974 cells swallowed by the moving wall and 2,004 uncovered.
- Gas mass change 4.3e-13; books (gas energy change + work on the solid) −3.1e-15 of the gas energy; no
  floor clamps, slope fallbacks or node-mark mismatches. **PASS** on all five checks.

**resolved-slit** (coupled, solid held): seam opened 3 mm at the bore (6 cells at 0.5 mm), resolved flow,
same gas as orifice-blow. Coefficient = mass leaving the vessel from 0.15 to 0.35 ms over the ideal choked
flow at the vessel's mean state.

- 0.5 mm cells: 0.9696. Band 0.75 to 0.95, set before the run as an unchecked guess. **FAIL.**
- 0.25 mm cells (reported only): 0.9409, −2.96% from the coarse grid.
- 0.125 mm cells (reported only, run with your yes, 24 cells across, 65 minutes): 0.9223, −1.98% from the
  0.25 mm grid. Mass kept to 8.7e-13.
  - The value keeps falling as cells shrink (0.970, 0.941, 0.922), each step about two thirds of the one
    before. A rough extrapolation from these three points puts the fine-grid limit near 0.89 (inferred, not
    a measured number).
  - At 0.125 mm the value is inside the 0.75 to 0.95 band, but the gated value is the 0.5 mm one, so the
    FAIL stands as recorded.
  - Even the extrapolated 0.89 is about 4 to 8% above the thin slit at these pressure ratios (about 0.82 to
    0.85). Either the crack is still not resolved enough near its corner, or its curved bore really does
    feed it better than a flat wall. These runs can't tell which.
- Mass kept to 4e-14 (gate 1e-12). **PASS.** (2.4e-12 on the 0.25 mm grid, not gated.)

**thin-slit** (gas only, added after the first runs with your go-ahead): half a slit in a plate 4 cells
thick, reservoir 1 MPa and 300 K, back pressure 0.1, 0.3 and 0.5 of the reservoir. Reference: Kosolapov
and Sivoborod (1984) formula (1.3): 0.8489, 0.8220, 0.7596. Gate on the finer grid (48 cells across half
the slit): within 3%, and steady to 1% over the last quarter of the run.

- First run (reservoir state held at rest in the inlet ghost cells):
  - 0.1: 0.798 coarse, 0.7969 fine (−6.13%). 0.3: 0.777, 0.7691 (−6.43%). 0.5: 0.7139, 0.7028 (−7.47%).
  - Steady to 0.2, 0.6 and 1.3%. **FAIL** on both checks (3% at all three ratios; steadiness at 0.5).
  - Cause: gas speeding up out of that inlet loses about 6.5% of its stagnation pressure before it reaches
    the slit (measured: 0.935 of the held pressure on the coarse grid). Against the pressure actually
    reached, the coarse grid was −0.43%, −0.01% and −1.02% off.
- Second run (your yes): the inlet holds the reservoir's stagnation pressure and temperature
  (`EBBoundary.stagnation`), nothing else changed.
  - 0.1: 0.8607 coarse, 0.859 fine (+1.19%). 0.3: 0.8431, 0.8345 (+1.53%). 0.5: 0.7819, 0.7692 (+1.26%).
  - Against the reservoir pressure actually reached (reported only): −0.24%, +0.53%, +0.83% on the fine
    grid.
  - Within 3%: **PASS.** Steady to 1%: **FAIL**, the flow still swings 5.4 to 7.3% between the two halves
    of the last quarter. The reservoir's stagnation pressure overshoots the held value by 0.5 to 1.7%, so
    the gas is most likely ringing back and forth in the reservoir (both ends reflect sound) and the run is
    too short for it to settle.
- Third run (your yes): the same, four times longer (160 half-slit sound-crossing times), nothing else
  changed. This is now the test's default.
  - 0.1: 0.8562 coarse, 0.8553 fine (+0.75%). 0.3: 0.8383, 0.829 (+0.86%). 0.5: 0.7629, 0.7537 (−0.78%).
  - Steady to 0.02%, 0.73% and 0.21%. The reservoir's stagnation pressure now sits within 0.2% of the held
    value.
  - Within 3%: **PASS.** Steady to 1%: **PASS.**

**orifice-wide** (added while choosing the cutoff, coupled, solid held): a 3 mm crack (6 cells) held in
orifice mode, cutoff set to 48 for this test so it stays there; same gas as orifice-blow. It checks that the
orifice model still keeps its books once the mouth patches grow with the gap.

- Coefficient 0.834 at half the time constant, 0.819 at the time constant (0.333 ms for this crack).
- Gas left inside: 0.66987 against 0.66962 (+0.038%), then 0.46408 against 0.46409 (−0.003%), against the
  exact blowdown with the coefficient used (gate 1%). All 1,328 steps choked, no limit hits. **PASS.**
- The grid's 0.970 for this crack would leave 0.629 and 0.412 instead.
- Books 9.3e-15 of the starting mass; total mass and energy 4.2e-14 and 2.6e-15. **PASS.**

## Choosing the cutoff (later on Dec 6)

You asked for the papers' numbers up to a cutoff width and the grid for big openings, with the width left
to my judgment. Below the cutoff the gas sees a closed stand-in wall through the middle of the gap and
crosses by the orifice formula; above it the gap is open on the grid.

Measured, `tear-vent` with each cutoff (`TEAR_VENT_CUTOFF`), all five checks passing every time:
- **2 cells:** switch at 98.6 µs, orifice carried 0.9% of the gas, crack 36.1 mm at 0.275 ms, seam strain
  0.050, 0.2396 of the gas left.
- **6 cells:** switch at 120.6 µs, 4.2%, crack 36.3 mm, strain 0.050, 0.2398 left.
- **12 cells:** switch at 150.2 µs, 13.4%, crack 38.4 mm, strain 0.37, 0.220 left.
- **24 cells:** switch at 175.9 µs, 22.4%, crack 40.2 mm, strain 0.77, 0.223 left.
- **48 cells:** switch at 213.4 µs, 38.7%, crack 41.4 mm, strain 0.77, 0.232 left.

Measured, flow through the crack on the grid, by cells across:
- **Steady flow** (the side thread, draft PR 137, `CRACK_CONVERGENCE.md`, back pressure 0.3): 0.898 at
  6, 0.885 at 12, 0.875 at 24, 0.854 at 48, 0.843 at 96. A straight channel with the same sharp entrance:
  0.830, 0.841, 0.841, 0.834, 0.831. Its best estimate for the crack, inferred from how the gap closes, is
  0.83 ± 0.01, next to the thin slit's 0.822 (Kosolapov and Sivoborod 1984). So the grid is about 8% high at
  6 cells, 3% at 48 and 1.5% at 96.
- **The ring blowdown** (`resolved-slit`, my runs): 0.970 at 6 cells, 0.941 at 12, 0.922 at 24. This
  reads about 7% above the steady case at the same cell size. The side thread puts part of that on gas
  sloshing in the small vessel and part on how the test defines the vessel state; the rest is unexplained.

My reading (inferred, not tested further): from 12 cells up, the stand-in wall spans enough of the gap that
the gas pressure on it drags the crack tips and stretches the seam triangles; in a real crack the gas
would push on the crack faces instead. So a wide cutoff gets the flow rate right but bends the solid
wrongly, and a narrow one keeps the solid right but lets the grid pass about 8% too much gas (steady
flow) just above the cutoff, more in the ring test.

Judgment: 6 cells, the widest tested cutoff at which the solid behaves the same as before. I chose solid
accuracy over flow accuracy because a crack that tears faster than it should is the more visible error,
and the flow error at 6 cells (about 8% in steady flow) is smaller than the seam-strain error at 12 cells
and up (7 to 15 times). This is a call, not a measurement. 48 cells (flow within about 3%) is the other
reasonable choice and is one number in `Crack2D.swift` (`openCells`).

No blend: the two modes can't be mixed, since one has a wall across the gap and the other has an open
gap. At the switch the flow rate jumps from the papers' value (about 0.82 to 0.85) to the grid's (about 0.90
in steady flow, 0.97 in the ring test), and the crack's
gap cells are opened at once (no floor clamps or blow-ups in any run).

The fix that would get both right is the side thread's idea: open the gap on the grid early, so the gas
pushes on the real crack faces, and hold the flow rate to the papers' value until the grid can be
trusted. Built next, at your word; see the next section.

## The fix: gap on the grid early, flow held to the papers' value (later on Dec 6)

You said "Build the fix". What it does, in `Crack2D.swift` (`holdBegin`, `holdFinish`) and
`Deform2D.swift` (two calls in the coupled step):
- The switch from the orifice model to the open gap stays at 6 cells, so the solid sees the real crack
  faces as before.
- After the switch, each step works out the papers' flow for the crack as it stands (the same orifice
  formula and sharp-slit coefficient as below 6 cells), measures what the grid actually moved out of the
  vessel in that step, and moves the difference back (or forward) between gas at the inner and outer ends
  of the crack. Mass and energy are moved exactly, so the books still close.
- Fully held up to 24 cells across; from 24 to 48 the correction fades out evenly; from 48 the grid's own
  flow is used.
- `TEAR_VENT_HOLD=0` runs the code as it was before the fix, for comparison.

Measured, and what is judgment:
- **Measured:** the grid alone passes too much gas through this crack: 0.970, 0.941, 0.922 at 6, 12, 24
  cells in the ring test, and 0.898, 0.885, 0.875, 0.854 at 6, 12, 24, 48 in steady flow (side thread,
  PR 137), against about 0.83 to 0.85 from the papers. That is why the hold exists and why it ends near 48
  cells, where steady flow is within about 3%.
- **Judgment:** the exact numbers 24 and 48 and the straight-line fade between them. They are
  `blendFromCells` and `holdCells` in `CrackSeam`.
- **Judgment, changed after the first run (disclosed):** the hold takes the upstream state from the whole
  vessel, not from the gas at the crack's inner end. See the `resolved-held` result.
- **Not modelled:** where inside the crack the corrected gas would really be; it is added at the two ends.

Tolerances, written before the first run (also in the task's working notes):
- `resolved-held` (new): the `resolved-slit` case (crack 3 mm, 6 cells, ring held) with the hold on.
  (a) What left the vessel over 0.15 to 0.35 ms equals the hold's target to 1e-9; (b) the vessel's
  coefficient (as `resolved-slit` measures it) within 3% of the mean papers' coefficient the hold applied;
  (c) gas mass and energy to 1e-12; (d) no bad cells, no limit hits.
- `tear-vent`: the same five checks, plus the flow reported step by step around the switch and around 48
  cells.
- `resolved-slit` keeps measuring the grid on its own (hold off), so its result and its FAIL are unchanged.

Results (Linux):
- **`resolved-held`, first run: FAIL on (b).** The vessel's coefficient read 0.769 against 0.833 applied
  (-7.7%). Cause: the hold took the upstream state from gas at the crack's inner end, which on the grid is
  already speeding up into the crack, so its "ideal" flow was 7.7% below the vessel's. The papers define
  their coefficient against the reservoir's state, so I changed the hold to use the whole vessel. The
  tolerance was not changed. (a), (c) and (d) passed.
- **`resolved-held`, second run: all pass.** (a) 3e-15; (b) 0.8335 against 0.8330 applied (+0.05%);
  (c) mass 4.5e-14, energy 3.7e-15; (d) none. With the change, (b) compares the same vessel state on both
  sides, so it now mainly checks that the hold delivers what it aims for. Over the run the grid alone would
  have moved 12% more gas than the hold let through.
- **`tear-vent` (cutoff 6), before and after the fix.** All five checks pass both ways.
  - Solid, unchanged: seam strain 0.0502 both; crack at 0.275 ms 36.23 mm after, 36.26 mm before.
  - Gas left inside at 0.275 ms: 0.2485 after, 0.2398 before.
  - Orifice share before the switch: 4.23% both (nothing changed below 6 cells).
  - Books: mass 4.3e-13, energy 9e-16; 806 held steps, no limit hits, no bad cells.
- **The break at the switch** (effective coefficient: what left the vessel each step over the ideal choked
  flow at the vessel's state, through the narrowest gap). It was not the expected 6 to 14% rise. Before
  the fix, for a few steps after the gap opens the grid moves almost nothing (0.842 over the last 5
  orifice steps, 0.052 over the first 5 on the grid), because the gas in the new gap starts at rest; then
  it passes too much. After the fix: 0.842, then 0.848 (+0.6%).
- **The same measure over bands of crack width**, after / before:
  - 6 to 12 cells: 0.846 / 0.716 (the slow start above)
  - 12 to 24: 0.848 / 0.920
  - 24 to 36: 0.877 / 0.966 (fading out)
  - 36 to 48: 0.937 / 1.019 (fading out)
  - 48 to 72: 1.014 / 1.020 (grid in both)
- **At 48 cells** both are smooth (+0.2%). The grid's own value there reads about 1.0 by this measure, not
  the steady 0.854: by then the gap (24 mm) is wider than the bore (16 mm), so the ring has opened into a
  C and the narrowest gap is no longer a slit. So the effective coefficient climbs from 0.85 to about 1.0
  across the fade, smoothly rather than in one step. Above 72 cells the measure stops meaning anything
  (it reads 2 to 2.7).

The other cutoffs, after / before (crack at 0.275 ms, seam strain, gas left, change over 5 steps at the
switch):
- **2 cells:** 36.00 / 36.07 mm, 0.050 both, 0.2487 / 0.2396, +0.6% / -98%.
- **6 cells:** 36.23 / 36.26 mm, 0.050 both, 0.2485 / 0.2398, +0.6% / -94%.
- **12 cells:** 38.66 / 38.43 mm, 0.37 both, 0.2379 / 0.2200, +0.5% / -63%.
- **24 cells:** 40.16 / 40.15 mm, 0.77 both, 0.2243 / 0.2230, +1.3% / -22%.
- **48 cells:** identical (no held stretch), 41.4 mm, 0.77, 0.2319, -15%.
The seam-strain problem at 12 cells and up comes from the stand-in wall before the switch, which the fix
doesn't touch, so the cutoff stays at 6.

## What the papers say about the crack (read 2026-12-06)

- **Kosolapov and Sivoborod (1984)**, *Fluid Dynamics* (Mekh. Zhidk. Gaza) no. 2, pp. 109-115, in Russian,
  sent by you as a PDF. Godunov-scheme calculations of ideal gas through plane and round slits in walls at
  different angles. Formula (1.3) gives the plane 90° slit's coefficient against back pressure (0.1 to
  0.528, stated accuracy 0.3%). Choked value about 0.85. Their own coefficient moved between 0.838 and
  0.907 depending on how the flow was measured, and a finite vessel (open-area ratio 0.3) added about 2%.
- **Linfield (2000)**, PhD thesis, University of Toronto, Tables 2.1 and 2.4 (sent by you in two parts).
  Plane 90° slot: 0.611 with no compressibility (π/(π+2)), 0.745 at the sonic point, 0.849 fully choked.
- **Alder (1976)**, PhD thesis, University of Edinburgh (sent by you in two parts). Sharp-lipped convergent
  nozzles, theory and experiment; rounding the lip raises the coefficient. Plane choked value 0.849.
- **Benson and Pool (1965)**: 0.853 choked (from the abstract you read; the paper itself was not reachable).
- **Jobson (1955)**, *Proc. Inst. Mech. Eng.* 169, doi 10.1243/PIME_PROC_1955_169_077_02 (sent by you).
  Predicts the compressible coefficient from the no-compressibility one. For a plane slit it starts from
  0.611 and matches the exact hodograph values to 0.5%. Valid up to a starting value of about 0.7. In the
  published discussion: a nozzle's widening section does not change its flow, but the entry radius does.
- **Bragg (1960)**, *J. Mech. Eng. Sci.* 2(1), 35-44 (sent by you, rebuilt from screenshots). Extends
  Jobson's method all the way to a perfect nozzle. States that neither method gives an opening's
  coefficient from scratch; it has to be known at one condition. Table 1(d), γ = 1.3, starting value 0.6:
  0.862, 0.824 and 0.759 at back pressures 0.1, 0.3 and 0.5 (read from the page image), close to
  Kosolapov's γ = 1.4 values.

What this adds up to (my reading, not tested):

- No paper gives a no-viscosity number for our crack's shape (as deep as it is wide, faces spreading by
  about 11° each). For that shape the solver is the tool that gives the number; the thin slit checks the
  solver.
- In choked flow only the narrowest point sets the flow, and our crack's narrowest point is its sharp
  entrance at the bore. The jet leaving a sharp edge narrows while the faces spread, so with no viscosity
  the jet should not touch them, and the crack should act like the thin slit (about 0.82 to 0.85 at these
  pressure ratios).
- The coarse crack's 0.94 to 0.97 is what Bragg's table gives for a nearly nozzle-like opening (starting
  value about 0.85 to 0.9). The likely cause is the grid rounding off the corner: the crack is only 6 to 12
  cells across, against 96 for the slit.
- In a real crack, viscosity can make the jet stick to the faces (reattachment). That is outside this
  model.

## What changed after the first runs (disclosed)

1. **The thin-slit test itself** was added after `resolved-slit` missed its band, at your go-ahead, with its
   tolerance written before its first run.
2. **The thin-slit inlet.** The first run's inlet lost about 6.5% of the reservoir pressure and read about
   6% low. With your yes, the second run uses a stagnation inlet. The tolerance was not changed.
   `THIN_SLIT_HELD=1` repeats the first run.
3. **A reported line** quoting the coefficient against the reservoir pressure actually reached was added
   after the first run. It is not a pass/fail check.
4. **The run length.** With your yes, the third run is four times longer (`THIN_SLIT_LENGTH=160`), to let
   the ringing settle. The checks were not changed.
5. **A 0.125 mm crack run** (`resolved-slit-one`), with your yes, reported only. The 0.75 to 0.95 band and
   its FAIL were not changed.
6. **Band mismatch.** In my first message to you I wrote the wide-crack band as 0.75 to 0.90; the notes and
   code have 0.75 to 0.95. It fails either way.
7. `EBBoundary` gained a `stagnation` case. No earlier test uses it. With the final code every earlier test gives the same numbers as before (only the
   timing lines differ). That run was stopped at `thin-slit`, whose final code and settings are exactly its
   third run; `tear-vent` was run on its own and matches exactly. Both are in `results/run-linux-stage5.txt`.

8. **The orifice coefficient** (later on Dec 6, at your ask, after the side thread on the wide crack). The
   default changed from 1 to the papers' sharp-slit value (`OrificeCoefficient.sharpSlit`). `orifice-blow`
   keeps its old setting (`.fixed(1)`), its gate and its numbers unchanged. Two new tests, `orifice-cd` and
   `orifice-blow-slit`, have tolerances written before their first run. `tear-vent` now uses the new
   coefficient with its checks unchanged.
   The full run with this code gives the same numbers as before for every earlier test (only timing lines
   differ). As before, it was stopped at `thin-slit`, which uses none of the changed code, and `tear-vent`
   was run on its own. Both are section 8 of `results/run-linux-stage5.txt`.

9. **The cutoff** (later on Dec 6, at your call). `openCells` went from 2 to 6, and the orifice's mouth
   patches now grow with the gap (unchanged under 2 cells, so earlier tests are unaffected). One new test,
   `orifice-wide`, with its tolerance written before its first run (with its cutoff set to 48 then; the
   test sets that itself, so its run and result are the same). `tear-vent` got a reported cutoff line and
   a diagnostic setting, `TEAR_VENT_CUTOFF`; its checks are unchanged. The full run with the final code gives
   the same numbers as before for every earlier test (only timing lines differ); it was stopped at
   `thin-slit` as before. The final `tear-vent` and the cutoff comparison runs are section 9 of
   `results/run-linux-stage5.txt`. The 2- and 48-cell comparison runs used a build whose default cutoff was
   48 (the 2-cell one set by `TEAR_VENT_CUTOFF`); the code was otherwise the same.

10. **The flow hold** (later on Dec 6, at your word "Build the fix"). New `holdCells` (48) and
   `blendFromCells` (24) in `CrackSeam`; the orifice formula was moved into its own function, used by both
   the orifice step and the hold (the orifice step's numbers are unchanged). One new test,
   `resolved-held`, with tolerances written before its first run; its first run failed and the hold's
   upstream state was changed from the crack's inner end to the whole vessel (see "The fix"). `resolved-slit`
   turns the hold off so it keeps measuring the grid alone. `tear-vent` keeps its checks and gained a step
   log, band averages and a `TEAR_VENT_HOLD=0` setting. Run without the hold, `tear-vent` gives exactly the
   numbers of section 9. Section 10 of `results/run-linux-stage5.txt`.

## Limits (what this does not show)

- The crack path is chosen in advance (one radial seam). Cracks that pick their own path, branch or start
  anywhere are not built.
- The orifice coefficient is for a thin sharp-edged slit in a flat wall. A real crack is deeper and its
  faces spread apart; the papers say a sharp entrance sets the value and a spreading exit does not change
  it (Jobson 1955, discussion), but that is not tested here for this crack. The subsonic part is for
  gamma 1.4 only. The push of the escaping jet on the solid is not modelled.
- The tear-vent material and its 0.05 release strain are illustrative, not a real alloy or a measured
  failure strain. The tear-vent run is a demonstration that the pieces work together, not a validation.
- The seam's strain stays frozen at 0.0502 after release, because the seam triangles stop yielding once
  they are free.
- While the crack is under the cutoff, the gas sees a closed stand-in wall across the gap, so the gas in
  the gap and its push on the crack faces are missing; that is why the cutoff stays at 6 cells.
- Between 6 and about 48 cells the grid alone passes too much gas through the crack (about 8% falling to
  3% in steady flow, per the side thread). The hold corrects the total each step, but the corrected gas is
  moved between the two ends of the crack, not along it, and the gas inside the crack is still the grid's.
- The fade from 24 to 48 cells is judgment. Across it the effective coefficient in the tearing ring rises
  from 0.85 to about 1.0, because by then the ring has opened wider than its bore.
- Open: the ring blowdown (`resolved-slit`) reads about 7% above the steady crack at the same cell size;
  only part of that is explained (side thread, PR 137).
- The wide-crack coefficient is not grid-converged, and no paper gives its true value.
- Ideal gas, no viscosity, no heat flow, plane strain only.
- macOS build untested. Run on Linux, Swift 6.1.3, 4-core VM.

## Next

- Stage 6 in `COUPLING.md` (app integration, labels and speed) needs your approval.
- Options carried forward, none started:
  - Done later on Dec 6: the orifice model's coefficient from the papers (see above).
  - Done later on Dec 6: the papers' numbers up to a cutoff (6 cells), the grid above it.
  - Done later on Dec 6: open the gap on the grid early and hold the flow rate to the papers' value until
    the grid is trusted (the side thread's idea). See "The fix".
  - Torn walls in the app: start from draft PR 136 (`PocketBoundary.swift`, its wall-side tracking and its
    proof tests), as you said on Dec 6, so there are not two versions of the same fix. Its open problem is a
    blind crack, with the ring opened but no checked outlet. This prototype's seam (closed, then orifice,
    then open on the grid, with exact books and the blowdown checks) is one worked answer to that problem
    in the prototype; whether it carries over to PR 136's mesh is not checked.
  - Settle the wide-crack number with a finer grid or local refinement near the entrance.
  - Let the crack choose its own path.
