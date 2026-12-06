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

## Follow-up (2026-12-06): crushed closed crack face, approved by Joseph
Joseph approved changing how a crack face that is crushed lengthwise is handled, so the run survives instead of the guard stopping it.

### What changed in the guard (`MaterialFracture.accumulate`)
Before: if both sides of a crack face were shorter than 15% of the face's length (or not finite), the run stopped with "A cohesive face collapsed".
Now that stop is skipped in exactly one case, and every condition below must hold:
- the face has not failed, and both ends' gaps are within half of its final opening (the two sides still hold together);
- the face is not longer than at insertion, and all gaps are finite;
- a direction exists: the face's last measured direction, or, for a face inserted already crushed, its reference direction turned by the left triangle's rigid rotation (2D polar decomposition), taken once.

That face is then measured in that direction, held fixed. The traction is the exact gradient of the stored energy in a fixed frame (the frame-rotation term is dropped because the frame no longer moves), so its stored energy and damage stay in the ledger. When the chord grows back past 15%, the face goes back to the live frame. Every other degenerate face (failed, opened past half, non-finite, inverted left triangle) still stops the run. A run that never reached the guard gives the same result to the last digit. `--tearing-mesh-trend` now prints how many faces were held this way, and an explicit ball-through check: is any of the plate's largest piece still in front of the ball (within a ball radius sideways)?

### Baseline moved
Current main (after PRs 104, 112, 113) with everything off: copper x4..x7 tearing energy 722.5 / 988.8 / 1331.7 / 973.1 J/m, trend +37 / +35 / −27%, ball through on every mesh. This branch with the feature off gives the same numbers to the last digit (bit-identical, checked copper x4..x7 and tank, all three meshes).

### Results (MacBook Air, headless)
| variant | x4→x5 | x5→x6 | x6→x7 | ball through x4..x7 | failure |
|---|---|---|---|---|---|
| off (current main) | +37% | +35% | −27% | yes/yes/yes/yes | none |
| soften + nonlocal 2 mm + gate=stress | +8% | +29% | −38% | yes/**no/no/no** | no crash; one face held at x7; ledger ≤ 0.004% |
| nonlocal 2 mm (plain) | +42% | −5% | — | yes/yes/yes/no | x7 CRASH: a crushed face that was already half open (gap 0.36–0.44 mm of 0.87 mm), so the guard caught it, as intended |

Tank, best variant (1.4 / 1.0 / 0.7 mm): all three runs stopped at the 2% energy guard, with hottest elements +1602 / +1848 / +1552 °C.

### Crash or quietly wrong
- Fixed: the best variant's x7 crash. It now runs to the end with energy closing (0.001%).
- **Quietly wrong (the main finding):** with the best variant the ball does not get through at x5, x6 or x7. The plate bulges about 7 mm and holds, while every run with the feature off goes through. The centre-past-far-face number alone would have hidden this, since the ball's centre still ends 7 mm past the original far face. Only the main-piece-in-front check shows it.
- Crash (caught): the plain variant at x7, on a half-open crushed face, which is outside what was approved. The tank stops at the energy guard (as before).
- **Found in passing (not caused by this branch):** on current main with everything off, the tank stops on every mesh. 1.4 mm stops at the energy guard. 1.0 mm stops with an inverted element. 0.7 mm stops at contact overlap, with a +4179 °C hot spot. PR 108's write-up reported the off tank agreeing to 2% across meshes (not re-checked here). The suspects are PR 104 (speed-dependent contact and friction) and PR 112 (gas venting fixes and the tank example). Needs its own diagnosis.

### Gates
Copper converges better than the baseline: no (better on the first step only). Ball punches through: no (fails at x5–x7, quietly wrong). Tank settles: no. Energy closes in copper: yes. Feature off bit-identical: yes. `--ductile-tearing quick`: passes. **Feature stays OFF.** The guard narrowing stays in, because it changes nothing for runs that never hit the guard and only rescues closed faces.

### Also fixed: frame-rotation force on the wrong edge (from PR 105/108)
When a face's left edge is squashed, the face is measured along its right edge. The frame-rotation force still went on the left edge's nodes, so the force was not the slope of the stored energy. It now goes on the right edge's nodes. Runs that never use this fallback are unchanged to the bit (copper and tank feature-off numbers above were rechecked after the fix: identical).

### Vessel burst (main's full suite), bisected headlessly
`--vessel-burst` passes at PR 95, 100 and 102. It first fails at PR 101 (gas escapes through the real crack opening): "A cohesive face collapsed in Steel tank". From PR 108 on, the right-edge fallback lets the run live past that face, and it then stops at the 2% energy guard. That is the same failure caught by a different guard. The root cause is in PR 101's gas path and is not fixed here. The force fix above does not change it.

### Tank results above are confounded (found later the same day)
The gas thread's PR 114 (f0d7c14, which already contains PRs 104 and 108) restores the tank's gas path. There, `--tearing-mesh-trend tank` with everything off runs to the end on all three meshes: tearing energy 1761.6 / 1731.8 / 1689.4 J/m (−2%, −2%), ledger < 0.001%, hottest element +156 / +183 / +175 °C. Those are the same tearing energies as PR 95. So the tank stops reported above, both off and with the best variant, came from PR 101's gas fault, not from contact (PR 104) or tearing. The best variant's tank gate should be re-run on top of PR 114. It does not change the decision, because the copper ball-through gate already fails.
