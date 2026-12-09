# Version 1 feature list (draft for Joseph to edit)

Drafted 2026-12-07 from PLAN.md, the project notes and Joseph's words: "detailed projectile design with materials, fracture, heat, gas." Finish line is when Joseph says V1 is done. Everything here is a draft: move, cut or add lines freely.

Marks: **Have** = built and on the Desktop build. **Partial** = works but with a known hole. **Missing** = not built.

## Build a scene
- Drag and drop parts, shape mode, quick parts, construction shortcuts: **Have** (sandbox feel, PRs 153-158, 167).
- Merge same-material shapes into one body: **Have**.
- Pick materials from the Library (22 plus the new batch): **Have**.
- Clamp several edges of a body (a main clamped edge plus tick boxes for the other sides; scene files use `extraClamps`): **Have** (2026-12-09, in the clamps-and-compare PR; checked against fixed-fixed beam theory in `ImpactCheck --supports-gravity`, awaiting CI and Joseph's hands-on test).
- AI scene writing (a published scene file format, validator and how-to, so any AI can write scenes from exact specs): **Have** (PR 193, merged 2026-12-07; brought up to date 2026-12-09 for cracking, charges, gas flow and hollow bodies, with a one-paste prompt: docs/AI_SCENE_PROMPT.md).
- Repeat a part N times with spacing (for example 100 thin alternating layers): **Have** (Repeat Body tool, PR 205, merged 2026-12-08).
- Seam view and breakable welds between merged bodies: **Missing** (sandbox round 2).
- Tidy the Experiments / New / Open menu list: **Have** (2026-12-09, same PR; examples grouped in submenus, Open gains a recent-files list, duplicate Import entry removed; awaiting Joseph's look).

## Run it
- Impact with speed up to 1000 m/s, contact and friction: **Have**.
- Smooth playback, step controls, run-cost estimate: **Partial** (run-cost default is stale; to be updated).
- Faster runs: **Have** (phase D); more speed is still open.

## Materials and fracture
- Metals bend, harden with speed, heat up and soften: **Have**.
- Ductile metals tear and shed hot fragments: **Partial** (works end to end; piece count and tearing energy still change with mesh size).
- Brittle breakup (glass, ceramic, ice, granite): **Partial** (granite on flowing gas still unfinished; piece counts follow mesh size).
- Torn metal loses strength: **Have**, on by default.
- Missing material data: labelled typical values or a "no effect yet" note: **Have** as a rule; some entries are still placeholders (lead softening, 7 crack-resistance values).

## Heat
- Heat from plastic work, warming view, glowing fragments: **Have**.
- Heat numbers checked against real data: **Partial** (heat share and rate extrapolation are guesses).

## Gas and energy release
- Flowing 2D gas for the tank, can, bumper and actuator examples: **Have**.
- Gas pushes every body, not just one (multi-body gas, PR 204, merged 2026-12-08): **Have**.
- Pressure vessels that burst: **Have**.
- Granite block on flowing gas: **Partial** (granite speed fix PR 210 is still a draft; crack speed cap PR 201 merged 2026-12-08).
- Gas view in the app (see pressure and flow as a picture): **Partial** (gas shows in replays, PR 192; a live view is not confirmed).
- Energetic materials, chosen in the editor with no scene-file editing: **Partial** (energetic fills with heat and hard-hit triggers, PR 194; five categories and nearby-charge trigger, PR 199; both merged). A set-time trigger is not confirmed.
- Gas through cracks: **Partial** (flowing gas handles it; the old crack-width venting and crack-face pushing stay off and are superseded).

## Look and compare
- Real experiments tab with measured next to simulated: **Have** (copper rod, pipe burst); other cases not run.
- Compare two runs, made intuitive: **Have** (2026-12-09, same PR; one Compare Runs button, pick any two runs from this session, plain run names, what-you-changed line, percent change; saved-to-disk runs are not included, so only runs from the current session can be compared).
- Examples and scenario start screen: **Have**.

## Honesty and housekeeping
- Labels for solver result vs illustrative effect vs art; Credits area: **Have**.
- Test build on the Desktop, merge queue, Linux physics checks: **Have**.

## After V1: realism audit (parked)
Once the V1 features are in, run one pass that finds where the lab is quietly wrong against reality. The ranked plan, with likely error sizes, cost and papers to fetch, is in [research/realism-audit/AUDIT_PLAN.md](../research/realism-audit/AUDIT_PLAN.md). No audit checks have been run.
