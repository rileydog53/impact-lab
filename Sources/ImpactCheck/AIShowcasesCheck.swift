import Foundation
import ImpactPhysics

/// `--ai-showcases`: each showcase scene embedded in the app (`AIShowcase`) matches its file in
/// docs/scene-ai-examples/showcases/ and opens as a scene. Opening is not a physics check: the solver runs of these scenes
/// are recorded in research/breakup-audit/BREAKUP_AUDIT.md.
func aiShowcasesCheck() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    var failures = 0
    for showcase in AIShowcase.allCases {
        let path = "docs/scene-ai-examples/showcases/" + showcase.fileName
        guard let data = FileManager.default.contents(atPath: path) else {
            print("FAIL \(showcase.rawValue): \(path) not found"); failures += 1; continue
        }
        // Compare canonical forms (sorted keys); `as? NSDictionary` does not bridge on Linux.
        func canonical(_ d: Data) throws -> Data {
            try JSONSerialization.data(withJSONObject: try JSONSerialization.jsonObject(with: d), options: [.sortedKeys])
        }
        guard try canonical(data) == canonical(Data(showcase.json.utf8)) else {
            print("FAIL \(showcase.rawValue): the app's copy differs from \(path); regenerate Sources/ImpactPhysics/AIShowcases.swift")
            failures += 1; continue
        }
        do {
            let scene = try showcase.scene()
            print("ok   \(showcase.rawValue): \(scene.parts.count) bodies, \(scene.duration * 1e3) ms")
        } catch {
            print("FAIL \(showcase.rawValue): does not open: \(error.localizedDescription)"); failures += 1
        }
    }
    guard failures == 0 else { throw ShowcaseCheckError(message: "\(failures) showcase scene(s) failed") }
}

private struct ShowcaseCheckError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
