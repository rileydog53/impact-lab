# Stage 4: a deforming triangle solid in the 2D gas grid (2026-12-06)

Research prototype only, in this folder. Nothing here is used by the app. Coupling to the app is not
approved.

## The answer in plain words

Half of the stage 4 gate from `COUPLING.md` passes on Linux. The other half misses the band I set.

- **Gate part 1 passes. An expanding pressurised ring matches thin-ring theory:** a 1 mm steel ring pushed
  out by gas at 10 MPa moves out within 1.01% of thin-ring theory (gate 2%) and within 0.05% of the exact
  thick-ring (Lamé) answer (gate 1%). It rings at the thin-ring period within 0.001% (gate 1%). Gas mass is
  kept to 4e-13 and the gas-solid energy books close to 3e-13 (gate 1e-12 for both).
- **Gate part 2 misses. The pipe-burst case VC-08 (PR 94) is outside the 5% band:** the measured burst
  pressure is 66.5 MPa.
  - The validation case gives no numeric band, so I set ±5% before the first run.
  - Pumping liquid in (solid only): highest pressure 71.4 MPa (+7.3%); averaged over 0.2 ms, 70.5 MPa
    (+6.0%).
  - Heating gas inside (coupled): highest 71.9 MPa (+8.1%); averaged, 71.1 MPa (+6.9%).
- **The solver is not what misses.** For the same steel curve and plane strain, the exact burst pressure is
  70.6 MPa. The averaged runs land within 0.2% (liquid) and 0.7% (gas) of that. So the 6 to 7% gap to the
  test is in the model (the steel curve and the 2D slice), not in the numbers. I did not change the steel
  data or the band to close it.
- **The coupled pipe run is a hard test and stays clean:** the bore grows 11.6%, the moving wall swallows
  2,573 gas cells and uncovers 2,620, and the books still close to 3e-14 with mass kept to 2e-13. No floor
  clamps, no slope fallbacks.

What this means for you: the coupling itself works for a solid that bends, stretches and yields, and its
bookkeeping is exact.

**Decision (2026-12-06, yours): record and close.** With the paper's own steel curve (Figure 5), this model's
burst pressure is 69.6 MPa, +4.7% from the measured 66.5 (+4.0% to +5.4% across the reading error). The
remaining gap is the von Mises yield rule, which the paper says reads high. Stage 4 is closed on that
basis: the ring part of the gate passes, and the burst part is recorded as von Mises reading about 4 to 5%
high, at the edge of the 5% band. The test code still uses the original fitted curve and still reports FAIL
on the 5% band; neither was changed. Details in "Looking into the steel" below.

## What I built

Option A from `COUPLING.md`: a small standalone triangle solver, not the app's solver. Using the app's
solver behind an adapter needs your approval, and stage 4's gate could be tested without it.

- `Sources/GasProto/TriSolid.swift`: the triangle solver.
  - Constant-strain triangles in plane strain, mass lumped at the nodes, explicit time stepping.
  - Each quad is cut by both diagonals into four triangles. This avoids "locking" (the mesh going
    falsely stiff when the metal yields, because plastic flow keeps volume).
  - Elastic stress with rotation handled properly, and yielding by the standard von Mises return, with
    power-law hardening (stress = K·strain^n, K from the tensile strength).
  - An energy ledger: work in, stored, plastic and kinetic, so every run reports its own balance.
  - A ring and pipe mesh builder. The solid's edges are kept as closed boundary loops (outer edge one way
    round, the bore the other way), which is all the gas grid needs to know about the solid.
- `Sources/GasProto/Deform2D.swift`: the coupling, `DeformCoupler`.
  1. **Cutting the grid:** each grid node is marked gas or solid by scanning across the boundary loops. Each
     cell face's open length comes from where the loops cross it. Each cut cell's open area comes from
     the loop pieces inside it, exactly (Green's theorem). Each loop piece in a cell becomes one wall piece
     with its length and outward direction. The pieces close each cell exactly; the test runs check this to
     1e-13 of a cell side.
  2. **One coupled step:**
     - The step size comes from the gas, capped so no boundary node moves more than a quarter cell.
     - Each cut cell's gas pushes on the solid through the piston problem, using the wall's speed along its
       normal. These pushes become forces on the boundary nodes, held over the step.
     - The gas fluxes are computed (the unsplit update from stage 3). The solid takes its own smaller steps
       inside the gas step (sub-cycling; about 2 to 8 solid steps per gas step here).
     - The momentum and energy the gas loses are booked from the same wall pieces and the nodes' actual
       moves. That is why the gas-solid books close to round-off.
  3. **Remap:** as in stage 3. A cell the wall swallows hands its contents to its fullest open neighbour;
     a cell the wall uncovers joins a merge group and fills from its neighbours. Both are exact transfers.
  - Also: `addHeat` (heat gas in open cells near a point, used to pressurise the pipe) and
    `holdSolid` (the solid takes no steps; used by `def-still`).
- `Sources/GasProto/EB2D.swift` (stage 2/3 grid): a hook so the solid can step at the right moment inside
  the gas update, and a few fields opened up to the coupler. No change to how stages 2 and 3 behave.
- `Sources/GasProto/SolidTests.swift`: solid-only checks (`tri-ring`, `tri-limit`).
- `Sources/GasProto/DeformTests.swift`: coupled checks (`def-still`, `def-ring`, `burst-solid`, `burst-gas`).
  The tolerances are in the header comment, written before the first run.
- `results/run-linux-stage4.txt`: full output of `GasProto all`, 92 checks, 90 pass, 2 fail (both the 5%
  burst band). The 70 earlier checks give the same numbers as in stage 3; only one timing line differs.
  The whole run takes about 15 minutes on a 4-core Linux VM.

## Results (computed and numerically checked on Linux)

**tri-ring** (solid only): steel ring, mean radius 20 mm, wall 1 mm, 10 MPa inside, 0.1 MPa outside,
8,048 triangles.

- Mean outward move +1.28% against thin-ring theory (gate 2%), +0.21% against Lamé (gate 1%).
- Period +0.10% against thin-ring theory (gate 1%). Energy balance 6e-4 of the work in.

**tri-limit** (solid only): thick cylinder, bore 10 mm, outside 20 mm, steel that yields at 250 MPa and
does not harden, liquid pumped in. Exact collapse pressure 200.1 MPa.

- Highest pressure 199.0 MPa (−0.55%, gate 2%). This is the locking check: a locking mesh reads high.

**def-still** (coupled): still gas at one pressure inside and around a ring held in place, 200 steps.

- Largest gas speed 1e-13 of the sound speed (gate 1e-9). Mass change 2e-16 (gate 1e-12).
- The cut pieces close each cell to 1.2e-13 of a cell side.

**def-ring** (coupled, the gate's ring): the tri-ring ring, now pushed by gas. Inside 10 MPa (a light hot
gas so its pressure stays nearly even), outside 0.1 MPa. Grid 194 × 194, cell 0.25 mm, 3 whole periods.

- Mean outward move 1.774e-5 m: +1.01% against thin-ring (gate 2%), −0.05% against Lamé (gate 1%).
- Period +0.001% against thin-ring (gate 1%).
- Gas mass change 4.3e-13; books (gas energy change + work on the solid) −2.7e-13 of the gas energy
  (gates 1e-12). Work on the solid: 5.809e-3 J/m counted from the gas side and from the solid side.
- No floor clamps, slope fallbacks or node-mark mismatches.

**burst-solid** (solid only): VC-08, SCH-40 Grade B pipe, outside 60.33 mm, wall 3.73 mm, yield 450 MPa,
tensile strength 470 MPa, hardening exponent 0.062 (all from Zhu 2025, as recorded in
`research/vessel-data`). Liquid pumped in slowly; 6,912 triangles.

- Highest pressure 71.36 MPa at 2.5% bore strain: +7.3% from the measured 66.5 MPa. **FAIL** (band ±5%).
- Averaged over 0.2 ms (takes out ringing from the loading): 70.47 MPa, +6.0%.
- This model's exact answer: 70.60 MPa at 2.4% bore strain. Run +1.1%, averaged −0.18%. **PASS** (2%,
  check added after the first run).

**burst-gas** (coupled): the same pipe, pressurised by heating gas inside it. Grid 134 × 134, cell 0.6 mm.

- Highest pressure 71.86 MPa at 1.9% bore strain: +8.1%. **FAIL** (band ±5%).
- Averaged: 71.10 MPa, +6.9%. Against the model's exact answer: run +1.8%, averaged +0.70%. **PASS**.
- Gas mass change 1.9e-13; books (gas energy change + work on the solid − heat added) 3e-14 of the gas
  energy. **PASS** (gates 1e-12).
- 5,737 gas steps and 47,463 solid steps; the bore grew 11.6%.
- The real test used water. Gas here is only a way to load the pipe through the gas grid; its density and
  temperatures are not meant to be real.

## Why the burst reads high (likely, not tested)

The solver matches its own model's exact answer, so the gap is between the model and the real pipe. Things
that could explain 6 to 7%, none of them tested:

- **The steel curve.** The test's yield and tensile strength are turned into one simple power-law curve.
  The burst pressure is sensitive to how that curve runs between 1% and 3% strain. For example, a pure
  power law through the tensile strength alone (no fit to the yield) gives an exact answer of 69.2 MPa
  (+4.1%). I report this only to show the sensitivity. I did not switch to it, because picking a curve
  after seeing the answer would be tuning.
- **Wall thickness.** The model uses the nominal 3.73 mm. Real pipe walls vary, and a burst starts at the
  thinnest spot.
- **The 2D slice.** A cross-section can't show the wall thinning in a short stretch along the pipe, which
  is how a real burst starts. In 2D the whole ring thins evenly.

## Looking into the steel (added 2026-12-06, after you chose to look into it)

Source: X.-K. Zhu, "Experimental Validation of Exact Burst Pressure Solutions for Thick-Walled Cylindrical
Pressure Vessels", Applied Mechanics 6(1) (2025) 20, https://doi.org/10.3390/applmech6010020 (open access;
also https://www.osti.gov/servlets/purl/2549282). Read through a web reader on 2026-12-06; the figures are
images and could not be read here.

**What the paper says (established, from the paper):**

- The paper's own finding: the von Mises flow solution is an upper bound, up to +10% above the measured
  bursts, and the Tresca solution a lower bound, down to −10%. Its Zhu–Leis rule sits in between.
- The steel was tested in the pipe's long direction only, two specimens per pipe. Around the pipe (the
  direction that bursts) was not tested; the paper says such specimens are impractical to machine.
- SCH-40: yield 450 MPa (taken at 0.5% total strain, not the usual 0.2% offset), tensile strength 470 MPa,
  hardening exponent n "estimated as 0.062", elongation 37%. No method is given for n and no uniform
  elongation.
- The SCH-40 stress-strain curve is "significantly different" from the two thicker pipes, and the paper says
  the reason is unknown. The curve is only in Figure 5, which I could not read.
- Wall: nominal 3.91 mm, measured 3.73 mm. One value; the paper doesn't say how it was measured or whether it
  is a minimum or an average.

**What I worked out (computed here, not printed in the paper):**

The solver's steel follows von Mises. With the pure power law, this model's exact burst pressure equals the
paper's own von Mises formula (Eq. 10) to 0.01 MPa, which cross-checks both.

At the measured 3.73 mm wall:

- Tresca formula: 59.5 MPa (−10.5% from the measured 66.5).
- Zhu–Leis formula: 64.4 MPa (−3.2%).
- von Mises formula, which is also this model with a pure power law: 69.3 MPa (+4.2%).
- This model as run, with the curve fitted through the 450 MPa yield: 70.7 MPa (+6.3%).

At the nominal 3.91 mm wall, the Zhu–Leis formula gives 67.7 MPa, which is exactly the paper's printed
prediction. So the paper's printed prediction seems to use the nominal wall, though the paper doesn't say
so. With the measured wall it would be 64.4 MPa. (The same 67.7 MPa is in `research/vessel-data` next to
the measured wall; that row would need a note.)

**What this means (likely, not tested):**

1. Most of the gap is the yield rule. A von Mises solid reads high on this test by the paper's own account,
   and the solver is a von Mises solid. The pure von Mises answer is +4.2%.
2. The rest (+4.2% to +6.3%) is how the curve between yield and peak is drawn. The fit I used goes through
   the 450 MPa yield and makes the early curve stronger than a pure power law. Which one is closer to the
   real steel can only be read off the paper's Figure 5. Choosing between them by which one lands inside the
   band would be tuning, so I haven't.
3. Hoop-direction strength and the thinnest wall are not in the paper, so neither can be checked.

**Figure 5, read off a screenshot you sent (added 2026-12-06):**

The SCH-40 curve ("Run 1 0.154") jumps to about 451 MPa at 0.4% strain, sags slightly to about 449 MPa,
then hardens gently to its 470 MPa peak at about 5% strain and stays nearly flat to about 20%. It breaks
at about 36%. The two thicker pipes show a flat yield step to about 2% and then harden much more, which is
the difference the paper calls unexplained.

I read six points by eye (engineering strain, MPa): 0.0038 451, 0.0088 449, 0.020 456, 0.030 463,
0.040 468, 0.050 470. The screenshot is slightly blurry, so I take the stresses as good to about ±3 MPa.
Turned into true stress and strain, this curve's peak at 5% strain implies a hardening exponent of about
0.049, a little below the paper's estimated 0.062.

This model's exact burst pressure with that curve (von Mises, plane strain, the same calculation as
`PipeCase.modelExact`, done in a one-off script; past 5% strain the curve is continued as a power law,
which barely matters because the peak comes at 3.7% bore strain):

- Measured 3.73 mm wall: 69.6 MPa (+4.7%), or 69.2 to 70.1 MPa (+4.0% to +5.4%) across the ±3 MPa reading.
- Nominal 3.91 mm wall: 73.2 MPa (+10.1%).

So the real curve puts the model right at the edge of the 5% band. The solver's runs landed within 0.2%
to 0.7% of the model's exact answer, so a rerun with this curve would land on either side of the line
depending on the reading. What's left is the yield rule: a von Mises solid reads about 4 to 5% high on
this pipe, which fits the paper's own finding that von Mises predictions run high by up to 10%.

Nothing in the code or the band was changed by this section.

## What changed after the first runs (disclosed)

1. **def-still test setup.** The first run failed (gas speed 0.09 of the sound speed). The test held the
   ring still by putting the nodes back after every step without re-cutting the grid, so the grid and the
   solid disagreed. I replaced that with a `holdSolid` switch (the solid takes no steps). Then it passed at
   1e-13. This was a fault in the test, not the coupling. The tolerance was not changed.
2. **tri-ring energy line.** The first version divided the energy imbalance by the work in at the end of
   the run, which is near zero for a ringing ring, so it read 29%. It now divides the largest imbalance by
   the largest work in, and reads 6e-4. This line is reported, not a pass/fail check.
3. **burst checks.** After the first burst-solid run missed the 5% band with visible ringing, I added two
   things: the 0.2 ms averaged peak (reported) and the check against the model's own exact answer (a new
   pass/fail check, labelled in the output as added after the first run). **The 5% band was not changed,
   and the steel data was not changed.**

## Limits (what this does not show)

- The light-wall (impedance) fix from stages 1 and 3 is not carried over to the deforming mesh. Steel walls
  don't need it; thin foil or film walls would. It isn't part of this stage's gate.
- Boundary nodes may move at most a quarter cell per gas step. Fast walls shorten the gas step.
- The solid wall must be at least about 3 gas cells thick, and gaps at least 2 cells wide (the stage 2
  rule). Thinner walls would need the two-sided treatment noted in `COUPLING.md`.
- Constant-strain triangles: stress is even within each triangle, so bending in a thin wall needs several
  rows of elements through the thickness (4 in the ring, 6 in the pipe here).
- No tearing. The pipe yields and thins, but it doesn't open. That is stage 5.
- These are matches to exact answers and one burst test, not real-world validation. The burst test is
  missed by 6 to 7%.
- macOS build untested. Run on Linux, Swift 6.1.3, 4-core Xeon VM.

## Next

Stage 5 in `COUPLING.md` (tearing and venting, about 60 to 120 h) needs your go-ahead.

Open items carried forward:

- The burst tests still use the original fitted steel curve. Switching them to the Figure 5 curve was not
  done (it would land on either side of the 5% line).
- A different yield rule (between Tresca and von Mises, like the paper's Zhu–Leis rule) would be the way to
  close the remaining gap. Not started; it would be its own piece of work.
- `research/vessel-data` lists the paper's 67.7 MPa prediction beside the measured 3.73 mm wall, but that
  number matches the nominal 3.91 mm wall. That row needs a note. Not changed here (outside this folder).

Time spent on stage 4: about 1 hour of building and checking, plus the 15-minute full run.
