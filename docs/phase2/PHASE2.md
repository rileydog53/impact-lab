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
  2026-12-07: still on uniform gas after nonlocal damage landed (research/gas-prototype/GRANITE_AVERAGED.md): with averaging the
  flowing gas passes the 80 us mesh gates but breaks into 803 to 1241 crumbs by 300 us. The example now has cracks spaced by
  grain size on (uniform gas: 65 and 77 pieces at 2.8 and 2 mm).
- The pipe's "fast fill" overshoot (108 vs 129 MPa) is moot: the example default is the 600 us ramp (PR 144).
- Cost: the tank takes about 9 to 12 minutes with the flowing gas (about 3x longer than before). The start screen says "several minutes".
- Diagnostics that reproduce earlier uniform-gas numbers (`--vessel-burst` refinement trend, `--vessel-gap`, pipe fill, tearing mesh trend)
  ask for `documentObject(uniformGas: true)` so their numbers stay comparable. `--real-experiments` now runs the flowing tank and its
  limit is 1500 s. Re-run on the M4 Mac at 528f1a4 (2026-12-07): tank opens at 70.9 MPa, copper Lf/L0 0.666 at 166 m/s; recorded in
  `RealExperimentResults.swift`.

## Materials
All 22 rows of the 2026-12-05 sheet were already loaded (16 materials, 6 energetics; the sheet has not changed since). What was missing:
cited heat-softening constants. Six sheet metals now use the cited Johnson-Cook fits from `research/jc-constants/JC_CONSTANTS.csv`
instead of the class-typical placeholder (`MaterialSheetSoftening.swift`): 4340 (sourced), tungsten heavy alloy (sourced, m assumed),
5083 aluminium, wear plate 500, Inconel 718 (typical value, one paper each). Lead keeps the placeholder (Joseph and GPT found no verified Johnson-Cook fit for pure lead near 1000 per second).
AZ31B (H24) now uses Hasenpouth 2010 (rolling direction, 0.003 to 1500 per second); its reference rate is not verified in the thesis, so 1 per second is an assumed value. These materials are in no saved baseline, so no baseline moved.
Numerically they only change how fast a heated body softens; real-world validity is not claimed.

## Scene pack (2026-12-07, same PR)
Four new start-screen examples in `Sources/ImpactPhysics/JobExamples.swift`, each named for the job it does. Nothing was run
on a Mac or opened in the app; the CI check `ImpactCheck --job-examples` (runs each to its end, books within 2%) is the only check.
- **Spaced plates shield a back wall from debris**: tungsten-alloy fragment (400 m/s) into a 1.5 mm 5083 bumper, 15 mm gap, 3 mm 4340 back wall.
  Uses the new cited softening for all three metals. Real debris shields see km/s; the tool's cap is 1000 m/s.
- **Check a wear-plate liner under a falling rock**: concrete lump (8 m/s) on a 4 mm wear-plate liner over a 5083 chute wall.
  Concrete crack energy 100 J/m² is a typical value, not from the sheet.
- **Break up an ice sheet with a buried charge**: propellant cartridge in an ice sheet model. Ice is NOT in the sheet; all five values
  (E 9 GPa, density 917, tensile strength 1 MPa, crack energy 1 J/m², nu 0.33) are typical numbers, labelled in the scene. Uniform gas
  (flowing gas stays off for the same crumb-count reason as granite).
- **Soft lead pad absorbs a dropped weight**: 4340 steel weight at 20 m/s on lead. Lead softening is still the placeholder.
- Not built: an Inconel 718 or AZ31B scene (nothing in them needs it yet), a concrete-block variant of the buried charge (granite already shows it).
- **Gas pocket showcase** ("Let a gas pocket swell inside a block") is now on the flowing gas. The same check runs it both ways and
  requires both to finish, books within 2%, and the peak pocket size within 15% of each other. Numerical agreement only.

- First CI run: the spaced-plates scene at 700 m/s stopped at 55 us with an energy-books stop (113 pieces, 108k steps, 181 s), so it was slowed to 400 m/s with a 15 mm gap. A loud stop, not a quietly wrong answer.
- Second CI run: the wear-liner scene at 15 m/s with a 1 mm concrete mesh stopped at 189 us with an energy-books stop (19 pieces, 114k steps, 328 s); slowed to 8 m/s with a 2 mm lump mesh. Spaced plates passed (books 0.14%, 24 pieces) but took 186-260 s on CI.
