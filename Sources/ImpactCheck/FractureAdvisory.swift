import Foundation
import ImpactPhysics

// The "cracking not resolved" note follows the Kalthoff-Winkler evidence in docs/FRACTURE_VERIFICATION.md:
// 2 and 3 mm did not crack and 1.5 mm stopped early (note required); 1 mm matched 0.75 mm (no note).
func fractureAdvisoryCheck() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../docs/fracture-benchmarks").standardized
    for (name, expected) in [("h3", true), ("h2", true), ("h15", true), ("h1", false)] {
        let scene = try AssemblyScene.open(folder.appendingPathComponent("kalthoff-winkler-\(name).json"))
        let plate = scene.parts[0]
        let length = scene.cohesiveLength(for: plate)!
        require(abs(length - 1.9e11 * 22170 / (1.733e9 * 1.733e9)) < 1e-9, "Cohesive length formula changed")
        let note = scene.fractureResolutionAdvisory(for: plate)
        require((note != nil) == expected && scene.advisories(for: plate).contains { $0.hasPrefix("Note: cracking is not resolved") } == expected,
                "Kalthoff-Winkler \(name): unresolved-cracking note \(expected ? "missing" : "wrongly shown")")
        require(scene.fractureResolutionAdvisory(for: scene.parts[1]) == nil, "Note shown on a body without fracture")
    }
    print("Fracture resolution advisory: shown on the Kalthoff-Winkler meshes that failed to crack fully, absent on the converged one.")
}
