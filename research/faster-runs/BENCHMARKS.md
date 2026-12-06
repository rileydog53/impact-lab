# Faster runs: force-loop benchmarks (prototype)

Branch `duet/faster-runs-proto`, 2026-12-06. Draft, not for merging as is.

There was no `FASTER_RUNS_PLAN.md` on `main`, so the plan followed here is Joseph's request: (1) time the
per-triangle internal-force loop, (2) tighten it and check the results stay bit-identical, (3) optionally try
splitting one body's triangles across threads.

**These are Linux numbers from a cloud VM. Use them only as a before/after ratio.** The Mac (Apple Silicon,
Apple's `simd`, Apple's libdispatch) is the real build machine and will give different absolute times, and
probably different thread scaling. Rerun `ImpactCheck --faster-runs-bench` there before trusting any of this.

## What was checked, and how

- Numerically checked: every result below is bit-identical before and after. "Bit-identical" means the same
  FNV-1a hash over every body's final positions and velocities and the whole energy ledger, and for three
  scenes also the same `replay_fingerprint` from the headless runner (`ImpactCheck run`).
- Only plausible, not checked: anything about speed on the Mac.
- No physics, material data, UI or saved scene changed. The threaded path is off unless a caller sets
  `Simulation.elementThreads`.

## Machine

- Cloud VM (Firecracker), Ubuntu 24.04.5, kernel 6.18, 4 vCPU "Intel Xeon Processor @ 2.30GHz", 16 GB RAM.
- Swift 6.1.3 release toolchain for Linux (the official `swift:6.1-noble` image from Docker Hub; the
  swift.org download host was blocked by this machine's network policy). `swift build -c release`.
- The VM is noisy: the same run varies by about 5 to 10%. Every timing is the fastest of several repeats,
  and the before/after builds were run interleaved (A, B, C, A, B, C, ...).

## How Impact Lab was built on Linux

Impact Lab's physics imports Apple's `simd`, and a few files use CoreGraphics, CryptoKit and Darwin, so it does
not build on Linux as it stands. `linux/make-linux-tree.sh <git-rev> <dir>` exports a revision into a
throwaway folder and adds a small stand-in `simd` module (`linux/simd.swift`), wraps the Apple-only imports,
stubs the two image checks, drops the SwiftUI app target and writes a Linux `Package.swift`. Nothing in the
repository's real sources was changed for Linux. The stand-in can round differently from Apple's `simd` in
the last bits, which is why Linux runs are only compared with other Linux runs.

## Builds compared

- **A, before**: `main` (14cfe4f) plus the benchmark command only.
- **B, step 1**: A plus the tightened force loop.
- **C, step 3**: B plus the opt-in threaded loop (run single-threaded unless stated).

Benchmark command (added in this branch, reporting only):

    ImpactCheck --faster-runs-bench [STEPS] [REPEATS] [THREADS] [SCENE.json ...]

It switches off the existing two-lane body split so every number is single-threaded, runs up to STEPS steps,
and prints time per step, force-loop time per triangle per step (the solver's own `fem` timer: element
kinematics, stress and force scatter) and the final-state hash.

## Step 1: tightened loop, single thread

20,000 steps of each scene, best of 5 repeats, best of 3 interleaved rounds.

| Scene | Triangles | What it exercises | Before: step / loop per triangle | Step 1: step / loop per triangle | Speedup (step / loop) | Bit-identical |
|---|---|---|---|---|---|---|
| metal-plate-impact | 1,926 | aluminium plate with J2 plasticity, two elastic steel bodies | 161.5 µs / 75.9 ns | 130.1 µs / 59.7 ns | 1.24× / 1.27× | yes |
| generated-stack | 1,848 | five plastic metal plates with heat softening, one elastic striker | 283.0 µs / 144.1 ns | 235.7 µs / 118.4 ns | 1.20× / 1.22× | yes |
| three-point-bend | 3,330 | elastic only, gravity, contact on rollers | 128.5 µs / 26.8 ns | 96.2 µs / 17.2 ns | 1.34× / 1.56× | yes |

Whole runs to the end of each scene (one run each, so the times are rougher): all six example scenes give the
same final hash in A, B, C, and C with 4 threads. Hashes and wall times are in `raw/full-*.txt`.

| Scene | Steps | Before | Step 1 | Same hash |
|---|---|---|---|---|
| metal-plate-impact | 60,220 | 163.9 µs/step | 140.8 µs/step | yes |
| notched-beam-fracture | 39,753 | 21.7 | 19.7 | yes |
| linked-chain | 16,767 | 10.5 | 9.0 | yes |
| generated-stack | 38,062 | 288.3 | 265.2 | yes |
| layered-panel | 16,791 | 33.5 | 24.2 | yes |
| three-point-bend | 389,315 | 133.9 | 102.9 | yes |

Headless runner (`ImpactCheck run`), same `replay_fingerprint` and step count in A, B and C for
metal-plate-impact, notched-beam-fracture and linked-chain (`raw/headless.txt`).

### What step 1 changed (Physics.swift, `assembleElements`)

Same arithmetic in the same order; only how memory is reached changed.

- The element history (`ElementHistory?`) and bulk-viscosity state (`ViscousState?`) are moved out of their
  Optionals into locals for the loop and put back on every exit (a `defer`, so also after a failed element).
  Before, every element went through `history!` / `history?.model(for:)`, which copied the J2 model (and with
  it a reference to its hardening table) and paid copy-on-write and Optional checks per element.
- The J2 model is read in place from a buffer of the body's models instead of being copied out per element,
  so there is no reference counting per element.
- Positions, previous positions, elements, forces and strain are read and written through unsafe buffers.
  Their sizes are checked once per call with `precondition`, not per element.
- `measuresVerticalStrain`, the stepping time and "is heat on" are read once per call, not per element.
- The bulk-viscosity branch no longer copies a whole `Material` (it holds a URL) for the wave speed; it uses
  the element's shear and Lamé numbers already computed, through the same formula as `Material.waveSpeed`.

Where the time goes now: in the elastic scene the loop is down to about 17 ns per triangle, mostly the one
`log(J)`. In the metal scenes most of it is the J2 return map in `J2Plasticity.swift` (three or four
logarithms, `atanh`, `exp`, `cosh`, `sinh` per plastic element). Step 1 did not touch that file's maths.

## Step 3: one body's triangles split across threads (prototype, off by default)

`Simulation.elementThreads` (default 1) and `Simulation.elementThreadMinimum` (default 1,000 triangles).
A body at or above the minimum has its elements cut into one contiguous chunk per thread, run with
`DispatchQueue.concurrentPerform`.

Deterministic and bit-identical to the serial loop for any thread count:

- A node used only by elements of one chunk has its forces added in place by that chunk, in element order,
  exactly as the serial loop does.
- A node used by more than one chunk gets nothing during the parallel part. Its contributions go into that
  chunk's log and are added afterwards by one thread, chunk by chunk, so again in element order from zero.
  `Mesh` gained a small per-node "first and last element that uses it" list for this test.
- Energy terms are kept per element and summed afterwards in element order.

Bit-identical checked: the same hash at 1, 2, 3 and 4 threads on every scene below, and on the six whole runs
with 4 threads.

Scaling, force loop only, best of 3 repeats and 2 rounds, 1,500 steps:

| Scene | Triangles | 1 thread | 2 threads | 3 threads | 4 threads | Best |
|---|---|---|---|---|---|---|
| metal-plate-fine (bench copy, plate refined x6, plastic) | 3,870 | 83.8 ns | 61.3 ns | 50.0 ns | 43.0 ns | 1.95× at 4 |
| deep-bar-large (bench scene, one elastic bar) | 35,736 | 18.4 ns | 13.3 ns | 10.7 ns | 11.2 ns | 1.72× at 3 |
| three-point-bend (3,330-triangle elastic bar) | 3,330 | 17.3 ns | 20.4 ns | 21.4 ns | 20.6 ns | slower |

Whole step: metal-plate-fine 349 → 193 µs/step at 4 threads (1.81×); deep-bar-large 1,012 → 743 µs/step at
3 threads (1.36×); three-point-bend got slower (91 → 103 µs/step) and its whole run with 4 threads took
124 µs/step against 100 single-threaded.

What this says:

- Threads pay off when a body's force loop takes a few hundred microseconds per step: big meshes, or metal
  bodies (each plastic triangle costs 4 to 5 times an elastic one). A 3,000-triangle elastic bar is too
  little work; the threshold should be in work (triangles, doubled for plastic, as the existing two-lane
  split already does), not plain triangles, and higher than 1,000 for elastic bodies.
- On this VM, `concurrentPerform` is slow to start: a separate test gave no speedup at all for four 15 µs
  pieces, 2.3× for four 150 µs pieces and 3.3× for four 1.5 ms pieces. The Mac's libdispatch is likely
  quicker to start, so the Mac crossover may be lower. Not measured.
- **Finding worth checking on the Mac:** the first threaded version got *slower* with more threads on the
  metal scene (84 → 167 ns per triangle at 4 threads). The cause was every thread updating the same
  reference count: each J2 model holds its hardening table in a shared array (and the tearing note as a
  string), and copying the model in the return map touches that count. Giving each chunk its own copy
  (`J2Model.threadPrivateCopy()`) fixed it. The existing two-lane body split can hit the same thing when two
  bodies on different lanes use the same metal profile and so share one table. That is an inference from
  this result, not measured.
- First attempt at the reduction (all three nodal forces and all energy terms per element in a buffer, then one
  pass in element order) was slower than serial: the single-threaded pass over that buffer cost as much as the
  parallel work saved. The owned-node design above keeps that pass to the few shared nodes.

## Files

- `Sources/ImpactPhysics/Physics.swift`: step 1 loop; step 3 threaded loop; `Mesh.nodeElementSpan`.
- `Sources/ImpactPhysics/J2Plasticity.swift`: `threadPrivateCopy()` (step 3 only).
- `Sources/ImpactPhysics/AssemblyPerformance.swift`: `AssemblyWork` gets a `package init()` for the bench.
- `Sources/ImpactCheck/FasterRunsBench.swift`, `main.swift`: the benchmark command.
- `research/faster-runs/scenes/`: bench-only scene copies (larger meshes). Not lab examples.
- `research/faster-runs/linux/`: Linux build scaffolding (not part of the app).
- `research/faster-runs/raw/`: raw outputs and the script that produced them (`run.sh`, paths are the VM's).

## Suggested next steps

1. On the Mac: build this branch with `scripts/build.sh build -c release --product ImpactCheck` and run
   `.build/release/ImpactCheck --faster-runs-bench 20000 5` on `main` and on this branch for the Mac ratio.
2. If step 1 holds up on the Mac, it can go in on its own (it is the second commit; the threaded code is the
   third and can be left out).
3. The J2 return map is now the biggest cost in metal scenes; trimming it without changing results to the bit
   is harder (the transcendental calls are the work). Worth a look separately.
4. Before using step 3 for real: base the threshold on work, share one per-element routine between the
   serial and threaded loops instead of the copied code, and check the existing two-lane split for the shared
   reference-count slowdown.
