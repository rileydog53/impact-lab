# Shape mode check (2026-12-07)

Two scenes, same steel geometry and the same falling steel ball:
- `merged-L.json`: the upright and arm merged into one outline body (what Shape mode produces).
- `separate-pieces.json`: the same two pieces as separate bodies 0.2 mm apart.

What this shows: a merged body behaves as one solid piece (the arm stays attached), while separate pieces only touch (the arm falls away). The L stands free on the bench, so much of its tip movement is the whole piece tipping, not cantilever bending. It checks that the merge does what it says in the app. It is not a check of real welds or joints: a merged body has no seam at all.

Run: `ImpactCheck run <scene> --out <dir> --timeout 600` (on the M1 via `il-m1-build <branch> check <scene>`). 
## Results (2026-12-07, MacBook Air, build 25bf632; numerical only, not real-world validation)
Both ran to 3 ms; energy total about 274 J/m in each.

| | Merged L | Separate pieces |
|---|---|---|
| Wall time | 7.3-7.5 s | 12.5 s |
| Arm tip at end | 2.3 mm sideways, 4.7 mm down | 1.5 mm sideways, 15.7 mm down, still falling at 6.1 m/s |
| Arm tip peak stress (von Mises) | 200 MPa at 0.51 ms | 236 MPa at 1.78 ms |
| Contacts | ball hits L 0.50 ms; L meets bench 1.05 ms | ball hits arm 0.50 ms; arm meets upright 0.62 ms |

Inside corner of the merged L peaked at 131 MPa (gauge moved into the steel in 1f54968; that value is from a run with an equivalent temporary gauge).

