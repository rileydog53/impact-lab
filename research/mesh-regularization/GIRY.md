# Averaged-stress cracking (Giry, Dufour and Mazars 2011): built, measured, left OFF (2026-12-07)

Joseph's ask: "Start Giry". Put the Giry 2011 stress-based nonlocal rule into the app behind a switch, and show
whether the granite piece count stops following the mesh size. Everything below is a numerical check of this solver
on a 4-core Linux cloud machine (Swift 6.1, several runs at once, so run times only compare within this page).
Nothing here is checked against a real granite test.

## Short version

- **It helps, but it does not settle the piece count.** Granite block, ordinary gas, at 70 µs: the default rule gives
  33, 62 and 352 pieces at 2.8, 2 and 1.4 mm; the new rule gives 45, 49 and 109. With flowing gas: 59, 103 and 237
  against 33, 51 (the 1.4 mm run is deferred until the crack-gas fix). So the spread from coarsest to finest mesh shrinks from about 11 times to about
  2.4 times, but the finest mesh still makes about twice the pieces.
- **The time the wall breaks through moves more, not less.** Ordinary gas: 21, 33 and 44 µs with the default rule;
  26, 32 and about 60 µs with the new rule. So on the finest mesh the gas pushes for longer, which is part of why
  crumbs keep coming late in that run.
- **The answer leans hard on the length l_c.** It is set to 8.0 mm from granite's strength and crack resistance
  (Taylor's critical distance; the paper gives no granite value). At half that length the coarse-to-medium jump comes
  back (16 to 40 pieces instead of 45 to 49).
- **The big pieces are the same either way** (3 to 6 pieces of at least 1% of the block in every run), as before: the
  extra pieces are crumbs.
- **Metals: no change, by design.** Metals in the app tear by their own damage rule, never by this stress rule, so the
  switch leaves the aluminium can identical (same pieces, same energies) at every mesh size.
- **Cost:** 3 to 5 times slower than the default rule on these runs (at 70 µs: 211 s against 55 s at 2.8 mm,
  881 s against 167 s at 2 mm, 4431 s against 1563 s at 1.4 mm).
- **Energy books** stay as tight as the default rule's (worst 2.6e-5 against 2.0e-5, both at 1.4 mm).
- The switch ("Cracks spaced by grain size", in the experimental settings) stays **off by default**: it has not passed
  its check.

## What the rule does

The default rule opens a crack face when the stress at that face alone reaches the strength. A smaller triangle sees a
sharper peak near the pocket and at crack tips, so finer meshes crack sooner and more often.

With the switch on, each face is judged on the stress averaged over a fixed distance, using the weights of Giry,
Dufour and Mazars (2011, Int. J. Solids Struct. 48:3431, equations 7 and 9 to 12, sections 2.4.1 and 2.4.3; supplied
PDF): a Gaussian bell of width l_c, squeezed along the directions where the neighbour carries little stress, so a
crack flank or a free edge passes almost nothing on. Averaging stops 1.5 l_c out (the paper's cut-off) and never
crosses an open crack. Code: `Sources/ImpactPhysics/AveragedCracking.swift` and the hook in
`MaterialFracture.insert`.

Differences from the paper, said plainly:
- Giry et al. average the strain that drives a smeared damage model. Impact Lab opens whole crack faces, so here the
  stress itself is averaged and compared with the strength.
- Two rules of this app's own, not in the paper. In one step, no two faces closer than l_c open together (the harder
  pulled wins); and a face may open only where one of its ends is on the outer edge or on a crack already there. Without
  them the smooth averaged stress reached the strength over a whole l_c-wide patch at once and the block shattered at
  20 µs (16 pieces on the coarsest mesh); with the first rule alone nothing cracked, because a lone face inside the
  block cannot separate anything in this mesh.

## The length l_c

The paper's l_c is a material length "correlated with aggregate size" and gives no value for granite. Here l_c is
Taylor's critical distance, L = (1/π)(K_IC/σ_t)² (D. Taylor 2007, *The Theory of Critical Distances*, Elsevier;
Taylor 2008, Eng. Fract. Mech. 75:1696), worked out from the body's own crack settings: K_IC² = E·G/(1 − ν²). For the
granite example (strength 8.6 MPa, Kendrick et al.; K_IC 1.36 MPa√m, Vavro and Soucek; E 50 GPa and ν 0.25 typical
values; all as in `VesselExamples.swift`) that is **l_c = 8.0 mm**. Using Taylor's L as Giry's l_c is this app's
choice, not a published result. Half that length (4.0 mm) changes the answer a lot: see the sensitivity row.

## Numbers

Granite block with a buried charge (`VesselExample.blockSplit`), 2.8 / 2 / 1.4 mm mesh (3083 / 6190 / 12379
triangles). Pieces (large = at least 1% of the block), crack length, worst energy-book error, run time.

Ordinary gas, at 70 µs:
- Default rule: 33 (5 large), 418 mm / 62 (6), 548 mm / 352 (5), 892 mm. Books 2.3e-6 / 3.7e-6 / 2.0e-5.
  Run time to 70 µs 55 / 167 / 1563 s.
- New rule: 45 (4), 564 mm / 49 (3), 509 mm / 109 (3), 687 mm. Books 3.3e-6 / 8.4e-6 / 2.6e-5.
  Run time to 70 µs 211 / 881 / 4431 s.
- At 80 µs (the 1.4 mm new-rule run was cut off at 70 µs by a machine restart): default 35 / 79 / 432, new 46 / 58 / –.
- Wall breaks through: default 21.4 / 32.8 / 44.4 µs; new 25.5 / 32.0 / about 60 µs (pocket pressure first falls
  between 60 and 65 µs).

Flowing gas (main after PR 165), at 70 µs:
- Default rule: 59 (4 large) / 103 (3) / 237 (4). At 80 µs: 84 / 172 / 375.
- New rule: 33 (6) / 51 (1) / deferred (Joseph, 2026-12-07): worth running eventually, but the planned crack-gas fix changes flowing gas and would make it stale soon. At 80 µs: 45 / 79 / –.

Sensitivity, ordinary gas, new rule with l_c halved to 4.0 mm (`lc=0.5`): 16 pieces at 2.8 mm and 40 at 2 mm at 70 µs
(19 and 44 at 80 µs), wall through at 23.3 and 29.2 µs. So with half the length the coarse-to-medium jump is back
(2.5 times, against 1.1 times at 8.0 mm): the answer depends strongly on l_c, and l_c for granite is not pinned down
by any measurement here.

Metal, aluminium can bursting (`VesselExample.canBurst`, to 300 µs, damage softening on as on main):
- 0.7 mm: 11 pieces both ways, every printed number identical to 300 µs.
- 0.5 mm: 9 pieces both ways, every printed number identical to 200 µs (the new-rule run was cut off there by a
  machine restart; the default rule ends at 300 µs with the same 9 pieces).
- 0.35 mm: default rule 6 pieces at 200 µs (cut off by the restart; the new-rule run did not get to start). The code
  skips any body without a finite crack strength, which is every metal here, so no difference is expected.
- (A 1.0 mm setting gives the same 768-triangle mesh as 0.7 mm, because the 1 mm wall and the 96-point outline set the
  triangle size, so it is not a separate row.)

Commands (headless, `ImpactCheck`):

    ImpactCheck --averaged-cracking mesh=2.8,2,1.4 gas=uniform,flow rule=face,averaged until=80 every=5
    ImpactCheck --averaged-cracking mesh=2.8,2 rule=averaged lc=0.5
    ImpactCheck --averaged-cracking example=can mesh=0.7,0.5,0.35 rule=face,averaged until=300 every=50

## What is left

- On the finest mesh the crumbs still pile up near the pocket once the gas has been pushing for a while. A likely
  cause, not yet checked: averaging never crosses a crack, so a chunk already cut loose around the pocket averages only
  over itself, and inside a small chunk the rule falls back towards the local one.
- The breakthrough time now drifts later with finer meshes. Not explained yet.
- The rule only covers brittle cracking. Metal tearing would need the same idea in its own damage rule; the earlier
  bell-weight trial there (NONLOCAL_TRIAL.md) crashed on fine meshes.
