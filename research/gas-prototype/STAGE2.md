# Stage 2: gas flowing around fixed solid shapes in 2D (2026-12-06)

Research prototype only, in this folder. Nothing here is used by the app.

## The answer in plain words

The stage 2 gate from `COUPLING.md` passes on Linux.

- **Mass kept:** to 4e-15 (gate 1e-12) in a closed box with a tilted block and a 30° slanted wall, over
  about 1,360 steps. Energy is kept to 2e-14.
- **Shock off a 30° wall:** reflected shock speed within 0.08% of exact (gate 1%). Pressure behind it is
  within 0.006%, density within 0.03%.
- **No small-cell blow-up:** the box has cut cells as small as 3e-7 of a cell. No NaN, no floor clamps,
  and no positivity fallbacks. Without the small-cell merging, the same run fills with NaN by t = 0.09.

Two things needed fixing after the first runs, both described below. Neither changed a tolerance.

## What I built

- `Sources/GasProto/EB2D.swift`: a new gas grid class. `Euler2D.swift` is unchanged.
  - Solids are convex polygons that must not overlap.
  - Each cell gets its exact open (fluid) fraction by clipping the cell against each polygon.
  - Each cell face gets its exact open fraction the same way.
  - Face fluxes are scaled by the open fraction of the face.
  - The wall piece inside a cut cell pushes on the gas with a pressure from the exact 1D reflection
    problem. A fixed wall adds no mass and no energy.
  - Cells under half open are merged with their fullest neighbour, and each merged group shares one state.
    This moves amounts only inside the group, so it conserves exactly.
  - The time step is cut by a geometric factor, 1.18 to 1.27 in these tests.
  - The method is second order away from walls and first order at them.
- `Sources/GasProto/EBTests.swift`: the two gate tests, `eb-box` and `eb-wedge`.
- `results/run-linux-stage2.txt`: full output of `GasProto all`, 55 checks, all pass.
  The earlier 45 checks are unchanged.

## Results (computed and numerically checked)

**eb-box** (128 × 128): a closed rigid box with a square block turned 30°, plus a wedge in one corner with
a 30° face.

- Geometry: 311 cut cells, 155 of them under half open, smallest 3.3e-7.
- Open area from the cells matches the exact polygon area to 1e-16.
- Still gas next to the sloped walls stays still: largest speed 3e-15 after 200 steps.
- A pressure bump (peak 5 on 1) sloshed for t = 3, about 3 sound crossings.
  - Mass drift was 3.7e-15 and energy drift 2.3e-14.
  - No NaN, no clamps, no fallbacks.
- Contrast run with merging switched off: NaN and 422,000 floor clamps by t = 0.09. This shows why the
  merging is needed.

**eb-wedge** (400 × 400): the same Mach 2 shock as the 1D `reflect` test, hitting a wall tilted 30° to the
grid lines. The outer grid edges are fed the exact answer, so only the wall and the interior are tested.

- Reflected shock speed: 1.18225 against exact 1.18322 (−0.08%).
- Behind it: pressure 15.0009 against 15 (+0.006%), density 5.99835 against 6 (−0.03%).
- The 164 cut cells along the wall:
  - Pressure is within 0.03% on average.
  - Density is 3% low.
  - That density error is the known "wall heating" artefact. The grid-aligned wall in the same code shows
    the same 3% at this grid size. It is not caused by the slope.
- Cost: 31 ms per step on 160,000 cells. That is about 2.3× slower per cell than `Euler2D`. Not tuned yet.

**Other angles** (diagnostic runs with `EB_ANGLE`; not part of the gate):

- 0°, wall on a grid line or between them: pressure within 0.06%, density within 0.07%.
- 10°: shock speed −0.08%, pressure −0.07%, density −0.09%.
- 30°: the numbers above.
- 45° (the wall passes exactly through cell corners): shock speed −0.09%, pressure +0.24%, density +0.15%.
  - Cut cells there read 3.6% low on pressure.
  - That fails my extra 2% cut-cell check, which is not one of the gate checks.
- 63.4°: shock speed +0.04%, pressure +0.08%, density +0.04%.

## What changed after the first runs (disclosed)

1. **Geometry round-off bug.**
   - Clipping big polygons in absolute coordinates left fully covered cells with a fake open fraction of
     about 2e-12. That just missed the 1e-12 snap, so 18,000 fake tiny cells appeared inside the solid.
   - Fixed by clipping in coordinates relative to the cell corner, and returning the exact cell area when
     a cell is wholly inside.
   - The box test was unaffected (its polygons are small), but the wedge test was.
2. **Wall push rule.**
   - The first version computed the wall pressure in both sweeps from the gas speed along the wall's true
     normal.
   - At 30° that failed the gate:
     - Plateau pressure was 1.7% low and density 1.3% low.
     - Cut cells were 16% low on pressure and 50% high on density, because the gas was over-pushed and
       cooled against the wall.
   - Grid-aligned walls were fine, which pointed at the slope.
   - Fix: each split sweep is a 1D problem, so its wall pressure now uses the gas speed in that sweep's
     direction toward the wall piece. After the fix, everything above passes.
   - The tolerances (1%, 1%, 1%, plus my own 2% cut-cell check) were set before the first run and were not
     changed.

## Limits (what this does not show)

- Walls are fixed. Moving walls are stage 3.
- Solids must be convex polygons that don't overlap. A concave shape needs splitting into convex pieces.
- A wall thinner than about 2 cells is not handled, because both faces would fall in one cell. The plan
  in `COUPLING.md` already sets a 2-cell minimum thickness.
- The method is first order at the wall. Cut-cell density reads 2 to 3% low after a strong reflection, and
  the 45° corner-aligned case reads 3.6% low on wall pressure.
- These are matches to exact gas answers, not real-world validation.
- macOS build untested. Run on Linux, Swift 6.1.3, 4-core Xeon VM.

## Next

Stage 3 in `COUPLING.md`: one moving rigid body in 2D (a lid pushed by pressure, a piston in a channel),
about 30 to 60 h. It needs your go-ahead.

Time spent on stage 2: about 1.5 hours (building, debugging the two issues above, running the checks).
