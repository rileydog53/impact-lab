# Energetic fills that set themselves off

(2026-12-07, branch `claude/project-thread-c5t12m`.) A body with a hole can hold a sealed gas pocket; since PR 98 the pocket can
hold an energetic fill from the materials sheet (shown in the app under neutral names: fast charge cast/moldable/mixed type, slow-burn propellant, thermite-type mix, battery pack). This adds the
last piece Joseph asked for: choose the fill and what sets it off in the editor, no scene file needed.

## What is new
- Editor: tick the gas pocket on a body with a hole, then **Fill** (Air only or a sheet material), **Set off** (at a set time, when
  it gets hot, when hit hard, when the wall is stressed), the threshold, **Burns over**, **Share of the hole filled**.
- Two new triggers in `GasPocket.Trigger`: `temperature` (kelvin) and `shock` (pascals). Scene JSON: `"trigger": "temperature"`,
  optional `"triggerValue"`. Without a number, a named fill supplies its own default.
- Works on both gases (even-pressure and flowing), because both read the same `Release`.

## Where each number comes from
| Number | Source |
|---|---|
| Energy per kilogram, density | Materials sheet, loaded as given (unchanged since PR 98) |
| Heat threshold | The sheet's decomposition temperature (fast charges 418-478 K, propellant 443 K, battery pack 413 K). Thermite has none in the sheet: 1300 K, **typical, unchecked** |
| Hard-hit pressure | **Typical, unchecked, rounded** (fast charges 3-5 GPa, propellant 1, thermite-type mix 5, battery pack 0.3) |
| Gas made per kilogram, gas share | Typical, unchecked (as PR 98) |

## What the triggers do
- Heat: starts when the gas in the hole, or the hottest wall element (only metals with Heat softening on track temperature), reaches
  the threshold. Compressing the gas heats it (adiabatic), so a hard squeeze can set it off.
- Hard hit: starts when the pressure in any wall element reaches the threshold. This is compressive pressure in the mesh, not a shock
  model: it does not know shock duration, hot spots or porosity.
- Both are illustrative causes. The released energy is booked in full and the ledger closes (`ImpactCheck --triggered-fills`).

## Checked
`ImpactCheck --triggered-fills` (CI): defaults and round trips; heat trigger starts only after the gas reaches the threshold, never
when set far above, books the fill's exact sheet energy; hard-hit low/never/ordering; flowing-gas heat trigger. Numerical
correctness only. Nothing here says a real material initiates at these numbers.

## Not done
- No external heat source (a fire or a hot body) exists in the app, so heat can come only from squeezing, impact and friction.
- Charges in a region of solid material (a body made of the fill): a fill still lives in a hole of a body.
- No "add a hole" shortcut; use Cut as before.

## Update 2026-12-08 (Joseph's feedback)
- Neutral names on screen (`PocketFill.displayName`); the sheet rows and sources stay underneath and in the checks.
- **Add a Charge** button: one click makes the small hole, the sealed pocket and a hit-hard fill. A body whose own material is the charge (draw it, pick the material) is not built yet.
