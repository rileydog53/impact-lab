# Shape mode check (2026-12-07)

Two scenes, same steel geometry and the same falling steel ball:
- `merged-L.json`: the upright and arm merged into one outline body (what Shape mode produces).
- `separate-pieces.json`: the same two pieces as separate bodies 0.2 mm apart.

What this shows: a merged body behaves as one solid piece (the arm stays attached and bends as a cantilever), while separate pieces only touch (the arm falls and is knocked away). It checks that the merge does what it says in the app. It is not a check of real welds or joints: a merged body has no seam at all.

Run: `ImpactCheck run <scene> --out <dir> --timeout 600` (on the M1 via `il-m1-build <branch> check <scene>`). Results are added below when run.
