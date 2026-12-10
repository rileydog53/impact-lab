# Crack-face time step: measurement and a first prototype (J9, 2026-12-10)

Run on a Linux cloud machine (Swift 6.2.4, 4 cores, release build of `ImpactCheck` made with
`research/faster-runs/linux/make-linux-tree.sh`). Wall times are from runs that shared the 4 cores, so read them as
rough; step counts and time steps are exact. These are **numerical** results on this solver, not a check against real
experiments. No granite runs. Nothing in this PR changes a default: with the switch off every run is bit-identical.

Commands:

    ImpactCheck [--sized-self-contact] --crack-step [only=copper,glass,ice] [factors=30,10,3,1] [until=<µs>] [timeout=<s>]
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
- A second, separate cost: a cracking body also reserves room for its own pieces touching (`ownContact`, 8 × its
  largest boundary contact spring). Section 3 shows this reservation is too *small* for the spring it protects, and
  that this, not the crack faces, is what broke the low-factor runs.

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
examples, because contact is next in line (section 3 splits that up).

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

## 3. What the own-contact reservation protects (measured with a local-only build)

These runs used a measurement build that is **not in this PR**: environment scales on the two contact reservations and a
switch that turns off the contact between a body's own pieces. Factor 0 below means "no crack-face reservation"
(only the `2 σ² / G` floor stays, which is what limits the glass).

Step by what is reserved (factor 0):

| Reservation left in | Copper tear | Glass plate | Ice charge |
|---|---|---|---|
| Both contact reservations (today) | 18.6 ns | 5.78 ns | 20.9 ns |
| Own pieces off | 21.6 ns | 6.20 ns | 36.8 ns |
| Other bodies off | 33.4 ns | 7.39 ns | 20.9 ns (no other body) |
| Neither | 53.5 ns (wave step) | 8.34 ns (floor) | 36.8 ns |

So after the crack faces, the copper tear is held by its contact with the steel ball, the glass by the strength floor,
and the ice by its own pieces touching.

**What the own-pieces reservation protects, and why it is too small.** Pieces of one body that touch are pushed apart by
a fixed spring of 120 × E (`trianglePenalty`). The step reserves `8 ×` the body's largest *boundary* contact spring for
it, and boundary springs are 1250 × E per metre of edge, so the reservation is about 10,000 × E × h: roughly a tenth of
the real spring on a 1 mm mesh, less on finer ones. At today's factor 30 the crack-face reservation (about 4 × 30 × E per
corner) happens to be big enough to cover it.

The control that shows it (ice charge, factor 1, contact between its own pieces turned **off**, so pieces pass through
each other and the overlap guard stops the run at 8 µs):

| Step | Pieces at 7.5 µs | Crack faces | Fracture energy | Kinetic energy | Books |
|---|---|---|---|---|---|
| 16.4 ns | 10 | 62 | 0.03183 J/m | 5.91 J/m | 1.2e-5 |
| 6.94 ns | 10 | 62 | 0.03182 J/m | 5.90 J/m | 5.0e-6 |

With that contact off, the crack faces at factor 1 give the same answer at either step. With it on, at 8 µs the 16.4 ns
step already shows 13 pieces and books 9.3e-4, against 5 to 7 pieces and books under 1e-6 at shorter steps, and by
16.8 µs it is the 288-piece crash. **The factor-1 crash and the factor-3 drift came from the pieces' contact running on
too long a step, not from the soft crack faces.** (This replaces the "hidden offset" guess in an earlier version of this
file.)

## 4. Second switch: own-piece contact reservation sized to its spring (off by default)

`CrackFaceStiffness.sizedSelfContact` (check-only, `--sized-self-contact`). When on, a cracking body reserves at least
one full piece-to-piece spring, `max(8 × boundary spring, 120 × E)`, per corner. When off, the expression is today's
exactly. A numerical choice; no source. It makes the step a little *shorter* at factor 30 and lets the crack-face factor
come down without the drift.

Steps with the switch on (today's step in the first row):

| | Copper tear | Glass plate | Ice charge |
|---|---|---|---|
| Today (30, switch off) | 7.30 ns | 3.34 ns | 4.17 ns |
| 30, sized | 6.54 ns | 3.13 ns | 3.83 ns |
| 10, sized | 8.86 ns (1.21x) | 4.36 ns (1.31x) | 5.68 ns (1.36x) |
| 3, sized | 10.5 ns (1.44x) | 4.87 ns (1.46x, floor) | 7.46 ns (1.79x) |
| 1, sized | 11.2 ns (1.54x) | 4.87 ns (floor) | 8.37 ns (2.01x) |

Runs with the switch on (compare with section 2's table, today = factor 30 switch off):

| Run | Steps | First crack | Pieces | Crack faces | Worst books | Fracture energy | Kinetic energy |
|---|---|---|---|---|---|---|---|
| Copper to 100 µs, 30 sized | 15,287 | 34.76 µs | 2 | 42 | 2.0e-5 | 106.6 J/m | 73,590 J/m |
| Copper to 100 µs, 3 sized | 9,491 | 34.67 µs | 2 | 42 | 7.5e-5 | 110.0 J/m (+2.8%) | 73,670 J/m |
| Copper to 100 µs, 1 sized | 8,913 | 34.78 µs | 2 | 42 | 6.7e-5 | 104.8 J/m (-2.1%) | 73,760 J/m |
| Glass to 100 µs, 30 sized | 31,926 | 32.27 µs | 9 | 57 | 2.4e-4 | 0.829 J/m | 20.82 J/m |
| Glass to 100 µs, 3 or 1 sized (same step) | 20,520 | 32.27 µs | 8 | 53 | 6.7e-4 | 0.781 J/m (-7.7%) | 20.44 J/m |
| Ice to 16.8 µs, 30 sized | 4,385 | 2.364 µs | 16 | 622 | 4.3e-7 | 0.297 J/m | 2.28 J/m |
| Ice to 16.8 µs, 3 sized | 2,253 | 2.364 µs | 18 | 638 | 3.0e-6 | 0.308 J/m | 2.23 J/m |
| Ice to 16.8 µs, 1 sized | 2,007 | 2.361 µs | 9 | 621 | 3.6e-6 | 0.286 J/m | 2.29 J/m |
| Ice full 400 µs, 3 sized | 53,631 (1.79x fewer) | 2.364 µs (1.916 MPa) | 397 (-17%) | 4,692 (+9%) | 1.6e-4 | 2.356 J/m (-1.7%) | 31.34 J/m (-10.5%) |
| Ice full 400 µs, 1 sized | 47,772 (2.01x fewer) | 2.361 µs (1.914 MPa) | 470 (-2%) | 5,172 (+20%) | 3.8e-4 | 2.624 J/m (+9.5%) | 34.31 J/m (-2%) |
| Ice full 400 µs, 30 sized (control) | 104,394 | 2.364 µs (1.916 MPa) | 508 | 4,158 | 5.8e-6 | 2.409 J/m | 35.13 J/m |
| Ice full 400 µs, 10 sized | 70,399 (1.36x fewer) | 2.364 µs (1.916 MPa) | 485 | 4,277 | 3.2e-5 | 2.342 J/m | 31.77 J/m |

The 30-sized control changes only the step (8% shorter than today) and already moves the ice totals by 0% to 6%
(508 pieces against 481). So in the healthy ice runs the spread is pieces 397 to 508, crack faces 4,158 to 5,172,
fracture energy 2.34 to 2.62 J/m and kinetic 31.3 to 35.1 J/m: the crumbling is sensitive to the step itself. Today's
factor 10 without the sized reservation (632 pieces) sits outside that spread.
- Factor 1 no longer breaks anything: the ice books stay under 4e-4 over the full 400 µs, against the 2% crash before.
- The ice piece count at 16.8 µs runs from 9 to 23 across healthy runs (same books level), so on its own it is not a
  sign of a wrong run. Earlier in this file factor 3 was called "quietly wrong" partly from its 22 pieces; the books
  error (2.1e-4) was the real sign.
- Crack onset still does not move. Totals after onset move by a few percent in copper and glass and 2% to 20% in the
  ice crumbling, the same size as the spread between healthy ice runs (including the control that only shortens the
  step).
- Speed: 1.5x (copper), 1.5x (glass), 1.8x to 2.0x (ice). The ceiling is lower than section 2 suggested, because the
  pieces' contact now gets the room it needs.

## Crash versus quietly wrong

- **Factor 1, ice, own-piece reservation as today: crash (loud).** Energy appeared from nowhere (kinetic 21 J/m against
  2.3 J/m at today's factor), the sheet shattered into 288 pieces by 16.8 µs, and the solver's own books guard stopped
  the run with its plain message. Cause (section 3): the ice's own pieces pushing into each other on too long a step.
- **Factor 3, ice, own-piece reservation as today: quietly wrong.** No guard trips, but the books error grows 350x
  (2.1e-4 against 5.8e-7). Nothing on screen would say so. Same cause.
- **Factor 10, reservation as today: no failure seen** on the three examples (books at or below 2.4e-3, under the 2%
  guard), but it already leans on the same thin margin: it is safe here because the crack-face reservation still covers
  most of the pieces' spring.
- **With the sized reservation (section 4): no failure seen at any factor down to 1**, including the full 400 µs ice run.
- **Today's default:** no failure, but only because factor 30 covers the pieces' spring by accident. Any change to the
  crack-face stiffness, including Addendum 2's design, has to come with the sized reservation or it will fail the same
  way.
- **Labelling (quiet, not a physics error):** the copper tear's step is reported in the app as set by "contact penalty
  stiffness", because a body that only tears has no crack settings and the explanation code checks for those. It is
  really the tearing crack faces (the step goes from 7.3 to 17.2 ns as the factor drops, with no contact change).
  Fixed on this branch: `TimestepDiagnosis` now takes "can this body crack or tear" from the simulation's own list of
  cracking bodies. Wording only; the step is unchanged (copper still 7.296 ns, now labelled "fracture crack-face
  stiffness on Copper plate"; glass unchanged).

## Recommendation

1. **Keep today's default.** Every option below changes results by a few percent after crack onset, so per the project
   rule it is Joseph's call.
2. **If a faster setting is wanted, use both switches together:** `--sized-self-contact --crack-face-factor 3` (or 1).
   That gives 1.5x (copper, glass) to 1.8x to 2.0x (ice) with books healthy everywhere tested. Do not lower the factor
   without the sized reservation.
3. **Addendum 2's design is no longer clearly worth building for speed.** Its speed comes from shrinking the crack-face
   reservation, and with the pieces' contact properly reserved, factor 1 already gets almost all of what is left
   (ice: 8.37 ns against 8.79 ns with no crack-face reservation at all). Its remaining value would be physics (how an
   opened face unloads and closes), which these runs give no sign is wrong.
4. **Set expectations on speed.** The 40x gate is far out of reach in this solver: after the crack faces, the step is
   held by contact with other bodies (copper), the strength floor 2 σ² / G (glass) and the pieces' own contact (ice). A
   bigger win needs a softer or smarter contact spring, or a time step allowed to grow before the first crack; both are
   core changes for Joseph to decide on.

## Addenda

- Addendum 2 (Joseph's message, an outside-model plan marked "judgment, unchecked") arrived mid-run. Its points 1 and 2
  (insert on the softening branch at the pre-split traction, opening 2 G / t0 so the energy is exact) are what the code
  already does. Its points 3 and 4 (cap the unloading and closing stiffness at about 3 E' / h and size the step from
  that cap, not from the starting stiffness; cohesive work in the books) were the planned next step. Section 3 showed
  that the books broke at low factors because of the pieces' contact, not the crack-face law, so the cheaper fix in
  section 4 gets nearly the same step. Not built; see the recommendation. Its two holds stand: no silent crack-strength cap on coarse meshes, no randomized Delaunay meshes.
- No "Addendum 1" from Astra reached this thread.
