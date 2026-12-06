import Foundation

/// Pressure-vessel and plate examples: a sealed gas pocket whose wall can crack or tear, so internal pressure breaks
/// the wall open and the pieces fly (see `GasPocket` for the venting model), plus a plate-punching case.
///
/// Geometry and pressures come from research/vessel-data/VESSEL_DATA.csv (each labelled below with its source as
/// given there); metals use the app's Library profiles with their own sources. Where the sheet has no value (granite
/// stiffness, the gas-energy ramps, the vent time) the number is a labelled typical value or guess.
/// Engineering framing only: burst testing, over-pressure failure, splitting stone, punching plate.
public enum VesselExample: String, CaseIterable, Identifiable, Sendable {
    case tankBurst = "Pressure tank bursts"
    case canBurst = "Aluminium can over-pressurised"
    case blockSplit = "Splitting a block with a buried charge"
    case platePunch = "Punching a hole through a plate"

    public var id: Self { self }

    public var detail: String {
        switch self {
        case .tankBurst:
            "A steel pipe (2.375 in, 3.7 mm wall) seen end on is filled to high pressure. The wall stretches, thins and tears, the gas escapes and the pieces fly apart."
        case .canBurst:
            "A thin aluminium can has gas added inside until the wall gives way. The wall bulges, tears, and the pressure vents."
        case .blockSplit:
            "A small sealed pocket inside a granite block is pressurised quickly. Cracks run from the pocket to the surface, the gas vents and the block splits."
        case .platePunch:
            "A hard steel punch is driven at 300 m/s into a titanium plate. The plate shears around the punch edge and a plug is pushed out."
        }
    }

    public var limitations: String {
        let common = " 2D plane strain (a long cylinder or slab seen end on). Typical values, to be replaced by the vessel data sheet."
        switch self {
        case .tankBurst, .canBurst:
            return "Gas is a uniform ideal gas; added gas energy is a simplified ramp. Once a tear runs through the wall the pressure falls to outside air over a guessed 20 µs; no gas flow or jet is calculated. Tearing uses the local damage rule, so where and when the wall tears depends on the mesh (each tear costs a fixed, placeholder tearing energy)." + common
                + (self == .canBurst ? " The wall is 1 mm thick, about ten times a real drinks can, so the mesh can resolve it." : "")
        case .blockSplit:
            return "Gas is a uniform ideal gas; the stored energy is a simplified placeholder release (no chemistry). Cracks follow mesh edges; gas does not push inside a crack before it reaches the surface; after breakthrough the pressure falls over a guessed 20 µs." + common
        case .platePunch:
            return "Tearing uses the local damage rule, so where and when the plate tears depends on the mesh (each tear costs a fixed, placeholder tearing energy); the titanium constants are a published fit the authors call poor." + common
        }
    }

    public func scene() throws -> AssemblyScene {
        try AssemblyScene.document(try JSONSerialization.data(withJSONObject: documentObject()))
    }

    /// A circle polygon, counter-clockwise, as document points.
    static func circle(_ radius: Double, _ count: Int, center: (Double, Double) = (0, 0)) -> [[Double]] {
        (0..<count).map { k in
            let a = 2 * Double.pi * Double(k) / Double(count)
            return [center.0 + radius * cos(a), center.1 + radius * sin(a)]
        }
    }

    package func documentObject() -> [String: Any] {
        switch self {
        case .tankBurst:
            // Geometry of the burst-tested pipe in VESSEL_DATA.csv: 2.375 in SCH-40, OD 60.33 mm, wall 3.73 mm, measured burst
            // 66.5 MPa (X.-K. Zhu, Applied Mechanics 6 (2025) 20). The Library has no A106 pipe steel: 1045 steel (YS and UTS
            // higher than the pipe's 450/470 MPa) stands in. Starts at 50 MPa, then a 60 µs ramp (guess) adds gas energy.
            return [
                "duration": 0.00025, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Steel tank",
                "parts": [
                    ["name": "Steel tank", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.circle(0.030165, 96), "holes": [Self.circle(0.026435, 88)], "meshSize": 0.0012],
                     "material": ["profile": "steel-1045-hot-rolled", "elasticOnly": false],
                     "gasPocket": ["pressure": 5.0e7, "temperature": 293.15,
                                   "release": ["trigger": "time", "triggerValue": 0, "duration": 6e-5,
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
                     "gasPocket": ["release": ["trigger": "time", "triggerValue": 0, "duration": 2e-5,
                                               "energyPerKilogram": 3.0e5, "fillDensity": 1000, "gasShare": 0.5]]]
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
        }
    }
}
