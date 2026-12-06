# Stage 5: a crack that tears and vents gas (2026-12-06)

Research prototype only, in this folder. Nothing here is used by the app. Coupling to the app is not
approved.

## The answer in plain words

Most of the stage 5 gate from `COUPLING.md` passes on Linux. The one miss is the flow through a wide crack,
which reads above a band I had to guess. A thin-slit check against published theory, added to test the
solver itself, passes within 0.9%.

- **Gate part 1 passes. A crack opens, first by the orifice model, then by flow on the grid:** in the
  tear-and-vent demonstration a pressurised ring yields, its seam splits at a strain limit, gas leaves
  through the orifice model while the crack is under 2 cells wide, then the crack becomes part of the grid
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
  - **orifice:** while the narrowest gap is under 2 cells, gas crosses by the standard orifice formula
    (choked or subsonic, from the side with the higher stagnation pressure), with discharge coefficient 1,
    which is ideal. Mass, momentum and energy move exactly between small patches of cells at the inner and
    outer mouths, at most 20% of a patch per step. The push of the jet on the solid is not modelled.
  - **resolved:** once the gap is 2 cells wide, the solid's outline becomes one open C-shaped loop and the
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

- Numbers below are with coefficient 1 (the first runs). With the papers' coefficient (rerun later on
  Dec 6): released at the same 72.2 µs, the orifice carries 0.88% of the gas instead of 1.04% (161 choked
  steps instead of 164), the switch to grid flow comes at 98.57 µs instead of 98.64 µs, gas left at 0.275 ms
  0.2396 instead of 0.2400, mass 4.2e-13, books −1.5e-15. All five checks still **PASS.**
- The ring yields; the seam releases at 72 µs; the orifice carries 1.04% of the gas (164 choked steps);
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
   coefficient with its checks unchanged. The switch to grid flow is still at 2 cells; moving it waits on
   the side thread and you.
   The full run with this code gives the same numbers as before for every earlier test (only timing lines
   differ). As before, it was stopped at `thin-slit`, which uses none of the changed code, and `tear-vent`
   was run on its own. Both are section 8 of `results/run-linux-stage5.txt`.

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
- The wide-crack coefficient is not grid-converged, and no paper gives its true value.
- Ideal gas, no viscosity, no heat flow, plane strain only.
- macOS build untested. Run on Linux, Swift 6.1.3, 4-core VM.

## Next

- Stage 6 in `COUPLING.md` (app integration, labels and speed) needs your approval.
- Options carried forward, none started:
  - Done later on Dec 6: the orifice model's coefficient from the papers (see above).
  - The side thread on the wide crack advises using the papers' coefficient for the flow rate at any
    practical crack width, and letting the grid show where the gas goes. That would mean keeping the
    orifice formula's flow rate after the switch to grid flow. Not started; it waits on that thread's last
    run and your call.
  - Settle the wide-crack number with a finer grid or local refinement near the entrance.
  - Let the crack choose its own path.
