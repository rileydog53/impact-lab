# Impact Lab plan

Updated 2026-12-07 (drift check). One line per item; PR numbers are on GitHub. Older recovery plan (Cards 1-7): [docs/PLAN_HISTORY.md](docs/PLAN_HISTORY.md).

**Standing rule:** experimental features default ON once they pass their checks. Known-broken ones stay OFF until fixed (listed below).

## Now: phase 2 close-out (started 2026-12-07)
- Done: flowing gas default for tank and can (PR 180), review fixes and cited softening for six sheet metals (PR 182), scene pack from the new materials and the gas pocket showcase on flowing gas (PR 181). Details: [docs/phase2/PHASE2.md](docs/phase2/PHASE2.md).
- Open: granite block on flowing gas with averaged cracking (Duet; 33 pieces at 2.8 mm, 51 at 2.0 mm, 1.4 mm never finished; switch only if every gate passes); real-experiments numbers re-recorded with the flowing tank and launch.command fix (PR 183); lead softening stays a placeholder (no verified fit).
- Merge queue: now a 15-minute schedule (PR 184) after the label trigger failed at startup; first real use pending.

## Now: speed audit (2026-12-08)
- Measured on the M4 (PR 198, [research/perf-profile/PROFILE.md](research/perf-profile/PROFILE.md)): no single phase dominates every scene. Real time is far out of reach (about 0.33 ns per triangle-step allowed at a 2 us step); shorter waits are the goal.
- Ranked targets (time shares measured; speedup sizes are guesses): (1) fragment self-contact in tearing, 46% of copper tear, maybe 23-35% off; (2) gas grid, one core, 66% of the gas actuator, maybe 33-44% off; (3) element forces on mid-size metal scenes that run on one core, maybe 20-46% off.
- Done (2026-12-07, [research/perf-profile/GAS_SPEEDUP.md](research/perf-profile/GAS_SPEEDUP.md)): gas actuator 1.42x on an idle Mac (about 1.2x with other apps busy), bit-identical (faster breach check plus threaded sweeps); bend/chain slowdown traced to PR 198 contact counters, removed. Next gas candidate: the rebuild/remap part.
- Done (2026-12-08, [research/perf-profile/SELF_CONTACT.md](research/perf-profile/SELF_CONTACT.md)): copper tear about 1.25x, bit-identical at every step on nine scenes (wider pair-list margin only where lists rebuild constantly); other scenes unchanged in speed.
- Open: profile the scene behind the 8.8 ms per step, 4.6 GB snapshot (needs the saved scene file).

## Now: energetic fills in the editor (2026-12-07)
- Choose the fill and what sets it off (time, heat, hard hit) in the editor; thresholds from the sheet or labelled typical. Details: [docs/TRIGGERED_FILLS.md](docs/TRIGGERED_FILLS.md).

## Done: sandbox feel (2026-12-07)
Shape mode, smooth playback, drag and drop, quick parts, construction shortcuts (PRs 153-158, 167); on the Desktop build. Round 2 is under Later.

## Also running
- 2D gas in the app (Duet): stage 6 merged; open items are the three broken switches below.

## Next
- Realism audit: one pass over every example, labelling what is checked, what is illustrative and what is guessed (Joseph, date to be set).
- Per example, decide whether the new gas becomes the default (Joseph decides each; tank, can, bumper, actuator are on).

## Broken experimental features (kept OFF)
- Crack-width venting and gas pushing on crack faces (PR 101, 126, 136): both belong to the even-pressure gas only. Flowing gas ignores them (GasFlow.limitations) and handles cracks itself (grid plus thin-slit rule, PR 131; thin-crack gas switch, PR 175). Every gas example except the granite block is on flowing gas, so these are superseded, not to be fixed (2026-12-07). They stay off; the settings now say so.

## Later
- Sandbox feel, round 2: interface tidy pass after Joseph has built a few scenes; seam view for merged bodies; welds as a breakable seam.
- Bring the gas prototype fully into the app once it passes its checks (Joseph's call).

## Backlog
- Steel tank at 1.0 mm mesh stops at the energy check even with every experimental feature off (found 2026-12-07, Linux; 1.4 mm and the default example pass).
- Torn metal: tearing energy and sliver count still change with mesh size; nonlocal averaging stays check-only (it delays tearing, plate dents).
- Copper Taylor rod gap: 0.65 vs 0.80 measured; temper suspected.
- Pipe burst: ramp now defaults to 600 us (PR 144, breach 70.3 vs 66.5 MPa measured) but the ramp is still a guess and the mesh is not converged (PR 143).
- Run-cost estimate default is stale.
- Friction limits: review findings 5, 6, 8, 11b (docs/FRICTION_REVIEW.md).
- Feedback leftovers: findings 44, 46, rest of 41 (docs/FEEDBACK.md).
- Antigravity's Experimental-section work, only if it exists and does not duplicate Duet's.

## Done this week (Dec 1-7)
- Tearing and glowing fragments end to end (PRs 81-84, 95); accepted as checkpoint 1.
- Pressure vessels that burst, with example scenes (PR 90); gas fills from sheet energy (PR 98); gas through real cracks (PR 101).
- Faster runs (PRs 91-93); faster scene building (PR 96).
- Friction between bodies and fast-hit contact (PRs 104, 116, 132, 134).
- Heat softening and rate hardening for all bending metals (PR 71); heat share fix (PR 82).
- Experimental toggles section (PR 125); gas prototype stages 1-5 (PRs 102, 103, 106, 113, 117, 131).
- Pipe burst gap explained and ramp default set (PRs 139, 143, 144).
- Check speed-ups and Mac runners (PRs 129, 135, 138); any free Mac now takes check shards (PR 145).
- Gas prototype stages 4-5 and gas-boundary checks merged (PRs 117, 131, 136).
