# Granite block: flowing gas vs uniform gas with cracks spaced by grain size (2026-12-07)

Question: should "Splitting a block with a buried charge" switch to the flowing gas now that averaged-stress cracking
(PR 168, `AveragedCracking`) is in? Decision (Joseph left the call to Duet): **no**. The block stays on the uniform gas,
and averaged-stress cracking ("cracks spaced by grain size") is switched on in the example.

How: `ImpactCheck --averaged-cracking example=block mesh=<m> gas=<uniform|flow> rule=averaged until=<80|300>`, main
528f1a4 (includes PR 180), Linux build (Swift 6.1.3, research/faster-runs/linux kit), crack gas off (the flowing-gas
runs used `"flow": {}` as the example would ship it). Several runs shared a 4-core machine, so times are upper bounds.
All numbers are numerically checked only (energy books); none says which count matches real granite.

## Gates at 80 µs (Joseph's: pieces within 2x between meshes, books within 2%, no crash, 2 mm run under 30 min)

- Flowing gas: 45 pieces (2.8 mm, 515 s), 79 (2 mm, 1322 s), 122 (1.4 mm, 6562 s). Ratios 1.76 and 1.54: pass.
- Uniform gas: 46 (2.8 mm), 58 (2 mm): ratio 1.26.
- Books worst 1.7e-5 (0.002%). No crash, no solver stop, no time limit.
- Counts at 70 µs on flowing gas: 33 (2.8 mm) and 51 (2 mm), same as before PR 180.

## Full 300 µs (what the app plays)

- Uniform gas: 65 pieces (2.8 mm, 10 large), 77 (2 mm, 7 large). Kinetic energy at the end 162 and 164 J/m. Settled
  from about 150 µs. The local rule gave 104 at 2 mm (GRANITE.md).
- Flowing gas: 803 pieces (2.8 mm, 2499 s), 1241 (2 mm, 5444 s). Kinetic energy 3180 and 3249 J/m. Books 5e-5 and 1.7e-4.
  Still within 2x between meshes, but the count rises with every finer mesh (45, 79, 122 at 80 µs) and the pieces are
  4 to 5 triangles each: mostly mesh-sized crumbs.

## Why the flowing gas makes more crumbs

The uniform gas drops the pocket pressure over a guessed 20 µs once a crack reaches the surface (3 to 5 MPa left at
80 µs). The flowing gas must leave through hairline cracks (about 3e-6 kg/m through crack gaps by 80 µs), so the pocket
still holds 43 to 53 MPa at 80 µs and keeps pushing on already-cracked rock until about 200 µs. Which venting is
nearer real granite is not settled here.

## Failures, sorted

- Crashes: none at any mesh or gas.
- Quietly wrong (not caught by the 80 µs gate): late breakup into mesh-sized crumbs on the flowing gas; breach time
  scattered across meshes (65.0, 53.0, 75.3 µs at 2.8, 2, 1.4 mm); the 2 mm flowing run takes about 90 min to 300 µs.
