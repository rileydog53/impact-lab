# Physics checks on Linux runners (2026-12-07)

**What changed.** The headless targets (geometry, solver, ImpactCheck, ImpactRegression) build on Linux straight
from the repo (`linux/simd` stand-in, portable imports, plain SHA-256 when CryptoKit is missing). CI runs the
physics checks on GitHub-hosted Linux (3 shards on a PR, 8 for the full suite). macOS builds the app and every
target, and runs the two checks below that compare against baselines recorded bit for bit on macOS. Every night the
whole suite also runs on GitHub-hosted macOS (4 shards), so anything that passes on Linux but would fail on a Mac
shows up within a day.

**Are the numbers the same?** Not bit for bit. Measured: Linux full run (workflow run 47795527646, commit 0b0637e; all 8 shards finished, the run shows "cancelled" only because its summary step was cancelled afterwards)
against the macOS full run on main (run 47774323867, commit e92c158; main moved only in app files since). Compared
line by line, using the last 40 lines of every check's log as printed in the job log, with run times ignored.

Every check passed on Linux except the two bit-exact baseline comparisons. What differed, and how much:

| Kind | Checks | Size of the difference | Verdict |
|---|---|---|---|
| Identical apart from run times | assembly-replay, bend-rig, bulk-viscosity, fracture-guard, heat-softening, locking, metal-profiles, plate-impact, real-lab ball/hanging/strip, showcases, spall, supports-gravity, taylor-trend, test-machine, workshop-improvements, pocket-fills actuator | none | same |
| Smooth physics, last digits | plasticity (residual -6.6841 vs -6.6845 mm), gas-pocket squeeze/decay (errors 4.0e-15 vs 3.8e-15), air bumper (adiabat error 3.3e-13 vs 3.8e-13), test machine, real-lab bend (sag 2.147 vs 2.138 mm, both vs beam theory 2.597) | 1e-15 to ~0.5% | rounding, ignore |
| Contact settling (stacks resting on benches) | lab-examples, real-lab bench, regression stacks | mean reaction 32.340 vs 32.254 N/m (weight 32.362); bench +0.06% vs -0.10% | rounding amplified by penalty contact chatter; physical criteria pass |
| Fracture patterns (where cracks branch) | gas-pocket block split (57 vs 103 pieces, breach 28.7 vs 32.8 µs), outline-fracture (434 vs 411 pieces), ductile-tearing fine mesh (302 vs 293 torn faces), layered panel (fracture energy 0.408 vs 0.418 J/m), scene-documents notched beam (energy drift 0.018% vs 0.088%) | piece counts 5-80%, energies 1-7% | crack branching is chaotic: a last-digit difference picks a different branch. Same kind of outcome, every criterion passes |
| Gas actuator ram (vessel-burst quick) | kinetic at the end 20.7 vs 44.4 J/m, plastic 18.6 vs 34.1 J/m (released energy identical, 34560 J/m) | 2x on small leftovers | **flagged**: no fracture here, so this sensitivity is worth a look; check still passes |
| Bit-exact baselines | legacy-replay (fingerprints; plastic 1167.5267652097109 vs ...096443), regression drift (relative 1e-6 tolerance; stacks drift ~1e-3) | last digits / ~0.1% | can't pass by design on another maths library; **stay on macOS** |

Likely sources: Apple's `simd` normalises as x·(1/√d) and uses fused multiply-add in matrix-vector products, the
Linux stand-in does x/√d without FMA; and Apple's libm and glibc round `pow`/`exp`/`log` differently in rare cases.
Not chased further: Joseph (2026-12-07) asked for a reality check, rounding-size differences ignored.

**Timing.** Before (main full run 47774323867): four macOS shards queued 39-48 min for a free Mac, then ran
18-31 min, about 70 min from merge to result. After (Linux run 47795527646): 15 min from start to result
(Linux build 3 min, slowest shard 12 min), no queue. PR fast check: 6 min (run 47795541857), macOS build 4 min in
parallel.

**Not checked:** the full logs (only the last 40 lines of each check were compared; artifacts can't be downloaded
from the cloud sandbox), and whether a nightly macOS run on GitHub-hosted runners fits inside the 5-Mac limit
alongside daytime runs (it runs at 09:17 UTC, when little else is queued).
