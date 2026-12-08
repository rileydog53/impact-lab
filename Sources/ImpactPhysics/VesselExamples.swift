import Foundation

/// Pressure-vessel and plate examples: a sealed gas pocket whose wall can crack or tear, so internal pressure breaks
/// the wall open and the pieces fly (see `GasPocket` for the venting model), plus a plate-punching case.
///
/// Geometry and pressures come from research/vessel-data/VESSEL_DATA.csv (each labelled below with its source as
/// given there); metals use the app's Library profiles with their own sources. Where the sheet has no value (granite
/// stiffness, the gas-energy ramps, the discharge coefficient) the number is a labelled typical value or guess.
/// Engineering framing only: burst testing, over-pressure failure, splitting stone, punching plate.
public enum VesselExample: String, CaseIterable, Identifiable, Sendable {
    case tankBurst = "Pressure tank bursts"
    case canBurst = "Aluminium can over-pressurised"
    case blockSplit = "Splitting a block with a buried charge"
    case platePunch = "Punching a hole through a plate"
    case airBumper = "Air bumper catches a dropped weight"
    case gasActuator = "Gas actuator pushes a ram"

    public var id: Self { self }

    public var detail: String {
        switch self {
        case .tankBurst:
            "A steel pipe (2.375 in, 3.7 mm wall) seen end on is filled to high pressure. The wall stretches, thins and tears, the gas escapes and the pieces fly apart."
        case .canBurst:
            "A thin aluminium can has gas added inside until the wall gives way. The wall bulges, tears, and the pressure vents."
        case .blockSplit:
            "A small propellant cartridge (smokeless powder, the kind used for non-explosive rock breaking) burns in a sealed pocket inside a granite block. Its energy per kilogram comes from the materials sheet. Cracks run from the pocket to the surface, the gas vents and the block splits."
        case .platePunch:
            "A hard steel punch is driven at 300 m/s into a titanium plate. The plate shears around the punch edge and a plug is pushed out."
        case .airBumper:
            "A rubber bumper with a sealed air chamber at room pressure catches a steel weight dropped at 4 m/s. The air is squeezed and warms up, then pushes the weight back up and cools again: a gas spring."
        case .gasActuator:
            "A small propellant charge (smokeless powder, energy from the materials sheet) burns over 100 µs inside a sealed steel cylinder. The thin top wall bulges like a diaphragm and drives a steel ram upward, the way a pin pusher or valve actuator works. Watch the pressure build, then the gas cool as it expands."
        }
    }

    public var limitations: String {
        let common = " 2D plane strain (a long cylinder or slab seen end on). Typical values, to be replaced by the vessel data sheet."
        switch self {
        case .tankBurst, .canBurst:
            return "Gas uses the experimental flowing-gas model (switched on 2026-12-07, books checked, waves inside not checked against experiments): it is worked out on a grid, so pressure differs across the pocket and the escaping gas follows the real crack. Added gas energy is a simplified steady ramp. The steel pipe is filled slowly, as in the real test, though still about 200,000 times faster than the real three-minute fill (a faster fill overshoots: 108 MPa at a 60 µs ramp). The jet outside is only as good as the grid. Tearing uses the local damage rule, so where and when the wall tears depends on the mesh (each tear costs a fixed, placeholder tearing energy)." + common
                + (self == .canBurst ? " The wall is 1 mm thick, about ten times a real drinks can, so the mesh can resolve it." : "")
        case .blockSplit:
            return "Gas is a uniform ideal gas. The flowing-gas model is available as a switch but stays off here: over the 300 µs run it breaks the block into mesh-sized crumbs (803 pieces on a 2.8 mm mesh, 1241 on 2 mm before the crack speed limit, against 65 and 77 with the uniform gas then; research/gas-prototype/GRANITE_AVERAGED.md; not rerun since). Cracks spaced by grain size is on (experimental: stress averaged over about 8 mm, a length worked out from the granite's strength and toughness, not measured), and crack tips may not run faster than the Rayleigh wave speed (about 2.5 km/s here), which no real crack can beat. The block splits into a few large pieces (5 to 7 at least 8 mm across on 2.8 and 2 mm meshes) with the size of the big pieces within about 15%; the number of small crumbs still grows on finer meshes (8 pieces in all at 2.8 mm, 111 at 2 mm) and the time the wall breaks through moves with the mesh (research/breakup-audit/BREAKUP_AUDIT.md). That is a numerical check, not a match to real granite. The fill's energy per kilogram is from the materials sheet; the gas it makes and the share that goes into the gas are typical values, not from the sheet. The burn is a steady 20 µs release (no chemistry). Cracks follow mesh edges; gas does not push inside a crack (that option is experimental and off); after breakthrough the pressure falls over a guessed 20 µs." + common
        case .airBumper:
            return "Air uses the experimental flowing-gas model (Joseph's call, 2026-12-07): it is worked out on a grid, so pressure can differ across the chamber; it warms when squeezed and cools when it expands, with no heat flow into the rubber. The rebound matches the uniform gas within 1%; the waves inside are not checked against experiments. The rubber stiffness is a low-confidence Library value." + common
        case .gasActuator:
            return "Gas uses the experimental flowing-gas model (Joseph's call, 2026-12-07): it is worked out on a grid, so pressure can differ across the chamber. The ram's motion matches the uniform gas within 1%; the waves inside are not checked against experiments. The fill's energy per kilogram is from the materials sheet; the gas it makes, the share that goes into the gas, and the 100 µs steady burn are typical values. No heat flow from gas to wall, no chemistry. The diaphragm wall is not allowed to tear here." + common
        case .platePunch:
            return "Tearing uses the local damage rule, so where and when the plate tears depends on the mesh (each tear costs a fixed, placeholder tearing energy); the titanium constants are a published fit the authors call poor." + common
        }
    }

    public func scene(uniformGas: Bool = false) throws -> AssemblyScene {
        var scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: documentObject(uniformGas: uniformGas)))
        // Granite block: cracks spaced by grain size (averaged-stress cracking) is on, with the crack speed limit (2026-12-08;
        // research/breakup-audit/BREAKUP_AUDIT.md). Set here because scene documents have no key for it yet.
        if self == .blockSplit { scene.averagedCracking = true }
        return scene
    }

    /// A circle polygon, counter-clockwise, as document points.
    static func circle(_ radius: Double, _ count: Int, center: (Double, Double) = (0, 0)) -> [[Double]] {
        (0..<count).map { k in
            let a = 2 * Double.pi * Double(k) / Double(count)
            return [center.0 + radius * cos(a), center.1 + radius * sin(a)]
        }
    }

    /// The scene document. The tank and the can use the flowing-gas model (Joseph's phase-2 call, 2026-12-07); a check that
    /// reproduces an earlier uniform-gas number asks for `uniformGas: true`. The granite block stays on the uniform gas, with cracks spaced by
    /// grain size (averaged-stress cracking) on since 2026-12-07 (research/gas-prototype/GRANITE_AVERAGED.md).
    package func documentObject(uniformGas: Bool = false) -> [String: Any] {
        var doc = baseDocumentObject()
        guard !uniformGas, self == .tankBurst || self == .canBurst else { return doc }
        var parts = doc["parts"] as! [[String: Any]]
        var pocket = parts[0]["gasPocket"] as! [String: Any]
        pocket["flow"] = [String: Any]()
        parts[0]["gasPocket"] = pocket
        doc["parts"] = parts
        return doc
    }

    private func baseDocumentObject() -> [String: Any] {
        switch self {
        case .tankBurst:
            // Geometry of the burst-tested pipe in VESSEL_DATA.csv: 2.375 in SCH-40, OD 60.33 mm, wall 3.73 mm, measured burst
            // 66.5 MPa (X.-K. Zhu, Applied Mechanics 6 (2025) 20). The Library has no A106 pipe steel: 1045 steel (YS and UTS
            // higher than the pipe's 450/470 MPa) stands in. The real pipe was filled with water and pressurized steadily to burst
            // in about three minutes (Zhu 2025, section 3.3; its twin, filled in half-hour steps, burst at 66.4 MPa), so the fill
            // is the slowest that still runs in a few minutes: the gas starts at 20 MPa, low enough that the sudden start does not
            // bend the wall past yield, and the ramp adds energy at a nominal 0.1 MPa/µs (2.4 ms ramp; the wall opens near 0.9 ms).
            // Halving the rate again moves the breach by about 2%; research/validation-cases/PIPE_FILL.md has the sweep.
            // Was 50 MPa with a 60 µs ramp (108 MPa breach), then 600 µs (70 MPa, torn after the pressure had peaked).
            return [
                "duration": 0.001, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Steel tank",
                "parts": [
                    ["name": "Steel tank", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.circle(0.030165, 96), "holes": [Self.circle(0.026435, 88)], "meshSize": 0.0012],
                     "material": ["profile": "steel-1045-hot-rolled", "elasticOnly": false],
                     "gasPocket": ["pressure": 2.0e7, "temperature": 293.15,
                                   "release": ["trigger": "time", "triggerValue": 0, "duration": 2.4e-3,
                                               "energyPerKilogram": 1.0e6, "fillDensity": 600, "gasPerKilogram": 30, "gasShare": 1.0]]]
                ]
            ]
        case .canBurst:
            // Starts at 62 psi gauge (0.53 MPa absolute), the drop-test can pressure in VESSEL_DATA.csv (US Patent 6,098,832).
            // Can body alloy 3104-H19 is not in the Library: 5083 aluminium stands in. The ramp that over-pressurises it is a guess.
            return [
                "duration": 0.0003, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Aluminium can",
                "parts": [
                    ["name": "Aluminium can", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.circle(0.020, 96), "holes": [Self.circle(0.019, 96)], "meshSize": 0.0007],
                     "material": ["profile": "aluminum-5083-h131", "elasticOnly": false],
                     "gasPocket": ["pressure": 5.29e5, "temperature": 293.15,
                                   "release": ["trigger": "time", "triggerValue": 0, "duration": 1e-4,
                                               "energyPerKilogram": 1.0e6, "fillDensity": 60, "gasPerKilogram": 30, "gasShare": 1.0]]]
                ]
            ]
        case .blockSplit:
            // Granite from VESSEL_DATA.csv: density 2630 kg/m³ and Brazilian tensile strength 8.6 MPa (G603, Kendrick et al.),
            // K_IC 1.36 MPa√m (middle of 1.29-1.43, Cerna Voda granite, Vavro and Soucek). E 50 GPa and ν 0.25 are typical
            // values (not in the sheet). G = K²(1−ν²)/E ≈ 35 J/m².
            let block: [[Double]] = [[-0.04, -0.03], [0.04, -0.03], [0.04, 0.03], [-0.04, 0.03]]
            return [
                "duration": 0.0003, "meshResolution": "x4",
                "monitor": "Granite block",
                "parts": [
                    ["name": "Granite block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": block, "holes": [Self.circle(0.003, 16, center: (0, 0.008))], "meshSize": 0.002],
                     "material": ["young": 5.0e10, "density": 2630, "poisson": 0.25],
                     "fracture": ["strength": 8.6e6, "energy": 35,
                                  "energySource": ["status": "estimated",
                                                   "citation": "Granite: Brazilian tensile strength 8.6 MPa (G603, J. E. Kendrick et al.); K_IC 1.29-1.43 MPa√m (Cerna Voda, L. Vavro and K. Soucek), both from research/vessel-data/VESSEL_DATA.csv; E 50 GPa typical; G = K²(1−ν²)/E.",
                                                   "url": "https://en.wikipedia.org/wiki/Granite",
                                                   "caution": "Real granite varies with grain size, water and flaws. Cracks follow mesh edges."]],
                     // Propellant cartridge: smokeless powder from the materials sheet (4.0 MJ/kg, 1600 kg/m³). A 4.7% fill gives the
                     // same fill energy as the earlier placeholder (0.3 MJ/kg at 1000 kg/m³, fully packed); gas made and gas share are
                     // the fill's typical values.
                     "gasPocket": ["release": ["trigger": "time", "triggerValue": 0, "duration": 2e-5,
                                               "fill": "nitrocellulose-propellant", "fillFraction": 0.047]]]
                ]
            ]
        case .platePunch:
            let plate: [[Double]] = [[-0.03, -0.002], [0.03, -0.002], [0.03, 0.002], [-0.03, 0.002]]
            let punch: [[Double]] = [[-0.004, -0.006], [0.004, -0.006], [0.004, 0.006], [-0.004, 0.006]]
            return [
                "duration": 0.00015, "meshResolution": "x5", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Titanium plate",
                "parts": [
                    ["name": "Titanium plate", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": plate, "meshSize": 0.0008],
                     "material": ["profile": "titanium-ti6al4v-annealed", "elasticOnly": false]],
                    ["name": "Steel punch", "shape": "outline", "center": [0, 0.00805], "velocity": [0, -300],
                     "outline": ["outer": punch],
                     "material": ["profile": "steel-very-hard-500", "elasticOnly": true]]
                ]
            ]
        case .airBumper:
            // Gas spring: 60 × 30 mm natural-rubber bumper, 44 × 16 mm sealed air chamber at room pressure, clamped at
            // the bottom. (A 2.5 atm charge was tried first: with nothing holding it the charge itself inflated the rubber
            // and threw the weight back faster than it arrived, ledger still closed. Room pressure starts at rest.) A 50 × 10 mm steel weight (about 3.9 kg per metre of depth) starts 1 mm above it at 4 m/s down
            // (about 31 J/m). No release: only the adiabatic squeeze and rebound. Flowing gas since 2026-12-07 (Joseph's call).
            let bumper: [[Double]] = [[-0.03, -0.015], [0.03, -0.015], [0.03, 0.015], [-0.03, 0.015]]
            let chamber: [[Double]] = [[-0.022, -0.008], [0.022, -0.008], [0.022, 0.008], [-0.022, 0.008]]
            let weight: [[Double]] = [[-0.025, -0.005], [0.025, -0.005], [0.025, 0.005], [-0.025, 0.005]]
            return [
                "duration": 0.005,
                "monitor": "Rubber air bumper",
                "parts": [
                    ["name": "Rubber air bumper", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": bumper, "holes": [chamber], "meshSize": 0.002],
                     "material": ["profile": "natural-rubber"],
                     "gasPocket": ["pressure": 101_325.0, "temperature": 293.15, "flow": [String: Any]()]],
                    ["name": "Steel weight", "shape": "outline", "center": [0, 0.021], "velocity": [0, -4],
                     "outline": ["outer": weight, "meshSize": 0.003],
                     "material": ["profile": "structural-steel-a36", "elasticOnly": true]]
                ]
            ]
        case .gasActuator:
            // Cartridge-actuated device: 40 × 28 mm 1045 steel cylinder (seen end on), sealed 30 × 22.5 mm chamber, 1.5 mm top
            // wall acting as a diaphragm. 0.8% of the chamber is packed with smokeless powder from the materials sheet, burnt at a
            // steady rate over 100 µs (typical, not measured). A 16 × 8 mm hard steel ram rests 0.2 mm above the wall. Flowing gas
            // since 2026-12-07 (Joseph's call).
            let housing: [[Double]] = [[-0.02, -0.014], [0.02, -0.014], [0.02, 0.014], [-0.02, 0.014]]
            let chamber: [[Double]] = [[-0.015, -0.010], [0.015, -0.010], [0.015, 0.0125], [-0.015, 0.0125]]
            let ram: [[Double]] = [[-0.008, -0.004], [0.008, -0.004], [0.008, 0.004], [-0.008, 0.004]]
            return [
                "duration": 0.0004, "heatSoftening": true,
                "monitor": "Steel cylinder",
                "parts": [
                    ["name": "Steel cylinder", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": housing, "holes": [chamber], "meshSize": 0.0006],
                     "material": ["profile": "steel-1045-hot-rolled", "elasticOnly": false],
                     "gasPocket": ["release": ["trigger": "time", "triggerValue": 0, "duration": 1e-4,
                                               "fill": "nitrocellulose-propellant", "fillFraction": 0.008],
                                   "flow": [String: Any]()]],
                    ["name": "Steel ram", "shape": "outline", "center": [0, 0.0182],
                     "outline": ["outer": ram, "meshSize": 0.002],
                     "material": ["profile": "steel-very-hard-500", "elasticOnly": true]]
                ]
            ]
        }
    }
}
