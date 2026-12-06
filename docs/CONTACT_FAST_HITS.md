# Contact at fast hits, and friction (2026-12-06)

Numerical robustness work plus one new physical effect (friction). Measured on Linux (Swift 6.1 in Docker, release build) with `ImpactCheck --contact-speed`. **Numerically checked, not physically validated.**

## What was wrong

"Steel ball tears a copper plate" at 500 m/s finished with a peak overlap of 5.8% of a triangle edge, above the app's 3% warning line; at 1000 m/s it stopped after 0.17 µs on the 10% overlap guard. The contact is a penalty spring per surface node of 2500·E·(tributary length) N/m per metre (each of two passes carries half). A fast hit pushes nodes in until that spring carries the impact pressure, p ≈ v·Z₁Z₂/(Z₁+Z₂) (Z = ρc). The spring is fixed, the pressure grows with speed, so the overlap grows with speed.

## What changed

1. **Contact stiffens with the hit speed** (`AssemblySimulation.fastHitStiffnessScale`). At the start of a run, for each pair of bodies, the overlap is predicted as `calibration · p / (2500 · E_soft · s · h)` (h = median surface edge of the finer body). The contact scale s is raised until that prediction is 1.5%, never below the old value (1, or 2 with cracking), capped at 16. Calibration 1.0 (the copper example measured 5.8% where the formula gives 9.7%, the metal plate example measured 3.7% where it gives 1.1%; 1.0 covers both). Slow scenes keep the old stiffness exactly.
2. **Coulomb friction between bodies** (`ContactFriction`, `BoundaryContact.apply`). Coefficient per kind of material pair, from Wikipedia "Friction" cross-checked with Engineering ToolBox (values and sources in `ContactFriction.swift` and the Credits). The coefficient falls with sliding speed, μ·(0.25 + 0.75·e^(−v/30 m/s)): trend from Philippon, Sutter & Molinari, Wear 257 (2004); the 0.25 and 30 m/s are **unchecked estimates**. The sliding force is also capped at (a) the softer metal's shear flow strength (flow stress at strain 0.5 over √3) and (b) a quarter of the force that would stop the sliding in one step, shared among nodes pressing on the same edge. A balancing couple on the edge removes the small turning moment the penalty offset would create, so angular momentum is kept to round-off.
3. **Friction heat.** Friction work is booked as `AssemblyEnergy.contactLoss` (in the energy total, and in the replay's "Dissipated") and, for metals that track temperature, put as heat into the elements around the touching nodes (half each side). Shown as "Lost to friction" in the run details.
4. Fast-hit notes in the app no longer say contact is "stretched thin" or that heating is left out.

Not changed: contact with the fixed wall (still frictionless), self-contact between pieces of one torn body (still frictionless, own stiffness), the 10% stop. An approach damper was tried and left off (5.8% → 5.3% only, and it unsettled the energy books).

## Results (default mesh, release build, Linux, wall time with 2 CPUs)

| scene | before | after |
|---|---|---|
| copper tear 500 m/s | 5.80% overlap, energy error 0.003%, 47,286 steps, 61 s, 21 pieces, hottest 521 K | 1.19%, 0.001%, 51,558 steps, 61 s, 20 pieces, hottest 526 K, friction 427 J/m (0.6% of the ball's energy) |
| copper tear 250 m/s | (not run) | 0.82%, 0.001%, friction 178 J/m |
| copper tear 1000 m/s | stops at 0.17 µs, overlap > 10% | runs to about 5 µs, then stops on "a cohesive face collapsed" (a crushed torn edge: a tearing limit, not contact) |
| metal plate (steel ball on aluminium) 500 m/s | 3.72%, 6,022 steps, 1.2 s | 2.78%, 8,038 steps, 1.6 s, friction 2.9 kJ/m (about 1% of the plastic work) |
| coated steel plate 50 m/s | 0.79%, 89 pieces | 0.65%, 71 pieces, friction 70 J/m |
| coated steel plate 100 m/s | 1.37% | 1.08%, friction 225 J/m |

"Before" is this build with `--friction 0` and the old scale, which reproduces main bit for bit (checked against main at 5.80%). Piece counts and hottest spot move from run to run with any change; read them as noise.

Feedback finding 44 (coated plate stopping on overlap at 50 m/s) does not reproduce at the example's own mesh on current main, before or after this change.

## What moves in other scenes

Friction acts in every scene where bodies slide on each other, so saved scenes and examples give slightly different numbers (for example the metal plate example's plastic work moved by about 2%). Both stored reference sets (`docs/legacy-replay-baseline.txt` and `tests/regression/baseline.json`) record the old numbers and need re-recording on the Mac. Everything else in `scripts/ci-checks.sh` passes on Linux.

## Known limits

- Friction values are typical dry values grouped by kind of material, not measured for these surfaces; the fall-off with speed is an estimate.
- The contact rule is calibrated on two scenes. Overlap is still reported after every run, and the 3% warning and 10% stop are unchanged.
- Copper tearing at 1000 m/s still stops early, now from the tearing model rather than contact.

## Follow-up (2026-12-06 evening)

- Friction work is now booked from the node forces by the trapezoid rule, ½(F_old + F_new)·(node movement), like grip work. The first version summed a per-contact estimate, which over-counted on resting contacts that jiggle: the block-stack regression's energy error was 0.6%, now 0.003%. Fast-hit numbers are unchanged (copper 500 m/s 1.19%, 0.001%).
- With friction on, the regression stack (`stack_on_support`) ends 0.045 mm sideways of where it started (limit 0.01 mm, "lateral drift on frictionless bench"). The shift happens in the 30 ms the top block lands, then friction holds it still. A symmetric stack should not move, so this is a small numerical symmetry break that friction amplifies (0.02 to 0.1 mm depending on friction settings, the same on Mac and Linux), not creep. Open: why the landing is not symmetric.
