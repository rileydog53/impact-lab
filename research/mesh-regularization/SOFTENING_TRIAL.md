# Damage softening trial (2026-12-06): built, measured, left OFF

Approved by Joseph 2026-12-06: torn metal should lose strength as it tears. Built, measured, and switched off in the app because the gates failed. The code stays as a check-only switch (`ImpactCheck --tearing-mesh-trend [copper|tank] soften[=w] [oneface]`).

## What it does
After Johnson-Cook damage reaches 1, a triangle softens over a one-element crack band. The opening is u = h × plastic strain after onset, counted only under tension. The stiffness loss is w = u / u_f with u_f = 2 G_f / σ_onset (crack band, Bažant and Oh 1983). Shear and tensile pressure scale by (1 − w). Pressure in compression is never reduced. A squeezed band regains its shear smoothly over 1% volume strain (crack closure), with the matching pressure term, so the energy still closes. When w reaches the opening value (0.5), the faces open with what the softened triangle carried and give up the rest, G_f (1 − w)².

## Verified (headless, MacBook Air)
- Point test (new 1b in `--ductile-tearing`): identical before onset; work of stress vs elastic + stored + heat 0.007%; band work 4.7 vs 4.2 MJ/m³ expected; a squeezed torn element pushes back exactly like an intact one.
- With the switch off (the default), results are bit-identical to main. Copper x4/x5/x7: 766.0/927.8/1012.7 J/m. Tank: 1761.6/1731.8/1689.4 J/m. The same quick checks as the fast PR set all pass, plus heat-softening, legacy-replay, showcases, real-lab-examples and vessel-burst.

## Gates failed (with the switch on)
Copper tearing energy, change per refinement step x4→x5→x6→x7. PR 95: +21 / +31 / −16%.
| softening to w | x4→x5 | x5→x6 | x6→x7 | crash? |
|---|---|---|---|---|
| 0.3 | +59% | +16% | −17% | no |
| 0.5 | +62% | +2% | −33% | no |
| 0.65 | +44% | −17% | −30% | no |
| 0.8, 0.9, 0.95, 0.98 | | | | x7 crashed: a cohesive face collapsed |
- Without crack closure, every w crashed at x5 (crushed torn triangles).
- Slivers go up (x5: 28 vs 19) and the hottest element gets hotter (x5: +272 vs +173 °C).
- First tear still falls by 9-24% per step: onset is still local.
- Tank, w = 0.5: the 1.0 mm run STOPPED at the 2% energy guard, with +1651 °C, a quietly-wrong hot spot caught by the guard. The 1.4 and 0.7 mm runs disagree by 29%. PR 95 (off) agreed to 2%.
- One face per torn triangle, retried with softening (w = 0.5): x7 still crashes (cohesive face collapsed). Not adopted.

## Reading
Softening alone does not fix the mesh dependence, because onset stays local. The report's next step is nonlocal averaging of the damage driver (REPORT.md 3.2), about 200-300 lines. That is the recommendation if the trial is pursued.

## Follow-up (2026-12-07): the finest-mesh crash fixed; softening re-checked
Thread "Fix torn metal losing strength". Runs are headless Linux release builds of `ImpactCheck` (cloud, Swift 6.1 in Docker, `research/faster-runs/linux/make-linux-tree.sh`), on main at 15fb22b plus this change. Linux and Mac results can differ in the last digits (the off copper energies here are 716 / 981 / 1337 / 1038 J/m against the Mac's 722.5 / 988.8 / 1331.7 / 973.1); Mac CI is the reference.

No outside-review notes on this feature were found in the repo, the open PRs or the project files, so the diagnosis below is this thread's own.

### What crashed
With the app's switch (softening, local onset, w = 0.5) the x7 copper run stopped at 8 µs with "A cohesive face collapsed". Debug output: the face between elements 926/927, just under the ball (x 0.4 mm, y −6.8 mm), was **fully opened** (gap 0.38 mm against a final opening of 0.057 mm), and both of its sides were then crushed lengthwise to 15% of their length (a torn-off sliver squashed between the ball and the plate). PR 118's narrowing covered only closed faces, so the guard stopped the run.

### The fix (`MaterialFracture.accumulate`)
A fully opened face with `pairedClosure` false (how every run calls it) carries no traction and no stored energy: past the final opening the law's secant and stored energy are zero and closure is left to body contact. Its frame therefore cannot put a wrong force anywhere. Such a face is now counted as an open crack and skipped when its frame is squashed, instead of stopping the run. Every face that still carries force keeps every earlier condition, and squashed triangles are still caught by the element guards. Runs that never reach this line are unchanged: feature-off copper x4..x7 give the same printed results as before the change.

### Results, copper plate, 500 m/s steel ball (softening on, as the app switch)
| mesh | tearing energy J/m | pieces large / 1-5% / slivers | ball through | hottest | ledger |
|---|---|---|---|---|---|
| x4 | 543.5 | 2 / 2 / 7 | yes | +169 °C | 0.003% |
| x5 | 981.5 | 3 / 0 / 25 | yes | +312 °C | 0.002% |
| x6 | 935.9 | 2 / 4 / 31 | yes | +181 °C | 0.001% |
| x7 | 712.8 (was a crash) | 3 / 0 / 23 | yes | +257 °C | 0.006% |

Trend x4→x5→x6→x7: +81% / −5% / −24%. Feature off on the same build: 716 / 981 / 1337 / 1038 J/m, +37% / +36% / −22%. So softening is better on the middle step, about the same on the last, worse on the first (coarsest) step. Over the three finer meshes the spread is about the same (713-982 vs 981-1337). It is **not** settled with mesh in either case. One-face-per-tear on top changes little (515 / 1047 / 951 / 752, ball through on all).

### Tank (1045 steel, gas ramp), one mesh per process (`sizes=`)
| mesh | softening on | feature off |
|---|---|---|
| 1.4 mm | runs to the end, 412 J/m, +119 °C | runs to the end, 524 J/m, +122 °C |
| 1.0 mm | STOPPED at the 2% energy guard, hot spot +1728 °C | STOPPED at the 2% energy guard, hot spot +1942 °C |
| 0.7 mm | no failure up to the cloud time limit (320 µs), +177 °C | see PR |

The 1.0 mm tank stop happens **with the feature off** on today's main, so it is not caused by softening. It is a new main problem (PR 114 had the off tank running on all three meshes); the default tank example (`--vessel-burst`) still passes on this build. Needs its own diagnosis; flagged, not fixed here.

### Nonlocal averaging (check-only), why it dents
Reproduced: soften + nonlocal 2 mm + gate=stress does not get through on any mesh here (x4 too), and the first tear moves from 4-6 µs to 10-24 µs. The averaging spreads the narrow shear band's damage over a 2 mm disc where most neighbours add nothing, so onset is badly delayed and the plate bulges round the ball (quietly wrong). Tried an "over-nonlocal" mix (m = 2, Vermeer and Brinkgreve 1994): worse (first tear 19-31 µs, still not through), so not kept. Averaging stays off and check-only. Using it would need the failure strains refitted for a nonlocal model, and ℓ = 2 mm is already a quarter of the plate.

### Gates
Ball through on every copper mesh: **yes**. No crash on copper: **yes**. Energy closes: **yes** (≤ 0.006%). Feature off unchanged: **yes**. Copper converges better than off: **mixed** (see trend). Tank: no worse than off; the 1.0 mm stop is main's, not this feature's.

### On by default (Joseph, 2026-12-07)
Joseph chose to turn damage softening on by default. A scene without the key now has it on; `false` turns it off (the editor writes `false` when unticked). It only acts where ductile tearing is on. Checked on Linux, old build vs new: `--legacy-replay` records identical for all 11 scenes, `--showcases` and `--lab-examples` output identical, so the saved replay baseline does not move. The regression suite's 14 experiments have no tearing, so `tests/regression/baseline.json` is not expected to move (not run here: that target is macOS-only; CI runs it). `--ductile-tearing` (full, copper x4/x5/x7 now with softening) and `--vessel-burst quick` pass. The trend tool's "off" rows now set softening off explicitly.
