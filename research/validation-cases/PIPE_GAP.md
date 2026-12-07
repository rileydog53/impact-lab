# VC-08 · Why the app reports 108 MPa for a 66.5 MPa pipe

The clearest contributor is the app's coarse mesh coupled to its through-wall tear rule. Refining the same tank moved the reported breach pressure down to 86.9 MPa, still 20.4 MPa above the first specimen. The remaining excess cannot be apportioned from the existing runs. Duet's often-cited **69.6 MPa** answers a different question: how much pressure an intact ring with the measured steel curve can sustain in equilibrium. [App refinement results](../../docs/vessel-burst.md) · [Duet's Stage 4 analysis](../gas-prototype/STAGE4.md)

| Pressure | Where it came from | Event |
|---|---|---|
| 66.5 MPa (repeat 66.4) | Zhu, capped SCH-40 Grade B pipe under hydrostatic loading | Measured pipe-body burst. [Test data](../vessel-data/VESSEL_DATA.csv) · [Paper, Table 2](https://doi.org/10.3390/applmech6010020) |
| 108.0 MPa (+62.4%) | Recorded PR 97 app result, 1.2 mm mesh | Gas pressure at the first continuous opening through the wall. The result card displays a stored value from the check. [Recorded value](../../Sources/ImpactPhysics/RealExperimentResults.swift) · [Check](../../Sources/ImpactCheck/RealExperimentsCheck.swift) |
| 71.36 MPa liquid / 71.86 MPa gas | Duet's standalone simulations with a power law fitted to the reported yield, tensile strength and hardening exponent | Highest pressure during expansion. The 0.2 ms averaged peaks were 70.47 / 71.10 MPa. The equilibrium calculation for this fitted curve gave 70.60 MPa. [Recorded run](../gas-prototype/results/run-linux-stage4.txt) · [Pipe test](../gas-prototype/Sources/GasProto/DeformTests.swift) |
| 69.6 MPa (+4.7%) | Duet's separate plane-strain von Mises equilibrium calculation using six points read from Zhu's Figure 5 | Maximum pressure at 3.7% bore strain. The reported reading uncertainty gives 69.2–70.1 MPa. The executable retains the original fitted curve. [Figure 5 calculation](../gas-prototype/STAGE4.md) |

## Ranked explanations

1. **Mesh resolution has a measured effect on the app result.** The preset gives the outline mesher a 1.2 mm target, about three target lengths across the wall, with 96 outer and 88 inner polygon vertices. Duet's solid has six radial layers and 288 circumferential sectors (6,912 triangles). Its 0.6 mm gas-grid spacing is separate from its wall mesh. In the app's same-scene sweep, 1.4, 1.0 and 0.7 mm gave 132.8, 89.0 and 86.9 MPa, respectively. Breach moved from 76.9 to 95.8 µs across those runs. Local damage and opening along element edges make that event sensitive to discretization. The sweep report quotes about 112 MPa at the 1.2 mm default, whereas the card records 108.0. The 1.0-to-0.7 mm comparison is directly controlled. Subtracting 86.9 from the historical card gives only an approximate scale (21 MPa) for the mesh contribution. [Preset](../../Sources/ImpactPhysics/VesselExamples.swift) · [Sweep implementation](../../Sources/ImpactCheck/VesselBurstCheck.swift) · [Sweep results](../../docs/vessel-burst.md) · [Prototype mesh](../gas-prototype/Sources/GasProto/DeformTests.swift)

2. **The two calculations call different events “burst.”** The app records pocket pressure when fully opened faces first connect bore to exterior. Local yielding or the first damaged element is insufficient. Duet finds the pressure maximum as the intact wall expands and thins. Its solid has no tearing in this test. With a fast load, the wall can continue carrying pressure while a tear develops. Conversely, a pressure peak can pass before the last face opens. Event order alone gives neither the sign nor the size of a pressure correction. This difference also explains why mesh sensitivity in the app cannot be inferred from Duet's close agreement with its own equilibrium solution. [Breach detector](../../Sources/ImpactPhysics/GasPocket.swift) · [Prototype pressure history](../gas-prototype/Sources/GasProto/SolidTests.swift) · [Stage 4 limitations](../gas-prototype/STAGE4.md)

3. **Loading history can raise the dynamic pressure.** The app starts a uniform gas pocket at 50 MPa and adds a prescribed amount of energy over 60 µs. Pressure responds to wall motion. Duet's solid-only test increases target liquid volume by 25% over a 3 ms ramp, and its gas test starts at 5 MPa with heating sized for a 75 MPa rise over 1.5 ms at fixed volume. The 69.6 MPa equilibrium calculation has no ramp. Inertia can delay expansion in the app, and pressure at breakthrough depends on where it falls on the transient. Duet's raw and averaged peaks demonstrate ringing under its slower loads. They cannot quantify overshoot in the app. [App release](../../Sources/ImpactPhysics/VesselExamples.swift) · [Prototype loads](../gas-prototype/Sources/GasProto/DeformTests.swift) · [Liquid pump](../gas-prototype/Sources/GasProto/SolidTests.swift)

4. **The steel curves differ, and their ordering changes with strain.** Despite the preset comment, the 1045 library curve starts at **320 MPa**, below the pipe's **450 MPa** yield. It rises linearly to **593 MPa at 12% plastic strain**. Zhu's SCH-40 axial coupon hardens gently to **470 MPa** engineering tensile strength near 5% total strain. The prototype fit uses 450 MPa, 470 MPa and an estimated exponent of 0.062. The later calculation converts the Figure 5 engineering data to true stress and strain. A high late flow stress could sustain extra load before breakthrough, but a tensile-strength ratio alone cannot predict the shift. The loaded strain range and the 1045-specific damage law both matter. Under Duet's equilibrium assumptions, replacing its Grade B fit with the figure reading shifts the peak by only about 1 MPa. That comparison does not measure the effect of replacing 1045. [1045 flow table](../../Sources/ImpactPhysics/LibraryMaterialValues.swift) · [Damage law](../../Sources/ImpactPhysics/DuctileTearing.swift) · [Figure 5 and Table 1](https://doi.org/10.3390/applmech6010020) · [Duet's curve comparison](../gas-prototype/STAGE4.md)

5. **Wall thickness matches.** The app's outer and inner radii are 30.165 and 26.435 mm, giving the same 60.33 mm OD and 3.73 mm measured wall as Duet's pipe. SCH-40's nominal 3.91 mm is a different input. In Duet's Figure 5 calculation it raises the result to 73.2 MPa, a 3.6 MPa increase. Both results under comparison use 3.73 mm. Local specimen thickness at failure and hoop-direction tensile data remain unknown. [App geometry](../../Sources/ImpactPhysics/VesselExamples.swift) · [Prototype geometry](../gas-prototype/Sources/GasProto/DeformTests.swift) · [Thickness sensitivity](../gas-prototype/STAGE4.md)

## Smallest test of the leading cause

Use the existing full `ImpactCheck --vessel-burst` diagnostic on one revision. Compare its default tank run (1.2 mm) with its 1.0 mm tank run. The diagnostic already changes just `parts[0].outline.meshSize` for the second case. Record the revision, breach time and breach pressure for both completed runs. A later opening at lower pressure would reproduce the published trend. A pressure near the 1.2 mm result would weaken mesh resolution as an explanation for the card on that revision. The 0.7 mm row in the same output shows whether further refinement still moves the answer appreciably. Even a repeat of 86.9 MPa leaves a substantial residual. [Existing diagnostic](../../Sources/ImpactCheck/VesselBurstCheck.swift)

## Result of the factorial (2026-12-07, `ImpactCheck --vessel-gap`)

Run on the M1 from branch `claude/pipe-gap-factorial` (commit 1c407b7, 8 runs, 13 min). Breach pressure is the pocket pressure when the tear first opens through the wall. All runs finished normally (no crashes, no solver failures). These are **numerical results from this solver only**; they say nothing about real-world validity. The "Zhu" steel is the pipe paper's Figure 5 curve read by eye (approximate, ±3 MPa), converted to true stress and plastic strain and continued as a power law to 12%. It replaces only the hardening table: the damage law, heat softening and stiffness are still the 1045 stand-in's. The slow ramp adds the same total gas energy over 600 µs instead of 60 µs (the ramp length itself is a guess in both cases).

| Steel | Ramp | Mesh | Breach time | Breach pressure | vs 66.5 MPa | Pieces |
|---|---|---|---|---|---|---|
| 1045 stand-in | 60 µs | 1.2 mm | 86.1 µs | 108.0 | +62% | 22 |
| 1045 stand-in | 600 µs | 1.2 mm | 197.1 µs | 70.3 | +6% | 7 |
| Zhu curve | 60 µs | 1.2 mm | 87.1 µs | 109.8 | +65% | 23 |
| Zhu curve | 600 µs | 1.2 mm | 207.4 µs | 71.7 | +8% | 10 |
| 1045 stand-in | 60 µs | 1.0 mm | 94.6 µs | 89.2 | +34% | 21 |
| Zhu curve | 600 µs | 1.0 mm | 213.1 µs | 69.2 | +4% | 11 |
| 1045 stand-in | 60 µs | 0.7 mm | 98.6 µs | 81.5 | +23% | 21 |
| Zhu curve | 600 µs | 0.7 mm | 224.5 µs | 64.7 | -3% | 11 |

Only these 8 cells were run (not the full grid at every mesh).

### How much each change moves the answer
- **Gas ramp (largest):** 60 → 600 µs lowers breach pressure by about 38 MPa at 1.2 mm (108.0 → 70.3 for 1045; 109.8 → 71.7 for Zhu). The fast ramp keeps pushing pressure up while the wall is still opening, so the wall is overloaded by the time the tear connects.
- **Mesh:** at the fast ramp, 1.2 → 1.0 → 0.7 mm gives 108.0 → 89.2 → 81.5 (−27 MPa in total, still falling). At the slow ramp the same refinement moves it much less: 71.7 → 69.2 → 64.7 (−7 MPa), also still falling, so not converged at 0.7 mm. Run time grows steeply (35 s at 1.2 mm to 343 s at 0.7 mm).
- **Steel curve (smallest):** swapping 1045 for the Zhu curve moves breach pressure by +1.4 to +1.8 MPa (the Zhu curve is slightly higher), at both ramps. The 320 vs 450 MPa yield difference does not explain the gap, because the stand-in's late hardening makes up for it.

### Failure type
No crashes. The excess is a **quietly wrong answer**: the fast-ramp example completes cleanly and prints a number 62% above the measurement, and the app card shows it without noting that the ramp is a guess that dominates the result. The breach rule and mesh also make the number depend on the mesh in a way that does not converge yet.

### What this means for the example's default
- The measured test was a slow hydrostatic fill, so a 60 µs ramp is the least faithful part of the setup, and it is the biggest lever. Moving the default to the 600 µs ramp (still 1.2 mm, still the 1045 stand-in) brings the card from +62% to +6% and also leaves 7 pieces rather than 22. This is a more faithful loading, not a tuned constant, but the ramp length is still a guess; landing near the measurement does not validate the model. Part of the closeness is mesh error cancelling something else (the finest run goes below the measurement).
- Changing the steel to the Zhu curve is not justified by this data (about +1.6 MPa, and it is a by-eye read of a figure).
- Keep 1.2 mm for the default (the example must run fast); the 1.0 and 0.7 mm rows are the honest uncertainty band (about −3 to +8% at the slow ramp).
- The example text should say that the result depends on the ramp length and the mesh.

## Follow-up (2026-12-07)

`PIPE_FILL.md` grounds the fill in the paper's test procedure (a steady three-minute fill), sweeps start pressure and fill rate until the answer stops moving, and moves the example to a 20 MPa start and a nominal 0.1 MPa/µs fill. The 600 µs default above tore the wall after the pressure had peaked.
