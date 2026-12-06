# Pressure vessels that burst (gas pocket + cracking/tearing)

## What happens, in plain words
- A sealed gas pocket (ideal gas, uniform pressure) pushes on its wall. The wall may crack (brittle cracking) or tear (metal tearing).
- **Breach:** when fully opened crack faces form one unbroken chain from the pocket wall to any other surface of the body, the pocket is open to the outside.
- **Venting:** DEFAULT is the timed rule: the gas energy above the outside level shrinks by `exp(-dt / ventTime)` (default 20 µs, a GUESS). The remaining amount follows the isentrope, n ∝ p^(1/γ), as corrected in PR 127. The timed model uses the original wall node IDs.
- **Experimental crack-width venting** (`"ventModel": "opening"`) binds each original wetted side to its material triangle corners. After each split, it resolves those corners and checks component ownership, orientation, connectivity, and self-intersections before accepting pressure or work. The owner must retain more than half of the original part's reference area. When the mesh supplies no unique owner or supported outlet, the solver reports the first unsupported step and retains the last accepted state.
- One open geometry is supported for a source-free pocket. A single straight panel clears a stationary outlet. Both ends must stay fixed, its former endpoints must match the wall at the instant of detachment, the removed material must clear the mouth on the exterior side, and the fracture must connect to the outside. The section closes the control volume for area and carries zero solid traction. The orifice update discharges gas through its measured width and retains the gas still present at ambient pressure. Moving lips, multiple missing sides, and connected pressure-loaded crack slots require a different control volume. A stop on any of these conditions censors the trajectory.
- **Limits:** gas remains spatially uniform. The model omits resolved gas jets and heat flow from gas to wall.

## Energy books
Ledger total = kinetic + stored + plastic + fracture + ... + gas (U + p_out V) + released-as-heat − released + **vented**. Venting moves energy from "gas" to "vented" exactly, so the books close through the breach. The run's 2% safety check now counts energy released into a pocket as an energy source, the same as grip work (it is 0 in every scene without a pocket, so no other scene changes).

## Check
`ImpactCheck --vessel-burst quick` runs the four examples (ledger must close within 2%). Without `quick` it also reports a mesh refinement trend for the tank; that trend is reported, not asserted, because the tearing rule is local and mesh dependent.

## Data
Values from `research/vessel-data/VESSEL_DATA.csv` where it has them (see comments in `Sources/ImpactPhysics/VesselExamples.swift`); stand-in Library metals (1045 for A106 pipe, 5083 for 3104 can stock) and gas ramps are labelled typical/guess.

## Refinement trend (steel tank, measured on the Mac 2026-12-06)
| mesh | breach time | pressure at breach | vented | pieces | ledger error |
|---|---|---|---|---|---|
| 1.4 mm | 76.9 µs | 132.8 MPa | 1.16 MJ/m | 21 | 1.9e-6 |
| 1.0 mm | 94.7 µs | 89.0 MPa | 1.04 MJ/m | 29 | 1.1e-6 |
| 0.7 mm | 95.8 µs | 86.9 MPa | 1.03 MJ/m | 26 | 8.0e-7 |

Breach time and pressure settle between 1.0 and 0.7 mm (about 1% and 2% change); the coarse mesh is clearly off. The example uses 1.2 mm (breach about 84 µs at 112 MPa) to keep it near 90 s. The measured burst of this pipe was 66.5 MPa; the stand-in 1045 steel is stronger than the pipe's A106 steel, and 2D plane strain has no end caps, so the gap is expected and is not a validation.
