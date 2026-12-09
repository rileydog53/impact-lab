# Impact Lab plan

Updated 2026-12-09 (drift check; covers PRs 186-213). One line per item; PR numbers are on GitHub. Older recovery plan (Cards 1-7): [docs/PLAN_HISTORY.md](docs/PLAN_HISTORY.md).

**Standing rule:** experimental features default ON once they pass their checks. Known-broken ones stay OFF until fixed (listed below).

## Now: phase 2 close-out (started 2026-12-07)
- Done: flowing gas default for tank and can (PR 180), review fixes and cited softening for six sheet metals (PR 182), scene pack from the new materials and the gas pocket showcase on flowing gas (PR 181). Details: [docs/phase2/PHASE2.md](docs/phase2/PHASE2.md).
- Open: granite block on flowing gas with averaged cracking (Duet; 33 pieces at 2.8 mm, 51 at 2.0 mm, 1.4 mm never finished; switch only if every gate passes); real-experiments numbers re-recorded with the flowing tank and launch.command fix (PR 183); lead softening stays a placeholder (no verified fit).
- Merge queue: now a 15-minute schedule (PR 184) after the label trigger failed at startup; first real use pending.

## Now: speed audit (2026-12-08)
- Crack speed capped at the Rayleigh speed (PR 201, merged): granite and brittle breakup now give stable piece counts. Granite speed fix PR 210 merged 2026-12-09.
- Measured on the M4 (PR 198, [research/perf-profile/PROFILE.md](research/perf-profile/PROFILE.md)): no single phase dominates every scene. Real time is far out of reach (about 0.33 ns per triangle-step allowed at a 2 us step); shorter waits are the goal.
- Ranked targets (time shares measured; speedup sizes are guesses): (1) fragment self-contact in tearing, 46% of copper tear, maybe 23-35% off; (2) gas grid, one core, 66% of the gas actuator, maybe 33-44% off; (3) element forces on mid-size metal scenes that run on one core, maybe 20-46% off.
- Done (2026-12-07, [research/perf-profile/GAS_SPEEDUP.md](research/perf-profile/GAS_SPEEDUP.md)): gas actuator 1.42x on an idle Mac (about 1.2x with other apps busy), bit-identical (faster breach check plus threaded sweeps); bend/chain slowdown traced to PR 198 contact counters, removed. Next gas candidate: the rebuild/remap part.
- Open: profile the scene behind the 8.8 ms per step, 4.6 GB snapshot (needs the saved scene file).

## Done: energetic fills and categories (2026-12-08)
- Energetic fills with heat and hard-hit triggers (PR 194), five categories and nearby-charge trigger (PR 199), multi-body gas (PR 204), fixes in PRs 209 and 213. Details: [docs/TRIGGERED_FILLS.md](docs/TRIGGERED_FILLS.md). A set-time trigger is not confirmed.

## Done: sandbox feel (2026-12-07)
Shape mode, smooth playback, drag and drop, quick parts, construction shortcuts (PRs 153-158, 167); on the Desktop build. Round 2 is under Later.

## Also running
- 2D gas in the app (Duet): stage 6 merged; open items are the three broken switches below.

## Next
Order (set 2026-12-09, Joseph's call; reasons in docs/V1_FEATURES.md):
1. Finish multi-body gas and the consumed charge.
2. Clamp several edges of a body.
3. Compare two runs, made intuitive.
4. Tidy the Experiments / New / Open menu.
5. V1 test pass (Joseph's hands-on check).
6. Realism audit, after V1.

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

## Done 2026-12-08 to 12-09
- Scene kit for any AI (PR 193), energetic fills and categories (PRs 194, 199), crack speed cap and five showcase scenes (PR 201), speed profile and gas speedup (PRs 198, 203), multi-body gas (PR 204), Repeat Body tool (PR 205), tank run fix (PR 209), usability fixes (PR 211), hollow-body and layer tools (PR 212), 40-plate stack early-stop fix (PR 213).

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
