# Heat audit (2026-12-09)

Prompted by an outside review of how metals heat (Astra, relayed by Joseph 2026-12-09). Numerical checks only: they say
whether the solver does what its equations say, not whether the temperatures match real metal.
Run: `ImpactCheck --heat-audit` (CI, about 25 s), `--heat-audit copper` (adds the copper tear, about 2 min),
`--heat-audit trend levels=3,6,12 disk=3,2,1.5` (mesh trend, report only), add `lagged` for the old rate rule.
Numbers below are from Linux (Swift 6.2.4 container), 2026-12-09.

## 1. One element (verified, asserted in CI)
- Simple shear, perfectly plastic 200 MPa, beta 0.9: rho c_p dT equals 0.9 × (work done from outside, the trapezoid
  of P:dF, less the elastic energy held) to 0.000%; over shear 0.1 to 0.3 the rise is 6.025 K against
  0.9 τ Δγ/(ρ c_p) = 6.025 K by hand; 30.1 K per unit shear, as by hand. A Pa/MPa mix-up would be off by 10⁶.
- Elastic shear to 40% of yield and back: no heat, temperature unchanged to the bit.
- Plane strain stretch to 1.2 at constant volume: out-of-plane stress sits halfway between the in-plane stresses, as
  plane-strain flow requires; rise 10.91 K vs 10.99 K by hand; heat vs outside work 0.000%. The out-of-plane plastic
  strain is counted (the solver uses the full 3D deviator).
- Units and measures: work is per reference volume with Kirchhoff stress, divided by reference density. No double
  division by density, same thickness for work and mass (both per metre of depth).
- Step size: the same shear in 1500 / 3000 / 6000 steps gives the same rise to 1e-4.

## 2. Bug found and fixed: rate hardening read the previous step's rate (quietly wrong, not a crash)
The strength multiplier used the plastic strain rate of the step before. Once a step's strain increment is small, the
element alternated: a plastic step raised the rate term, the next step was elastic (rate 0), the one after flowed
again at the bare strength. Copper sheared at 10⁴/s kept 1.11 instead of 1.21 of its strength; the rise was 12.27 K
at 1000 steps but 10.35 K at 4000 and 10.17 K at 16000. Real runs use small steps, so the rate strengthening of
every heat-tracking metal was roughly halved, and how much depended on the mesh (which sets the step).
Fix: the return map now solves for the step's own plastic rate (Illinois regula falsi on the strength multiplier,
bracketed, to 1e-12). The elastic test uses the rate the element last flowed at, so unloading and holding stay
exactly elastic, as before. Not modelled: relaxation of a held overstress (the element keeps its last rate until it
flows again). The old rule stays behind a check-only switch (`HeatSoftening.laggedRate`).
Effect on the copper tear (x7): hottest element +257 → +236…249 °C (tearing path is sensitive), total heat
25.6 → 27.2 kJ/m (+6%). Lead pad: +1.30 → +1.33 °C. Cost: copper tear about 9% slower (x7, run alone).
Existing check changed: `--heat-softening` step 4 fed the old previous-step rate in; it now sets the rate through the
step length and checks flow stress = table × factor(T, the step's own rate) to the same 1e-9.

## 3. Work backward from the hottest element (verified, lead pad asserted)
| example | hottest element | plastic part | needs ρ c_p ΔT/β | solver books | independent ∫σ dε_p | plastic strain |
|---|---|---|---|---|---|---|
| Lead pad, 20 m/s | +1.33 °C | +1.22 °C (+0.10 friction) | 1.99 MJ/m³ | 1.99 | 1.94 (2.2% apart) | 0.11 at 17 MPa |
| Copper tear, 500 m/s, x7 | +236 °C | all plastic | 1349 MJ/m³ (β 0.6) | 1349 | 1324 (1.9%) | 5.1 at 261 MPa |
The independent sum reads the stress and plastic-strain fields the app draws, not the solver's books.
Lead pad verdict: an honest low result. The weight carries 628 J/m; the pad takes 484 J/m of plastic work, which
averages +0.33 °C over the 10 kg/m pad, and the hottest spot is about 4× the average. Lead flows at 10–18 MPa, so
it needs little work. The example text now says it warms about 1 °C and opens in the plastic-work view.
Copper note: one triangle carries plastic strain 5. That is the localisation the next section is about. Copper's
heat share is 0.6 (Rittel 2012, chosen 2026-12-06), not 0.9; at 0.9 the same work would read +354 °C.

## 4. Friction vs plastic work (measured only)
Lead pad: friction 8.6 J/m vs plastic 484 J/m (1.8%). Copper tear: 425 J/m vs 45 kJ/m (0.9%). The approach damper
is 0 by default, so "lost to friction" is Coulomb sliding only. Contact heat already exists (added 2026-12-06): it
goes once into the touching faces of bodies that track temperature; the elastic steel ball's share is booked but
warms nothing. Small enough that no change is needed.

## 5. Hotspot mesh trend, copper tear (report only)
| mesh | triangles | heat kJ/m | friction J/m | hottest triangle | 3 mm patch | 2 mm patch | 1.5 mm patch |
|---|---|---|---|---|---|---|---|
| 3 mm (x3) | 378 | 33.8 | 115 | +176 °C | +119 | +152 | +176 |
| 1.5 mm (x6) | 1512 | 28.6 | 413 | +180 | +115 | +131 | +130 |
| 1.29 mm (x7, app) | 2058 | 27.2 | 425 | +236 | | +178 | |
| 0.75 mm (x12) | 6048 | 28.0* | 467* | +889* | +168* | +214* | +239* |
\* x12 STOPPED on the 2% energy check (a crash, not a quiet error), with the old rule too (old: +965 °C hottest,
26.1 kJ/m). x12 is finer than the app offers (x7 max). Backlog, not investigated.
Reading: total heat settles (x6 → x12 within 2%); the single hottest triangle does not (it is set by how thin the
torn band is, one triangle wide); the disk averages are steadier than the single triangle (x6 → x12: 1.6× vs 5×) but
still rise, because the tearing band itself narrows with the mesh. So neither number is a physical point
temperature. The app now shows both: "Hottest spot" (one triangle) and "Hottest 2 mm patch", with tooltips saying so.
Adiabatic check: copper α ≈ 1.1e-4 m²/s, over 60 µs √(αt) ≈ 80 µm, small next to a 2 mm patch, so ignoring heat
flow is fair for the patch; a real shear band (tens of µm) would lose heat and is not resolved here.

## 6. Melting
The softening multiplier clamps T* to 0…1 and floors at 3% of the table strength at any rate (asserted). Temperature
is not capped, so no energy is thrown away; an element past the Library melting point is flagged ("past melting in
places"). No latent heat. Copper's Library melting (1338 K) is 18 K below the fit's (1356 K), so between the two the
element is flagged but not yet at the floor. Not changed.

## Not done
- Latent heat / enthalpy (not needed: lead peaks at +1.3 °C, copper at about +240 °C).
- Heat-share sensitivity replay (β 0.6 vs 0.9 scales the plastic heat in proportion; asserted at the element level).
- x12 energy stop.
