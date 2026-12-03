# Speed sweep above 150 m/s, whole-app path (2026-12-03)

**Status: numerical behaviour only. Not physical validation.** The model still has no heating, no strain-rate effects and no shock equation of state, so every result above 150 m/s is illustrative however clean it looks.

Method: `ImpactCheck run scene.json --out dir --timeout 300` on a scratch build with only the velocity range widened (the committed cap is unchanged at 150 m/s). Ball speed swept 150 to 2000 m/s, duration shortened so the ball travels about the saved distance (floor 0.1 ms). Scenes: metal plate impact, coated (ceramic) steel plate, laminated glass on aluminium, glass glued on titanium, carbon-skinned aluminium. Single runs, one mesh (x4, x4 for the metal plate's saved resolution), no repeats.

Total energy including dissipation stayed within 0.07% in every run (3.5% only in the run that inverted an element), so energy balance alone does not detect a bad run. Peak contact overlap is the better signal.

| Scene | 150 | 200 | 300 | 500 | 1000 | 2000 |
|---|---|---|---|---|---|---|
| Metal plate (steel on Al) | ok, overlap 1.1% | ok 1.3% | ok 1.5% | finished, overlap 3.7% | finished, 7.7% | stopped: element inverted |
| Coated steel plate | stopped (viscosity guard) | ok 2.8% | stopped | stopped | stopped | stopped |
| Laminated glass on Al | stopped (viscosity guard) | stopped | stopped | stopped | stopped | stopped (overlap guard) |
| Glass glued on titanium | ok 1.4% | ok 1.7% | ok 2.3% | ok 3.5% | stopped (viscosity guard) | stopped (overlap guard) |
| Carbon-skinned Al panel | ok 0.9% | ok 1.1% | ok 1.4% | stopped late | stopped | stopped |

Failure kinds:
- **Loud stops (safe):** the bulk-viscosity guard, the overlap guard and the inverted-element guard all end the run with a message. Most failures are these.
- **Quietly degraded (the concern):** metal plate at 500 and 1000 m/s, and glass on titanium at 300 and 500 m/s, finish with balanced energy but contact overlap of 2 to 8% of an edge. These runs look fine and are not trustworthy beyond qualitative shape.
- **Not monotonic:** the coated steel plate stops at 150 and 300 but finishes at 200, because the guard depends on the step size. Stops are not a clean "too fast" signal.
- Laminated glass and coated steel stop at or below 150 m/s with the saved settings; that is the existing viscosity-guard behaviour, not new.
