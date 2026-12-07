import ImpactPhysics

/// One plain sentence about a material, worked out from its own stiffness and weight (so it can never disagree with the
/// numbers beside it). It describes how the numbers compare with everyday things; it is not a tested claim about the
/// real material.
enum MaterialGlance {
    static func summary(_ material: ImpactPhysics.Material) -> String {
        let gpa = material.young / 1e9
        let stiffness: String
        switch gpa {
        case ..<0.1: stiffness = "very soft and floppy, like rubber"
        case ..<5: stiffness = "flexible, like a plastic"
        case ..<40: stiffness = "fairly stiff, like wood or hard plastic"
        case ..<120: stiffness = "stiff, like aluminium or glass"
        case ..<300: stiffness = "very stiff, like steel"
        default: stiffness = "extremely stiff, like a ceramic or tungsten"
        }
        let weight: String
        switch material.density {
        case ..<1300: weight = "light"
        case ..<3500: weight = "medium weight"
        case ..<9000: weight = "heavy"
        default: weight = "very heavy"
        }
        return "In short: \(stiffness); \(weight) for its size."
    }
}
