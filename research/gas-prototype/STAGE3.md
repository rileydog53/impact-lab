# Stage 3: one moving rigid body in the 2D gas grid (2026-12-06)

Research prototype only, in this folder. Nothing here is used by the app. Coupling to the app is not
approved.

## The answer in plain words

The stage 3 gate from `COUPLING.md` passes on Linux, with one change to the stage 2 gas update that this
stage turned up.

- **Piston in a tilted channel matches the 1D answer:** at 30° to the grid the shock speed is within 0.12%
  of exact and the pressure and gas speed behind it within 0.04% (gate 1%). Also checked at 0° and 45°.
- **The books close:** gas mass is kept to about 1e-15, and the gas's energy change equals the work the
  piston did to about 1e-14 (gate 1e-12).
- **Stable at foil masses:** a free lid on a 10 cm air column rings at the right period at every mass from
  2 mm steel down to near weightless, with the books closing.
  The period is within 0.03% at all seven masses with the impedance scheme. The traditional scheme reads
  nonsense at 0.1 µm film and blows up near weightless, as it did in 1D.
- **A free lid moving many cells matches the 1D solver:** pushed out by 2 atm, a foil lid travels 13 cells
  and a 0.1 µm film 19 cells, within 0.1% of the stage 1 1D solver's travel and 1.6% of its speed.
- **A stage 2 flaw found and fixed:** stage 2's cut walls held back gas sliding along a sloped wall (gas
  next to a 30° wall nearly stopped). Stage 2's gate never tested sliding flow. A new "unsplit" update fixes
  it: sliding gas now stays uniform to 7e-13. Stage 2's own tests still pass with the new update, and the
  45° wall case that read 3.6% low in stage 2 now reads within 0.1%. The old update is kept as the default,
  so the stage 2 results reproduce exactly.

## What I built

- `Sources/GasProto/Moving2D.swift`:
  - `RigidPiston`: a rigid body that slides along one direction (no turning). Mass per unit depth, an
    optional constant back force (for example 1 atm behind a lid), or a set speed.
  - `movingStep`: one coupled step.
    1. The step size comes from the gas, and the body may move at most a quarter cell per step.
    2. The gas force on the body is predicted from each front cell's exact piston problem, linearised in
       the body's speed. The body's mid-step speed is solved with the gas's push-back included (the
       impedance scheme from stage 1), or without it (the traditional scheme, for comparison).
    3. The gas steps with the front face moving at that speed. The face pushes on the gas inside the step.
    4. Whatever small difference remains between the body's impulse and what the gas received is handed
       to the front cells, so the gas gets exactly the body's impulse and work. That is why the books close
       to round-off.
    5. The body moves and the gas is remapped onto the new cut cells. A cell the face swallows hands its
       contents to its fullest open neighbour. A cell the face uncovers joins a merge group, so it fills
       from the gas next to it. Both are exact transfers.
  - `makeChannel`: a closed straight channel tilted at any angle to the grid, with a piston or lid at one
    end. Everything outside the channel is solid.
- `Sources/GasProto/EB2D.swift` (stage 2 grid) gained:
  - the moving front face: its length in each cell, and its push in the update;
  - geometry updates in a band around the face after each move, with merge groups rebuilt every step;
  - the optional unsplit update (below).
- `Sources/GasProto/MovingTests.swift`: the four stage 3 tests (`eb-slide`, `eb-piston`, `eb-lid`, `eb-push`).
- `results/run-linux-stage3.txt`: full output of `GasProto all`, 70 checks, all pass. The 53 earlier
  checks give the same numbers as in stage 2 (only the timing lines differ). `STAGE2.md` says 55; the
  correct count there was 53.

## The unsplit update (why, and what it does)

The stage 2 grid steps in x and then in y, one direction at a time. Each direction treats the wall piece
in a cut cell as a 1D wall, with the wall pressure from the gas speed in that direction. That passed
stage 2's shock test, but it is wrong for gas sliding along a sloped wall. In each 1D step the sliding gas
looks like it is hitting the wall in one direction and leaving it in the other, and the pressures don't
cancel. In a 30° channel, gas sliding at speed 1 was down to speed 0.02 next to the walls after a short
time. Stage 2 never tested sliding gas, so this went unnoticed.

The fix computes both directions' fluxes and the wall pressure from the same start-of-step state, and
applies them together. The wall pressure uses the gas speed along the wall's true normal, which is zero
for sliding gas. With both directions using one state, the push on a wall piece is no longer counted
twice. That double count is what sank the first stage 2 version that used the true normal.

- Cost: 1.2 to 1.5 times more steps in these tests (both directions now share one step limit).
- Switch: `EB2D.unsplit`. Default off, so stage 2's results reproduce exactly (checked by comparing the
  `eb-box` and `eb-wedge` output line by line against `results/run-linux-stage2.txt`). The stage 3 tests
  switch it on.

Stage 2's tests with the unsplit update (diagnostic runs, `EB_UNSPLIT=1`):

- `eb-box`: all checks pass. Mass drift 4e-15, energy 4e-14, still gas still to 5e-15.
- `eb-wedge` at 30°: all checks pass. Shock speed −0.1%, pressure +0.0006%, density −0.03%. Cut cells:
  pressure −0.02%, density −2.8%.
- `eb-wedge` at 45° (`EB_ANGLE=45`): all checks pass. Cut-cell pressure is now +0.05%, where stage 2 read
  −3.6%.

## Results (computed and numerically checked)

**eb-slide** (165 × 120 cells, cell 1/160): gas sliding at speed 1 along a closed channel 0.25 wide, tilted
30°. The middle stretch is checked at t = 0.1, before the waves from the closed ends arrive.

- Unsplit: every cell, including 130 cut cells, within 7e-13 of the start state.
- Stage 2 split sweeps, for comparison: the slowest gas next to a wall moving at 0.02 instead of 1.
- This test was added after the first `eb-piston` run found the problem, so its tolerance (1e-9) was set
  after a diagnostic run, not before.

**eb-piston** (same channel, length 1): a piston pushed at speed 1 into still gas (density 1, pressure 1).
Exact answer: the 1D piston problem, pressure 2.92665 behind a shock moving at 1.92665.

- Shock speed from its positions at t = 0.15 and 0.3: 1.929 (+0.12%).
- Behind the shock: pressure 2.92665 (−0.0001%), gas speed −0.99963 (−0.04%).
- Mass drift 2e-15. The gas's energy change equals the work the piston did to 1e-14.
- No floor clamps, no slope fallbacks. The face swallowed 1,985 cells along the way, all handed over exactly.
- Other angles (diagnostic, `EB_ANGLE`): 0° shock speed +0.15%, plateau −0.003%; 45° shock speed +0.5%,
  plateau −0.003%.

**eb-lid** (80 × 16 cells across a 10 cm × 2 cm channel at 30°): the stage 1 `couple-light` test in 2D. Air
at 1 atm in its slowest natural mode (pressure swing 1%), a free rigid lid with 1 atm behind it, 4 periods.
The exact period comes from the same formula as stage 1.

The lid moves less than a thousandth of a cell here, so this tests the coupling's timing and books at
each mass; `eb-push` below tests a free lid moving many cells.

Impedance scheme (the gate), against the exact period:

- **2 mm steel (15.7 kg/m²):** period 21.067 ms, error −0.002%.
- **1 mm aluminium (2.7):** 8.7895 ms, −0.002%.
- **0.1 mm aluminium (0.27):** 2.9599 ms, +0.0001%.
- **10 µm foil (0.027):** 1.4232 ms, −0.006%.
- **1 µm film (2.7e-3):** 1.1922 ms, +0.005%.
- **0.1 µm film (2.7e-4):** 1.1685 ms, +0.009%.
- **Near weightless (2.7e-6):** 1.1660 ms, +0.02%.

At every mass the energy books close to between 2.6e-8 and 2.4e-7 of the mode's energy (gate 1%), and gas
mass to 1.4e-13 or better. No floor clamps. Numerical damping in the gas is 0.05% per period or less down to
foil, 0.3 to 0.4% for the films, and 1.6% near weightless. The front cells take at most 4e-8 of the step's
impulse as an after-step fix-up.

Traditional scheme (reported only): matches down to 1 µm film, reads a meaningless period at 0.1 µm film
(the lid chatters), and blows up after 2 steps near weightless. Same pattern as stage 1 in 1D.

**eb-push** (same channel, 3 cm of extra room): gas at 2 atm pushes a free lid out against 1 atm, for
0.15 ms. The reference is the stage 1 1D coupled solver at the same cell size. This test was added after
the lid runs, to cover a free body moving many cells; its tolerances (travel 1%, speed 2%, mass 1e-12,
books 1e-10 of the gas energy) were written before its first run.

- **1 mm aluminium:** travels 0.41 mm (a third of a cell). Travel +0.006%, speed +0.005% against 1D.
- **10 µm foil:** travels 16.5 mm (13 cells, 231 cells opened behind it). Travel −0.06%, speed −0.06%.
- **0.1 µm film:** travels 24.1 mm (19 cells, 337 cells opened). Travel −0.1%, speed +1.6%. The speed
  difference is the light-lid jitter noted below.
- Books close to 3e-15 of the gas energy and mass to 1.4e-14 in every run. No floor clamps.

## What changed after the first runs (disclosed)

1. **Face lost on grid lines.** When the moving face sat exactly on a grid line, the cell holding it was a
   full cell and the face wasn't counted, so for that step it acted as a fixed wall. Fixed with a rule that
   gives each piece of the face to exactly one open cell. After the fix the 0° piston matched within 0.15%.
2. **Sliding gas held back by sloped walls** (stage 2 flaw, above). The first 30° piston run read 6.7% high
   on pressure and 8.4% high on gas speed. I first tried keeping the one-direction-at-a-time update with a
   wall pressure that ignores sliding; that overshot the other way (sliding gas sped up to 1.5 next to the
   walls), so I dropped it. The unsplit update is what fixed it.
3. **Period count on the near-weightless lid.** The first run read the near-weightless lid's period 25%
   short. A trace showed the lid's motion had the right period (zero crossings 1.166 ms apart against
   1.166 ms exact). Its speed jitters by a few percent from step to step, and the jitter near zero gave
   extra crossings. The counter now needs the speed to rise above 30% of its peak before it counts the next
   crossing. This changed how the period is read, not the motion.

No tolerance was changed. The gate tolerances (1% for the piston, 1% period and 1% books for the lid, 1e-12
for mass and the piston's books) were written in the code before the first run.

## Limits (what this does not show)

- The body slides; it does not turn. Turning needs a rotating face and torque, which stage 4's deforming
  mesh will bring anyway.
- One body, a straight front face, and the face must stay a channel's width. A body whose face is
  shorter than 2 cells, or a gap thinner than 2 cells, is not handled (same 2-cell rule as stage 2).
- The body may move at most a quarter cell per step. Fast bodies shorten the gas step.
- The light lid's speed jitters by a few percent from step to step. The motion over a period is right,
  but anything read off the lid's instantaneous speed would need smoothing.
- These are matches to exact gas answers, not real-world validation.
- macOS build untested. Run on Linux, Swift 6.1.3, 4-core Xeon VM.

## Next

Stage 4 in `COUPLING.md`: a deforming triangle mesh in the gas (an expanding pressurised ring, the pipe
burst case), about 60 to 120 h. It needs your go-ahead. A question for then: whether the unsplit update
should become the default for all cut-cell work (it fixes the sliding flaw and the 45° case; the cost is a
shorter step).

Time spent on stage 3: about 2.5 hours (building, finding the sliding-wall flaw, running the checks).
