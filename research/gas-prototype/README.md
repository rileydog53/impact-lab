# GasProto: standalone 2D gas solver prototype

Research prototype only. It is **not** part of the Impact Lab app, is not referenced by the root
`Package.swift`, and nothing in `Sources/`, `scripts/` or `.github/` uses it. Coupling to the app is not
approved. See `REPORT.md` for the gas-only results and recommendation, and `COUPLING.md` for the
1D gas-plus-solid coupling tests and the staged plan for full coupling, `STAGE2.md` for stage 2
(2D gas around fixed solid shapes cut into the grid), `STAGE3.md` for stage 3 (one moving rigid body
in the 2D grid), and `STAGE4.md` for stage 4 (a deforming triangle solid in the 2D grid).

## What it is

A compressible ideal-gas (Euler equations) solver on a uniform 2D grid, in plain Swift with Foundation only
(no `simd`, no SwiftUI). Finite volume, MUSCL-Hancock with the van Leer limiter, HLLC fluxes, CFL 0.8,
dimensional splitting (x then y, order alternating each step), reflecting-wall and outflow edges. The stage 3 cut-cell
tests use an optional unsplit update instead (both directions at once; see `STAGE3.md`). Plus an
exact Riemann solver used as the reference answer.

## Build and run

    cd research/gas-prototype
    swift build -c release
    swift run -c release GasProto <sod1d | sod2d | box | reflect | timing | stress | all>
    swift run -c release GasProto <couple-spring | couple-light | couple-bar>   # 1D gas + solid coupling
    swift run -c release GasProto <eb-box | eb-wedge>   # stage 2: fixed solid shapes cut into the 2D grid
    EB_ANGLE=45 swift run -c release GasProto eb-wedge   # same wedge check at another wall angle (diagnostic)
    swift run -c release GasProto <eb-slide | eb-piston | eb-lid>   # stage 3: one moving rigid body
    EB_ANGLE=45 swift run -c release GasProto eb-piston  # piston channel at another angle (diagnostic)
    EB_SPLIT=1 swift run -c release GasProto eb-piston   # piston with the stage 2 split sweeps (diagnostic)
    EB_UNSPLIT=1 swift run -c release GasProto eb-wedge  # stage 2 tests with the stage 3 unsplit update (diagnostic)
    swift run -c release GasProto <tri-ring | tri-limit>   # stage 4: triangle solid alone
    swift run -c release GasProto <def-still | def-ring | burst-solid | burst-gas>   # stage 4: deforming solid in the gas
    swift run -c release GasProto <crack-sealed | orifice-cd | orifice-blow | orifice-blow-slit | orifice-wide | resolved-slit | resolved-held | tear-vent>   # stage 5: crack and venting
    TEAR_VENT_CUTOFF=48 swift run -c release GasProto tear-vent   # stage 5: tear-vent with another orifice-to-grid cutoff (diagnostic)
    TEAR_VENT_HOLD=0 swift run -c release GasProto tear-vent      # stage 5: tear-vent without the flow hold (the code before the fix)
    swift run -c release GasProto thin-slit   # stage 5: gas-only thin slit against published theory
    THIN_SLIT_HELD=1 swift run -c release GasProto thin-slit   # the first run's inlet (diagnostic)
    THIN_SLIT_B=24 THIN_SLIT_RATIO=0.3 swift run -c release GasProto thin-slit-one   # one slit case (diagnostic)

Each test prints mass, momentum and energy totals at start and end, how often the positivity guard fired,
its numbers, and PASS or FAIL against a tolerance stated in the code. The process exits 1 if anything fails.
`results/run-linux.txt` is the full output of `all` from the run `REPORT.md` quotes;
`results/run-linux-coupled.txt` is the later `all` run (now including the coupling tests) that `COUPLING.md` quotes;
`results/run-linux-stage2.txt` is the `all` run including the stage 2 tests that `STAGE2.md` quotes;
`results/run-linux-stage3.txt` is the `all` run including the stage 3 tests that `STAGE3.md` quotes
(about 9 minutes on a 4-core Linux VM, most of it the heavy-lid runs in `eb-lid`);
`results/run-linux-stage4.txt` is the `all` run including the stage 4 tests that `STAGE4.md` quotes
(about 15 minutes). That run has 2 known fails, both the 5% pipe-burst band (see `STAGE4.md`), so `all`
now exits 1.
`results/run-linux-stage5.txt` holds the `all` run including the stage 5 crack tests, then the thin-slit
first and second runs, that `STAGE5.md` quotes.

Tested on Linux (Ubuntu 24.04, Swift 6.1.3). **macOS 14 build is untested** (no Mac was available to this
session); the code uses nothing Linux-specific except reading `/proc/cpuinfo` for the CPU name, with a
`sysctlbyname` branch for macOS.

## Files

- `Sources/GasProto/Euler2D.swift`: the solver.
- `Sources/GasProto/ExactRiemann.swift`: exact Riemann solver and the reflected-shock jump conditions.
- `Sources/GasProto/main.swift`: the test commands.
- `Sources/GasProto/Coupled1D.swift`: 1D gas column with a moving wall inside a fixed grid, coupled to an
  elastic bar or rigid wall (traditional and impedance-corrected schemes).
- `Sources/GasProto/CoupledTests.swift`: the `couple-*` tests against exact answers.
- `Sources/GasProto/EB2D.swift`: stage 2 gas grid with fixed convex solid shapes cut in (exact volume and
  face fractions, wall pressure from the reflection problem, small cells merged with neighbours).
- `Sources/GasProto/EBTests.swift`: the `eb-*` tests (closed box with a tilted block, shock off a 30° wall).
- `Sources/GasProto/Moving2D.swift`: stage 3 rigid body sliding in the cut-cell grid (piston or lid),
  coupled with the impedance scheme, and the tilted-channel builder. `EB2D.swift` holds the moving-face
  geometry, the conservative remap after each move, and the optional unsplit update.
- `Sources/GasProto/MovingTests.swift`: the stage 3 tests (`eb-slide`, `eb-piston`, `eb-lid`, `eb-push`).
- `Sources/GasProto/TriSolid.swift`: stage 4 standalone triangle solver (plane strain, crossed-triangle
  quads, von Mises yielding with power-law hardening) and the ring/pipe mesh builder.
- `Sources/GasProto/SolidTests.swift`: solid-only checks (`tri-ring`, `tri-limit`).
- `Sources/GasProto/Deform2D.swift`: stage 4 coupling of the triangle solid to the cut-cell grid
  (grid cut from the solid's boundary loops, sub-cycled solid steps, exact hand-over, remap).
- `Sources/GasProto/DeformTests.swift`: the stage 4 coupled tests (`def-still`, `def-ring`, `burst-solid`,
  `burst-gas`).
- `Sources/GasProto/Crack2D.swift`: stage 5 crack seam (tied, then released at a strain limit) and the gas
  through it: closed, orifice formula while narrow (papers' sharp-slit coefficient by default), then flow
  on the grid, with that flow held to the papers' value until the crack is 24 to 48 cells across.
- `Sources/GasProto/CrackTests.swift`: the stage 5 tests (`crack-sealed`, `orifice-cd`, `orifice-blow`,
  `orifice-blow-slit`, `orifice-wide`, `resolved-slit`, `resolved-held`, `tear-vent`).
- `Sources/GasProto/SlitTests.swift`: gas-only thin slit against Kosolapov and Sivoborod (1984)
  (`thin-slit`, `thin-slit-one`).

## CREDITS

No code was copied or closely ported from Clawpack or any other code base. The methods were written from
the published descriptions:

- E. F. Toro, M. Spruce and W. Speares (1994), "Restoration of the contact surface in the HLL-Riemann
  solver", *Shock Waves* 4, 25-34, doi:10.1007/BF01414629 (HLLC flux).
- E. F. Toro, *Riemann Solvers and Numerical Methods for Fluid Dynamics* (Springer), chapters on the
  exact Riemann solver and the MUSCL-Hancock scheme, and its tabulated Sod star-state values used as a check.
- B. Einfeldt (1988), "On Godunov-type methods for gas dynamics", *SIAM J. Numer. Anal.* 25(2), 294-318
  (wave-speed estimates; cited from memory of the standard method, paper not re-read).
- G. A. Sod (1978), *J. Comput. Phys.* 27(1), 1-31 (shock tube set-up).
- Coupling methods (written from the papers' descriptions, no code taken): one-sided Riemann wall pressure as in
  K. Wang, A. Rallu, J.-F. Gerbeau and C. Farhat (2011), *Int. J. Numer. Meth. Fluids*; the impedance idea for
  light walls from J. W. Banks, W. D. Henshaw and B. Sjogreen, arXiv 1208.3511; conservative exact hand-over in
  the spirit of L. Monasse et al., arXiv 1012.5479. Full list in `COUPLING.md`.
- Stage 2 cut cells (written from the published descriptions, no code taken): the cut-cell layout with
  volume and face fractions follows the embedded-boundary literature summarised in `COUPLING.md` (Colella
  et al.); merging small cells with a neighbour is the standard cell-merging idea; polygon clipping is the
  textbook Sutherland-Hodgman (1974) and Cyrus-Beck (1978) algorithms.

No licence notices are needed because no third-party code is included.
