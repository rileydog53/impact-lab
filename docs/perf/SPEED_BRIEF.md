# Impact Lab speed brief (self-contained, for an outside model)

Written 2026-12-07. Purpose: let a strong model with NO repo access propose ways to make the solver faster.
Everything below is either **measured** (with where it came from), **read from the code** (not timed), or **hypothesis**. They are labelled.
Nothing here was freshly profiled for this brief: no Swift toolchain was available in the cloud session that wrote it (swift.org is blocked; Linux builds go through Docker in CI). All timings are from earlier measured work, listed in section 7.

## 1. What the app is
A desktop physics sandbox (Swift, macOS, SwiftUI front end). The user builds scenes (a ball hitting a plate, a pressure vessel bursting, layered armour-like plates for engineering jobs), presses Run, and watches the result. Bar: "satisfactorily realistic", not research grade. Goal of this audit: make runs feel real-time. The owner has a similar app on an iPhone 16 that runs in real time, so he suspects large wins exist.

Target machines: MacBook Air M4 (16 GB, 10 cores, passively cooled, small disk), an M1 Air (8 GB) as a second builder. Linux CI exists for checks only.

## 2. Solver architecture (read from code)
- **2D plane-strain explicit FEM**, linear triangles (3 nodes, one integration point), lumped (diagonal) mass, explicit central-difference time stepping. Per metre of depth.
- **Materials**: elastic, or J2 plasticity with hardening table (return map uses log, atanh, exp, cosh, sinh per plastic element), heat softening and rate hardening via a per-element temperature, bulk viscosity, optional nonlocal damage averaging.
- **Fracture/tearing**: cohesive seams inserted between triangles during the run (the mesh topology changes mid-run: nodes split, arrays are rebuilt). Ductile tearing on a damage measure. Fragments become separate pieces.
- **Contact**: node-to-edge penalty contact between bodies, with a regularised Coulomb friction (coefficient cached per run) and edge-vs-edge collision search each step. Penalty stiffness is derived from the stiffer side's modulus (about 2500 x E x element size x overlap, i.e. p is roughly 2500 E s d).
- **Gas**: an optional flowing 2D compressible Euler gas on a fixed square grid with cut cells (MUSCL-Hancock + HLLC, small-cell merging, sub-stepping with its own CFL 0.6), coupled to the solid walls (wall pieces push the gas, work booked). Older option: a lumped "pocket" (one pressure number). Gas is off in most scenes.
- **Heat**: illustrative temperature field from plastic dissipation and contact friction; feeds heat softening.
- **Energy books** must close (kinetic, elastic, plastic, fracture, gas, contact loss...). A step that breaks the books fails the run. This matters for any change that alters results.
- **Output**: each accepted step may record replay frames; the UI plays them back. Frame holds per-body copies plus per-element arrays (strain, plastic strain, dissipation, damage, stress, temperature, cracks, pieces).

## 3. Time step (what sets it)
Single global dt for the whole scene: `dt = 0.8 / sqrt(max over all bodies and nodes of (stiffness_node / mass_node))`, where node stiffness = element stiffness bound (area x density x wavespeed^2 x gradient lengths) **plus a contact allowance** (8 x max penalty stiffness of any contact surface touching that node) plus connection springs. Fixed at scene start from the initial mesh (not adaptive), then scaled by a safety factor and by bulk viscosity if on.
Consequences (measured/observed):
- The tiniest, stiffest triangle in any body, or the stiffest contact, pins dt for every body.
- Rubber-on-steel: dt set by the STEEL contact penalty (about 2e-8 s vs 1e-5 s the rubber alone allows, a ~500x gap). A prototype of softer-side penalty cut a 3100 s run to 17 s with key results within 1.1%; **the owner rejected this** (see section 6).
- Standard small metal case: dt about 2.2 µs. Examples run tens of thousands to ~390k steps (three-point bend: 389,315 steps).
- Per-body stable dt across the 13 example scenes differ only ~1-4x, and the limiting body usually holds most triangles (measured 2026-12-06), so subcycling gains only ~5-15% on those; much more on soft body meeting metal.

## 4. Threading model (read from code + measured)
- Two mechanisms: (a) **body lanes**: when a scene has several bodies, whole bodies are assigned to lanes and `drift`+`assemble` run via `DispatchQueue.concurrentPerform`; (b) **intra-body element threading**: a body whose work (triangles, x4 if plastic) is >= 8,000 units splits its triangles into up to 4 contiguous chunks, run with `concurrentPerform`; nodes shared across chunks are summed afterwards in fixed element order, so results are bit-identical at any thread count.
- Everything after force assembly in a step runs on ONE thread: contact search and penalty, friction, fracture insertion/mesh splitting, integration, gas grid, heat, energy ledger, replay recording.
- It is a synchronous fork-join per step (a few microseconds of dispatch cost each); at ~2-10 µs/step-for-small-scenes, dispatch is as costly as the work.
- Measured: 2.4x at 4 threads on a 3,870-triangle plastic plate (M4), none on a 3,330-triangle elastic bar. Joseph's own snapshot below shows CPU ~109%, i.e. practically single-core.

## 5. Data layout (read from code)
Swift structs/classes: `Point` = SIMD2<Double>. Mesh elements are an array of structs (node indices a,b,c, shape-function gradients g0,g1,g2, area). Positions/velocities/forces are `[Point]`. Per-element history for plasticity is an array of `J2History` structs. Everything is **Double (64-bit)**, not Float. Contact uses dictionaries keyed by SIMD2<Int> (`[SIMD2<Int>: ContactLocation]`, `nextNormal`, `fragmentLoads`), rebuilt each step. Fracture changes mesh topology mid-run (array rebuild, `meshVersion` bumps, contact workspaces cleared). The step-1 optimisation already moved the hot loop onto unsafe buffer pointers and removed per-element copies of the J2 model.
No SIMD batching across elements, no structure-of-arrays, no graph colouring, no GPU. 

## 6. Already tried / rejected (do not re-propose)
| Idea | Outcome |
|---|---|
| Tighten element loop (hoisting, raw buffers, no per-element copies) | DONE. 1.2-1.4x whole step, bit-identical |
| Intra-body threading, fixed-order reduction | DONE (section 4) |
| Cache friction coefficient per run (was text-matching every step, ~20% of step) | DONE, bit-identical, 2-2.9x on rubber contact scenes; real-lab suite 3108 s -> 545 s |
| **Softer-side contact stiffness** to raise dt | REJECTED by owner: results moved <= 1.1% but he wants contact left as is |
| **Soft-body subcycling** (per-body dt) | SKIPPED: only ~5-15% on the example scenes |
| Mass scaling of tiny triangles | Not recommended (changes wave speeds) |
| Particle method (MPM) instead of mesh | REJECTED: mesh ~10x faster at equal detail, energy error <0.01% vs 5-9% |
| Thermal expansion, new constitutive laws | Out of scope |
| Anything that fakes physics to look faster | Not wanted. Approximations are fine if labelled |

## 7. Measured numbers
All "measured" = real runs; machine in brackets. Treat Linux numbers as ratios only.

**Per-triangle costs** (research/faster-runs/BENCHMARKS.md; Linux VM, 4 vCPU Xeon, single thread, step-1 loop):
| Scene | Triangles | step before -> after | force loop ns/tri before -> after |
|---|---|---|---|
| metal-plate-impact (Al plate J2, 2 steel bodies) | 1,926 | 161.5 -> 130.1 µs | 75.9 -> 59.7 |
| generated-stack (5 plastic plates, heat softening) | 1,848 | 283.0 -> 235.7 µs | 144.1 -> 118.4 |
| three-point-bend (elastic) | 3,330 | 128.5 -> 96.2 µs | 26.8 -> 17.2 |
Elastic loop is about 17 ns/tri, mostly one log(J). Plastic triangles cost 4-5x an elastic one; the J2 return map dominates metal scenes. Earlier (M1 Air profile, PLAN Card 5): the element loop is ~97% of wall time in metal scenes; contact, step control and output together under 1 s. Per-triangle pre-optimisation numbers: geometry ~151 ns, material update 30-62 ns, scatter 16 ns. NOTE: these profiles predate gas flow, tearing, friction and contact search growth; I have no recent profile for scenes that use those. **Hypothesis: in tearing or gas scenes the single-threaded remainder (contact search, fracture insertion, gas) now matters; nobody has measured it.**

**Whole-step cost incl. contact** (same VM): 140.8 µs/step (metal-plate-impact, 60,220 steps), 21.7 -> 19.7 µs (notched-beam, 39,753 steps), 9.0 (linked chain, 16,767), 265 (generated-stack, 38,062 steps), 24.2 (layered panel, 16,791), 102.9 (three-point bend, 389,315 steps).

**Apple M4 after tightening + threads** (2026-12-06, fingerprints equal): metal-plate-impact 1.40x, generated-stack 1.32x, metal-plate-fine 3.3x (26.7 s -> 8.1 s).

**CI speed-up from the friction cache** (PR 163): real-lab 3108 -> 545 s; three-point bend scene 980 -> 210 s. Slowest remaining check scenes (Linux CI): gas pocket-fills split 506 s, bumper-flow 441 s, gas actuator 310 s. One-body scene wall times are therefore minutes to tens of minutes for the heaviest examples, versus a "real-time" goal.

**The owner's own snapshot (a test on his M4 Air)**: lifetime average **~8.8 ms per step**, **6,190 triangles**, **CPU about 109%** (so barely multicore), **4.6 GB RAM**. Computation: 8.8 ms / 6,190 tris is about **1,400 ns per triangle per step** of total cost, versus ~60-120 ns/tri for the force loop alone. That ~10x gap is the most interesting number here: it means most of the wall time in that run is NOT the plain element loop (hypotheses: contact search/friction, fracture mesh rebuilds, gas grid, heat, replay recording and per-frame copies, memory churn). The 4.6 GB is probably retained replay frames (hypothesis; each frame copies body + several per-element arrays). Unknown which scene or features were on.

Comparison point: an iPhone 16 app does a similar thing in real time. Real-time at say 60 fps with a 2 µs dt means ~8,000 steps per displayed frame, so a sim needs ~40 ns per triangle-step at 6,000 triangles per core just for the elements. Real-time of the actual physical scenes is probably unreachable with this explicit method; "feels live at a lower resolution or with sub-real-time playback" is the realistic target.

## 8. What would count as a win
Ranked by user feel: wall time of the heaviest example scenes and live-ish playback of medium scenes. Constraint classes:
- **A: bit-identical** to now (same arithmetic order).
- **B: tiny-drift** (last-digit/rounding, energy books still close, no change at >= 1e-6 relative).
- **C: changes results** (needs owner approval; say how much the key numbers move).
