# Nonlocal damage trial (2026-12-06): built, measured, left OFF

Follows SOFTENING_TRIAL.md. Approved by Joseph 2026-12-06 (torn metal loses strength as it tears). The next step from REPORT.md 3.2: average each element's damage increment over a fixed radius ℓ, then put the softening trial on top. Built, measured, and switched off in the app because the gates failed. The code stays as a check-only switch:

    ImpactCheck --tearing-mesh-trend [copper|tank] [soften] nonlocal[=mm] [gate|gate=stress] [oneface]

## What it does
After every element of a body is updated in a step, each element's damage increment is replaced by the weighted mean of its neighbours' increments: bell weight (1 − r²/ℓ²)² × element area (Bažant and Jirásek 2002), r between triangle centres in the unstrained shape. Neighbours are elements of the same material reached through faces that are still joined, without leaving the radius, so damage does not cross a crack or reach a loose piece. Damage never goes down. With softening on, onset is read from the averaged damage at the start of the step. Code: `Sources/ImpactPhysics/NonlocalDamage.swift`.

Gate variants (check-only):
- none: every element takes the average.
- `gate`: an element takes it only in a step where its own increment is positive (it flows outside strong compression).
- `gate=stress`: only while its own stress is not strong compression (triaxiality above −1/3).

## Verified (headless, MacBook Air)
- New point test 1c in `--ductile-tearing`: a uniform field is unchanged; a straight-line field is kept to 2% of the radius; one damaged element spreads 2.98 mm vs 3.00 mm on 1 mm and 0.5 mm meshes (same physical reach, inside ℓ = 3 mm); nothing crosses a cut. `--ductile-tearing quick` passes.
- Feature off (the default): copper x4/x5/x6/x7 tearing energy 766.0 / 927.8 / 1212.2 / 1012.7 J/m, identical to main and PR 95.

## Gates failed
Copper tearing energy change per refinement step x4→x5→x6→x7. PR 95 (target to beat): +21 / +31 / −16%. "Large" = pieces ≥ 5% of the plate, so 1 large means the ball did not go through.

| variant | ℓ mm | x4→x5 | x5→x6 | x6→x7 | large pieces x4..x7 | failure |
|---|---|---|---|---|---|---|
| nonlocal | 2 | +50% | +13% | — | 3/3/2/– | x7 CRASH: cohesive face collapsed |
| nonlocal | 3 | +25% | +21% | — | 2/3/2/– | x7 CRASH |
| nonlocal | 4 | +15% | — | — | 2/2/–/– | x6, x7 CRASH |
| soften + nonlocal | 2 | +6% | — | — | 2/3/–/– | x6, x7 CRASH |
| soften + nonlocal | 3 | +4% | — | — | 2/3/–/– | x6, x7 CRASH |
| soften + nonlocal | 4 | −1% | — | — | 2/2/–/– | x6, x7 CRASH |
| nonlocal + oneface | 3 | +55% | — | — | 2/3/–/– | x6, x7 CRASH |
| soften + oneface + nonlocal | 3 | +8% | — | — | 2/3/–/– | x6, x7 CRASH |
| nonlocal, gate | 2 | +76% | −79% | — | 1/1/1/– | x6, x7 CRASH |
| nonlocal, gate | 3 | +97% | −64% | — | 1/1/1/– | x7 CRASH |
| nonlocal, gate | 4 | +56% | −0% | −61% | 1/1/1/1 | no crash, plate never perforated |
| soften + nonlocal, gate | 4 | +45% | −39% | +50% | 1/1/1/1 | no crash, plate never perforated |
| nonlocal, gate=stress | 2 | +11% | −36% | — | 1/1/1/– | x7 CRASH |
| soften + nonlocal, gate=stress | 2 | **+7%** | **+8%** | — | 2/1/1/– | x7 CRASH |
| soften + nonlocal, gate=stress | 3 | +12% | +8% | — | 1/1/1/– | x7 CRASH |

Tank (best copper variant, soften + nonlocal 2 mm + gate=stress), 1.4 / 1.0 / 0.7 mm: all three STOPPED at the 2% energy guard (crash, caught), with hottest elements +1107 / +1512 / +1548 °C. The tearing energy before the stop was 1285 / 1464 / 1734 J/m (+14%, +18%). PR 95 (off) agreed to 2%.

## Crash or quietly wrong
- **Crash (caught):** "a cohesive face collapsed". Almost every nonlocal run stops at x6 or x7. Debug output showed the same few faces each time: on the struck surface at the rim of the ball (x7: face between elements 925/966, 0.38 mm long, at about x 0.7 mm, y −8.3 mm) or right under it (face between elements 1092/1093). The face is inserted, never opens (its opening stays below 10% of the final opening), and then gets crushed along its length by the contact until it is shorter than 15% of its original length, which trips the guard. Averaging moves the first tears into the crushed contact zone, where the local rule never put them.
- **Crash (caught), tank:** the energy guard stopped every run, with hot spots above +1100 °C. This is the same failure the softening trial had at 1.0 mm, now on all three meshes.
- **Quietly wrong (caught only by reading the piece counts):** with either gate, the 500 m/s ball no longer goes through the 8 mm copper plate on any mesh (1 large piece), while every local run perforates it (3 large pieces). The averaging dilutes the peak damage and delays failure a lot. That is the known effect ("ε_f fits made with local models may need re-fitting", REPORT.md 3.2). No run passed the energy closure check while being wrong; the ledger stayed under 0.01% in the copper runs.

## Reading
- The averaging does what it should on its own (test 1c), and on the coarse meshes softening plus gated averaging is the best trend seen so far (+7%, +8%).
- It fails on the finest copper mesh because the first tears move into the crushed contact rim, and the crack-face code cannot survive a closed face being crushed lengthwise. That needs its own fix in the crack-face code (a fallback frame for a closed, crushed face). That is a change to a crash guard, so it needs Joseph's approval before anyone tries it.
- ℓ has to be at least a coarse element (2.25 mm), which is already a quarter of the 8 mm plate. So the copper case cannot have ℓ much smaller than the structure. Finer meshes than x7 would be needed to tell whether a smaller ℓ settles.
- A measured fragment-count trend for a later check now exists: VC-09 ring expansion in `research/validation-cases/CASES.md` (PR 94).

## Recommendation
Keep both softening and nonlocal off in the app (done). Next, if pursued: (1) with Joseph's OK, make a closed cohesive face survive being crushed lengthwise, then re-run the gated, 2 mm, softening variant; (2) the tank's energy-guard stop with softening needs its own diagnosis (hot spots above +1000 °C in a few softened elements).
