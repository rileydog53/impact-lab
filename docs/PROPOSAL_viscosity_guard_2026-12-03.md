# Proposal (not implemented): make the bulk-viscosity guard step-size aware

Written 2026-12-03 from the speed sweep (`SPEED_SWEEP_2026-12-03.md`). **This is a solver change and needs Joseph's Merge. Nothing here is built.**

Problem: most failures above 150 m/s are "Artificial bulk viscosity needs a shorter step here". The guard stops a run when the viscous term needs a step more than about a fifth shorter than the one the run started with. Because the step is fixed at the start, the same scene stops at 150 and 300 m/s but finishes at 200 m/s (coated steel plate), and laminated glass stops at every speed, 150 included.

Two options, in order of recommendation:
1. **Shrink the step when the viscous term asks for it**, instead of stopping. Cost: runs get slower in those cases, and the step-change must be shown in the run-cost note. Risk: touches the time-stepping core and the replay fingerprints, so every verification gate needs a rerun.
2. **Bound the quadratic coefficient per material** from its sound speed (the existing pre-run warning already estimates this). Cheaper and local, but it quietly weakens shock smoothing in soft layers.

Either way, verify against the speed sweep scenes and the existing gates before any merge.
