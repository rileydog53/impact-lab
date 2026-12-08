# Why brittle breakup followed the mesh: Astra's audit, run (2026-12-08)

Brief: Astra's audit of the averaged-stress cracking rule (granite 65 / 77 pieces at 2.8 / 2 mm; 803 / 1241 with flowing
gas; ice 481 crumbs at one mesh). Run its cheap checks first, fix what is cheap, bring layout-changing options back.

Everything below is a **numerical check of this solver** on GitHub Linux runners (`ImpactCheck --breakup-audit`, Swift
6.2.4, one run per 4-core runner). None of it is checked against real granite or ice. Piece size = diameter of the circle
with the piece's area; "visible" = at least l_c (8.0 mm for granite, 3.2 mm for ice) across; times are 300 µs unless said.

## Short version

- **Check 1 passes; it found the real problem.** Every face that opens is opened by the averaged stress (0 bypasses),
  the weights are normalised (a uniform stress comes back to 1e-15), and they reach the same physical area on every mesh
  (0.9998 of π l_c²/4 far from edges at 2.8, 2 and 1.4 mm). But the trace showed cracks running through a whole
  l_c-wide patch at **one face per time step: about 100 km/s**, roughly 40 times the Rayleigh wave speed that no crack can
  beat. So the breakup depended on the time step: halving it at 2.8 mm took the block from **65 to 109 pieces**.
- **Fix (in this PR, Joseph chose it 2026-12-08):** with averaged-stress cracking, a crack tip may not run faster than the
  body's Rayleigh wave speed (2.5 km/s for the granite; L. B. Freund, *Dynamic Fracture Mechanics*, 1990, ch. 5). A face
  can only open from a node once a tip could have reached its far end. Only bodies with averaged-stress cracking on are
  affected (today: the granite example), so no saved baseline moves.
- **After the fix the time step no longer matters**: 8 pieces (5 visible) and 10 (6) with half the step; was 65 → 109.
  The block now splits into a few large pieces with almost no crumbs on the 2.8 mm mesh.
- **Check 2:** the pocket wall load is exact on every mesh (same 16-node wall, same area, Σ|F| identical to 6 digits, net
  force 1e-17). With the 2.8 mm pressure history forced on the 2 mm mesh the counts still differ, so the remaining drift
  comes from fracture, not from the gas.
- **Not settled yet (honest):** on the 2 mm mesh the block still makes 111 pieces (7 visible) against 8 (5) at 2.8 mm,
  and the wall breaks through later (47 µs against 30). The big pieces agree better than the count (mass-median size 38
  and 33 mm). Astra's stopping test (under 10% change) is **not** passed. A reshuffled 2.7 mm mesh alone gives 24 pieces
  (5 visible), so one mesh realization is noisy by about 3x in raw count; the visible count and median size are steadier.

## Numbers (granite block, uniform gas)

| run | pieces | visible | mass in smaller ones | mass-median size | crack length | wall through |
|---|---|---|---|---|---|---|
| before, 2.8 mm | 65 | 9 | 5.5% | 35.8 mm | 642 mm | 25.5 µs |
| before, 2.8 mm, half time step | 109 | 11 | 14.2% | 35.9 mm | 859 mm | 29.9 µs |
| before, 2.7 mm (reshuffled mesh) | 61 | 7 | 4.9% | 41.3 mm | 493 mm | 34.0 µs |
| before, local rule 2.8 / 2 mm | 42 / 104 | 8 / 7 | 4.3 / 10.1% | 41.4 / 39.2 mm | 461 / 625 mm | 21.4 / 32.8 µs |
| **after, 2.8 mm** | 8 | 5 | 0.07% | 38.0 mm | 269 mm | 29.5 µs |
| **after, 2.8 mm, half time step** | 10 | 6 | 0.18% | 34.8 mm | 298 mm | 32.5 µs |
| **after, 2.7 mm (reshuffled mesh)** | 24 | 5 | 0.98% | 39.9 mm | 309 mm | 28.1 µs |
| **after, 2 mm** | 111 | 7 | 3.8% | 33.2 mm | 604 mm | 47.3 µs |
| after, 1.4 mm | see below | | | | | |

Fixed pressure (2.8 mm history replayed), at 120 µs, after the fix: 2.8 mm 7 pieces (3 visible, median 59.7 mm, through at
29.5 µs); 2 mm 26 (4, 63.0 mm, 52.5 µs). Before the fix: 61 (7, 39.0 mm) and 36 (5, 60.2 mm).

## Ice sheet example (local rule as shipped, and averaged + speed limit), 400 µs

- As shipped (local rule), 2 mm: 481 pieces, 33% of the mass in pieces under 8 mm.
- Averaged + speed limit (l_c 3.2 mm, only 1.6 and 2.3 triangle edges, so not resolved): 245 (2 mm) and 432 (1.4 mm)
  pieces, 25 and 32 at least 3.2 mm across, mass-median 17.9 and 14.5 mm. Fewer crumbs than the local rule, still
  following the mesh. The example stays on the local rule; turning the averaged rule on would need a finer mesh than the
  example can afford.

## Check 3 (seam pull)

See below (runs on the notched granite bar at 1, 0.7 and 0.5 mm).

## Commands

    ImpactCheck --breakup-audit part=weights|load
    ImpactCheck --breakup-audit part=trace mesh=2.8,2 until=40 every=10
    ImpactCheck --breakup-audit part=count mesh=2.8 [dt=0.5] [speed=off] [rule=face]
    ImpactCheck --breakup-audit part=replay mesh=2.8,2 until=120 every=20
    ImpactCheck --breakup-audit part=count example=ice mesh=2,1.4 rule=face,averaged until=400 every=50
    ImpactCheck --breakup-audit part=seam [mesh=1,0.7,0.5] [rule=face,averaged]

## What is left (options for Joseph, not done)

- Astra #4 (spaced crack starts) and #5 (fixed fracture map): change how breakup looks; not built.
- Astra's follow-up (2026-12-08): a fixed population of flaws per block to bring back a realistic spread of sizes near
  the charge. Next prototype, behind a switch, off by default.
- Concrete: the Fine mesh at 6 m/s stops on an energy-books warning 30 µs after first contact (showcase uses x4).
