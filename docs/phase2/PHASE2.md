# Phase 2, "more of the world" (2026-12-07)

One PR. Nothing here was run on a Mac or opened in the app; CI is the only check.

## Flowing gas, where it is now the default
- Switched on: **Pressure tank bursts** and **Aluminium can over-pressurised** (`"flow": {}` added in `VesselExample.documentObject()`).
  Air bumper and Gas actuator were already on it. Reason: Duet's stage 6 and granite-fix numbers (research/gas-prototype/STAGE6.md,
  GRANITE.md): books within 6e-6 (pipe) and 4e-5 (can), opening pressure within about 2 MPa of the uniform gas at the slow 600 us
  fill (72.5 against 70.3 MPa; measured 66.5), can 13.4 against 13.2 MPa. Numerical agreement only, not evidence about real jets.
- Left on uniform gas: **Splitting a block with a buried charge** (granite). With the flowing gas it makes far more crumbs and
  nothing says which answer is nearer the truth; the mesh-size dependence of the crumb count is the same open problem as torn metal.
  Revisit after nonlocal damage lands. The pocket switch is still there to try by hand.
- The pipe's "fast fill" overshoot (108 vs 129 MPa) is moot: the example default is the 600 us ramp (PR 144).
- Cost: the tank takes about 9 to 12 minutes with the flowing gas (about 3x longer than before). The start screen says "several minutes".
- Diagnostics that reproduce earlier uniform-gas numbers (`--vessel-burst` refinement trend, `--vessel-gap`, pipe fill, tearing mesh trend)
  ask for `documentObject(uniformGas: true)` so their numbers stay comparable. `--real-experiments` now runs the flowing tank and its
  limit is 1500 s; the recorded lab-comparison numbers in `RealExperimentResults.swift` still belong to the uniform gas and need a Mac re-run.

## Materials
All 22 rows of the 2026-12-05 sheet were already loaded (16 materials, 6 energetics; the sheet has not changed since). What was missing:
cited heat-softening constants. Six sheet metals now use the cited Johnson-Cook fits from `research/jc-constants/JC_CONSTANTS.csv`
instead of the class-typical placeholder (`MaterialSheetSoftening.swift`): 4340 (sourced), tungsten heavy alloy (sourced, m assumed),
5083 aluminium, wear plate 500, Inconel 718 (typical value, one paper each). Lead keeps the placeholder (Joseph and GPT found no verified Johnson-Cook fit for pure lead near 1000 per second).
AZ31B (H24) now uses Hasenpouth 2010 (rolling direction, 0.003 to 1500 per second); its reference rate is not verified in the thesis, so 1 per second is an assumed value. These materials are in no saved baseline, so no baseline moved.
Numerically they only change how fast a heated body softens; real-world validity is not claimed.
