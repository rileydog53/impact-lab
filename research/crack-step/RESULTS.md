# Crack-face time step: measurement and a first prototype (J9, 2026-12-10)

Run on a Linux cloud machine (Swift 6.2.4, 4 cores, release build of `ImpactCheck` made with
`research/faster-runs/linux/make-linux-tree.sh`). Wall times are from runs that shared the 4 cores, so read them as
rough; step counts and time steps are exact. These are **numerical** results on this solver, not a check against real
experiments. No granite runs. Nothing in this PR changes a default: with the switch off every run is bit-identical.

Commands:

    ImpactCheck --crack-step [only=copper,glass,ice] [factors=30,10,3,1] [until=<µs>] [timeout=<s>]
    ImpactCheck --realism-audit only=7 --crack-face-factor <N>     (check 7 lives on PR 226, overlaid locally, not in this PR)

## How the crack-face stiffness is chosen today

- Cracking already works by **inserting** a crack face only when the stress on it reaches the strength (extrinsic
  insertion, `MaterialFracture.insert`). Until then the two triangles share their corner nodes; there is no spring.
- When a face opens it gets a cohesive law that starts at the traction it carried (no jump) and gives up exactly the
  fracture energy G over a physical opening of 2 G / strength. Its starting stiffness is
  `k = max(30 × E / h, 2 σ² / G)` (h = smaller neighbouring triangle height), and when it is pushed back shut it pushes
  with `4 k` (`MaterialFracture.swift` lines 322 and 329, `InsertedLaw`).
- **Why runs are slow:** the time step is fixed for the whole run and is sized up front as if *every* face that could ever
  open were already open and being pushed shut (`squaredFrequencyBound`, `cornerStiffness`). So a cracking body pays the
  crack-face price from step one, even before anything cracks.
- **The 30 has no source in the code.** It is a numerical choice. So is the 4 for closing. The `2 σ² / G` floor keeps the
  law's hidden starting offset (σ / k) at no more than a quarter of the real opening; it was left alone.
- A second, separate cost: a cracking body also reserves room for its own pieces touching (`ownContact`, 8 × the contact
  stiffness). That is why the "without crack faces" step below is still 2x to 6x shorter than the wave step. Not changed
  here (the app's own text calls contact "a safety margin, not relaxed to save time").

## 1. What sets the step today (factor 30)

| Example | Step taken | Without crack faces | Wave step (materials alone) | Crack faces cost | Steps due to crack faces |
|---|---|---|---|---|---|
| Copper tear (off-centre copper plate, steel ball 400 m/s, tearing on) | 7.30 ns | 23.7 ns | 53.5 ns | 3.2x | 69% |
| Brittle plate ("First crack, slow motion", glass with a window, ball 8 m/s) | 3.34 ns | 8.71 ns | 50.2 ns | 2.6x | 62% |
| Ice sheet with buried charge (job example, 120 × 30 mm) | 4.17 ns | 22.5 ns | 51.4 ns | 5.4x | 81% |
| Check 7 slit plate, 2 mm mesh | 12.6 ns | (not printed) | | | |

"Steps due to crack faces" = 1 − (step taken / step without crack faces): the share of the run's steps, and so roughly of
its run time, that exists only because of the crack-face reservation. In these three examples the total gap to the wave
step is 7x to 15x, not 100x; the 100x in the audit came from the slit tips and the fine ring, where triangles are small
and thin.

## 2. The switch: crack-face stiffness factor (off by default)

`CrackFaceStiffness.factor` (check-only, `--crack-face-factor N`; nil = today's 30). It changes the 30 in
`k = max(factor × E / h, 2 σ² / G)`. Because the closing stiffness is 4 k and the step is sized from it, a smaller factor
gives a longer step. Results:

Time step by factor (exact, from the solver's own bound):

| Factor | Copper tear | Glass plate | Ice charge | Check 7 slit plate |
|---|---|---|---|---|
| 30 (today) | 7.30 ns | 3.34 ns | 4.17 ns | 12.6 ns |
| 10 | 11.1 ns (1.52x) | 4.97 ns (1.49x) | 7.00 ns (1.68x) | 21.1 ns (1.67x) |
| 3 | 15.0 ns (2.06x) | 5.78 ns (1.73x, the 2σ²/G floor takes over) | 11.6 ns (2.78x) | not run |
| 1 | 17.2 ns (2.36x) | 5.78 ns (floor) | 16.4 ns (3.93x) | 49.7 ns (3.94x, then set by contact) |
| Step without crack faces | 23.7 ns | 8.71 ns | 22.5 ns | |

Even with no crack-face reservation at all, the step can be at most 1.4x to 3.2x longer than at factor 10 in these
examples, because the cracking body's own-contact reservation is next in line.

Runs, switch off (30) against on (10, and 3 and 1 where run). Same scene, same end time.

| Run | Wall time | Steps | First crack | Pieces | Crack faces | Worst energy-books error | Fracture energy | Kinetic energy |
|---|---|---|---|---|---|---|---|---|
| Copper tear to 100 µs, 30 | 12.1 s | 13,707 | 34.65 µs | 2 | 42 | 1.8e-5 | 107.0 J/m | 73,620 J/m |
| Copper tear to 100 µs, 10 | 7.8 s | 9,029 | 34.77 µs | 2 | 42 | 6.3e-5 | 108.3 J/m (+1.2%) | 73,610 J/m |
| Glass plate to 100 µs, 30 | 6.2 s | 29,966 | 32.27 µs | 8 | 56 | 4.6e-4 | 0.846 J/m | 20.75 J/m |
| Glass plate to 100 µs, 10 | 4.2 s | 20,136 | 32.27 µs | 8 | 54 | 2.4e-3 | 0.795 J/m (-6%) | 20.71 J/m |
| Ice charge, full 400 µs, 30 | 687 s | 95,975 | 2.363 µs (pocket 1.915 MPa) | 481 | 4,315 | 9.1e-6 | 2.397 J/m | 35.03 J/m |
| Ice charge, full 400 µs, 10 | 403 s (1.70x faster) | 57,176 | 2.365 µs (pocket 1.917 MPa) | 632 (+31%) | 4,101 (-5%) | 9.2e-5 | 2.569 J/m (+7%) | 37.32 J/m (+6.5%) |
| Ice charge to 16.8 µs, 30 | 7.1 s | 4,031 | 2.363 µs | 15 | 634 | 5.8e-7 | 0.299 J/m | 2.26 J/m |
| Ice charge to 16.8 µs, 10 | 5.9 s | 2,402 | 2.365 µs | 12 | 627 | 1.4e-6 | 0.283 J/m | 2.18 J/m |
| Ice charge to 16.8 µs, 3 | 4.1 s | 1,449 | 2.366 µs | 22 | 676 | 2.1e-4 | 0.352 J/m | 2.54 J/m |
| Ice charge to 16.8 µs, 1 | 6.2 s | 1,025 | 2.361 µs | **288** | **1,409** | **2.0e-2, run stopped** | 1.32 J/m | **21.1 J/m** |

- Crack onset does not move at factor 10 (first crack within 0.1 µs, pocket pressure within 0.1%). That is expected: the
  face opens on the stress before it, and the stiffness only acts after it opens.
- After onset, factor 10 changes the totals by a few percent (fracture energy -6% to +7%). The ice piece count moves
  31%, but the ice crumb count follows the mesh and is very touchy (the example's own note says so), so it is a weak
  signal; the crack-face count moved 5%.
- Wall time per step barely changes, so the speedup is the step-count ratio: 1.5x to 1.7x at factor 10.

Audit check 7 (slit crack onset vs Griffith 2.267 MPa, 2 mm mesh, 102,421 triangles), 1200 s cap each. The three
runs shared the 4 cores with other runs, so simulated time reached per wall second is only roughly comparable:

| Factor | Step | Reached in 1200 s | Remote stress reached | Seam started? |
|---|---|---|---|---|
| 30 (today) | 12.6 ns | 0.90 ms | 0.272 MPa (12% of Griffith) | no |
| 10 | 21.1 ns | 2.10 ms | 1.372 MPa (61%) | no |
| 1 | 49.7 ns | 2.88 ms | 2.154 MPa (95%) | no |

**Check 7 still does not finish within 20 minutes on this machine, switch on or off**, so it gives no Griffith answer
yet. (On PR 226's CI runner today's code reached 2.68 ms and 85% in 1200 s; this machine is slower.) At factor 10 the
whole run needs about 150,000 steps, roughly 40 to 50 minutes here; at factor 1 about 66,000. Factor 1 is not a fair
answer anyway, given the ice result. A longer factor-1 run (1450 s cap) **finished in 978 s**:

| Factor | First seam | Audit's growth measure | vs Griffith 2.267 MPa | Audit verdict |
|---|---|---|---|---|
| 1 | 2.280 MPa at 3.02 ms (+0.6%) | 2.907 MPa (growth reached 6.4 mm at 3.65 ms) | +28% | FAIL (quiet, too hard to crack), tolerance 15% |

Read this with care: factor 1 is the setting that broke the ice run, so this one answer may carry its error. The seam
starting within 0.6% of Griffith is encouraging; the 28% gap in the growth measure could be the soft crack faces, the
coarse process zone (2 elements across), or the solver itself. Telling these apart needs the same check at factor 10 and
30 with a longer cap (about 45 minutes and 2 hours here), for example on the M1 builder.

## Crash versus quietly wrong

- **Factor 1, ice: crash (loud).** Energy appeared from nowhere (kinetic 21 J/m against 2.3 J/m at today's factor), the
  sheet shattered into 288 pieces by 16.8 µs, and the solver's own books guard stopped the run with its plain message.
  Loud, so a user would see it. Likely cause, inferred and not proved: the law starts from a hidden offset of
  traction / k; with a soft k that offset is large, so a face that is pushed back keeps pushing apart until the two
  sides overlap by that offset, which is not energy-consistent.
- **Factor 3, ice: quietly wrong.** No guard trips, but the books error grows 350x (2.1e-4 against 5.8e-7) and the
  piece count at 16.8 µs goes from 15 to 22. Nothing on screen would say so.
- **Factor 10: no failure seen** on the three examples (books stay at or below 2.4e-3, under the 2% guard), with the
  few-percent result changes listed above.
- **Labelling (quiet, not a physics error):** the copper tear's step is reported in the app as set by "contact penalty
  stiffness", because a body that only tears has no crack settings and the explanation code checks for those. It is
  really the tearing crack faces (the step goes from 7.3 to 17.2 ns as the factor drops, with no contact change).
  Fixed on this branch: `TimestepDiagnosis` now takes "can this body crack or tear" from the simulation's own list of
  cracking bodies. Wording only; the step is unchanged (copper still 7.296 ns, now labelled "fracture crack-face
  stiffness on Copper plate"; glass unchanged).

## Recommendation

1. **Keep today's default.** Factor 10 gives 1.5x to 1.7x and leaves crack onset alone, but it changes totals by a few
   percent, so per the project rule it is Joseph's call, not a default. It is safe to try from the command line now.
2. **Do not go below about 10 with the present law.** 3 drifts quietly and 1 breaks loudly.
3. **The bigger win is Addendum 2's design, not a smaller number:** keep the opening law as it is (it already starts at
   the traction before the split and gives up exactly G), give an opened face its own unloading and closing stiffness
   capped near 3 E' / h, and size the step from that cap. That removes the cause of the factor-3 drift instead of
   living with it. Gate it with the addendum's 1D strip test first.
4. **Set expectations on speed.** Even with the crack-face reservation gone completely, these three examples only reach
   the "without crack faces" step: 1.4x to 3.2x more than factor 10, 2.6x to 5.4x more than today. The rest of the gap
   to the wave step (another 2x to 6x) is the cracking body's own-contact reservation. The addendum's 40x gate for a
   notched plate needs that looked at too, or the time step allowed to grow before the first crack (a core change).

## Addenda

- Addendum 2 (Joseph's message, an outside-model plan marked "judgment, unchecked") arrived mid-run. Its points 1 and 2
  (insert on the softening branch at the pre-split traction, opening 2 G / t0 so the energy is exact) are what the code
  already does. Its points 3 and 4 (cap the unloading and closing stiffness at about 3 E' / h and size the step from
  that cap, not from the starting stiffness; cohesive work in the books) are the next step: the factor test above shows
  that simply lowering the shared starting stiffness to 3 breaks the books, so the cap needs its own unloading rule. Not
  built in this hour. Its two holds stand: no silent crack-strength cap on coarse meshes, no randomized Delaunay meshes.
- No "Addendum 1" from Astra reached this thread.
