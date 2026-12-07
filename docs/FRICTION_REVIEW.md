# Friction and contact review: what was checked and fixed (2026-12-06)

An outside model ("Hydrogen") reviewed the contact and friction code from PRs 104 and 116 and listed suspected faults.
Each one was treated as a hypothesis and tried on a tiny scene before anything changed. The scenes live in
`ImpactCheck --friction-review` (`quick` skips the two long runs and is part of the fast PR check; the full set runs on
main). All results below are from a Linux build (Swift 6.1); they are NUMERICAL checks of the books, not physical
validation of any friction value.

| # | Finding | Reproduced? | Crash or quietly wrong | Outcome |
|---|---------|-------------|------------------------|---------|
| 1 | Edge mass next to a held node used an average, so a held corner made its free neighbour look heavy | Yes, small. Heavy slider on a light plate by its clamped edge: friction handed energy back on single steps (−2.5e-5 J/m) and the energy error was 0.044% | Quietly wrong (no blow-up seen) | **Fixed**: effective mass 1/((1−f)²/m_a + f²/m_b). Same scene: no step with negative friction work, energy error 0.0013% |
| 2 | Stick cap counted per contact pair, so 3+ bodies on one node could over-stop it | Not in a three-block pinch of a light strip (no energy gain, worst step −1e-9 J/m) | Neither, as tested | **Backlogged**. Needs three separate parts pressing on the same node, which intact 2D scenes rarely make |
| 3a | Heat put into bodies used a different estimate from the booked friction loss | Measured, small: 8.995 vs 8.982 J/m (0.15%) on a copper-on-steel slide | Quietly wrong (tiny) | **Fixed**: each step's heat now equals that step's booked loss, spread by each contact's share. Run-long heat equals the books |
| 3b | Rigid fixture's temperature swaps two lists each step and loses heat | Not reachable: the app only allows elastic fixtures, and elastic bodies track no temperature | Neither | **Guarded** anyway (one line: fixture temperatures carry over). Heat given to a body that has no temperature (elastic or fixture) is booked but not shown as warming; design limit, noted |
| 3c | Heat around a node split equally by element count, so slivers ran hot | By reading (no gate) | Quietly wrong | **Fixed**: split by heat capacity, so the elements round a node warm equally |
| 4 | On a step where a crack opens, last step's friction forces were dropped from the books | Yes, tiny. Copper tear at 500 m/s: worst single step −0.0064 J/m | Quietly wrong (tiny) | **Fixed**: old forces moved onto the new nodes the same way the integrator moves them. Worst step now −3e-8 J/m |
| 5 | Stick/slip behaviour depends on the time step | Not run; follows from the regularised friction law | Quietly wrong (design limit) | **Backlogged** |
| 6 | No true static sticking: slow creep on a shallow slope | Not run; follows from the same law | Quietly wrong (design limit) | **Backlogged** |
| 7 | Very fine rigid fixture against a coarse light body could make the step unstable | No: foam block (100 kg/m³, 10 MPa, 9 mm mesh) on a 3 mm steel fixture at the finest mesh ran 63,505 steps, energy error 0.14%. App mesh limits cap the fine-to-coarse ratio near 21, under the ~50 needed to go unstable | Would be a crash, but not reachable | **Backlogged** with this note |
| 8 | Tie-break on exact vertex hits breaks left-right symmetry | Not run (the block-stack drift is already logged in CONTACT_FAST_HITS.md) | Quietly wrong (small drift) | **Backlogged** |
| 9 | Gripped nodes counted at their real mass in the stick cap | By reading | Quietly wrong | **Fixed**: gripped nodes count as infinitely heavy, like clamped ones. Grip scene friction loss 0.068 → 0.077 J/m |
| 10 | PR 104 over-count | Already fixed in PR 116 | — | No action |
| 11a | Approach damper (off by default) work not booked | Yes: with the damper on, energy error 6.6% | Quietly wrong (debug setting only) | **Fixed**: damper force booked with friction. Energy error 0.09% |
| 11b | Fast-hit contact stiffness picked from starting speeds only | Not run | Could stop a run early | **Backlogged** |

## What moves

Every scene with friction moves a little, because the stick limit and heat placement changed. Linux, before → after:

- Copper tear 500 m/s: friction loss 427.1 → 420.4 J/m, hottest 526 → 519 K, 20 pieces both, overlap 1.19% both.
- Legacy-replay scenes: all fingerprints change. Larger shifts: enclosure example plastic work +7% (0.810 → 0.868 J/m),
  bending fracture energy +6% (0.347 → 0.367), brittle tile fracture energy −4% (5.62 → 5.40), cascade showcases
  ±0.3%. Metal plate, generated stack, notched beam, chain and panel move under 0.1%.
- Scenes without friction are unchanged (no friction forces, no heat items).

`docs/legacy-replay-baseline.txt` and `tests/regression/baseline.json` must be re-recorded on the Mac after this
change, as in PR 116. They are not changed in this PR.

## Follow-up review (2026-12-07)

Hydrogen's second pass raised one item on this code (the other three are about the gas pocket, PR 127, handled
elsewhere): two held sides touching (for example gripped nodes pushed into a fixture) with the approach damper on.
Both sides count as 1e30 kg, so the damper pushed with about 1e15 N/m. **Reproduced** (`--friction-review prescribed`):
booked loss 6.45e14 J/m in 20 µs, while the energy total still balanced because the grip work matched it. Quietly
wrong, debug setting only. **Fixed**: the damper stays out when both sides are held. The damper is off by default, so
ordinary runs are bit-identical; the `damping` case's numbers are unchanged.
