# Realism audit, Part A results (checks 1-5)

Run: GitHub Linux runner, Swift 6.2.4, workflow `realism-audit.yml` on PR 220, head 2c3fda1 (main 2026-12-09 22:45Z with the
heat thread's PR 221 merged in). Command: `ImpactCheck --realism-audit only=N`. These are **numerical** results on this solver:
a pass says the solver reproduces the textbook answer, not that a scene matches a real experiment.

| Check | Result | Numbers (coarse / fine) | Tolerance |
|---|---|---|---|
| 1a P wave speed | PASS | 0.31% / 0.20% slow (5838 and 5845 vs 5856 m/s) | 3% |
| 1a P pulse energy, 5 traversals | PASS | worst drift 0.045% / 0.012% | 2% |
| 1b S wave speed | PASS | 0.11% / 0.03% slow (3127 and 3129 vs 3130 m/s) | 3% |
| 1b S pulse energy, 5 traversals | PASS | worst drift 0.013% / 0.003% | 2% |
| 2a first yield in shear = Y/sqrt3 | PASS | 39.84 vs 39.84 MPa | 5% |
| 2b unloading slope = mu | PASS | 43.98 vs 43.98 GPa, no plastic strain while unloading | 5% |
| 2c rate hardening, 1e3 /s vs 1 /s at plastic strain 0.05 | PASS after PR 221; **FAIL before** | before: 1.0057 vs 1.1727 (14% off); after: 1.1724 | 5% |
| 2d heat softening, held 600 K vs 294 K | PASS | 0.7424 vs 0.7424 | 5% |
| 3 adiabatic heating | PASS (heat thread's `--heat-audit`, lines 1a-1f) | rho c dT vs beta x (external work - elastic energy) to 0.000% | its own 0.2% |
| 4 Sod: positivity | PASS | lowest density 0.125, pressure 0.1, no floor clamps | > 0 |
| 4a/4b plateau pressure / velocity | PASS | 0.001% / 0.022% (200 cells); 0.009% / 0.001% (400) | 5% |
| 4c/4d shock / contact position | PASS | 0.14 / 0.12 cells off (200); 0.15 / 0.07 (400) | 2 cells |
| 5a p V^gamma constant | PASS | worst 0.000% (both meshes; chamber squeezed to 66-67% volume, 1.8 bar) | 3% |
| 5b energy change vs grip work | PASS | worst residual 0.002% / 0.001% of the stroke work | 2% |
| 5c chamber gas: -integral p dV vs p V/(gamma-1) rise | PASS (info) | 0.002% / 0.000% | 3% |

## What was found

- **Rate hardening was quietly almost switched off (check 2c, main before PR 221).** At 1000 /s copper flowed at 1.006x its
  slow strength instead of Johnson-Cook's 1.173x. Cause shown by the check's own diagnostics: only 50% of loading steps
  flowed, and the strength factor alternated between 1.00 and 1.19. The rate was read from the previous step, so a step
  that flowed made the next one too strong to flow, and that one reset the rate to zero. A quiet wrong answer, not a crash.
  The heat thread found the same bug independently and fixed it (PR 221: the step solves for its own rate). After the
  fix, 100% of steps flow and the ratio is 1.1724. Scenes with heat softening on were under-hardened before PR 221.
- Everything else passes by a wide margin (largest error 0.31%, the coarse-mesh P wave, which shrinks to 0.20% on the
  finer mesh, the slight slowing expected from a lumped-mass mesh).

## Gaps and caveats (not checked here)

- Check 1 holds every node to the pulse's own direction instead of using periodic sides, so it cannot show sideways
  instabilities. The material is steel-like (one stiffness); softer or near-incompressible materials (rubber) were not run.
- Check 2 drives one material point in exact simple shear (what every triangle of a uniformly sheared patch sees), not a
  two-triangle body through the time step. Expected ratios use the same Johnson-Cook formula the solver implements, so 2c/2d
  test that the solver delivers its own law, not that the law fits copper.
- Check 4 runs the app's gas grid alone, with no walls or cut cells. Walls are covered only by check 5.
- Check 5: the piston is a rubber wall (the air-bumper geometry), not a rigid flat piston. Both p and V come from the gas
  grid, so 5a cannot see a mismatch between the grid's volume and the solid's chamber outline. 5b (energy vs grip work)
  would catch interface work counted twice or lost. Squeeze was slow (Mach about 0.003); fast squeezes were not tested.
- First run of 5b printed FAIL: an error in the audit's own measure (it divided by the grip work done so far, near zero at the
  start), fixed to the table's "share of the stroke work" before any judgement. Not a solver result.

## Checks 6 to 10 (PR 226; Linux runner, same pinned compiler; numerical results, plane strain)

| Check | Result | Numbers | Tolerance |
|---|---|---|---|
| 6 Taylor bar, 30 x 6 mm copper at 227 m/s, 60 us | **INFO, not scored** | x4: length 21.23 mm, foot 14.80 mm; x6: 21.12 mm, foot 13.81 mm (0.53% apart in length). Energy ledger off by 1e-5 of start energy (PASS, 2%). | Reference outline is a figure (Wu et al. 2024, Fig. 28); its numbers could not be read here (publisher blocked from the sandbox, text gives none). The 1D Taylor estimate (16.9 mm) is not a plane-strain number. |
| 7 Slit crack onset vs Griffith | **NOT COMPLETED** (hit the 1200 s cap) | 2 mm mesh, 102,421 elements: remote stress reached 1.935 MPa at 2.68 ms, 85% of the Griffith 2.267 MPa, with no crack seam yet. Nothing to compare. | 15% |
| 8 Brittle ring burst pressure (t/R 0.05) | PASS (one mesh) | 0.35 mm mesh: 4.931 MPa vs thin-wall 4.878 MPa (Lame 4.875), +1.1%; first seam at 4.927 MPa. Finer 0.25 mm mesh: STOP at the 900 s cap (earlier 0.25 mm run, 849 s, gave 4.849 MPa, -0.6%). | 15% |
| 9 Bending breakup curvature wave | **NOT BUILT** | The app cannot start a strip pre-bent or release a grip. | 10% |
| 10 Thickness doubled, bending stiffness | PASS | 7.69 (x4) and 7.76 (x6) vs 8; Timoshenko with the small shear share is 7.83. Each strip within +3.1% to +0.8% of Timoshenko. | 10% |

### What these say

- **No quiet error found in 6, 8, 10.** The ring opens at the textbook pressure to about 1%; thickness scales like h^3 to within the beam theory's own shear correction; the bar upsets with a closed energy ledger and a mesh change of 0.5% in length.
- **Cost finding (crash-adjacent, not a wrong answer): the time step is set by "fracture crack-face stiffness".** In every cracking run the step was 12.6 ns (slit plate, 2 mm mesh) and 0.4 to 0.8 ns (ring, 0.25 to 0.35 mm mesh), about 100x smaller than the wave-crossing step an element of that size would need. That is why check 7 cannot finish on a CI runner (1.5 ms of simulated time in 600 s) and why the finer ring mesh stops. Nothing is wrong in the answers; thin or finely meshed cracking bodies are just very slow. This is worth a speed job (the crack-face stiffness limit may be stricter than needed).
- **Check 7 (Griffith) is not answered.** The plan's tolerance stays untested. The 20-minute run reached 85% of the Griffith stress with no seam started, so no answer either way. A fair test needs the crack-face stiffness limit relaxed or a multi-hour run, not a looser tolerance.

### Differences from the table (plane strain and set-up)

- **6:** full bar, not a symmetry half; plane strain, so not comparable with round-bar Taylor tests; no pass/fail because the published outline is only a figure.
- **7:** central slit drawn as a hole 2 mm wide (a diamond-tipped slot, not a mathematically sharp crack); fixed-grip loading (clamp and grip hold the ends); Griffith with the finite-width secant factor; process zone only 2 elements across on the 2 mm mesh, so the comparison would be loose even if it finished.
- **8:** no radial seam; the ring is uniform, so the mesh picks the first crack; pressure rises about 5 MPa per ms (ring period 37 us), so dynamic overshoot is small but not zero; gauge pressure subtracts 1 atm and assumes the outside is unloaded. Plane strain = axially restrained tube; hoop stress itself is unaffected.
- **10:** the app has no pinned support, so the strips are clamped at one end and moved by a grip at the other (fixed-guided), not three-point bending. Ballistic-limit comparison stays deferred as in the plan.
- **9:** see above; the plan item stays queued until the app can start a body pre-bent or release a grip (a core change that needs Joseph's OK).

Tolerances were not loosened and nothing in the solver was changed.
