# Stage 6: flowing gas in the app (2026-12-07)

Draft PR, not merged. The new gas model is off by default; nothing in the app changes unless someone ticks
**Gas moves like real gas** on a part with a gas pocket. Checked on Linux. The PR's CI built the whole package,
app included, on a Mac and passed its quick checks, but **nobody has opened the app or tried the new screens.** All results below are numerical checks of this solver, not evidence of real-world
accuracy.

## What it is

A second gas model, `GasFlow`, in `Sources/ImpactPhysics` (no SwiftUI). A pocket can use it instead of the uniform
gas. It works out the gas on a square grid that covers the body and the air around it (`GasFlowGrid.swift`, the
stage 2 to 5 prototype solver moved into the app), so pressure differs from place to place:

- **Gas pushes walls:** each piece of pocket wall gets the pressure of the gas next to it, not one average pressure.
- **Walls bound gas:** the solid's current outline cuts the grid every gas step; cells the wall sweeps over hand their
  gas on, cells it uncovers fill from their neighbours. All pieces block gas, including loose panels.
- **Gas vents through torn walls:** a crack narrower than six grid cells passes gas by the papers' thin-slit rule
  (pressure-dependent discharge coefficient, as stage 5). From six cells the grid carries the gas through the real
  gap, held to the same rule up to 24 cells and faded to the grid's own flow by 48: PR 131's rule, taken from its
  code and `STAGE5.md`.
- **Energy books:** the gas energy, the work on the walls and what leaves the grid are all booked. The run's 2% check
  applies as usual.

Switch: per pocket (`"flow": {}` in a scene's `gasPocket`), and the **Gas moves like real gas** checkbox in the
gas pocket settings, off by default, with a tooltip and a visible note on the limits (a warning, not a gate). The
readout adds **Pressure spread inside** and **Gas model: Flowing gas (experimental)**.

New check: `ImpactCheck --gas-flow [quick] [only=<name>]` runs still gas, then every gas example twice (uniform gas,
then flowing gas) with the energy books, breach and wall-clock time side by side, then the steel pipe with the slow
600 µs fill.

## The default gas is unchanged

Run on Linux on main and on this branch with the same toolchain (the committed baselines were recorded on a Mac,
so a few lines differ from them on Linux main too; that is the Mac/Linux floating-point difference, the same on
both):

- `--legacy-replay check`: every line identical between main and this branch.
- `tests/regression`: all measured numbers identical; only the wall-clock times differ.
- `--gas-pocket`: identical except the last block-split line, which is cut by a 240 s wall-clock limit and so
  stops at a slightly different time on each run.
- `--pocket-fills`: identical except wall-clock seconds.
- `--vessel-burst quick`: the can (which finishes inside the 60 s limit) is identical; the others are cut by the
  wall-clock limit at slightly different times, but their breach times and pressures are identical.
- `--gas-default-trace` (PR 136's step-by-step hash of every default-gas example, full length, against main with
  PR 136 merged): all six examples have the same step count and the same hash.

`tests/regression/baseline.json` and `docs/legacy-replay-baseline.txt` are untouched. The Mac CI on the PR is the
real check against them.

## Results, flowing gas against uniform gas (full length, Linux, 4-core machine)

- **Steel pipe (VC-08, "Pressure tank bursts"):** finishes. Books within 6e-6. Opens at 129.4 MPa at 84.0 µs
  (uniform gas: 105.4 MPa at 87.2 µs; measured 66.5 MPa). 46 pieces against 23. Run time 149 s against 194 s.
- **Aluminium can:** finishes. Books within 6.3e-5. Opens at 14.8 MPa at 133.5 µs (uniform gas: 13.2 MPa at
  139.4 µs). More of the gas energy ends as wall motion (16.2 kJ/m kinetic against 5.7). Run time 186 s against
  63 s, about 3x.
- **Air bumper:** finishes, no tear. Same rebound (kinetic 27.7 against 27.9 J/m), books within 1.2e-6, pressure
  differs by 4% across the chamber. Run time 343 s against 320 s. The 19 J/m "vented" is outside air the bulging
  rubber pushes off the grid, not a leak.
- **Gas actuator:** finishes, no tear. Same ram motion (kinetic 123.1 against 123.3 J/m), books within 5e-8. Run time
  279 s against 142 s, about 2x. As above, the 18.5 J/m "vented" is outside air pushed away.
- **Granite block split:** does not finish in 30 minutes (reaches 158 of 300 µs; the uniform gas takes 649 s for
  the whole run, so at least 6x slower and getting slower as the cracks multiply). Books within 0.2%, but the
  result is very different: 1114 pieces at 158 µs against 104 at the end with uniform gas, kinetic energy 2108 J/m
  against 308, and far less energy vented (803 against 4640 J/m). The cause, found later (GRANITE.md, 2026-12-07),
  was not gas getting into open cracks: hairline crack faces whose lips had slid slightly past each other ("folded")
  were handed to the grid, which pushed them with full pocket pressure (42 pieces before the breach, against none
  with uniform gas). Hairline folded gaps are now bridged; see GRANITE.md for the before and after.

### The pipe burst against 66.5 MPa

The gap is mostly the example's gas ramp, not the gas model, as PR 143 (`research/validation-cases/PIPE_GAP.md`)
also found with the uniform gas: the 60 µs fill overshoots while the wall is still opening (highest pressure while
sealed is about 188 MPa). With a 600 µs fill the uniform gas opens at 70.3 MPa (1.2 mm mesh), 69.2 (1.0 mm) and
64.7 (0.7 mm), still falling with the mesh. Flowing gas at the 600 µs fill (1.2 mm mesh): opens at **72.5 MPa** at 194.0 µs
(+9% against 66.5; highest pressure while sealed 75.0 MPa), books within 3.5e-6, 32 pieces, 741 s for 1.2 ms.
So with a realistic fill the two gas models agree within about 2 MPa (72.5 against 70.3), and both sit a few
percent above the measurement on this mesh, which PR 143 shows is still coming down with finer meshes.

Flowing gas opens the fast-fill pipe higher than the uniform gas (129 against 105 MPa) because it breaches about
3 µs earlier, on the falling side of the overshoot, where the pressure is still high; with the fast fill the
answer depends on timing to a few microseconds.

## Failure modes

Found and fixed during this stage (each was a crash or a broken energy book, never a quietly wrong answer that
the books missed):

- Uncovered cells sealed off from all gas had zero density, which made the wall force not-a-number. They now start
  as still outside air, booked as lost energy.
- The positivity repair kept kinetic energy in cells whose pressure went negative, so velocities blew up. It now
  keeps total energy and gives up speed.
- Tiny cut cells at the grid edge with no neighbour inside are held at outside air.
- A crack mouth outside the grid crashed the crack-flow step.
- Bridged cracks never passed gas because an intact side branch set the whole chain's narrowest gap to zero. Chains
  now use fully torn faces only, and the narrowest gap is taken on the widest route between the two mouths.
- Gap quads that fold over themselves (the two lips crossed) are left to the grid rather than bridged, unless the
  gap is narrower than one gas cell: those hairlines are bridged (GRANITE.md, 2026-12-07).
- Sealed crumbs (a few tiny cells with no connection to a real cell) took wall work and then had their energy
  repaired away, breaking the books by up to 1.4%. They now get no push and do no work.

What is left: no crash in any example. The biggest quiet risk is the granite block: the books close, but it
shatters far more than with the uniform gas (above), and nothing here says which is closer to the truth. The
readout's pressure spread used to include sealed crumbs, which a closing crack squeezes to absurd pressures
(the granite run showed a spread of 300,000%); it now leaves them out, since they push on nothing. Another quiet risk is in the crack flow: the held-crack rule (24 to 48 cells) is
checked only by the energy books and the burst runs here, not by PR 131's ring test in the app; with several
cracks its totals in the readout are signed sums. Cells the moving wall closes over drop a small amount of energy
(253 J/m of 1.3 MJ/m in the pipe), booked as vented, so the books stay closed but the vented figure is slightly
high. Fast-fill bursts are timing-sensitive, so the opening pressure can move by tens of MPa for a few microseconds
of difference.

## How this builds on PR 136

PR 136 (Astra) tracks which wall sides belong to which material and checks a torn pocket boundary before the
uniform gas uses it (ownership, orientation, self-crossing). It is merged into main; this branch sits on it and
uses its side tracking (`PocketBoundary.currentSides`, ring checks) to find the pocket wall and the crack faces.
The flowing gas does not need its single-outlet control volume: the grid follows whatever shape the pieces make.

**The blind-crack gap** (a crack that opens from the pocket but has not reached the outside, where PR 136 stops the
run) is solved for the flowing gas: the grid simply fills the dead-end crack, pushes on its faces, and the run goes
on; the readout reports when the wall was first torn. For the uniform gas it is unchanged and still open.

## Departure from the plan's wording

The plan said only the wall still attached to the owning body should bound the gas. On Joseph's call
(2026-12-06), all pieces block gas, loose panels included: a torn-off panel still physically stands in the gas's
way, and letting gas pass through it would vent too early and push on nothing. The cost is that the gas sees a
loose panel only through its outline, with no gap leakage modelled around it beyond what the grid resolves.

## Advice per example (Joseph decides)

- **Air bumper, gas actuator:** could switch. Same answer as uniform gas, about the same or twice the time, and the
  readout shows how uneven the pressure is. Little to gain except that.
  **Done (2026-12-07, Joseph's call "Switch both"):** both examples now ship with flowing gas. `--pocket-fills`
  checks the air bumper twice, with the uniform gas (which must still follow its adiabat exactly) and as shipped;
  `--gas-flow` pins its uniform-gas side to the uniform gas.
- **Aluminium can:** could switch, with care. It runs about 3x slower and changes how the energy splits (more
  goes into wall motion). Worth it for the jets; the slowdown is the cost.
- **Steel pipe:** keep the uniform gas for now. The bigger problem is the 60 µs ramp; fix the ramp first (PR 143's
  advice). On the slow fill the two models agree within about 2 MPa, so flowing gas adds little to the burst
  pressure there; it would add the jet and the uneven push on the pieces, at about the same run time.
- **Granite block split:** keep the uniform gas. Flowing gas is too slow here and shatters the block far more
  than any check supports.
