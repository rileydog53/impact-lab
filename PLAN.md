# Impact Lab plan

Updated 2026-12-07. One line per item; PR numbers are on GitHub. Older recovery plan (Cards 1-7): [docs/PLAN_HISTORY.md](docs/PLAN_HISTORY.md).

**Standing rule:** experimental features default ON once they pass their checks. Known-broken ones stay OFF until fixed (listed below).

## Now: sandbox feel (Joseph chose 2026-12-07)
Goal: building your own scene is fast and fun. Jobs, owners and paste-ready prompts: [docs/sandbox-feel/JOBS.md](docs/sandbox-feel/JOBS.md).
- Shape mode: merge touching bodies of the same material into one body (an L from two blocks). Join already exists but is hidden in Arrange, two bodies at a time, needs an exact touch, and silently keeps the first body's material. Claude thread.
- Smooth playback: blend between saved frames, labelled as blended. Claude thread.
- Drag and drop shapes and materials onto the canvas (Hydrogen).
- Quick parts: ready-made bodies with a real material and size (GPT).
- Construction shortcuts: nudge, rotate, flip keys and "add by numbers" (Antigravity).
- Integration: wire the pieces together, one PR, Joseph OKs the merge.

## Phase 2: more of the world (started 2026-12-07)
- Flowing gas is now the default for the pressure tank and the can (bumper and actuator already were); granite stays on uniform gas. Cited softening constants for five sheet metals. Details and gaps: [docs/phase2/PHASE2.md](docs/phase2/PHASE2.md).

## Also running
- 2D gas in the app, stage 6 (Duet): real gas-solid coupling behind an Experimental switch, full coupling wanted. More PRs coming.
- Hydrogen's review of the three broken experimental features below.

## Next
- Per example, decide whether the new gas becomes the default (Joseph decides each).
- Gas "actuator" quick mode: in the PR (needs CI timing to confirm the pocket-fills quick check is near 150 s).

## Broken experimental features (kept OFF until fixed)
- Crack-width venting: energy drifts and the crack is "blind" (PR 126 diagnosis; PR 136 merged, with its gas-boundary and rupture checks as reference for Duet).
- Gas pushing on crack faces: cracking runs away (PR 101).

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
