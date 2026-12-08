# Phase profile, 2026-12-07 (speed audit)

Solver code from `main` at 240a513, plus reporting-only timers. Apple M4 MacBook Air (10 cores, 4 performance, 16 GB,
no fan, on AC), Swift 6.2.4, `-c release`. App threading (4 element threads for large bodies, body lanes when
eligible; lanes engaged in none of these scenes). Raw lines: [results.txt](results.txt).

Reproduce one run:

    scripts/build.sh build -c release --product ImpactCheck
    ImpactCheck --phase-profile SCENE STEPS [--timed] [--record]

SCENE is a scene JSON or `copperTear`, `tankBurst`, `gasActuator`. STEPS 0 runs to the end.

## What was measured (verified by run)

Each scene ran 3 times in each of three modes, one process at a time, interleaved: **base** (the same harness on the
solver without any timer changes), **off** (this branch, timers off), **on** (timers on). Times are medians.
Timed runs waited for CI jobs on this Mac; no kept run overlapped a build or check (looked once a second). The Desktop test-build
app was open but idle. `pmset -g therm` recorded no thermal or performance warning before or after.

**Results unchanged:** for all nine rows the final-state hash is the same in base, off and on, in every repeat. For the
recorded run the replay fingerprint is also the same (`c0ae7a02a0ad9bb`).

### Cost (base build)

| Scene | Tris | Steps | Simulated | Wall s | Wall s per simulated s | ms/step | ns per tri-step | Repeat spread | CPU |
|---|---|---|---|---|---|---|---|---|---|
| three-point bend (elastic) | 3,330 | 40,000 (window) | 30.8 ms | 2.23 | 72 | 0.056 | 16.7 | 1.8% | 100% |
| metal-plate-fine | 3,870 | 30,000 (window) | 347 µs | 3.45 | 9,900 | 0.115 | 29.7 | 1.1% | 273% |
| linked chain | 216 | 16,767 | 80 ms | 0.108 | 1.35 | 0.0064 | 29.8 | 1.2% | 100% |
| generated stack (6 bodies) | 1,848 | 38,062 | 600 µs | 6.25 | 10,400 | 0.164 | 88.8 | 0.2% | 100% |
| copper tear | 5,586 | 51,558 | 100 µs | 28.5 | 285,000 | 0.552 | 98.8 | 1.1% | 138% |
| tank burst, flowing gas | 2,140 | 40,000 (window) | 65 µs | 4.62 | 71,000 | 0.115 | 53.9 | 1.5% | 263% |
| gas actuator, flowing gas | 6,512 | 10,000 (window) | 41.6 µs | 7.33 | 176,000 | 0.733 | 112.6 | 1.1% | 176% |
| metal-plate impact, no recording | 1,926 | 60,220 | 1 ms | 5.00 | 5,000 | 0.083 | 43.1 | 0.1% | 100% |
| metal-plate impact, recording | 1,926 | 60,220 | 1 ms | 5.05 | 5,050 | 0.084 | 43.5 | 0.1% | 100% |

"Contact-heavy" is the generated stack by body count, but contact turned out to be only 2.5% of it. The copper tear is
the scene that actually exercises contact.

### Timer overhead

| Scene | base s | off s | on s | off vs base | on vs off |
|---|---|---|---|---|---|
| bend | 2.230 | 2.331 | 2.367 | +4.5% | +1.5% |
| plate fine | 3.449 | 3.474 | 3.486 | +0.7% | +0.3% |
| chain | 0.108 | 0.113 | 0.125 | +4.6% | +10.6% |
| stack | 6.250 | 6.265 | 6.327 | +0.2% | +1.0% |
| copper tear | 28.46 | 28.62 | 28.66 | +0.6% | +0.1% |
| tank | 4.617 | 4.659 | 4.682 | +0.9% | +0.5% |
| actuator | 7.334 | 7.319 | 7.363 | -0.2% | +0.6% |
| plate impact | 4.999 | 5.028 | 5.081 | +0.6% | +1.1% |
| plate impact, recording | 5.051 | 5.069 | 5.133 | +0.4% | +1.3% |

The two elastic scenes are about 4.5% slower with timers off than on the base build. That repeats beyond the spread;
the cause was not investigated (likely changed code generation: a guess).

### Exclusive phase shares (timers on, share of wall time)

| Scene | Element forces + join | Drift + links/velocity | Contact between bodies | Self-contact (fragments) | Crack search + cohesive | Crack mesh rebuild | Gas | Heat booking | Replay/trace |
|---|---|---|---|---|---|---|---|---|---|
| bend | 48.7 | 20.2 | 25.9 | 0 | 0 | 0 | 0 | 3.6 | 0.9 |
| plate fine | 80.6 | 8.7 | 6.8 | 0 | 0 | 0 | 0 | 3.2 | 0.4 |
| chain | 31.8 | 32.4 | 25.4 | 0 | 0 | 0 | 0.4 | 4.0 | 1.4 |
| stack | 92.1 | 3.8 | 2.5 | 0 | 0 | 0 | 0 | 1.2 | <0.2 |
| copper tear | 21.9 | 2.9 | 18.8 | **46.0** | 8.3 | <0.2 | 0 | 1.2 | <0.2 |
| tank | 71.0 | 5.3 | 0.3 | 2.7 | 8.3 | 0 | 10.4 | <0.2 | <0.2 |
| actuator | 31.1 | 2.3 | 0.3 | 0 | 0 | 0 | **65.6** | 0.4 | <0.2 |
| plate impact | 88.6 | 6.4 | 3.0 | 0 | 0 | 0 | 0 | 1.3 | 0.2 |
| plate impact, recording | 87.7 | 6.4 | 3.0 | 0 | 0 | 0 | 0 | 1.3 | 1.2 |

Small remainders (energy check, commit, loop overhead) make up the rest. Element-force time includes plastic heating,
which is inside the element loop. Timers sit outside all per-element loops.

### Ordinary step vs unusual step (ms, timers on, one repeat)

| Scene | mean | median | 99th percentile | max |
|---|---|---|---|---|
| copper tear, ordinary (51,424 steps) | 0.56 | 0.42 | 1.52 | 12.3 |
| copper tear, steps that split the mesh (134) | 2.24 | 2.37 | 2.67 | 2.68 |
| gas actuator | 0.74 | 0.25 | 11.9 | 13.5 |
| tank burst | 0.12 | 0.11 | 0.15 | 5.0 |

Splitting steps are about 4x an average step but only 134 of 51,558, about 1% of the wall time. The actuator is spiky:
423 gas substeps are taken in bursts, so a few steps in a hundred cost about 12 ms.

### Counts

| Scene | Triangle-steps | Yielded triangles at end | Body-pair boxes overlapping / touching (summed over steps) | Self-contact hits | Splitting steps / cracked edges | Gas substeps | Frames saved |
|---|---|---|---|---|---|---|---|
| bend | 127.4 M | 0 | 110,588 / 50,653 | 0 | 0 / 0 | 0 | - |
| plate fine | 116.1 M | 2,284 | 18,900 / 10,812 | 0 | 0 / 0 | 0 | - |
| chain | 3.6 M | 0 | 5,980 / 2,879 | 0 | 0 / 0 | 0 | - |
| stack | 70.3 M | 381 | 14,963 / 8,684 | 0 | 0 / 0 | 0 | - |
| copper tear | 288.0 M | 2,058 | 150,747 / 14,262 | 6,858,089 | 134 / 302 | 0 | - |
| tank | 85.6 M | 140 | 0 / 0 | 0 | 0 / 0 | 106 | - |
| actuator | 65.1 M | 16 | 0 / 0 | 0 | 0 / 0 | 423 | - |
| plate impact | 116.0 M | 570 | 13,184 / 7,403 | 0 | 0 / 0 | 0 | 162 (recording) |

Contact "candidates" are counted per body (or fragment surface) pair, not per node and edge.

### Memory

Peak resident size was 10 to 36 MB; footprint still held after the run was 3 to 28 MB. Recording the plate impact
raised held footprint from 4.3 to 28.1 MB (162 frames) and cost about 1% in time.

## What was not measured

- Joseph's own run (8.8 ms/step, 6,190 triangles, CPU 109%, 4.6 GB). The scene is unknown, and nothing here reproduces
  it: the slowest average step was 0.73 ms and headless memory stayed under 40 MB.
- The app itself (drawing, playback, interface updates, memory it keeps). All runs are headless.
- The tank burst after the wall opens (about 0.9 ms, far past the 65 µs window), and the other "window" scenes beyond
  their windows. Shares there can differ a lot, especially once there are fragments.
- Body-lane threading (never engaged), nonlocal damage, gas pockets without flow, other machines.
- Power draw and clock speed. Runs were short, so long-run heat soak on the fanless Air is not covered.

## Guesses (not verified)

- The 4.6 GB is held by the app (drawing and replay-side data), not by the solver or the replay recording measured here.
- The 8.8 ms run was a heavily fragmented or flowing-gas scene: CPU near 100% matches the single-threaded phases.
- The plate impact and stack stay at 100% CPU because each body is below the element-threading threshold (8,000 work
  units). This follows from the code and the CPU reading; thread use was not traced directly.

## Ranked recommendation

Removable wall time is f(1 - 1/s): f is the measured share, s is the speed-up of that part. **f is measured; every s
below is a guess**, to be replaced by a prototype.

| Rank | Target | Where | f | assumed s | removable |
|---|---|---|---|---|---|
| 1 | Self-contact search and response | tearing scenes | 46% | 2 to 4 | 23 to 35% |
| 2 | Flowing gas grid step (currently one thread) | gas-driven scenes | 66% (actuator), 10% (early tank) | 2 to 3 | 33 to 44% / 5 to 7% |
| 3 | Element forces on mid-size metal scenes (thread bodies below the threshold, or batch the arithmetic) | metal impact, stacks | 88 to 92% | 1.3 to 2 | 20 to 46% |
| 4 | Contact between bodies | bend, chain, tear | 19 to 26% | 2 | 10 to 13% |
| - | Replay recording, crack mesh rebuild, heat booking | all | about 1% each (heat up to 4%) | - | not worth it now |

**Decision:** there is no single phase that dominates every kind of scene. For the slowest scene measured (tearing,
285,000 s of wall time per simulated second), start with self-contact. The gas grid is a close second on gas scenes.
Before either, profile the scene behind the 8.8 ms snapshot, since it is 10x slower per step than anything here:
save it from the app and run `ImpactCheck --phase-profile thatfile.json 5000 --timed`.

Correction to the speed brief: real time at a 2 µs step on 6,000 triangles allows about **0.33 ns per triangle-step**,
not 40 ns. Measured costs are 17 to 113 ns, and many scenes use steps of 2 to 20 ns, so real time is far out of reach;
shorter waits are the realistic goal.
