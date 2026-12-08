# Gas step speedup, 2026-12-07

Apple M4 MacBook Air, Swift 6.2.4, release, `main` at f7cf405 as the baseline. Reproduce:

    ImpactCheck --phase-profile gasActuator 10000 [--bands N] [--band-min CELLS] [--gas-clock] [--record] [--trace FILE]

(`tankBurst`, `airBumper`, `canBurst` work the same way. `--trace` writes one hash of the gas state per step.)

## Outcome

Two changes ship, both bit-identical:

1. **Breach check** (`checkBreach` and `regions`): it ran on every gas step until the wall opens, used a Set for region
   membership and allocated a small array for every cell. Now plain arrays.
2. **Threaded sweeps:** the x and y sweeps run in 4 line bands on grids of at least 8,000 cells; sums that cross lines
   are added afterwards in line order.

Gas actuator, whole run: **7.50 s to 5.30 s (1.42x)**, median of 3. The breach fix alone gives 6.07 s (1.23x).
Threading alone gives only 1.03x to 1.12x, below the 1.3x bar, because the sweeps were only 23% of the gas time.

**With other apps busy the gain is smaller.** Re-timed with the final build while the Mac was in use (Antigravity and
others running): 7.32 / 8.91 / 8.98 s before against 6.00 / 7.11 / 7.42 s after, **1.21x to 1.25x**. The threads have to
share the cores with whatever else is running, so 1.4x is the idle-Mac figure.

## Where the actuator's gas time went before (one clocked run, 1 band)

Grid 268 x 188 = 50,384 cells; 423 gas substeps; gas parts total 4.72 s of a 7.3 s run.

| Part | Seconds | Share | ns per cell per substep |
|---|---|---|---|
| checks after rebuild (NaN, **breach**, wall torn, totals) | 1.69 | 35.7% | 79 |
| remap, merge groups, bridges (rebuild without geometry) | 0.87 | 18.5% | 41 |
| y sweep | 0.59 | 12.6% | 28 |
| x sweep | 0.51 | 10.7% | 24 |
| buildGeometry | 0.38 | 8.1% | 18 |
| finish and positivity repair | 0.31 | 6.6% | 15 |
| wall coupling (startMacro) | 0.12 | 2.5% | 5 |
| crack flow | 0.11 | 2.2% | 5 |
| flux copy | 0.08 | 1.7% | 4 |
| maxStableDt (in the substep loop) | 0.05 | 1.1% | 2 |
| wall terms in the substep loop, held forces, preparation | <0.02 | <0.5% | |

After the breach fix the "checks" part is 0.39 s (clocked once). Tank burst (129 x 129, 106 substeps, early window) has
the same ordering: checks 33%, rebuild 20%, sweeps 22%.

## Sweep threading (one clocked run each, sweeps including dispatch and join, seconds)

| Grid | 1 band | 2 bands | 4 bands |
|---|---|---|---|
| actuator, 50,384 cells | 1.10 | 0.57 | 0.32 |
| tank, 16,641 cells | 0.101 | 0.053 | 0.032 |
| air bumper, 7,564 cells | 0.019 | 0.011 | 0.008 |

## Whole runs (wall s, median of 3, interleaved)

| Scene | before | breach fix, 1 band | breach fix, 4 bands |
|---|---|---|---|
| gas actuator, 10,000 steps | 7.50 | 6.07 | 5.30 |
| tank burst, 40,000 steps | 5.17 | 5.31 | 5.39 |
| air bumper, 20,000 steps (below the threading threshold) | 0.58 | 0.52 | 0.52 |

The third repeat of the actuator was slower for every build (7.80 / 6.83 / 6.45 s, 1.21x), probably heat on the fanless
Air (a guess; `pmset` logged no warning). Tank burst repeats ranged 4.8 to 6.7 s, so no change there can be claimed
either way; gas is only about 10% of it.

## Bit-identity (verified by run)

Baseline build against the new build (4 bands, threshold 0), a hash of every gas array (rho, mx, my, en, tr,
watchedFlow), outMass/outEnergy/outTracer, the next stable gas step, stored energy, counts, breach and wall-torn times
and the run's dt, compared **after every step**:

| Scene | Steps | Mismatches |
|---|---|---|
| gas actuator | 10,000 | 0 |
| tank burst | 40,000 | 0 |
| air bumper | 20,000 | 0 |
| can burst, whole run (cracks open, crack-face sums used) | 145,360 | 0 |

Final-state hash and replay fingerprint also match in each. Not exercised: the slope fall-back counter (it never fired),
and crack channels (off by default).

## Not measured, and guesses

- After a wall breaches, the breach check no longer runs, so that part of a burst run gains nothing from change 1.
- The app, other machines and long runs were not timed.
- Next candidate (a guess): the rebuild/remap part, now the largest.

## Bend and chain slowdown from PR 198

Reproduced with timers off: before PR 198 against `main`, bend 2.25 s to 2.36 s (+4.7%), chain 0.107 s to 0.114 s
(+6.5%), median of 5 on an idle Mac. **Cause: the contact counters PR 198 added** (candidate and touching pairs,
self-contact hits). A build of `main` with only those removed came back to within about 1% of the old one:

| Best of 12 (s), alternating builds | before PR 198 | main | main without the counters |
|---|---|---|---|
| three-point bend | 2.255 | 2.358 | 2.268 |
| linked chain | 0.1077 | 0.1138 | 0.1091 |

These later rounds ran while the Mac was in use (medians were 10 to 20% above the best), so only the best times are
quoted; an earlier round of 17 agreed less sharply. The counters are removed here, so `--phase-profile` no longer prints
pair or self-hit counts (PROFILE.md's counts table stands as a record). Why a counter outside the node loops costs this
much was not investigated (probably the compiler optimising the loop around it less well: a guess).

With the final build (gas changes plus the counter removal), also on the busy Mac, best of 6: bend 2.45 s against
2.39 s before PR 198 (medians 2.62 and 2.60), chain 0.111 s against 0.111 s. Final-state hash and replay fingerprint
match `main` on bend, chain, copper tear, generated stack and metal-plate impact.
