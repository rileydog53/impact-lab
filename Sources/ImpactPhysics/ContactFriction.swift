import Foundation

/// Sliding friction between two bodies (Coulomb, added 2026-12-06).
///
/// TYPICAL VALUES, NOT MEASURED FOR THESE SURFACES. Dry, clean, kinetic (sliding) coefficients at everyday sliding
/// speeds, chosen per kind of material from two tables, both read 2026-12-06:
///  - Wikipedia, "Friction", table of approximate coefficients: steel–steel 0.42–0.62, copper–steel 0.36,
///    aluminium–steel 0.47, brass–steel 0.44, copper–glass 0.53, glass–glass 0.4, wood–metal 0.49,
///    concrete–rubber 0.6–0.85, polyethene–steel 0.2 (static).
///  - Engineering ToolBox, "Friction – Coefficients for Common Materials and Surfaces" (cross-check): steel–steel 0.42,
///    copper–steel 0.36, aluminium–steel 0.47, brass–steel 0.44, glass–glass 0.4, glass–metal 0.5–0.7 (static),
///    polyethylene–steel 0.2 (static).
/// Real friction depends on surface finish, temperature and above all sliding speed: at tens to hundreds of m/s the
/// touching faces heat, soften or melt and friction falls well below these numbers. `atSpeed` lowers the coefficient
/// with sliding speed for that reason. Grouping by kind of material is itself a simplification.
public enum ContactFriction {
    /// Sliding friction at a sliding speed (m/s): μ·(r + (1 − r)·e^(−v / v_c)), the exponential fall-off from the
    /// slow-sliding value used by common explicit impact codes. The trend is measured: Philippon, Sutter & Molinari,
    /// "An experimental study of friction at high sliding velocities", Wear 257 (2004), steel on steel, found μ rising
    /// up to about 3 m/s and falling steadily from about 14 m/s to their top speed of 60 m/s.
    /// UNCHECKED GUESSES (2026-12-06): the floor r = 0.25 of the everyday value and the fall-off speed v_c = 30 m/s.
    /// The paper's abstract gives no coefficients, so these are estimates to be replaced by sourced values.
    public static let fastSlidingShare = 0.25, falloffSpeed = 30.0

    public static func atSpeed(_ coefficient: Double, _ speed: Double) -> Double {
        coefficient * (fastSlidingShare + (1 - fastSlidingShare) * exp(-speed / falloffSpeed))
    }

    public enum Kind: Sendable { case metal, brittle, rubber, soft }

    public static func kind(of material: Material) -> Kind {
        guard let profile = MaterialProfile.libraryProfile(for: material.provenance) else { return .soft }
        if profile.provenance.family.localizedCaseInsensitiveContains("rubber") { return .rubber }
        switch profile.group {
        case .metals: return .metal
        case .brittle: return .brittle
        case .soft: return .soft
        }
    }

    /// Allowed range of a body's own friction setting.
    public static let settingRange = 0.0...2.0

    /// The coefficient for two bodies, honouring their own friction settings (AssemblyPart.friction).
    public static func coefficient(_ a: AssemblyPart, _ b: AssemblyPart) -> Double {
        switch (a.friction, b.friction) {
        case let (x?, y?): return (x * y).squareRoot()
        case let (x?, nil), let (nil, x?): return x
        case (nil, nil): return coefficient(a.material, b.material)
        }
    }

    /// Sliding friction coefficient between two materials. A custom material with no Library entry counts as "soft".
    public static func coefficient(_ a: Material, _ b: Material) -> Double {
        let family = { (m: Material) in m.provenance.flatMap { MaterialProfile.libraryProfile(for: $0)?.provenance.family.lowercased() } ?? "" }
        let fa = family(a), fb = family(b)
        func pair(_ x: String, _ y: String) -> Bool { (fa.contains(x) && fb.contains(y)) || (fa.contains(y) && fb.contains(x)) }
        // Pairs both tables give directly.
        if pair("copper", "steel") { return 0.36 }
        if pair("alumin", "steel") { return 0.47 }
        switch (kind(of: a), kind(of: b)) {
        case (.rubber, _), (_, .rubber): return 0.7            // concrete–rubber 0.6–0.85 (Wikipedia)
        case (.metal, .metal): return 0.4                      // steel–steel 0.42, brass–steel 0.44, Cu–steel 0.36
        case (.metal, .brittle), (.brittle, .metal): return 0.5 // copper–glass 0.53; glass–metal 0.5–0.7 static
        case (.brittle, .brittle): return 0.4                  // glass–glass 0.4
        default: return 0.3                                    // plastics, wood, fibre: polyethene–steel 0.2 … wood–metal 0.49
        }
    }
}
