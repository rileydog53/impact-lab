import Foundation

/// Pressure-vessel and plate examples: a sealed gas pocket whose wall can crack or tear, so internal pressure breaks
/// the wall open and the pieces fly (see `GasPocket` for the venting model), plus a plate-punching case.
///
/// Every number here is a LABELLED TYPICAL VALUE, not a measured one for a particular vessel. They will be replaced
/// by research/vessel-data/VESSEL_DATA.csv when it exists. Metals use the app's Library profiles (their own sources);
/// the rock is typical granite (Wikipedia / MakeItFrom ranges, unchecked against a second source yet).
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
            "A steel tank, seen end on, is filled to high pressure. The wall stretches, thins and tears, the gas escapes and the pieces fly apart."
        case .canBurst:
            "A thin aluminium can has gas added inside until the wall gives way. The wall bulges, tears, and the pressure vents."
        case .blockSplit:
            "A small sealed pocket inside a granite block is pressurised quickly. Cracks run from the pocket to the surface, the gas vents and the block splits."
        case .platePunch:
            "A hard steel punch is driven at 150 m/s into a titanium plate. The plate shears around the punch edge and a plug is pushed out."
        }
    }

    public var limitations: String {
        let common = " 2D plane strain (a long cylinder or slab seen end on). Typical values, to be replaced by the vessel data sheet."
        switch self {
        case .tankBurst, .canBurst:
            return "Gas is a uniform ideal gas; added gas energy is a simplified ramp. Once a tear runs through the wall the pressure falls to outside air over a guessed 20 µs; no gas flow or jet is calculated. Tearing uses the local damage rule, so where the wall tears depends on the mesh." + common
                + (self == .canBurst ? " The wall is 1 mm thick, about ten times a real drinks can, so the mesh can resolve it." : "")
        case .blockSplit:
            return "Gas is a uniform ideal gas; the stored energy is a simplified placeholder release (no chemistry). Cracks follow mesh edges; gas does not push inside a crack before it reaches the surface; after breakthrough the pressure falls over a guessed 20 µs." + common
        case .platePunch:
            return "Tearing uses the local damage rule, so where the plate tears depends on the mesh; the titanium constants are a published fit the authors call poor." + common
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
            // 40 mm outside diameter, 2 mm wall. Starts at 40 MPa (typical), then a 60 µs ramp adds gas energy.
            return [
                "duration": 0.00025, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Steel tank",
                "parts": [
                    ["name": "Steel tank", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.circle(0.020, 72), "holes": [Self.circle(0.018, 64)], "meshSize": 0.001],
                     "material": ["profile": "steel-very-hard-500", "elasticOnly": false],
                     "gasPocket": ["pressure": 4.0e7, "temperature": 293.15,
                                   "release": ["trigger": "time", "triggerValue": 0, "duration": 6e-5,
                                               "energyPerKilogram": 1.0e6, "fillDensity": 400, "gasPerKilogram": 30, "gasShare": 1.0]]]
                ]
            ]
        case .canBurst:
            return [
                "duration": 0.0003, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Aluminium can",
                "parts": [
                    ["name": "Aluminium can", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.circle(0.020, 96), "holes": [Self.circle(0.019, 96)], "meshSize": 0.0007],
                     "material": ["profile": "aluminum-5083-h131", "elasticOnly": false],
                     "gasPocket": ["pressure": 6.0e5, "temperature": 293.15,
                                   "release": ["trigger": "time", "triggerValue": 0, "duration": 1e-4,
                                               "energyPerKilogram": 1.0e6, "fillDensity": 60, "gasPerKilogram": 30, "gasShare": 1.0]]]
                ]
            ]
        case .blockSplit:
            // Typical granite: E 50 GPa, ρ 2650 kg/m³, ν 0.25, tensile strength 10 MPa, K_IC 1.5 MPa√m → G = K²(1−ν²)/E ≈ 42 J/m².
            let block: [[Double]] = [[-0.04, -0.03], [0.04, -0.03], [0.04, 0.03], [-0.04, 0.03]]
            return [
                "duration": 0.0003, "meshResolution": "x4",
                "monitor": "Granite block",
                "parts": [
                    ["name": "Granite block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": block, "holes": [Self.circle(0.003, 16, center: (0, 0.008))], "meshSize": 0.002],
                     "material": ["young": 5.0e10, "density": 2650, "poisson": 0.25],
                     "fracture": ["strength": 1.0e7, "energy": 42,
                                  "energySource": ["status": "estimated",
                                                   "citation": "Typical granite: tensile strength about 10 MPa and K_IC about 1.5 MPa√m (Wikipedia, MakeItFrom ranges); G = K²(1−ν²)/E. Typical values, unchecked.",
                                                   "url": "https://en.wikipedia.org/wiki/Granite",
                                                   "caution": "Typical values; real granite varies with grain size, water and flaws. Cracks follow mesh edges."]],
                     "gasPocket": ["release": ["trigger": "time", "triggerValue": 0, "duration": 2e-5,
                                               "energyPerKilogram": 1.0e6, "fillDensity": 1000, "gasShare": 0.5]]]
                ]
            ]
        case .platePunch:
            let plate: [[Double]] = [[-0.03, -0.002], [0.03, -0.002], [0.03, 0.002], [-0.03, 0.002]]
            let punch: [[Double]] = [[-0.004, -0.006], [0.004, -0.006], [0.004, 0.006], [-0.004, 0.006]]
            return [
                "duration": 0.00006, "meshResolution": "x5", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Titanium plate",
                "parts": [
                    ["name": "Titanium plate", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": plate, "meshSize": 0.0008],
                     "material": ["profile": "titanium-ti6al4v-annealed", "elasticOnly": false]],
                    ["name": "Steel punch", "shape": "outline", "center": [0, 0.00805], "velocity": [0, -150],
                     "outline": ["outer": punch],
                     "material": ["profile": "steel-very-hard-500", "elasticOnly": true]]
                ]
            ]
        }
    }
}
