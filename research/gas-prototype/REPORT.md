# Gas solver prototype: report

Written 2026-12-06. Prototype for "Path 1, plus a 2D gas prototype" from `research/gas-solver-scope/SCOPE.md`.
Nothing here touches the app. All numbers below come from `results/run-linux.txt` (one run of
`GasProto all` on a Linux cloud VM).

## Plain-language summary

**The question.** Is a compressible gas solver written in plain Swift accurate enough and fast enough to be
worth coupling to Impact Lab later (Path 3)?

**Accuracy: yes, for the gas on its own.** All five tests pass.

- **Shock tube (sod1d).** Against the exact answer, the density error at 800 cells is 7.9 × 10⁻⁴ (about
  0.1% of the mean density). Halving the cell size cuts the error by a factor of 1.8 to 1.9 each time, which
  is about first order. That is what this kind of method gives when the answer has jumps; it is not
  second order on this problem and the report does not claim it is.
- **Tilted shock tube (sod2d).** The same tube laid at 30° across the grid gives the same error as the
  grid-aligned tube (0.95 times it), the error is the same at three places along the front (within 0.23%),
  and the gas slides sideways along the front at only 0.4% of the real flow speed. So the grid has no
  measurable favourite direction for this problem.
- **Sealed box (box).** A pressure bump sloshing in a rigid box for about 35 crossings of the box (13,271
  steps): mass and energy stay the same to 4 × 10⁻¹⁵ and 1.3 × 10⁻¹⁴ of their totals. That is rounding
  error, so the solver does not create or lose gas or energy.
- **Shock hitting a wall (reflect).** A Mach 2 shock reflects off a rigid wall. The bounced-back shock's speed
  is within 0.02% of the exact value and the pressure behind it within 0.01%. Two separate exact answers
  (the jump conditions and the exact Riemann solver) agree with each other.

**Speed: fast enough only if the gas takes its own, longer time step.** One CPU core of a 2.3 GHz Intel Xeon
cloud VM updates about 12 million cells per second. A 6 cm × 6 cm cavity at 0.25 mm cells is 57,600 cells,
so one gas step costs about 4.7 ms (212 steps per second).

The gas can take much longer steps than steel allows:

- Solid step set by steel (5.9 km/s) on 0.25 mm elements: about 34 ns.
- Room-temperature air: about 580 ns (17 solid steps).
- Hot gas, 3,000 K and moving at 600 m/s: about 120 ns (3 solid steps).

What that means per solid step, compared with the solid's own cost on the same kind of VM (0.1 to 0.3 ms per
step for the 2,000 to 3,000-triangle example scenes in `research/faster-runs/BENCHMARKS.md`):

- **Gas steps every solid step:** 4.7 ms per solid step, 15 to 45 times the solid. Not acceptable.
- **Hot gas on its own step:** 1.6 ms per solid step, about 5 to 15 times the solid.
- **Room-temperature air on its own step:** 0.28 ms per solid step, about the same as the solid.

So it can keep up with the solid if the coupling lets the gas step less often than the solid, and the
hot-gas case would still want threads, a coarser grid, or a smaller gas region. The pass mark for
`timing` (at most 2 ms per solid step for the hot-gas case) was my choice, set before the first timing run.

**Recommendation in one line:** the gas solver itself is not the risk; the walls are. Path 3 is worth
taking to its next gate (gas with a moving rigid wall inside the grid, still no solid coupling), not further.

## Method

| Part | Choice |
|---|---|
| Equations | 2D Euler, ideal gas, γ = 1.4 (input to the solver) |
| Grid | Uniform Cartesian, finite volume, per unit depth (same slice idea as the app) |
| Second order | MUSCL-Hancock, piecewise linear in **primitive** variables, **van Leer** limiter |
| Flux | HLLC (Toro, Spruce & Speares 1994), Einfeldt (Roe-average) wave-speed bounds |
| 2D | Dimensional splitting, x sweep then y sweep, order swapped every step |
| Time step | CFL **0.8** on the larger of the x and y signal speeds |
| Positivity guard | (1) a cell drops to first order if its reconstructed or half-step density or pressure is at or below 10⁻¹⁰; (2) a cell is clamped to the floor if its updated density or pressure is still at or below it. Both are counted and printed |
| Walls | Mirror ghost cells; the wall face carries exactly zero mass, energy and sideways momentum |
| Open edges | Zero-gradient copy ("outflow") |
| Reference answers | Exact Riemann solver (Toro's method), Rankine-Hugoniot jump conditions for the wall reflection |

About 850 lines of Swift in three files, Foundation only.

## Verified (with test and number)

| What | Test | Number | Tolerance |
|---|---|---|---|
| Exact solver matches the textbook star state | sod1d | p* = 0.30313018, u* = 0.92745262 vs Toro's 0.30313, 0.92745 | 10⁻⁴ |
| Shock tube density error (L1) | sod1d | 100: 5.00e-3, 200: 2.57e-3, 400: 1.41e-3, 800: 7.90e-4 | 800 cells < 3e-3 |
| Observed convergence order | sod1d | 0.96, 0.86, 0.84 | each between 0.6 and 1.3 |
| Mass and energy fixed while waves stay inside | sod1d | unchanged to about 1e-15 of their totals; momentum grows by exactly 0.18 = (1 − 0.1) × 0.2 from the open ends' pressure difference | |
| No direction bias at 30° | sod2d | 2D error 2.44e-3 vs 1D 2.57e-3 at the same spacing (ratio 0.95) | ratio ≤ 2 |
| Same answer along the front | sod2d | three parallel lines within 0.23% | ≤ 5% |
| Spurious sideways flow | sod2d | 3.9e-3 (0.4% of u*) | ≤ 5% of u* |
| Conservation in a sealed box, ~35 crossings | box | mass drift 4.0e-15, energy drift 1.3e-14 | 10⁻¹⁰ |
| No guard needed in the box | box | 0 slope fallbacks, 0 clamps | 0 clamps |
| Reflected shock speed | reflect | −1.18343 vs exact −1.18322 (0.018%) | 1% |
| Reflected shock position | reflect | 0.05 cells from exact at t = 0.41 | |
| Pressure behind reflected shock | reflect | 14.9984 vs exact 15 (0.011%) | 1% |
| Wall passes nothing | reflect | budget with the open inlet closes to 8e-16 (mass), 7e-16 (energy) | 10⁻¹⁰ |
| Runs single-threaded at | timing | 12.8 M cell-steps/s (200²), 12.2 M (400²) | |

## Only plausible, not checked

- **Speed on the Mac.** Every timing is from a Linux cloud VM. The M4 will be different, probably faster per
  core, but not measured. The macOS 14 build itself is untested.
- **The solid's real time step in a gas scene.** The 34 ns figure assumes 0.25 mm steel elements. Real
  scenes set the step from their smallest element and from crack faces and contact, so it may be shorter,
  which would make the gas relatively cheaper per solid step.
- **The cost comparison with the solid** uses benchmark scenes measured by another thread on the same kind
  of VM, not the same machine at the same moment.
- **Problems other than these.** No test of shear layers, vortices, a 45° tilt, or 2D shocks meeting at
  angles. Dimensional splitting can show grid effects in those that a tilted Sod tube does not.
- **Open edges.** The zero-gradient edge is not a true "let waves out" boundary for waves hitting it at an
  angle. sod2d lost 0.06% of its mass through the edges as expected; how much it reflects was not measured.

## Where it fails or goes wrong

None of these crashed. All are "quietly wrong" in the sense that the run finishes and the numbers look
reasonable unless you check them.

- **Wall heating.** After the shock bounces off the wall, the cell touching the wall has 0.54% too much
  density (and so a slightly wrong temperature), while its pressure is right. This is a known artefact of
  this family of methods. It matters for Impact Lab because the app shows heat: a heat display would show a
  thin false hot or cold line at walls.
- **Near-empty regions get too hot.** When gas is pulled apart fast enough to leave a near-vacuum (`stress`,
  extra test), the run survives, but in the emptiest cell the temperature (pressure over density) is 9 times
  the starting gas's at ±20 and 202 times at ±100, where a real expansion only cools. The positivity guard
  fired only here (2 and 8 times); the clamp never fired in any test.
- **Very strong shocks are smeared.** A pressure ratio of 100,000 (Toro's test 3) runs fine, but the density
  error at 400 cells is 3.6e-2, mostly from the thin dense shell behind the shock being spread over a few
  cells. Its plateau values were not checked separately.
- **Contacts spread out.** Where two gases of different density touch, the edge keeps widening slowly. This
  is why the Sod order is below 1. In a venting scene it would blur the edge between cavity gas and outside
  air.
- **The exact reference solver refuses vacuum** (it stops with a message rather than giving a wrong
  answer), so the vacuum cases have no exact comparison.

## Recommendation

Path 3 is worth starting, but only up to the next gate. The gas solver came out small, accurate on every
test here, conservative to rounding error, and robust on hard cases, so the gas side is not where Path 3
will fail. The open risks are all at the walls: gas leaking through walls thinner than a gas cell, the
energy handed between gas and wall not balancing, and cost if the gas has to step as often as the solid.
The next gate should put a **rigid wall inside the grid and then move it** (a piston pushing gas, a wall
oscillating against a gas spring), still with no solid coupling, and pass: the piston-driven shock against
its exact answer, the gas-spring frequency against `k = γ p A² / V`, no gas crossing a wall one or two cells
thick, and work done by the wall equal to the gas energy change within a stated tolerance. Time it on the
Mac at the same point, with the gas on its own time step and with threads. If that gate passes, coupling
to the real solid is the next decision. Path 1 (vent rate from the real crack opening) stays first either
way, because cracks are far thinner than any gas cell.

## Time spent

About 15 minutes of agent working time (06:57 to about 07:12 UTC on 2026-12-06), including getting a Swift
toolchain onto the Linux VM. SCOPE.md estimated 50 to 90 hours for the gas-only solver step; that estimate
was far too high for the gas core itself. It did include settings, drawing and app wiring, which this
prototype does not have, and it does not include your review time or a Mac check.

## How to rerun

    cd research/gas-prototype
    swift build -c release
    swift run -c release GasProto all        # about 1.5 minutes on the VM; box is the slow one
