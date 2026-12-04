# Particles vs mesh: steel ball into a copper plate (2026-12-04)

**Scene.** A 20 mm steel ball (Library structural steel) hits a free 6 × 60 mm copper plate (Library annealed C11000) head-on at 100 m/s and 300 m/s. 2-D (plane strain), 100 µs of impact. Same material law in both methods. Mesh = the app's FEM solver. Particles = the MPM prototype.

Reproduce: `ImpactCheck --particle-vs-mesh SPEED 100 fem LEVEL|mpm DX_MM|mpmpar DX_MM [frame dir]`. Pictures: `render.py`.

## Short answer

| | Winner | Why |
|---|---|---|
| Speed | **Mesh, by about 10×** for the same look | FEM ×7 does 100 µs in 4 s; particles at similar detail take 14 s (threaded) to 35 s |
| Accuracy | **Mesh** | Energy kept to 0.003%; particles lose 5–9% |
| Look | **Close to a tie** | Both show the same dent, wrap and bend. Neither breaks apart or sparks in this scene |

**Recommendation: keep the mesh solver.** The particle look you liked doesn't come from particles being better here. It comes from three things the demo has and we don't yet: breakup, streaks drawn from stretched material, and heat you can see the whole time. All three can be added on top of the mesh solver, and they're cheaper there.

## 1. Speed (measured, MacBook Air M4)

"Slow-mo factor" = how much slower than reality the run has to play for the computer to keep up live. 100 µs of impact played over 3 seconds is a 30,000× slow-mo.

| Method | Detail | Pieces | 100 µs takes | Slow-mo to play live | Energy error |
|---|---|---:|---:|---:|---:|
| Mesh | coarse (4.5 mm) | 456 triangles | 0.15–0.18 s | 1,500–1,800× | 0.005–0.01% |
| Mesh | ×4 (2.25 mm) | 1,824 | 0.9–1.0 s | 9,000–10,000× | 0.002–0.003% |
| Mesh | ×7 (1.3 mm) | 5,586 | 3.9–4.4 s | 39,000–44,000× | 0.0004–0.003% |
| Particles | 1 mm | 2,704 | 0.5–0.6 s | 5,200–5,900× | 13.5–14.6% |
| Particles | 0.5 mm | 10,784 | 4.0–4.5 s | 40,000–45,000× | 8.8–8.9% |
| Particles, threaded | 0.5 mm | 10,784 | 1.9 s | 19,000× | 8.8–8.9% |
| Particles, threaded | 0.25 mm | 43,148 | 14 s | 140,000× | 5.2–6.3% |
| Particles | 0.25 mm | 43,148 | 33–35 s | 330,000–350,000× | 5.2–6.3% |

Ranges cover 100 and 300 m/s. Speed hardly depends on impact speed.

- **Real time means "a smooth slow-mo clip that never pauses."** Nothing in this physics runs at true real time, and no game does either: 100 µs is over in a ten-thousandth of a second. A clip that plays 100 µs over about 3 s needs about 0.03 s of compute per µs. **The mesh hits that today at ×4 detail and almost hits it at ×7.** The particles only hit it at 1 mm, where they lose 14% of the energy.
- **Threading the particles was quick.** I split one of its two inner passes across cores. That gave 2.1–2.5× with identical answers (measured). Threading the other pass too would probably reach about 4–5× (a guess). That still leaves particles behind the mesh at equal detail.
- **Phone:** not measured. A recent iPhone core is in the same class as an M4 core, so a mesh scene at ×4 detail plausibly plays smoothly. That's a guess until we test on the device.
- Fairness note: the mesh timing includes recording the replay. The particle timing leaves out writing frames to disk. That tilt favours the particles.

## 2. Look (stills and GIFs in this folder)

- `fem_100ms/`, `fem_300ms/`: mesh at ×7. `mpm_100ms/`, `mpm_300ms/`: particles at 0.25 mm. Each folder has `stills.png` (6 frames) and `animation.gif`.
- Colour = warming from bending (plastic work ÷ density × specific heat, from the Library). It's visible on every frame. Label: illustrative, nothing feeds back into the physics yet.
- **What both show:** the ball dents and wraps the plate, and the plate folds back into a V. Heat sits in two bright bands at the edges of the contact. Shape, dent and final speeds match closely (table below).
- **Particles:** I drew each particle as a short streak along the direction it was stretched most. That's the "sparks" test. **No sparks appear**, because nothing tears loose. The prototype has no way for material to break, so stretched copper stays attached and smears. Ball and plate also stick together, because particles on one shared grid can't separate. Heat shows as thin, very hot rims about one particle thick (peak 343 K at 300 m/s, against 142 K on the mesh). That looks dramatic but it's partly a numerical artifact.
- **Mesh:** smooth surfaces and a clean gap between ball and plate. No cracks either, because **copper has no sourced toughness in the Library, and the app refuses to let a metal crack without one.** So the copper plate can't break in the app today. That's a gap in materials data, not in the solver: mesh fracture is verified on other materials.

## 3. Accuracy

| 100 µs after first touch | Mesh ×7 | Particles 0.25 mm |
|---|---:|---:|
| 100 m/s: ball / plate speed (m/s) | 56.8 / 32.3 | 56.8 / 33.2 |
| 100 m/s: heat from bending (J/m) | 2,677 | 2,234 (−17%) |
| 300 m/s: ball / plate speed (m/s) | 163.0 / 103.0 | 165.0 / 103.8 |
| 300 m/s: heat from bending (J/m) | 24,323 | 19,327 (−21%) |
| Energy error | 0.0004–0.003% | 5.2–6.3% |

- **Rechecked (measured today):** the earlier block-on-wall comparison in `docs/MPM_PROTOTYPE.md` still holds. Plastic work at 50 m/s: mesh 4,689 J/m with 0.02% energy error (1.8 s). Particles at 0.5 mm: 4,620 J/m (−1.5%) with 1.7% error, now 13 s (was 20 s).
- On this scene the particles **under-count heat by about 20%** while motion agrees within about 3%. That's a quietly wrong answer, not a crash: the lost energy vanishes into the grid. The mesh's own heat number moves 15% between coarse and ×7 detail (3,134 → 2,677), so the true value is probably near 2,500–2,700 J/m. That's a hypothesis, not a measurement.
- No run crashed, tangled or inverted in either method.

## What's missing for the demo-app look, with rough cost

| Gap | Best home | Rough cost |
|---|---|---|
| Playback that never stalls (compute ahead, play behind) | Mesh, today's solver | small, about 1 PR |
| Heat shown live through the whole run | already computed. Needs a live colour layer | small |
| Copper (and similar metals) able to tear | materials data: a toughness value from your list | trivial once the number arrives |
| Spark streaks | draw torn-off fragments, or the fastest stretched edge elements, as motion streaks | small to medium |
| Breakup into many flying bits | mesh fracture already exists. Needs tuning and more fragments | medium |
| Particles as the main solver | would need contact between separate bodies, fracture and speed work first | large: weeks |

## Recommendation

1. Keep the mesh solver as the engine. It's faster, keeps energy far better, and already breaks things.
2. Build the demo look on top of it: live heat colour, playback that never stalls, spark streaks from torn fragments, and toughness values from your materials list so copper can actually tear.
3. Keep the particle prototype as a side tool. Switch only if a scene needs material to flow like putty or splash, which the mesh can't do.
