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
