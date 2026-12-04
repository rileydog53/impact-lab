# Fracture verification, first pass (2026-12-03)

Decision context: Joseph decided 2026-12-03 that heating comes after fracture verification (engineering record section 25.5, revised by 27.7). This file records what "fracture verified" means here and the first benchmark run. No solver code was changed.

## What "fracture verified" means in this lab

Numerical verification, not real-world certification. A fracture result earns the label when:

1. **Bookkeeping** (existing gates, RECORDED): mass, momentum and energy conserved through crack insertion; irreversible damage; fracture on but uncracked equals fracture off at matched step and penalty (`--fracture`, `--fracture-guard`, `HELD_TARGETS.md`).
2. **Energy** (existing, RECORDED): notched-bend crack energy converges within 2% under mesh and step refinement (`--fracture-convergence`); edge-path zigzag adds about 12% on the staggered mesh.
3. **Path against a published experiment** (new, this file): Kalthoff-Winkler edge impact.
4. **Still to do** (record 25.5 / 27.7): F1 energy with supports and gravity; F4 slow three-point bend first-crack load against beam theory; SENB peak load against LEFM, reported not gated.

## Kalthoff-Winkler edge impact

Kalthoff and Winkler (1987); the standard dynamic-fracture benchmark (for example Song, Areias and Belytschko 2006). A 200 × 100 mm plate with two 50 mm notches 50 mm apart is struck between the notches by a 32 m/s projectile. In the experiment, brittle cracks leave the notch tips at about 70° to the notch axis.

Parameters: E 190 GPa, ν 0.3, ρ 8000 kg/m³ (maraging steel as used in the benchmark literature), cohesive strength 1.733 GPa, Gc 22.17 kJ/m², projectile 50 × 100 mm same steel. Plane strain, 2-D, outline mesh (unstructured), 160 µs. Scenes: `docs/fracture-benchmarks/kalthoff-winkler-h*.json`; angle from `crack_angle.py` (fully failed cells beyond 4 mm of each notch tip, final frame). Cohesive length E·Gc/σ² ≈ 1.4 mm.

Run with `ImpactCheck run <scene> --out <dir> --vtk`, isolated release build of main 8e826ec, M4 Air.

| Mesh | Wall time | Cracks | Angle from notch axis (far point / median) | Crack reach | Fracture energy | Energy drift |
|---|---|---|---|---|---|---|
| 3 mm | 18 s | **none** (damage starts at the tips, then arrests) | — | — | 32 J/m | <0.01% |
| 2 mm | 59 s | **none** | — | — | 40 J/m | <0.01% |
| 1.5 mm | 168 s | both notches, symmetric | 67° / 65° | 31–34 mm | 1621 J/m | 0.02% |
| 1 mm | 814 s | both notches, symmetric, a piece detaches | 67–69° / 64–66° | 80–81 mm | 4433 J/m | 0.02% |

### Labels

- **VERIFIED (run and measured):** once the mesh resolves the cohesive length (1.5 mm and finer), crack direction matches the experiment (65–69° against about 70°) and does not change with refinement. Left and right cracks agree within 2°. Energy is conserved to 0.02%. Nothing crashed.
- **VERIFIED, and it is a quietly wrong answer:** at 3 mm and 2 mm the plate simply does not crack. The run finishes normally with no warning. Mesh size, not physics, decides whether the plate breaks.
- **VERIFIED, not converged:** crack speed. At 160 µs the crack has run 33 mm on the 1.5 mm mesh and 80 mm on the 1 mm mesh. Timing and crack length are not trustworthy yet.
- **INFERRED:** fracture energy at 1 mm is about 25% above Gc times the straight crack reach, consistent with the known edge-path zigzag.
- **HYPOTHESIS:** the coarse-mesh arrest is because the cohesive zone (≈1.4 mm here) is smaller than an element. A mesh-size warning tied to E·Gc/σ² would catch it; not built.

## Recommendation

1. Add a pre-run advisory (display only): when the element size exceeds the material's cohesive length, say cracking is not resolved. This is the cheapest fix for the quiet failure and touches no physics.
2. Add Kalthoff-Winkler (1.5 mm, about 3 minutes) as a reported benchmark, and finish F1 and F4 from the record.
3. Crack speed convergence needs a 0.75 mm run (about 30–40 minutes); worth doing once, unattended only with Joseph's say-so.

## Follow-up: crack length converges at 1 mm (2026-12-04)

Reran 1.5 and 1 mm and added 0.75 mm (`kalthoff-winkler-h075.json`, 27 min). VERIFIED:

| Mesh | Fracture energy | Crack reach at 160 µs | Note |
|---|---|---|---|
| 1.5 mm | 1621 J/m | 31 mm | crack stops a third of the way |
| 1 mm | 4433 J/m | 80 mm | runs to the plate edge |
| 0.75 mm | 4427 J/m | 81 mm | runs to the plate edge |

The apparent crack-speed non-convergence was the 1.5 mm crack arresting, not a speed error: 1 mm and 0.75 mm agree within 0.2% in fracture energy and 1 mm in reach, and both cracks reach the right edge (75 mm ÷ cos 23° ≈ 81 mm). Average speed between frames at 40.6 µs and 80 µs is about 1300 m/s (1 mm) and 1500 m/s (0.75 mm), roughly 0.45–0.5 of the Rayleigh speed. INFERRED only: the saved frames are 20–40 µs apart, too coarse to measure speed properly; finer frame sampling would be needed before quoting it.

So results converge once triangles are about 0.7 × the cohesive length or smaller. 1.07× cracks but quietly stops early.

## Unresolved-cracking note

Display only. A body with fracture on gets an advisory note when its nominal triangle edge exceeds 0.75 × the cohesive length E·Gc/σ² (between the converged 0.71× and the arrested 1.07×). Never blocking. Checked by `ImpactCheck --fracture-advisory` (also in the default suite). The legacy illustrative settings (strength 3% of E, 7 J/m²) give a cohesive length of about 7.8 mm at E = 1 MPa, so the standard 9 mm mesh now shows the note. That matches the existing gate, which already calls that mesh qualitative only.

## F4: slow three-point bend, first crack load (2026-12-04)

Scene `docs/fracture-benchmarks/f4-slow-three-point-bend.json`: unnotched bar 300 × 25 mm (x4 mesh, about 11 rows), E 10 MPa, ν 0, strength 0.1 MPa, Gc 5 J/m² (cohesive length 5 mm, mesh 0.45×), round fixed rollers 260 mm apart, a gripped pusher (20 mm wide) descending at 4 mm/s, no gravity. 9.1 million steps, 14 min on the M4.

Beam theory: P = 2σd²/(3L) = 160 N/m for a point load, about 167 N/m allowing for the 20 mm pusher width. First cohesive insertion at 1.215 s, on the tensile bottom face. Roller reaction there is 164–178 N/m (frames 1.213–1.215 s); the mean over ±50 ms is about 170 N/m. That is **within about 2–6% of the corrected theory and 6–11% of the point-load formula**.

Labels: the load at first crack is VERIFIED within the 10% criterion when compared with the width-corrected theory. Both the method and the margin are INFERRED, not a clean gate. The bar still oscillates about ±15% in reaction (4 mm/s gives only about 20 bending periods), and frames are 16 ms apart. A cleaner gate needs a slower or damped load and grip force written to the run outputs. The run is too slow for the 5-minute gate budget.

## F1: energy with fracture, supports and gravity (2026-12-04)

Scene `docs/fracture-benchmarks/f1-bend-gravity-fracture.json`: the shipped three-point-bend lab example (bar on fixed rollers, gravity, falling weight), with fracture on (strength 10 kPa, 0.5 J/m²), 50 ms, 190k steps, 41 s. The bar cracks (first failed face 12.9 ms), a piece detaches at 20.5 ms, and the fragments touch.

The denominator was set before the run: starting energy plus the largest gravitational release, 1.106 J/m. The largest ledger drift over 101 frames is 0.00098 J/m, or **0.089%**, against the 0.5% target. VERIFIED (one fixture). Not done: the matched uncracked control and a negative control (record 27.7).

## SENB: notched beam peak load against fracture mechanics (2026-12-04, reported, not gated)

Scene `docs/fracture-benchmarks/senb-notched-beam.json`. Outline beam 260 × 60 mm, 1 mm wide slot to a/W = 0.5, rollers 240 mm apart, a gripped 10 mm pusher descending at 2.5 mm/s, no gravity. E 10 MPa, ν 0, strength 0.1 MPa, Gc 3 J/m², so the cohesive length is 3 mm and W is 20 times it. Mesh 2 mm (0.67×). 8.9 million steps, 82 min at normal priority, started detached from Terminal. Finished normally with no crash.

Reference (LEFM, ASTM E399 geometry factor 2.66, K = √(E·Gc) = 5477 Pa√m): P = K·W^1.5/(S·f) = **126 N/m**.

Result: first cohesive damage at the notch tip at 329 ms. Roller reaction rose to a peak of **about 182–190 N/m** at about 0.50–0.52 s. Then the crack ran (fracture energy went from 0.007 to 0.044 J/m within 40 ms) and the load fell to about 90 N/m. At the end, 0.052 J/m had been spent, about 17 mm of crack across the 30 mm ligament.

Labels:
- VERIFIED: the sequence is right (damage at the notch tip, peak, unstable drop). The run is stable and finishes.
- VERIFIED: the peak is about **1.45–1.5 × LEFM**.
- INFERRED: the excess is the expected size effect of a cohesive crack when the beam is only 20 cohesive lengths deep. LEFM is the limit for very large beams, and published cohesive and size-effect results give peaks well above LEFM at this size. Not tested here: a size series (W = 2× and 4×), which would show the ratio falling toward 1. Each doubling costs about 4–8× the run time.
- Caution: the 19 contact frames are 30–40 ms apart, and the reaction oscillates about ±10%, so the peak value is uncertain by about that much.

For a user: the peak load of a small notched part is not the material's toughness. Reading it as LEFM toughness would overestimate toughness K by about 1.5× (K scales with P), or the fracture energy Gc by about 2.2× (Gc scales with K²). This is a modelling limit, not a solver error; the cracking note does not cover it.
