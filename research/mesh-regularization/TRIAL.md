# Mesh-regularized tearing: what was built and what the numbers show (2026-12-06)

Follows REPORT.md in this folder. Headless runs on the MacBook Air, `ImpactCheck --tearing-mesh-trend` (new mode). One mesh per size, no jitter seeds, so there is no seed spread to compare against.

## What changed in the solver
1. **Tearing energy (report step 3.1).** A torn crack face now gives up a fixed energy per square metre of new crack, G_f, instead of ½ × (traction it happened to carry) × 0.05 mm. G_f is 10 kJ/m² for every metal (placeholder, labelled a guess: above the old rule's ~7.5 kJ/m² at 300 MPa, below fracture toughness), except 7075-T6 at 7.8 kJ/m² (from K_Ic 25 MPa·m½, MatWeb, one source).
2. **Copper heat share 0.9 → 0.6** (middle of 0.5-0.7, Rittel et al. 2012, checked in the paper; research/fragment-heat). Other metals keep 0.9.

## What was tried and rejected
- **One face per failed triangle (report step 3.0).** Copper plate stopped perforating (1 large piece at x4, x6, x7 instead of 3) and the x7 run crashed ("A cohesive face collapsed"). Cause: damage does not soften the metal, so a failed triangle left attached keeps full strength and gets crushed. Same result with the old energy rule, so it is the face rule, not G_f.
- **"Never cut a lone triangle loose"** (gentler variant): same crash at x7, 1-2 large pieces.
- Both need damage-coupled softening (a failed triangle loses its strength) first. That is the recommended next step; it changes the stress law, so it is a bigger change.

## Copper plate, steel ball 500 m/s (x4 2.25 mm → x7 1.29 mm)
| Run | x4 | x5 | x6 | x7 |
|---|---|---|---|---|
| main (old rules, heat 0.9): large / small (<5%) pieces | 2 / 19 | 3 / 21 | not run | 3 / 35 |
| main: hottest element | +255 °C | +277 °C | | **+949 °C** |
| old energy rule, heat 0.6: pieces ≥1% / slivers | 4 / 20 | 3 / 23 | | 3 / 36 |
| old energy rule, heat 0.6: hottest element | +177 °C | +236 °C | | +802 °C |
| **new: pieces ≥1% of plate / slivers <1%** | 3 / 7 | 3 / 19 | 5 / 17 | 3 / 21 |
| **new: tearing energy, J/m** | 766 | 928 | 1212 | 1013 |
| **new: first tear, µs** | 6.2 | 4.3 | 4.2 | 3.6 |
| **new: hottest element** | +177 °C | +173 °C | +183 °C | **+219 °C** |

Sensitivity of the new rule to G_f (pieces ≥1% at x4/x5/x6/x7): 5 kJ/m² 3/3/5/3, 10 kJ/m² 3/3/5/3, 20 kJ/m² 3/3/5/1.

Reading: the count of real pieces (≥1% of the plate) is 3 on three of four meshes for the old and new rules alike. Tearing energy moves +21%, +31%, −16% (not settled to the report's ±10%). First-tear time still falls with refinement (−29%, −4%, −14%): onset is local, as the report predicted. Slivers under 1% still grow with refinement. The +950 °C hot spot at x7 is gone: the old-rule row with heat 0.6 still reached +802 °C, so most of the drop comes from the energy rule (with the old rule a weakly held torn triangle keeps being worked; my reading, not separately measured).

## Steel pressure tank (1045, wall 3.7 mm; mesh 1.4 → 1.0 → 0.7 mm)
| | 1.4 mm | 1.0 mm | 0.7 mm |
|---|---|---|---|
| old: tearing energy J/m | 1473 | 1314 | 1315 |
| **new: tearing energy J/m** | 1762 | 1732 | 1689 (−2%, −2%) |
| old: pieces ≥1% / slivers | 12 / 9 | 15 / 14 | 17 / 9 |
| **new: pieces ≥1% / slivers** | 13 / 12 | 16 / 8 | 16 / 7 |
| first tear µs (same both) | 56.9 | 72.4 | 76.9 |
| breach µs, new | 76.7 | 94.6 | 98.6 (+23%, +4%) |
| hottest element, new | +156 °C | +183 °C | +175 °C |

The tank settles: energy within 2%, pieces ≥1% 16 → 16, breach time +4% on the last step.

## Honest summary
- Numerically checked: energy ledger closes (worst 0.006% copper, <0.001% tank); all quick checks pass.
- Tank: settled by the report's rule on the two finest meshes. Copper: real-piece count stable, tearing energy and onset not yet settled, slivers still mesh dependent.
- Real-world validity is not claimed. G_f is a placeholder for most metals.
