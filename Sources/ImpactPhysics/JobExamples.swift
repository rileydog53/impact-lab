import Foundation

/// Phase 2 scene pack: start-screen examples that put the materials-sheet metals, ceramics and energetics to work, each named
/// for the engineering job it does. Engineering framing only: a spacecraft-style debris shield, a wear-plate chute liner,
/// ice-jam style breakup, a crash pad. No injury measures, no weapon framing, no copy of any maker's product.
///
/// None of these scenes has been run on a Mac or watched in the app (2026-12-07); the CI check `--job-examples` is the only
/// check so far. Sizes are small scale models in 2D plane strain (a long slab seen end on), chosen so they run in minutes.
/// Values the sheet does not have (ice, concrete fracture, lead's rate softening) are labelled typical numbers.
public enum JobExample: String, CaseIterable, Identifiable, Sendable {
    case spacedPlates = "Spaced plates shield a back wall from debris"
    case wearLiner = "Check a wear-plate liner under a falling rock"
    case iceBreakup = "Break up an ice sheet with a buried charge"
    case leadPad = "Soft lead pad absorbs a dropped weight"

    public var id: Self { self }

    public var detail: String {
        switch self {
        case .spacedPlates:
            "A small tungsten-alloy fragment at 400 m/s hits a thin aluminium bumper, like a spacecraft debris shield. The bumper breaks the fragment up and the spray spreads over a gap before it reaches the thick steel back wall."
        case .wearLiner:
            "A 20 mm concrete lump falls at 8 m/s onto a hard wear-plate liner bolted to an aluminium chute wall, the job a hopper or chute liner does. See how the liner spreads the load and whether the lump or the liner gives."
        case .iceBreakup:
            "A small propellant cartridge, the kind used for non-explosive breaking, burns in a sealed pocket inside an ice sheet, as when breaking up an ice jam. Cracks run out to the surface and the sheet splits."
        case .leadPad:
            "A hardened steel weight is dropped at 20 m/s onto a soft lead pad, the way a crash pad soaks up energy by deforming. The lead flows for good while the steel barely marks. It warms only about 1 °C at the hottest spot: a 20 m/s drop carries little energy (about 630 J per metre of depth), and lead flows at low stress."
        }
    }

    public var limitations: String {
        let common = " 2D plane strain (a long slab seen end on) and a small scale model. Not run on a Mac or watched in the app yet; checked only by the automatic tests."
        switch self {
        case .spacedPlates:
            return "Slow to calculate (about 3 minutes on a cloud runner; 24 pieces in the check run). Tearing uses the local damage rule, so where the plates tear and how many pieces the fragment makes depend on the mesh (each tear costs a fixed, placeholder tearing energy). The heat-softening constants for 5083 aluminium and the tungsten alloy are cited fits, one source each; the 4340 steel fit is sourced. A real debris shield sees km/s speeds, well above this tool's 1000 m/s limit." + common
        case .wearLiner:
            return "Quick to calculate (about half a minute); the lump stays in one piece at 8 m/s in the check run. Concrete has no crack data in the materials sheet beyond its 3.5 MPa tensile strength: the crack-energy value (100 J/m²) is a typical number, not from the sheet. Cracks follow mesh edges. The liner and chute wall are two bodies pressed together, not bolted or glued." + common
        case .iceBreakup:
            return "Slow to calculate (about 8 minutes on a cloud runner) and the sheet breaks into hundreds of crumbs (481 in the check run) because crumb size follows the mesh. Ice is not in the materials sheet. Its stiffness (9 GPa), density (917 kg/m³) and Poisson ratio (0.33) are well established for clear freshwater ice; its tensile strength (1 MPa) and crack energy (1 J/m², from a toughness of 0.10 MPa√m) are rough values from published ranges (1–2 MPa and 0.25–2.2 J/m²), and a cracked field sheet is weaker. Sources: research/ice-values/ICE_VALUES.md. The cracking length these imply is about 1 cm (E′G/f² with the plane-strain stiffness E′), while the mesh is 2 mm, so the crack pattern is only partly resolved. Gas is a uniform ideal gas (the flowing-gas model is available as a switch but stays off for the same reason as the granite block: crumb count follows the mesh). The burn is a steady 20 µs release, no chemistry. Cracks follow mesh edges." + common
        case .leadPad:
            return "Quick to calculate, and the lead pad flows without tearing (nothing cracks in the check run). Lead's rate and heat softening use a class-typical placeholder, because no readable fit was found (research/jc-constants). Real lead creeps and work-hardens differently at this speed. Heat from the plastic flow is calculated, with no flow of heat out of the pad." + common
        }
    }

    public func scene() throws -> AssemblyScene {
        try AssemblyScene.document(try JSONSerialization.data(withJSONObject: documentObject()))
    }

    private static func box(_ halfWidth: Double, _ halfHeight: Double) -> [[Double]] {
        [[-halfWidth, -halfHeight], [halfWidth, -halfHeight], [halfWidth, halfHeight], [-halfWidth, halfHeight]]
    }

    package func documentObject() -> [String: Any] {
        switch self {
        case .spacedPlates:
            // Bumper 1.5 mm 5083 aluminium, 15 mm gap, 3 mm 4340 steel back wall (each 60 mm wide). Fragment 4 × 4 mm tungsten alloy
            // starting 2 mm above the bumper. Bumper top is y = 0.00075; wall top is y = -0.01575.
            return [
                "duration": 0.0001, "meshResolution": "x4", "heatSoftening": true, "ductileTearing": true,
                "monitor": "Back wall",
                "parts": [
                    ["name": "Aluminium bumper", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.box(0.03, 0.00075), "meshSize": 0.0006],
                     "material": ["profile": "aluminum-5083-h131", "elasticOnly": false]],
                    ["name": "Back wall", "shape": "outline", "center": [0, -0.01725],
                     "outline": ["outer": Self.box(0.03, 0.0015), "meshSize": 0.0008],
                     "material": ["profile": "steel-4340-hardened", "elasticOnly": false]],
                    ["name": "Tungsten fragment", "shape": "outline", "center": [0, 0.0028], "velocity": [0, -400],
                     "outline": ["outer": Self.box(0.002, 0.002), "meshSize": 0.001],
                     "material": ["profile": "tungsten-heavy-alloy-93", "elasticOnly": false]]
                ]
            ]
        case .wearLiner:
            // Chute wall: 60 × 10 mm 5083 aluminium, clamped underneath. Liner: 60 × 4 mm wear plate resting 0.2 mm above it (the scene needs a small clearance). Concrete lump 20 × 20 mm,
            // 0.2 mm above the liner, 8 m/s down. Concrete crack energy 100 J/m² is a typical value (not in the sheet).
            return [
                "duration": 0.00015, "meshResolution": "x4", "heatSoftening": true,
                "monitor": "Concrete lump",
                "parts": [
                    ["name": "Chute wall", "shape": "outline", "center": [0, -0.005], "support": "clampBottom",
                     "outline": ["outer": Self.box(0.03, 0.005), "meshSize": 0.002],
                     "material": ["profile": "aluminum-5083-h131", "elasticOnly": false]],
                    ["name": "Wear-plate liner", "shape": "outline", "center": [0, 0.0022],
                     "outline": ["outer": Self.box(0.03, 0.002), "meshSize": 0.001],
                     "material": ["profile": "steel-very-hard-500", "elasticOnly": false]],
                    ["name": "Concrete lump", "shape": "outline", "center": [0, 0.0144], "velocity": [0, -8],
                     "outline": ["outer": Self.box(0.01, 0.01), "meshSize": 0.002],
                     "material": ["profile": "concrete-normal"],
                     "fracture": ["strength": 3.5e6, "energy": 100,
                                  "energySource": ["status": "estimated",
                                                   "citation": "Concrete tensile strength 3.5 MPa from the materials sheet (2026-12-05 snapshot); fracture energy 100 J/m² is a typical value for normal concrete, not from the sheet.",
                                                   "url": "https://en.wikipedia.org/wiki/Concrete",
                                                   "caution": "Concrete varies with mix, age and aggregate. Cracks follow mesh edges."]]]
                ]
            ]
        case .iceBreakup:
            // Ice sheet model 120 × 30 mm (free, nothing holds it) with a 3 mm radius pocket at its centre. Typical ice values (not in the sheet):
            // E 9 GPa, ν 0.33, ρ 917 kg/m³, tensile strength 1 MPa, K_IC about 0.1 MPa√m, so G = K²(1-ν²)/E ≈ 1 J/m².
            return [
                "duration": 0.0004, "meshResolution": "x4",
                "monitor": "Ice sheet",
                "parts": [
                    ["name": "Ice sheet", "shape": "outline", "center": [0, 0],
                     "outline": ["outer": Self.box(0.06, 0.015), "holes": [VesselExample.circle(0.003, 16)], "meshSize": 0.002],
                     "material": ["young": 9.0e9, "density": 917, "poisson": 0.33],
                     "fracture": ["strength": 1.0e6, "energy": 1.0,
                                  "energySource": ["status": "estimated",
                                                   "citation": "Freshwater ice near −5 to −1 °C. Tensile strength about 1 MPa (rough specimen range 1–2 MPa; Gold, Engineering Properties of Fresh-Water Ice, J. Glaciology). Toughness K_IC 0.10 MPa√m (rough range 0.05–0.15; Liu and Miller 1979, J. Glaciology), so G = (1-ν²)K²/E ≈ 1 J/m² (0.25–2.2). Stiffness 9 GPa, ν 0.33 (Leppäranta, Mechanics of Lake Ice, §5.2.1) and density 917 kg/m³ (CRC Handbook) are well established. Strength and toughness values are as reported by an outside model from these sources; not re-read from the papers.",
                                                   "url": "https://doi.org/10.3189/S0022143000014118",
                                                   "caution": "Rough values: cracked river or lake sheets fail well below intact-specimen strength, and strength depends on grain, temperature and loading rate. Cracks follow mesh edges."]],
                     "gasPocket": ["release": ["trigger": "time", "triggerValue": 0, "duration": 2e-5,
                                               "fill": "nitrocellulose-propellant", "fillFraction": 0.01]]]
                ]
            ]
        case .leadPad:
            // Pad 60 × 15 mm lead, clamped underneath. Weight 40 × 10 mm 4340 steel, 1 mm above, 20 m/s down (about 3.1 kg per metre of depth, so about 630 J/m).
            return [
                "duration": 0.0003, "meshResolution": "x4", "heatSoftening": true,
                "monitor": "Lead pad",
                "parts": [
                    ["name": "Lead pad", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": Self.box(0.03, 0.0075), "meshSize": 0.0015],
                     "material": ["profile": "lead-pure", "elasticOnly": false]],
                    ["name": "Steel weight", "shape": "outline", "center": [0, 0.0135], "velocity": [0, -20],
                     "outline": ["outer": Self.box(0.02, 0.005), "meshSize": 0.002],
                     "material": ["profile": "steel-4340-hardened", "elasticOnly": true]]
                ]
            ]
        }
    }
}
