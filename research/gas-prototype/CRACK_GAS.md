# Gas in thin cracks (crack channels), 2026-12-07

Draft PR, not merged. Off by default; nothing changes unless someone ticks **Gas seeps into thin cracks**, which
only works with flowing gas (**Gas moves like real gas**) on. Plan: Fix A in the NEXT_FIXES plan (kept in the
project folder, not in the repo). Checked on Linux with throwaway builds; the app target is not compiled there, so
CI or the Mac is the first compile of the app's two new controls. **All results below are numerical checks of this
solver, not evidence of real-world accuracy.** No experiment is compared.

## Short version

- The gas now seeps into cracks too thin for the gas grid, is held back by the gas's stickiness (viscosity), can't
  outrun its own expansion, and pushes the crack faces apart. Before, those cracks felt no gas at all.
- Hand checks pass: slot flow matches the cubic law exactly, the gas front never outruns u + 2c/(γ − 1), and the
  books close to round-off.
- Steel pipe: 70.9 MPa with it on, against 71.1 MPa today (measured 66.5). Can: breach 144.6 µs at 12.8 MPa.
  Bumper and actuator never tear, so nothing changes there. Switched off, results match main exactly (can and
  actuator compared line by line with a build of PR 168's last commit).
- Granite, Giry's rule on: the pocket drains faster and the two meshes agree better on pocket pressure (35 and
  40 MPa at 80 µs, against 43 and 52 without). **Piece counts get less consistent across meshes, not more**: at
  80 µs it is 77 and 39 pieces at 2.8 and 2.0 mm, against 45 and 79 without, so the spread flips and widens
  (about 2.0 to 1 against 1.8 to 1). Late counts
  also scatter from 57 to 87 across the viscosity bracket, so piece counts after about 65 µs are not a steady
  measure in any of these runs.
- Cost: granite runs take 1.6 to 2.6 times longer, almost all in the channel sub-steps.

## What it does (code)

- `Sources/ImpactPhysics/CrackChannel.swift` (new, pure numbers): one piece of gas per fully broken bridged face
  (mass, internal energy, pocket-gas tracer, wet share, front speed). Faces that share a node are linked.
  - **Along the crack:** mass flow per metre of depth ρ̄ w³/(12 μ) Δp/d [paper: Garagash and Detournay 2000, eq. 2,
    written for a liquid; for a gas the mass flow is ρq]. With the mean density of the two faces this is the exact
    isothermal slot result [calc]. Faces of different width are in series (0.5d/w_a³ + 0.5d/w_b³).
  - **Inertial cap:** no link passes more than the orifice formula through its narrower gap, with the papers'
    pressure-dependent discharge coefficient [repo: GasFlow.dischargeCoefficient, PR 131].
  - **Front:** the gas front moves no faster than u + 2c/(γ − 1) of the gas at the mouth [paper: Puscas et al. 2015,
    section 3.2, eq. 15]. That speed is passed on face to face, so gas that warmed in the gap can't run ahead of its
    source. A face beyond the front holds no gas and feels no gas pressure (the dry tip of Garagash and Detournay).
  - **Implicit in pressure:** backward Euler, (D + dt L) p = D p⁰ + dt G p_s with D = V/(RT), one small sparse solve
    per crack (minimum-degree ordering). Sub-steps halve when a face would give away more than half its gas or a
    mouth would take more than 0.2 of the grid gas next to it.
  - **Shut faces:** no gas below 0.1 µm opening [guess: at 60 MPa the cubic law fills a 1 mm face at well under
    1 m/s there].
- `Sources/ImpactPhysics/GasFlowModel.swift`: builds channel lines from the bridged-crack chains it already had,
  links mouths to the grid cells next to them (same cubic law over half a face, held to the orifice formula), holds
  each face's gas force on its four nodes along the opening direction, takes the p dV work out of the gas, counts
  channel gas in the energy books, and hands a face's gas back to the grid (or to "vented") when the face leaves the
  channel set. The thin-slit (orifice) mouth-to-mouth flow is replaced by the channels when the switch is on.
- **Viscosity** (`CrackChannel.viscosity`): nitrogen as a stand-in for the pocket gas, because the app treats pocket
  gas and outside air as one gas and the burnt-powder mix is not sourced.
  - 70 to 3,000 K: Xiao et al. dilute-gas correlation as given in Huber, Perkins and Lemmon 2024 (Int. J.
    Thermophys. 45:146, Eq. 3, Table 3).
  - 3,000 to 5,000 K: Svehla 1995 (NASA TM-4647) N2 fit.
  - Held constant outside 70 to 5,000 K. Checked against the sources at 300, 2,000, 2,500, 3,000 and 4,000 K
    (worst 0.05%). The two sources meet within 1.3% at 3,000 K, so the join has a small step.
  - A run can fix the viscosity instead (`crackViscosity` in a scene, `mu=` in the check tool), used for the bracket.
- App: **Gas seeps into thin cracks** toggle under flowing gas, with hover help and a visible note on its limits
  (a warning, not a gate). Technical names stay in the hover text.
- Check tool: `ImpactCheck --crack-gas` (the four hand checks), `--gas-flow channels`, and
  `--averaged-cracking gas=channels [mu=<µPa·s>]`.

## Hand checks (`--crack-gas`)

1. **Slot flow:** steady air through a 30 mm slot, 1.0 to 0.2 MPa at 300 K: 5 µm and 10 µm both match the
   isothermal cubic law by hand to 0.000% (pass mark 1%).
2. **Front lag:** a 20 mm blind slot opened at once against 10 MPa still air: the front is never ahead of
   2c/(γ − 1) = 1,735 m/s; the far end stays dry until 11.0 µs (the limit allows 11.2 µs at the earliest), at 50 and
   400 µm.
3. **Books:** a fed slot and a closed slot keep mass and energy to about 2e-16.
4. **Viscosity:** spot values within 0.05% of the sources.

## Gas examples (`--gas-flow channels`)

- **Steel pipe:** opens at 70.9 MPa with channels, 71.1 MPa today (−0.3%; pass mark 2%); measured 66.5 MPa. Books
  7.2e-7. 15 cracks held gas at the end; the energy floor added 8.35 J/m (0.002% of the 548 kJ/m released).
- **Aluminium can:** breach 144.6 µs at 12.8 MPa, 11 pieces, books 8.4e-6 (uniform gas: 143.3 µs, 12.4 MPa).
- **Air bumper, gas actuator:** no crack ever forms, the channels stay empty, same step counts as without.
- **Switch off:** the can and the actuator, run with a build of PR 168's last commit and with this branch switched
  off, print the same results line for line.

## Granite block (`--averaged-cracking`, Giry's rule on, l_c 8.03 mm)

Pieces (large ones in brackets) and pocket pressure:

- 2.8 mm, flowing gas only: 17 (2) at 50 µs, 33 (6) at 70, 45 (8) at 80; pocket 61.3 / 49.7 / 43.3 MPa.
- 2.8 mm, with channels: 22 (1), 46 (4), 77 (9); pocket 58.4 / 43.2 / 35.0 MPa.
- 2.0 mm, flowing gas only: 9 (1), 51 (1), 79 (2); pocket 66.1 / 57.6 / 52.0 MPa.
- 2.0 mm, with channels: 15 (2), 28 (5), 39 (6); pocket 61.7 / 48.0 / 40.1 MPa.

Without channels the 2.8 mm numbers match the Giry thread's (33 at 70 µs, 45 at 80 µs).

What this says:
- **Pocket pressure** falls 8 to 12 MPa further by 80 µs with channels, and the two meshes end 5 MPa apart instead of
  9. Gas now goes into the cracks and does work on their faces.
- **Large pieces** agree better between meshes (9 and 6, against 8 and 2).
- **Piece counts** get less consistent across meshes, not more. At 2.0 mm the crumbs fall by half; at 2.8 mm they rise by 70%.
  The plan's pass mark (main split unchanged, crumbs fall, counts move less between meshes) is met at 2.0 mm only.
- All runs agree to about 50 µs and part after about 65 µs, the same time the counts start to grow fast. This
  looks like the block's late break-up being very sensitive to small changes, not a channel effect alone [inferred].
- **Books:** 3.8e-5 at 2.8 mm and 3.3e-6 at 2.0 mm with channels, against 1.1e-5 and 8.4e-6 without. Well inside the
  2% check, but looser than without at 2.8 mm. The grid's floor clamps (610 and 1,330 times, 0.003 to 0.004 J/m)
  and slope fallbacks (262 and 628) appear only with channels.
- **Gas in the cracks at 80 µs:** about 430 faces in 85 to 91 cracks hold gas, 640 to 770 J/m, widest 0.7 to 1 mm.

### Viscosity bracket (2.8 mm, channels, viscosity held fixed)

The pocket gas runs at about 3,000 K or more [rough calc: 71 MPa over at most 75 kg/m³ of gas, air's R], where the default gives
roughly 85 to 95 µPa·s. The plan's bracket for the burnt-gas mix is 62 to 98 µPa·s (Svehla 1962 and 1995).

- 62 µPa·s: 22 (1) at 50 µs, 37 (2) at 70, 57 (6) at 80; pocket 58.4 / 43.7 / 36.7 MPa.
- 98 µPa·s: 22 (1), 40 (8), 87 (8); pocket 59.2 / 45.0 / 37.6 MPa.
- Default (temperature-dependent nitrogen): 22 (1), 46 (4), 77 (9); pocket 58.4 / 43.2 / 35.0 MPa.

Pocket pressure moves less than 3 MPa across the bracket. Piece counts do not follow the viscosity: in order of
viscosity (62, default about 90, 98) they are 37, 46, 40 at 70 µs and 57, 77, 87 at 80 µs. So the late counts look
like scatter, not a viscosity effect [inferred].

## Limits and guesses

- Nitrogen stands in for the burnt-gas mix (composition not sourced). The pocket gas uses one R and γ for everything.
- 0.1 µm shut width, the 0.5 and 0.2 sub-step limits, and the mouth stencil (half a face, cells next to the mouth)
  are app choices, not from a paper.
- Gas only enters fully broken faces. The dry part of a crack feels no pressure; real gas would leave near-vacuum
  there, which pulls the faces together slightly. Not modelled.
- The channels only exist with flowing gas. The ordinary (uniform) gas's "gas on cracks" option and its vent timer
  are unchanged (plan's second step, not done).
- No heat passes between crack gas and rock.
- 1.4 mm granite with flowing gas is too slow for this machine; it goes to the Mac as a separate run.
- Cost: almost every channel sub-step halves (9 million of 9.2 million at 2.8 mm), so the sub-step limits are what
  sets the run time. A cheaper limit is possible later; not tried.

## Tests not run here

- Granite at 1.4 mm (Mac).
- Granite without Giry's rule (the plan asked for both; Giry is now on main, so the runs use it).
- The app itself: nobody has opened the new toggle.
