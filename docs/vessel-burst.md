# Pressure vessels that burst (gas pocket + cracking/tearing)

## What happens, in plain words
- A sealed gas pocket (ideal gas, uniform pressure) pushes on its wall. The wall may crack (brittle cracking) or tear (metal tearing).
- **Breach:** when fully opened crack faces form one unbroken chain from the pocket wall to any other surface of the body, the pocket is open to the outside.
- **Venting:** DEFAULT is the timed rule: the gas energy above the outside level shrinks by `exp(-dt / ventTime)` (default 20 µs, a GUESS); the gas left inside follows the isentrope (amount ∝ p^(1/γ), temperature ∝ p^((γ-1)/γ)). Fixed 2026-12-06 (outside review, PR 126): before then the amount left was worked out from the new energy and the OLD amount, so the reported amount rose as gas left and the reported gas temperature after breakthrough fell by an extra factor p/p_breach (near zero kelvin at the end of a burst); pressure, wall forces and the energy books were not affected. Below outside pressure the timed (and wide-open) vent lets outside air flow back in until pressures match; the incoming air brings room-temperature enthalpy, so the amount rises by dU/(cp·293.15 K) and "vented" energy can go down (energy that came in). Fixed 2026-12-07 (second review): that inflow amount, a vacuum pocket that empties now holds no gas, and an emptied pocket no longer turns the gas into NaN. Known limit (PR 126 review, not fixed): after a wall node splits, the pocket still outlines the cavity with the starting node ids, so a torn-off piece can keep "defining" the pocket; this matters mostly for the experimental opening rule. EXPERIMENTAL `"ventModel": "opening"` (2026-12-06; the full suite showed the steel tank and can stopping with the energy books off by more than 2% under it): gas escapes through the narrowest gap on the widest path of opened crack faces from the pocket to the outside (gap width x 1 m depth x discharge coefficient 0.6, a typical sharp-edged-hole value, not measured for cracks), by the short-nozzle formula: choked (sonic) flow while outside/inside pressure is below about 0.53, subsonic above. A hairline crack leaks slowly, a wide tear empties the pocket fast. The gas left inside cools as it expands (isentropic); no outside air flows back in. Once the gap is at least a tenth of the pocket size, the wall counts as wide open and the gas empties over the time sound needs to cross the pocket. After breakthrough, if the wall loop folds to under a quarter of its starting area (pieces rotating apart), the gas counts as gone. Gas pushing on opened crack faces while the pocket is sealed (`crackLoading`) is EXPERIMENTAL and off by default: in the full suite it multiplied cracking in granite (250 pieces vs 43) and made the steel tank crash at breakthrough. When the pressure is within 0.1% of outside, or the wall has broken up so the pocket no longer encloses anything, the remaining gas energy is booked as vented and the pocket stops pushing.
- **Not modelled:** any gas flow or jet, gas pushing inside a crack before it breaks through, opening-size dependence, heat flow from gas to wall.
- **Flowing gas (experimental, off by default):** a second gas model works out gas flow, jets and gas inside cracks on a grid; tick "Gas moves like real gas" or set `"flow": {}` on the pocket. The lines above describe the uniform gas. See `research/gas-prototype/STAGE6.md`.

## Energy books
Ledger total = kinetic + stored + plastic + fracture + ... + gas (U + p_out V) + released-as-heat − released + **vented**. Venting moves energy from "gas" to "vented" exactly, so the books close through the breach. The run's 2% safety check now counts energy released into a pocket as an energy source, the same as grip work (it is 0 in every scene without a pocket, so no other scene changes).

## Experimental boundary ownership in this PR

This section replaces the opening-mode description above for this PR only. The timed-mode changes documented above still apply.

- **Experimental crack-width venting** (`"ventModel": "opening"`) binds each original wetted side to its material triangle corners. After each split, it resolves those corners and checks component ownership, orientation, connectivity, and self-intersections before accepting pressure or work. The owner must retain more than half of the original part's reference area. When the mesh supplies no unique owner or supported outlet, the solver reports the first unsupported step and retains the last accepted state.
- One open geometry is supported when the pocket has no configured release and crack loading is off. A single straight panel clears a stationary outlet. Both ends must stay fixed, its former endpoints must match the wall at the instant of detachment, the removed material must clear the mouth on the exterior side, and the fracture must connect to the outside. The section closes the control volume for area and carries zero solid traction. The orifice update discharges gas through its measured width and retains the gas still present at ambient pressure. Moving lips, multiple missing sides, and connected pressure-loaded crack slots require a different control volume. A stop on any of these conditions censors the trajectory.
- **Limits:** gas remains spatially uniform. The model omits resolved gas jets and heat flow from gas to wall.

## Check
`ImpactCheck --vessel-burst quick` runs the four examples (ledger must close within 2%). Without `quick` it also reports a mesh refinement trend for the tank; that trend is reported, not asserted, because the tearing rule is local and mesh dependent.

### Experimental boundary proofs

The rigid-vessel test rotates and translates the cavity, gives a dry duplicate the old node ID, and checks area, gas pressure, force and torque. A second test splits two initially coincident corners and checks which daughter receives each material side's traction. The geometry test rejects a folded ring whose signed area passes the historical quarter-area threshold.

The moving-wall test integrates the nodal pressure work independently on each leg of a compression and expansion. The largest normalized residual fell from 0.00016237 with 16 increments per leg to 0.00004061 with 32. In the fixed-outlet test the panel is prescribed to clear the opening and subsequently rotate. Its vertices receive zero gas force. The amount remaining reached 0.889102 of its initial value. Independently integrated outgoing enthalpy closed the energy balance to 8.75e−10 of initial stored energy. This fixture supplies the split connectivity and motion.

Run `scripts/build.sh test -c release --filter PocketBoundaryTests` with Xcode. For the coupled steel example, `ImpactCheck --gas-owner-tank` returns success only after reaching the requested duration, recording a through-breach and positive discharge, and keeping the worst accepted ledger error below 2%. A rejected step leaves that test red even if the last accepted ledger is within tolerance.

On the steel example based on `a50072b`, the last accepted time was 59.396 µs of 250 µs. The next trial stopped because wetted sides no longer met at corner 21. No through-breach or discharge had been recorded. The worst accepted ledger error was 0.000150%. **The full torn-tank criterion failed.** The split opens the original ring before there is a verified passage to the exterior. Resolving the boundary of that blind crack is a separate requirement from selecting the surviving body after detachment.

To compare defaults across revisions, compile the identical `GasDefaultTrace.swift` probe and its `--gas-default-trace` entry point against both solvers. Use the same toolchain, release settings and `SWIFT_DETERMINISTIC_HASHING=1`. Compare the complete output, including each terminal status. Each digest covers all ledger and pocket readings at every accepted step, plus final position, velocity and triangle connectivity for every body.

## Data
Values from `research/vessel-data/VESSEL_DATA.csv` where it has them (see comments in `Sources/ImpactPhysics/VesselExamples.swift`); stand-in Library metals (1045 for A106 pipe, 5083 for 3104 can stock) and gas ramps are labelled typical/guess.

## Refinement trend (steel tank, measured on the Mac 2026-12-06)
| mesh | breach time | pressure at breach | vented | pieces | ledger error |
|---|---|---|---|---|---|
| 1.4 mm | 76.9 µs | 132.8 MPa | 1.16 MJ/m | 21 | 1.9e-6 |
| 1.0 mm | 94.7 µs | 89.0 MPa | 1.04 MJ/m | 29 | 1.1e-6 |
| 0.7 mm | 95.8 µs | 86.9 MPa | 1.03 MJ/m | 26 | 8.0e-7 |

Breach time and pressure settle between 1.0 and 0.7 mm (about 1% and 2% change); the coarse mesh is clearly off. The example uses 1.2 mm (breach about 84 µs at 112 MPa) to keep it near 90 s. The measured burst of this pipe was 66.5 MPa; the stand-in 1045 steel is stronger than the pipe's A106 steel, and 2D plane strain has no end caps, so the gap is expected and is not a validation.

## Steel pipe ramp (2026-12-07)

The tank example's gas-energy ramp is now 600 µs (was 60 µs): the real test was a slow fill, and the ramp is the biggest lever on the breach pressure (108 → 70 MPa at 1.2 mm; measured 66.5). Still a guess; see research/validation-cases/PIPE_GAP.md. The mesh refinement trend above was recorded with the old ramp.

## Steel pipe fill (2026-12-07, PIPE_FILL.md)

The tank example now starts its gas at 20 MPa (was 50) and adds energy at a nominal 0.1 MPa/µs (2.4 ms ramp; was 600 µs from 50 MPa). The real pipe was filled with water to burst in about three minutes, and its twin, filled in half-hour steps, burst within 0.1 MPa of it, so the real burst does not depend on fill speed. The 50 MPa step yielded the wall at once, and the 600 µs ramp tore the wall after the pressure had already peaked. With the new fill, halving the rate twice more moves the breach by about 1 MPa. Breach at 1.2 mm: 71.1 MPa at 867 µs (uniform gas), 70.7 MPa with flowing gas; measured 66.5 MPa. The refinement trend table above was recorded with the old 60 µs ramp; see research/validation-cases/PIPE_FILL.md for the current mesh trend.
