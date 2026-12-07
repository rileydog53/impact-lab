# Granite block with flowing gas: why it shattered, and what changed (2026-12-07)

Draft PR on top of stage 6 (PR 148). Only the flowing gas (the **Gas moves like real gas** box, off by default) is
touched; the ordinary gas runs no new code. Everything below is a numerical check of this solver on Linux
(4-core cloud machine, Swift 6.1, four runs at once, so wall-clock times are only comparable within this page).
Nothing here is checked against a real granite test.

## Short version

- **The cause was a bookkeeping slip, not gas in the cracks.** Stage 6 said the flowing gas gets into the cracks and
  pushes on their faces. It does not: no crack in the granite run ever opens past the 6-cell width at which gas is
  allowed in (2.1 mm here). Instead, a shape check handed every crack face whose two sides had slid very slightly
  past each other ("folded" gaps) to the gas grid, and the grid then pushed both faces with the full pocket pressure.
  Those faces are hairlines: median opening **0.02 µm**, widest 3 µm at 20 µs and 18 µm at 35 µs, and nearly all are
  still held by their bond (at 20 µs, 194 folded faces, 6 of them broken). About a quarter of all narrow crack faces
  were folded at any moment. So the block was being pried apart from inside every hairline that touched the pocket.
- **Fix:** a folded gap narrower than one gas cell is bridged like every other narrow gap (the documented rule: no
  gas pressure inside a crack narrower than six cells). A folded gap a cell wide or more still goes to the grid, as
  in stage 6: bridging those crashed the steel pipe run at 414 µs (slid gaps up to 5.6 mm there).
- **Result:** the early cracking now follows the ordinary gas closely (28 pieces at 50 µs against 26, where stage 6
  had 234), and the energy books are 100 times tighter. Later on it still crumbles: 922 pieces at 155 µs, against
  stage 6's 1114 at 158 µs.
- **What is left:** after the wall tears, the flowing gas stays sealed in far longer than the ordinary gas (which
  empties on a guessed 20 µs timer), and the sustained pressure grinds the pocket wall into crumbs. And the piece
  count follows the mesh size with **both** gas models, so neither 104 nor any flowing-gas number is a real answer.
  Joseph's hunch (runaway cracking, quietly wrong physics) holds for the crumbs, not for the main split.

## Before and after (granite example, 2 mm mesh, same machine)

Pieces, total crack length, pocket pressure, kinetic energy (J/m) and worst energy-book error:

| time | ordinary gas | flowing gas, stage 6 | flowing gas, this PR |
|---|---|---|---|
| 30 µs | 10 pieces, 199 mm, 66.6 MPa | 48 pieces, 316 mm, 65.1 MPa | 13 pieces, 183 mm, 68.3 MPa |
| 50 µs | 26, 414 mm, 24.6 MPa, kin 197 | 234, 984 mm, 48.7 MPa, kin 329 | 28, 427 mm, 59.5 MPa, kin 211 |
| 80 µs | 79, 582 mm, 4.0 MPa, kin 286 | 586, 1862 mm, 23.2 MPa, kin 931 | 172, 990 mm, 37.4 MPa, kin 749 |
| 100 µs | 94, 609 mm, 1.2 MPa | (not run that far) | 368, 1457 mm, 24.1 MPa, kin 1247 |
| wall torn | 32.8 µs, 12 pieces | 33.0 µs, 70 pieces | 51.1 µs, 32 pieces |
| books (worst) | 6e-6 by 100 µs | 1.8e-3 by 80 µs, rising | 1.3e-5 by 80 µs, 4.1e-5 by 100 µs |
| run time to 80 µs | 131 s | 979 s | 641 s |

Longer run, flowing gas with this PR: I stopped it at 155 µs after 26 minutes, with 922 pieces (stage 6 had 1114 at
158 µs; ordinary gas ends with 104 at 300 µs). So late in the run the crumb count climbs back towards stage 6's. The fix
removes the early prying of hairlines, not the later grinding of the pocket wall (see "What is left").

The three biggest pieces are about the same in all runs that got far enough (ordinary gas 4.1, 3.2, 2.9 kg/m at
300 µs; flowing gas, coarse gas grid, 3.4, 3.2, 2.6 kg/m at 121 µs): the block splits the same way. The extra pieces
are crumbs smaller than 0.2% of the largest piece, within about 13 mm of the pocket centre (pocket radius 3 mm):
70 of the ordinary gas's 104, and 462 of 512 in the coarse-grid flowing run at 121 µs.

## Why the hairline push was wrong physics

- **Gas cannot get into a micrometre gap in microseconds.** Gas flow along a thin crack follows the lubrication
  (cubic) law used by Garagash and Detournay (2000, J. Appl. Mech. 67:183, eq. for the crack flux, supplied PDF): mean
  speed = w² / (12 μ) × pressure gradient. With the room-temperature viscosity of air, 18.5 µPa·s (Wikipedia, List of
  viscosities, 300 K; Engineering Toolbox gives 18.37 µPa·s at 25 °C and 47.9 µPa·s at 1000 °C, so hot gas is
  slower still) and 60 MPa over 1 mm, a 0.02 µm gap fills at about 0.1 m/s: 0.1 µm in a microsecond. At 3 µm it is
  about 2,400 m/s, comparable to the crack speed. So the median folded face could not have held gas at all, and the
  widest were borderline. My calculation, from the papers' law and those viscosities.
- **Real gas-driven cracks have a dry tip.** Garagash and Detournay show a lag between the fluid front and the crack
  tip, where the pressure is essentially zero; assuming the fluid reaches the tip gives a pressure singularity that is
  "incompatible with linear elastic fracture mechanics". The lag is longest at low toughness and grows as the
  confining stress falls (their length scale 12 μ V E'² / σ₀³); this block has no confining stress. (Their numbers are
  for slow, viscous liquids; for fast gas the trend is the point, not a value.)
- **Gas lags a running crack.** Puscas et al. (2015, supplied PDF, section 3.2) note that a crack can open faster than
  gas can follow (gas fills a gap at most at about u + 2c/(γ − 1)), so newly opened gaps hold vacuum for a while, also
  for cracks with no outlet. For hot propellant gas that inertial limit is high (several km/s), so in this block it is
  the viscous limit above that rules out the hairlines, not the inertial one.
- Stage 6's model already said it does not model gas inside cracks narrower than six cells; the folded faces slipped
  past that rule. The fix restores it.

## What is left, honestly

1. **Gas stays in after the wall tears.** With the fix, the through-cracks are hairlines that pass almost no gas by
   the thin-slit rule (0.0002 kg/m through crack gaps in the coarse-grid run), so the pocket holds 20 to 60 MPa for
   tens of microseconds, against the ordinary gas's timed 20 µs vent (a guess, docs/vessel-burst.md). Which is closer
   to real rock is not known from anything here. The model also puts no gas pressure in cracks between a few µm and
   2 mm wide, where real gas would get in part of the way: that under-loads open cracks. A proper answer needs gas
   pressure along each narrow crack (the 1D crack-channel model, "Path 2" in research/gas-solver-scope/SCOPE.md,
   60 to 120 hours there).
2. **The crumbs are set by the mesh, for both gas models.** By 55 µs, the ordinary gas gives 34 pieces on the 2 mm
   mesh and 180 on a 1.4 mm mesh (12,379 triangles against 6,190); by 80 µs, 79 against 432. The flowing gas with
   this fix gives 132 pieces at 95 µs on a 2.8 mm mesh against 319 on the 2 mm mesh, and 191 at 65 µs on the 1.4 mm
   mesh against 80 on the 2 mm mesh (still sealed at that point). The granite fracture rule is local, so a
   sustained push on the pocket wall breaks it into mesh-sized crumbs, and the flowing gas pushes longer. The 104
   pieces the ordinary gas gives is not a converged result either. The supplied Giry, Dufour and Mazars (2011) paper
   is the kind of fix (nonlocal damage, a fixed physical length instead of the triangle size); research/mesh-regularization/REPORT.md
   ranks the options (about 200 to 300 lines of Swift for nonlocal averaging).
3. **Gas grid size.** On a coarser gas grid (0.7 mm instead of 0.35 mm) the wall tears later (58.9 µs, 67 pieces)
   and the run ends with 512 pieces at 121 µs. Not settled with grid size either.

## Other examples

- **Steel pipe (VC-08, 600 µs fill now on main):** flowing gas, this PR: wall torn at 193.9 µs, 72.5 MPa, 24 pieces at
  800 µs, books within 2.8e-6, 547 s. Stage 6 on the same machine: 182.4 µs, 73.6 MPa, 24 pieces, 3.3e-6, 462 s. The
  rule that bridged every folded gap, however wide, crashed this run at 414 µs (an element turned inside out), which is
  why wide folded gaps still go to the grid.
- **Ordinary gas, all examples:** unchanged by construction. The only edit is inside `GasFlowState.rebuild`, which
  runs only for a pocket with `"flow"` set.
- **Aluminium can:** flowing gas, this PR: opens at 13.4 MPa at 141.0 µs, 13 pieces, books within 4.3e-5, 128 s
  (ordinary gas 13.2 MPa at 139.4 µs, 9 pieces, 37 s, same machine). Stage 6 (STAGE6.md, earlier run) opened at
  14.8 MPa at 133.5 µs, so the can now sits closer to the ordinary gas too; 54,802 hairline folded gaps were bridged.
- **Gas actuator:** same as stage 6 (kinetic 123.1 J/m, books 5.1e-8, 280 s): it never tears, so the changed code
  never runs.
- **Air bumper:** same as stage 6 (kinetic 27.7 J/m, books 1.2e-6, 331 s): no tear, so the changed code never runs.

## How to repeat

`ImpactCheck --gas-flow only=blockSplit` runs both gas models on the granite block (30-minute cap each) and prints the
gas diagnostics, which now count folded gaps left to the grid and hairline folded gaps bridged separately. The
time-series and mesh numbers above came from a throwaway Linux probe (not committed) that printed pieces, crack length,
pressure and energies every 5 µs and, for the diagnosis, the force the gas put on crack faces (stage 6: up to 4.2 MN/m
on crack faces against 1.3 MN/m on the pocket wall; with this PR: zero until a crack opens past six cells).
